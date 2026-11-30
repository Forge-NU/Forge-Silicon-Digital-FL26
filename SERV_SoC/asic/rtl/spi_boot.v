// spi_boot.v  --  copy the firmware from an external SPI flash into the SRAM after reset
//
// While `done` is low the CPU is held in reset and this block owns SRAM port 0.  It sends
// the standard flash READ command (0x03, 24-bit address 0) and reads WORDS x 4 bytes, the
// first byte into the lowest address (little-endian, the same order as firmware.bin), and
// writes each 32-bit word into the SRAM.  Then it releases chip select and sets `done`.
//
// SPI mode 0, SCK = clk / 2 (6 MHz at 12 MHz): MOSI changes while SCK is low, MISO is
// sampled at the clock edge that raises SCK.  2 KB takes (32 + 16384) x 2 clocks = 2.7 ms.
// Any 25-series SPI NOR flash works (e.g. W25Q16).  Program it with fw/firmware_sram.bin.

module spi_boot #(
    parameter integer WORDS = 512,
    parameter integer AW    = 9
)(
    input  wire          clk,
    input  wire          rst,
    output reg           done,

    output reg           flash_csn,
    output reg           flash_sck,
    output reg           flash_mosi,
    input  wire          flash_miso,

    // SRAM write port (used only while !done)
    output reg           wr,
    output reg  [AW-1:0] waddr,
    output reg  [31:0]   wdata
);
    localparam S_CMD = 2'd0, S_DATA = 2'd1, S_END = 2'd2, S_DONE = 2'd3;

    reg [1:0]  state;
    reg [5:0]  bitn;       // bit index within the 32-bit command, or within a word
    reg [31:0] shreg;      // command out / data in
    reg [AW:0] word;

    always @(posedge clk) begin
        wr <= 1'b0;
        if (rst) begin
            state      <= S_CMD;
            done       <= 1'b0;
            flash_csn  <= 1'b1;
            flash_sck  <= 1'b0;
            flash_mosi <= 1'b0;
            bitn       <= 6'd0;
            shreg      <= {8'h03, 24'h000000};
            word       <= 0;
            waddr      <= 0;
            wdata      <= 32'd0;
        end else case (state)
            S_CMD: begin
                if (flash_csn) begin                       // first clock: select the flash
                    flash_csn  <= 1'b0;
                    flash_mosi <= shreg[31];
                end else if (!flash_sck) begin
                    flash_sck <= 1'b1;                      // rising edge: flash samples MOSI
                end else begin
                    flash_sck <= 1'b0;
                    shreg     <= {shreg[30:0], 1'b0};
                    flash_mosi <= shreg[30];
                    bitn      <= bitn + 6'd1;
                    if (bitn == 6'd31) begin
                        bitn  <= 6'd0;
                        state <= S_DATA;
                    end
                end
            end
            S_DATA: begin
                if (!flash_sck) begin
                    flash_sck <= 1'b1;
                    shreg     <= {shreg[30:0], flash_miso};     // sample with the rising edge
                end else begin
                    flash_sck <= 1'b0;
                    bitn      <= bitn + 6'd1;
                    if (bitn == 6'd31) begin
                        bitn  <= 6'd0;
                        // bytes arrive MSB first, lowest address first -> little-endian word
                        wdata <= {shreg[7:0], shreg[15:8], shreg[23:16], shreg[31:24]};
                        waddr <= word[AW-1:0];
                        wr    <= 1'b1;
                        word  <= word + 1'b1;
                        if (word == WORDS - 1) state <= S_END;
                    end
                end
            end
            S_END: begin
                flash_csn <= 1'b1;
                state     <= S_DONE;
            end
            default: done <= 1'b1;
        endcase
    end
endmodule
