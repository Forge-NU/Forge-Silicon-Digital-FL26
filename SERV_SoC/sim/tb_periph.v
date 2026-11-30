// tb_periph.v  --  soc_periph driven by a Wishbone bus model doing what fw/main.c does
//
// Checks, with the radio SPI model (rf215_model.v) and a comparator model:
//   1. SPI: part number reads 0x34; register writes land; TXPREP / TX state changes
//   2. ADC: one conversion of a fixed input returns that input exactly
//   3. PDU RAM + btle_tx_buf: the transmitted bit stream equals btle_tx_min's (the proven
//      module) for the same 23-byte packet with the ADC reading in it, bit for bit
//   4. SPI ARM: the hardware sends CMD=TXPREP after the data and the radio is back in
//      TXPREP before the modulator's padding ends; no illegal state change
//   5. UART sends a byte correctly; the microsecond timer counts
//
// Run (from this folder): see run_sim.sh

`timescale 1ns/1ps

module tb_periph;
    localparam [11:0] VIN = 12'hA5C;           // ADC input, as a code

    reg clk = 1'b0, rxclk = 1'b0;
    always #41.667 clk   = ~clk;               // 12 MHz
    always #7.8125 rxclk = ~rxclk;             // 64 MHz

    // starts low and rises at 1 ns: rst_sync resets the radio-clock domains on that edge
    reg rst = 1'b0;
    initial #1 rst = 1'b1;

    reg  [31:0] adr = 0, dat = 0;
    reg  [3:0]  sel = 0;
    reg         we = 0, stb = 0;
    wire [31:0] rdt;
    wire        ack;

    wire rf_rstn, rf_seln, rf_sclk, rf_mosi, rf_miso;
    wire txd, txclk, uart_txd;
    wire adc_sample, adc_strobe;
    wire [11:0] adc_dac;
    wire [2:0] led;
    wire adc_comp = (VIN >= adc_dac);           // ideal comparator

    soc_periph #(.CLK_HZ(12000000)) dut (
        .clk(clk), .rst(rst),
        .wb_adr(adr), .wb_dat(dat), .wb_sel(sel), .wb_we(we), .wb_stb(stb),
        .wb_rdt(rdt), .wb_ack(ack),
        .rf_rstn(rf_rstn), .rf_seln(rf_seln), .rf_sclk(rf_sclk), .rf_mosi(rf_mosi),
        .rf_miso(rf_miso), .rf_irq(1'b0),
        .rxclk_in(rxclk), .txd_out(txd), .txclk_out(txclk),
        .uart_txd(uart_txd),
        .adc_comp(adc_comp), .adc_sample(adc_sample), .adc_strobe(adc_strobe), .adc_dac(adc_dac),
        .led(led)
    );

    wire [7:0] rf_state;
    wire       rf_illegal;
    rf215_model #(.PN(8'h34)) radio (
        .rstn(rf_rstn), .seln(rf_seln), .sclk(rf_sclk), .mosi(rf_mosi), .miso(rf_miso),
        .state_reg(rf_state), .illegal(rf_illegal)
    );

    // reference transmitter: the original module with the expected packet as a parameter
    localparam [511:0] PDU_EXP = {328'd0,
        8'h0A, 8'h5C,                                          // ADC hi, lo (VIN)
        8'hFF, 8'hFF, 8'hFF, 8'h05,                            // manufacturer data
        8'h45, 8'h4C, 8'h54, 8'h42, 8'h09, 8'h05,              // "BTLE"
        8'h06, 8'h01, 8'h02,                                   // flags
        8'hC0, 8'hFF, 8'hEE, 8'h00, 8'h00, 8'h01,              // AdvA
        8'h15, 8'h42};                                         // header
    wire ref_bit, ref_valid, ref_last;
    btle_tx_min #(.PDU_LEN(23), .PDU(PDU_EXP)) ref_tx (
        .clk(dut.bb_clk), .rst(dut.rst_bb), .tx_start(dut.tx_start_bb),
        .bit_out(ref_bit), .bit_valid(ref_valid), .bit_last(ref_last), .busy()
    );

    integer errors = 0;
    integer nbits = 0;
    always @(posedge dut.bb_clk) begin
        if (dut.tx_bit_valid !== ref_valid) begin
            errors = errors + 1;
            $display("ERROR: bit_valid mismatch at %0t", $time);
        end
        if (ref_valid) begin
            nbits = nbits + 1;
            if (dut.tx_bit !== ref_bit || dut.tx_bit_last !== ref_last) begin
                errors = errors + 1;
                $display("ERROR: bit %0d: dut %b/%b ref %b/%b", nbits - 1,
                         dut.tx_bit, dut.tx_bit_last, ref_bit, ref_last);
            end
        end
    end

    // radio must be in TXPREP again before the padding ends
    always @(posedge clk) if (dut.tx_done_l) begin
        if (rf_state !== 8'h03) begin
            errors = errors + 1;
            $display("ERROR: padding ended with radio in state %h (TXPREP expected)", rf_state);
        end else $display("ok   radio back in TXPREP before padding ended");
    end
    always @(posedge clk) if (dut.tx_data_done_l) $display("     packet data done at %0.1f us", $realtime / 1000.0);

    // ---------------- bus model ----------------
    task wb_wr(input [31:0] a, input [31:0] d, input [3:0] s);
        begin
            @(posedge clk); #1;
            adr = a; dat = d; sel = s; we = 1'b1; stb = 1'b1;
            @(posedge clk); #1;
            while (!ack) begin @(posedge clk); #1; end
            stb = 1'b0; we = 1'b0;
        end
    endtask

    task wb_rd(input [31:0] a, output [31:0] d);
        begin
            @(posedge clk); #1;
            adr = a; sel = 4'hF; we = 1'b0; stb = 1'b1;
            @(posedge clk); #1;
            while (!ack) begin @(posedge clk); #1; end
            d = rdt;
            stb = 1'b0;
        end
    endtask

    task check(input [255:0] what, input [31:0] got, input [31:0] exp);
        begin
            if (got !== exp) begin
                errors = errors + 1;
                $display("ERROR: %0s = %h, expected %h", what, got, exp);
            end else $display("ok   %0s = %h", what, got);
        end
    endtask

    // firmware's helpers, as tasks
    reg [31:0] r;
    task spi_wait; begin r = 1; while (r[0]) wb_rd(32'h41000004, r); end endtask
    task rf_write(input [13:0] a, input [7:0] v);
        begin spi_wait; wb_wr(32'h41000000, {8'h00, 2'b10, a, v}, 4'hF); spi_wait; end
    endtask
    task rf_read(input [13:0] a, output [7:0] v);
        begin
            spi_wait; wb_wr(32'h41000000, {8'h00, 2'b00, a, 8'h00}, 4'hF); spi_wait;
            wb_rd(32'h41000000, r); v = r[7:0];
        end
    endtask

    // UART receiver for the check
    reg [7:0] uart_byte;
    reg       uart_got = 1'b0;
    initial begin : uart_rx
        integer b;
        forever begin
            @(negedge uart_txd);
            #(104 * 83.333 * 1.5);
            for (b = 0; b < 8; b = b + 1) begin
                uart_byte[b] = uart_txd;
                #(104 * 83.333);
            end
            uart_got = 1'b1;
        end
    end

    reg [7:0]  v;
    reg [31:0] t0, t1;
    integer    k;

    initial begin
        repeat (20) @(posedge clk);
        rst = 1'b0;
        repeat (20) @(posedge clk);

        // ---- radio bring-up
        wb_wr(32'h40000000, 32'h0, 4'hF);          // RSTN low
        #(10_000);
        wb_wr(32'h40000000, 32'h1, 4'hF);          // RSTN high
        #(5_000);
        rf_read(14'h000D, v);  check("RF_PN", v, 8'h34);
        rf_read(14'h0202, v);  check("state after reset", v, 8'h02);
        rf_write(14'h000A, 8'h36);
        rf_write(14'h000B, 8'h12);
        rf_write(14'h0205, 8'hF0);
        rf_write(14'h0206, 8'h8C);
        rf_read(14'h0206, v);  check("CCF0H read back", v, 8'h8C);
        rf_write(14'h0203, 8'h03);
        rf_read(14'h0202, v);  check("state after CMD=TXPREP", v, 8'h03);

        // ---- ADC
        wb_wr(32'h60000004, {16'd0, 8'd8, 8'd12}, 4'hF);
        wb_wr(32'h60000000, 32'h1, 4'hF);
        r = 0;
        while (!r[31]) wb_rd(32'h60000008, r);
        check("ADC result", r[11:0], VIN);
        wb_rd(32'h60000008, r);
        check("ADC new flag cleared by read", r[31], 1'b0);

        // ---- packet: byte writes, as the firmware's uint8_t stores do
        for (k = 0; k < 23; k = k + 1)
            wb_wr(32'h50000100 + k, {24'd0, PDU_EXP[8*k +: 8]} << (8 * (k % 4)), 4'b0001 << (k % 4));
        wb_wr(32'h5000000C, 23, 4'hF);

        // ---- send it
        wb_wr(32'h50000008, 32'h3, 4'hF);          // clear status
        wb_wr(32'h50000000, 32'h1, 4'hF);          // stream on
        #(50_000);
        rf_write(14'h0203, 8'h04);                 // CMD=TX
        rf_read(14'h0202, v);  check("state after CMD=TX", v, 8'h04);
        wb_wr(32'h41000008, {1'b1, 7'd0, 2'b10, 14'h0203, 8'h03}, 4'hF);   // arm CMD=TXPREP
        wb_wr(32'h50000004, 32'h1, 4'hF);          // GO
        r = 0;
        while (!r[1]) wb_rd(32'h50000008, r);      // wait for DONE
        check("BTLE status (data_done, done)", r[1:0], 2'b11);
        wb_rd(32'h41000004, r);
        check("SPI not armed or busy", r[1:0], 2'b00);
        wb_wr(32'h50000000, 32'h0, 4'hF);          // stream off
        check("bits sent", nbits, 40 + 8 * 23 + 24);
        check("illegal radio state change", rf_illegal, 1'b0);

        // ---- UART and timer
        wb_wr(32'h42000000, 32'h5A, 4'hF);
        wait (uart_got);
        check("UART byte", uart_byte, 8'h5A);
        wb_rd(32'h43000000, t0);
        #(100_000);
        wb_rd(32'h43000000, t1);
        if (t1 - t0 < 99 || t1 - t0 > 101) begin
            errors = errors + 1;
            $display("ERROR: timer advanced %0d us in 100 us", t1 - t0);
        end else $display("ok   timer advanced %0d us in 100 us", t1 - t0);

        if (errors == 0) $display("PASS tb_periph");
        else             $display("FAIL tb_periph: %0d errors", errors);
        $finish;
    end

    initial begin
        #(20_000_000);
        $display("FAIL tb_periph: timeout");
        $finish;
    end
endmodule
