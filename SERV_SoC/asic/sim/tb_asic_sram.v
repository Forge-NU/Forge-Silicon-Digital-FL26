// tb_asic_sram.v  --  the SRAM ASIC top (serv_btle_asic_sram: OpenRAM macro + SPI flash boot)
// running the firmware end to end.  The firmware starts in a SPI flash model
// (fw/firmware_sram.hex); spi_boot copies it into the SRAM, then SERV runs it.  Also checks
// that the SRAM holds the exact flash image after boot.  Same checks as sim/tb_fw.v (RTL; it probes signals inside
// soc_periph, so it does not run on the flattened netlist).
//
// SERV runs fw/main.c against the radio SPI model (rf215_model.v) and an ideal comparator
// for the SAR ADC.  Checks, for NPKT packets:
//   1. UART prints "RF_PN=34", "radio ready", then "ADC=A5C" once per packet; no "FAULT"
//   2. every transmitted bit equals btle_tx_min's for the same packet (ADC bytes included)
//   3. the radio is back in TXPREP before the padding ends; no illegal radio state change
//   4. the green LED toggles once per packet
//
// Run: asic/sim/run_xrun.sh

`timescale 1ns/1ps

module tb_asic_sram;
    parameter NPKT    = 2;
    localparam [11:0] VIN = 12'hA5C;

    reg clk = 1'b0, rxclk = 1'b0;
    always #41.667 clk   = ~clk;               // 12 MHz
    always #7.8125 rxclk = ~rxclk;             // 64 MHz

    wire rf_rstn, rf_seln, rf_sclk, rf_mosi, rf_miso;
    wire uart_txd, led_r, led_g, led_b;
    wire [11:0] adc_dac;
    wire adc_comp = (VIN >= adc_dac);

    reg rst_n = 1'b0;
    initial #500 rst_n = 1'b1;

    wire flash_csn, flash_sck, flash_mosi, flash_miso;
    spi_flash_model #(.MEMFILE("firmware_sram.hex")) flash (
        .csn(flash_csn), .sck(flash_sck), .mosi(flash_mosi), .miso(flash_miso)
    );

    serv_btle_asic_sram soc (
        .clk(clk), .rst_n(rst_n),
        .flash_csn(flash_csn), .flash_sck(flash_sck), .flash_mosi(flash_mosi),
        .flash_miso(flash_miso),
        .rf_rstn(rf_rstn), .rf_seln(rf_seln), .rf_sclk(rf_sclk), .rf_mosi(rf_mosi),
        .rf_miso(rf_miso), .rf_irq(1'b0),
        .rxclk_in(rxclk), .txd_out(), .txclk_out(), .uart_txd(uart_txd),
        .adc_comp(adc_comp), .adc_sample(), .adc_strobe(), .adc_dac(adc_dac),
        .led_r(led_r), .led_g(led_g), .led_b(led_b)
    );

    defparam soc.u_sram.VERBOSE = 0;      // OpenRAM model prints every access otherwise

    wire [7:0] rf_state;
    wire       rf_illegal;
    rf215_model #(.PN(8'h34)) radio (
        .rstn(rf_rstn), .seln(rf_seln), .sclk(rf_sclk), .mosi(rf_mosi), .miso(rf_miso),
        .state_reg(rf_state), .illegal(rf_illegal)
    );

    // reference transmitter with the packet the firmware should build
    localparam [511:0] PDU_EXP = {328'd0,
        8'h0A, 8'h5C,                                          // ADC hi, lo (VIN)
        8'hFF, 8'hFF, 8'hFF, 8'h05,                            // manufacturer data
        8'h45, 8'h4C, 8'h54, 8'h42, 8'h09, 8'h05,              // "BTLE"
        8'h06, 8'h01, 8'h02,                                   // flags
        8'hC0, 8'hFF, 8'hEE, 8'h00, 8'h00, 8'h01,              // AdvA
        8'h15, 8'h42};                                         // header
    wire ref_bit, ref_valid, ref_last;
    btle_tx_min #(.PDU_LEN(23), .PDU(PDU_EXP)) ref_tx (
        .clk(soc.u_periph.bb_clk), .rst(soc.u_periph.rst_bb), .tx_start(soc.u_periph.tx_start_bb),
        .bit_out(ref_bit), .bit_valid(ref_valid), .bit_last(ref_last), .busy()
    );

    integer errors = 0, nbits = 0, npkt = 0, nadc = 0, nled = 0;

    // after boot, the SRAM must hold the flash image word for word
    integer w, bad = 0;
    always @(posedge soc.boot_done) begin
        for (w = 0; w < 512; w = w + 1)
            if (soc.u_sram.mem[w] !== {flash.mem[4*w+3], flash.mem[4*w+2], flash.mem[4*w+1], flash.mem[4*w]})
                bad = bad + 1;
        if (bad) begin
            errors = errors + 1;
            $display("ERROR: %0d SRAM words differ from the flash after boot", bad);
        end else $display("[%0.3f ms] boot done: 512 words copied from flash, SRAM matches", $realtime / 1e6);
    end

    always @(posedge soc.u_periph.bb_clk) begin
        if (soc.u_periph.tx_bit_valid !== ref_valid) begin
            errors = errors + 1;
            $display("ERROR: bit_valid mismatch at %0t", $time);
        end
        if (ref_valid) begin
            nbits = nbits + 1;
            if (soc.u_periph.tx_bit !== ref_bit || soc.u_periph.tx_bit_last !== ref_last) begin
                errors = errors + 1;
                $display("ERROR: bit %0d differs", nbits - 1);
            end
        end
    end

    always @(posedge clk) if (soc.u_periph.tx_done_l) begin
        npkt = npkt + 1;
        if (rf_state !== 8'h03) begin
            errors = errors + 1;
            $display("ERROR: padding ended with radio in state %h", rf_state);
        end else $display("[%0.3f ms] packet %0d sent, radio back in TXPREP", $realtime / 1e6, npkt);
    end

    always @(led_g) if (npkt > 0) nled = nled + 1;

    // UART receiver: 115200 8N1 at 12 MHz = 104 clocks per bit
    localparam real BIT = 104 * 83.333;
    reg [8*80-1:0] line = 0;
    reg [7:0] ch;
    initial begin : uart_rx
        integer b;
        forever begin
            @(negedge uart_txd);
            #(BIT * 1.5);
            for (b = 0; b < 8; b = b + 1) begin ch[b] = uart_txd; #(BIT); end
            if (ch == 8'h0A) begin
                $display("[%0.3f ms] uart: %0s", $realtime / 1e6, line);
                check_line;
                line = 0;
            end else if (ch != 8'h0D) line = {line[8*79-1:0], ch};
        end
    end

    reg seen_pn = 0, seen_ready = 0;
    task check_line;
        begin
            if (line == "RF_PN=34")    seen_pn = 1;
            if (line == "radio ready") seen_ready = 1;
            if (line == "ADC=A5C")     nadc = nadc + 1;
            if (is_fault(line)) begin
                errors = errors + 1;
                $display("ERROR: firmware reported a fault");
            end
        end
    endtask

    function is_fault(input [8*80-1:0] l);
        integer i;
        begin
            is_fault = 0;
            for (i = 0; i < 74; i = i + 1)
                if (l[8*i +: 48] == "FAULT:") is_fault = 1;
        end
    endfunction

    initial begin
        wait (nadc == NPKT);
        #(1000);
        if (!seen_pn)    begin errors = errors + 1; $display("ERROR: no RF_PN=34 line"); end
        if (!seen_ready) begin errors = errors + 1; $display("ERROR: no 'radio ready' line"); end
        if (nbits != NPKT * (40 + 8 * 23 + 24)) begin
            errors = errors + 1; $display("ERROR: %0d bits sent, expected %0d", nbits, NPKT * 248);
        end
        if (nled != NPKT) begin errors = errors + 1; $display("ERROR: green LED toggled %0d times", nled); end
        if (rf_illegal)   begin errors = errors + 1; $display("ERROR: illegal radio state change"); end
        if (errors == 0) $display("PASS tb_asic_sram: %0d packets, %0d bits match, ADC=%h", npkt, nbits, VIN);
        else             $display("FAIL tb_asic_sram: %0d errors", errors);
        $finish;
    end

    initial begin
        #(400_000_000);
        $display("FAIL tb_asic_sram: timeout (%0d packets)", npkt);
        $finish;
    end
endmodule
