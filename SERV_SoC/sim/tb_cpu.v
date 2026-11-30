// tb_cpu.v  --  the whole SoC with SERV running a program from its block RAM
//
// MEMFILE is a byte-per-line hex (fw/makehex.py).  Until a RISC-V compiler is installed this
// runs SERV's own prebuilt hello_uart program (serv/sw/hello_uart.hex, converted by
// words2bytes.py), which bit-bangs "Hi, I'm Servant!" onto GPIO bit 0 at 0x4000_0000 and
// then writes 0x9000_0000 to end the simulation.  That proves the CPU boots from the
// byte-wide RAM, runs, and reaches soc_periph over the bus.  The test decodes the bits
// from the bus writes.

`timescale 1ns/1ps

module tb_cpu;
    parameter MEMFILE = "hello_uart_bytes.hex";
    parameter EXPECT  = "Hi, I'm Servant!\n";

    reg clk = 1'b0, rxclk = 1'b0;
    always #41.667 clk   = ~clk;
    always #7.8125 rxclk = ~rxclk;

    wire [11:0] adc_dac;
    serv_btle_soc #(.MEMFILE(MEMFILE), .POR_BITS(6), .SIM(1)) soc (
        .clk_local(clk),
        .rf_rstn(), .rf_seln(), .rf_sclk(), .rf_mosi(), .rf_miso(1'b0), .rf_irq(1'b0),
        .rxclk_in(rxclk), .txd_out(), .txclk_out(), .uart_txd(),
        .adc_comp(1'b0), .adc_sample(), .adc_strobe(), .adc_dac(adc_dac),
        .led_r(), .led_g(), .led_b()
    );

    // decode the bit-banged UART from GPIO writes: 0 = start bit, 8 data bits, stop bit
    reg [8*64-1:0] text = 0;
    integer nchar = 0, nbit = -1;
    reg [7:0] ch;
    always @(posedge clk) begin
        if (soc.wb_stb & soc.wb_we & soc.wb_ack & soc.wb_adr == 32'h40000000) begin
            if (nbit < 0) begin
                if (soc.wb_dat[0] == 1'b0) nbit = 0;
            end else if (nbit < 8) begin
                ch[nbit] = soc.wb_dat[0];
                nbit = nbit + 1;
            end else begin
                text  = {text[8*63-1:0], ch};
                nchar = nchar + 1;
                $write("%c", ch);
                nbit = -1;
            end
        end
    end

    // servile ends the simulation itself when the program writes 0x9000_0000
    initial begin
        #(200_000_000);
        $display("\nFAIL tb_cpu: timeout");
        $finish;
    end

    // servile calls $finish on the clock edge that takes the halt write; check the text on the
    // falling edge before it
    always @(negedge clk)
        if (soc.u_cpu.servile.wb_dbus_stb & soc.u_cpu.servile.wb_dbus_we &
            soc.u_cpu.servile.wb_dbus_adr == 32'h90000000) begin
            if (text[8*17-1:0] == EXPECT) $display("PASS tb_cpu: %0d characters", nchar);
            else                         $display("FAIL tb_cpu: text does not match");
        end
endmodule
