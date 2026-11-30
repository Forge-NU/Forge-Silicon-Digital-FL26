// spi_flash_model.v  --  minimal 25-series SPI NOR flash for simulation: READ (0x03) only
// Mode 0.  Contents from MEMFILE (one byte per line, fw/makehex.py); unwritten bytes are FF.
`timescale 1ns/1ps
module spi_flash_model #(
    parameter MEMFILE = "firmware_sram.hex",
    parameter integer SIZE = 4096
)(
    input  wire csn,
    input  wire sck,
    input  wire mosi,
    output reg  miso
);
    reg [7:0]  mem [0:SIZE-1];
    reg [31:0] cmd;
    integer    nbit, addr, i, reads;
    initial begin
        for (i = 0; i < SIZE; i = i + 1) mem[i] = 8'hFF;
        $readmemh(MEMFILE, mem);
        miso  = 1'bz;
        reads = 0;
    end
    always @(negedge csn) begin nbit = 0; cmd = 0; end
    always @(posedge csn) miso = 1'bz;
    always @(posedge sck) if (!csn) begin
        if (nbit < 32) cmd = {cmd[30:0], mosi};
        nbit = nbit + 1;
        if (nbit == 32) begin
            if (cmd[31:24] != 8'h03) $display("flash model: unsupported command %h", cmd[31:24]);
            addr  = cmd[23:0];
            reads = reads + 1;
        end
    end
    // data bit k (k = nbit - 32) goes out after the falling edge that ends clock nbit
    always @(negedge sck) if (!csn && nbit >= 32 && cmd[31:24] == 8'h03) begin
        miso <= #5 mem[(addr + (nbit - 32) / 8) % SIZE][7 - (nbit - 32) % 8];
    end
endmodule
