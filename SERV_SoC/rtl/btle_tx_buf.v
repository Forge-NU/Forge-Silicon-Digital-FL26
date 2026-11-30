// btle_tx_buf.v  --  btle_tx_min with the packet read from a RAM instead of a parameter
//
// Same bit stream as "BTLE Hardware Adaptation/btle_tx_min.v" (preamble, access address,
// whitened PDU, whitened CRC, 1 bit per 16 bb_clk cycles).  The only change: the PDU bytes
// come from a 16 x 32-bit RAM that the CPU writes (byte k at word k/4, bits 8*(k%4) +: 8),
// and the length comes from a port.  tb_periph.v checks the output bit for bit against
// btle_tx_min with the same packet.
//
// RAM read: pdu_raddr changes on the clock where n advances (ct == 0) and the data is used
// at the next ct == 0, 16 clocks later, so a RAM with one clock of read latency is fine.
//
// pdu_len and the RAM contents cross from the CPU clock without synchronisers.  The rule
// that makes this safe: firmware changes them only while no packet is being sent (between
// GO and DONE they must not be written).  pdu_len is captured at tx_start.

module btle_tx_buf #(
    parameter [31:0] ACCESS_ADDRESS = 32'h8E89BED6,
    parameter [23:0] CRC_INIT       = 24'h555555,
    parameter [5:0]  CHANNEL        = 6'd37
)(
    input  wire        clk,          // bb_clk, 16 MHz
    input  wire        rst,
    input  wire        tx_start,     // one-clock pulse
    input  wire [6:0]  pdu_len,      // bytes, header included, 2..64
    output wire [3:0]  pdu_raddr,    // word address into the PDU RAM
    input  wire [31:0] pdu_rdata,    // registered RAM output
    output reg         bit_out,
    output reg         bit_valid,
    output reg         bit_last,
    output reg         busy
);

    localparam [7:0]  PREAMBLE = ACCESS_ADDRESS[0] ? 8'h55 : 8'hAA;
    localparam [39:0] FRAME40  = {ACCESS_ADDRESS, PREAMBLE};

    reg [3:0]  ct;
    reg [9:0]  n;
    reg [23:0] crc;
    reg [6:0]  wh;
    reg        fin;
    reg [9:0]  n_pdu;      // 8 * length, captured at start

    wire [9:0] n_total = 10'd64 + n_pdu;       // 40 + 8*len + 24

    wire [6:0] wh_init = {CHANNEL[0], CHANNEL[1], CHANNEL[2], CHANNEL[3], CHANNEL[4], CHANNEL[5], 1'b1};

    wire [9:0] pdu_idx = n - 10'd40;
    wire [9:0] crc_idx = n - 10'd40 - n_pdu;
    wire       in_pre  = (n < 10'd40);
    wire       in_pdu  = !in_pre && (n < (10'd40 + n_pdu));

    assign pdu_raddr = pdu_idx[8:5];
    wire       pdu_bit = pdu_rdata[pdu_idx[4:0]];
    wire       fb      = pdu_bit ^ crc[23];
    wire       crc_bit = crc[5'd23 - crc_idx[4:0]];
    wire       wh_out  = wh[6];
    wire [6:0] wh_next = {wh[5:0], wh[6]} ^ (wh[6] ? 7'b0010000 : 7'b0000000);

    always @(posedge clk) begin
        bit_valid <= 1'b0;
        bit_last  <= 1'b0;

        if (rst) begin
            busy  <= 1'b0;
            fin   <= 1'b0;
            ct    <= 4'd0;
            n     <= 10'd0;
            crc   <= 24'd0;
            wh    <= 7'd0;
            n_pdu <= 10'd0;
        end else if (!busy) begin
            if (tx_start) begin
                busy  <= 1'b1;
                fin   <= 1'b0;
                ct    <= 4'd0;
                n     <= 10'd0;
                crc   <= CRC_INIT;
                wh    <= wh_init;
                n_pdu <= {pdu_len, 3'b000};
            end
        end else begin
            ct <= ct + 4'd1;

            if (ct == 4'd0) begin
                if (in_pre) begin
                    bit_out <= FRAME40[n[5:0]];
                end else if (in_pdu) begin
                    bit_out <= pdu_bit ^ wh_out;
                    crc     <= {crc[22:0], fb} ^ (fb ? 24'h00065A : 24'h000000);
                    wh      <= wh_next;
                end else begin
                    bit_out <= crc_bit ^ wh_out;
                    wh      <= wh_next;
                end
                bit_valid <= 1'b1;
                bit_last  <= (n == n_total - 10'd1);
                if (n == n_total - 10'd1) fin <= 1'b1;
                n <= n + 10'd1;
            end

            if (fin && ct == 4'd15) begin
                busy <= 1'b0;
                fin  <= 1'b0;
            end
        end
    end

endmodule
