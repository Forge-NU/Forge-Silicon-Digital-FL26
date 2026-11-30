// soc_periph.v  --  everything SERV talks to, behind one Wishbone slave port
//
// Address map (bits [31:24] pick the block; registers are 32-bit, word aligned):
//
//   0x4000_0000  GPIO   +0 OUT  rw  bit0 RF_RSTN (0 after reset = radio held in reset)
//                                   bit1 LED red, bit2 LED green, bit3 LED blue
//                       +4 IN   r   bit0 RF_IRQ (synchronised)
//   0x4100_0000  SPI    +0 DATA w   [23:0] one AT86RF215 transaction, starts at once
//                               r   [7:0] byte returned by the last transaction
//                       +4 STAT r   bit0 busy, bit1 armed
//                       +8 ARM  w   [23:0] transaction to send by hardware the moment the
//                                   packet's data ends (tx_data_done); bit31 1 = arm, 0 = disarm
//   0x4200_0000  UART   +0 DATA w   [7:0] byte to send (8N1)
//                       +4 STAT r   bit0 busy
//   0x4300_0000  TIMER  +0 US   r   free-running microsecond counter (32 bits, wraps)
//   0x5000_0000  BTLE   +0 CTRL rw  bit0 stream_en (send I/Q words to the radio)
//                       +4 GO   w   any write: start the packet
//                       +8 STAT r   bit0 data_done, bit1 done (sticky); write 1s to clear
//                       +C LEN  rw  [6:0] PDU length in bytes, header included (2..64)
//                       +0x100..0x13F  PDU bytes, byte k at 0x5000_0100 + k (byte writes OK)
//   0x6000_0000  ADC    +0 CTRL w   bit0 1 = start one conversion
//                       +4 CFG  rw  [7:0] div, [15:8] strobe_at  (keep strobe_at <= div - 4)
//                       +8 RES  r   [11:0] result, bit31 new result (cleared by this read)
//
// Clock domains: clk (CPU, clk_local), rxclk_in (64 MHz from the radio) and bb_clk = rxclk/4.
// Crossings reuse the cells in "BTLE Hardware Adaptation/sync_cells.v".  The PDU RAM and
// LEN are written by the CPU and read on bb_clk without synchronisers: firmware must not
// change them between GO and DONE (see btle_tx_buf.v).

`include "btle_mvp_config.vh"

module soc_periph #(
    parameter integer CLK_HZ  = 12000000,
    parameter integer SPI_HZ  = `CFG_SPI_HZ,
    parameter integer BAUD    = `CFG_UART_BAUD
)(
    input  wire        clk,
    input  wire        rst,              // synchronous, active high

    // Wishbone slave (from serving's external port)
    input  wire [31:0] wb_adr,
    input  wire [31:0] wb_dat,
    input  wire [3:0]  wb_sel,
    input  wire        wb_we,
    input  wire        wb_stb,
    output reg  [31:0] wb_rdt,
    output reg         wb_ack,

    // radio control
    output wire        rf_rstn,
    output wire        rf_seln,
    output wire        rf_sclk,
    output wire        rf_mosi,
    input  wire        rf_miso,
    input  wire        rf_irq,

    // I/Q link
    input  wire        rxclk_in,
    output wire        txd_out,
    output wire        txclk_out,

    // UART
    output wire        uart_txd,

    // SAR ADC analog side (comparator and DAC are outside the FPGA)
    input  wire        adc_comp,
    output wire        adc_sample,
    output wire        adc_strobe,
    output wire [11:0] adc_dac,          // P side; N side is the inverse (invert outside)

    output wire [2:0]  led               // {blue, green, red}, 1 = on
);

    // ------------------------------------------------------------------
    // bus decode.  One access per (stb & !ack); ack one clock later.
    // ------------------------------------------------------------------
    wire       acc   = wb_stb & ~wb_ack;
    wire       wr    = acc &  wb_we;
    wire       rd    = acc & ~wb_we;
    wire [7:0] blk   = wb_adr[31:24];
    wire [7:0] reg_a = wb_adr[7:0];

    wire s_gpio  = (blk == 8'h40);
    wire s_spi   = (blk == 8'h41);
    wire s_uart  = (blk == 8'h42);
    wire s_timer = (blk == 8'h43);
    wire s_btle  = (blk == 8'h50);
    wire s_adc   = (blk == 8'h60);
    wire s_pdu   = s_btle & wb_adr[8];   // 0x5000_01xx

    // ------------------------------------------------------------------
    // GPIO
    // ------------------------------------------------------------------
    reg  [3:0] gpio_out;
    wire       irq_s;
    sync_2ff u_irq_sync (.clk(clk), .d(rf_irq), .q(irq_s));

    always @(posedge clk) begin
        if (rst)                         gpio_out <= 4'd0;
        else if (wr & s_gpio & reg_a == 8'h00) gpio_out <= wb_dat[3:0];
    end
    assign rf_rstn = gpio_out[0];
    assign led     = gpio_out[3:1];

    // ------------------------------------------------------------------
    // TX handshakes coming back from bb_clk (needed by SPI ARM and BTLE STAT)
    // ------------------------------------------------------------------
    wire tx_data_done_l, tx_done_l;

    // ------------------------------------------------------------------
    // SPI: spi_master from the BTLE folder, plus an armed transaction
    // ------------------------------------------------------------------
    localparam integer SPI_HALF_RAW = CLK_HZ / (2 * SPI_HZ);
    localparam integer SPI_HALF     = (SPI_HALF_RAW < 1) ? 1 : SPI_HALF_RAW;

    reg  [23:0] spi_word, arm_word;
    reg         spi_start, armed;
    wire        spi_busy, spi_done;
    wire [7:0]  spi_rx;

    always @(posedge clk) begin
        spi_start <= 1'b0;
        if (rst) begin
            armed    <= 1'b0;
            spi_word <= 24'd0;
            arm_word <= 24'd0;
        end else begin
            if (wr & s_spi & reg_a == 8'h00) begin
                spi_word  <= wb_dat[23:0];
                spi_start <= 1'b1;
            end
            if (wr & s_spi & reg_a == 8'h08) begin
                arm_word <= wb_dat[23:0];
                armed    <= wb_dat[31];
            end else if (armed & tx_data_done_l) begin
                spi_word  <= arm_word;
                spi_start <= 1'b1;
                armed     <= 1'b0;
            end
        end
    end

    spi_master #(.HALF_PERIOD(SPI_HALF)) u_spi (
        .clk(clk), .rst(rst), .start(spi_start), .tx_word(spi_word),
        .rx_byte(spi_rx), .busy(spi_busy), .done(spi_done),
        .seln(rf_seln), .sclk(rf_sclk), .mosi(rf_mosi), .miso(rf_miso)
    );

    // ------------------------------------------------------------------
    // UART transmitter, 8N1
    // ------------------------------------------------------------------
    localparam integer BAUD_DIV = CLK_HZ / BAUD;
    reg [9:0]  ut_sh;
    reg [3:0]  ut_n;
    reg [15:0] ut_cnt;
    reg        ut_txd;
    wire       ut_busy = (ut_n != 4'd0);

    always @(posedge clk) begin
        if (rst) begin
            ut_n   <= 4'd0;
            ut_txd <= 1'b1;
            ut_cnt <= 16'd0;
            ut_sh  <= 10'h3FF;
        end else if (!ut_busy) begin
            ut_txd <= 1'b1;
            if (wr & s_uart & reg_a == 8'h00) begin
                ut_sh  <= {1'b1, wb_dat[7:0], 1'b0};
                ut_n   <= 4'd10;
                ut_cnt <= 16'd0;
            end
        end else begin
            ut_txd <= ut_sh[0];
            if (ut_cnt == BAUD_DIV - 1) begin
                ut_cnt <= 16'd0;
                ut_sh  <= {1'b1, ut_sh[9:1]};
                ut_n   <= ut_n - 4'd1;
            end else begin
                ut_cnt <= ut_cnt + 16'd1;
            end
        end
    end
    assign uart_txd = ut_txd;

    // ------------------------------------------------------------------
    // microsecond timer
    // ------------------------------------------------------------------
    localparam integer US_DIV = CLK_HZ / 1000000;
    reg [7:0]  us_pre;
    reg [31:0] us_cnt;
    always @(posedge clk) begin
        if (rst) begin
            us_pre <= 8'd0;
            us_cnt <= 32'd0;
        end else if (us_pre == US_DIV - 1) begin
            us_pre <= 8'd0;
            us_cnt <= us_cnt + 32'd1;
        end else begin
            us_pre <= us_pre + 8'd1;
        end
    end

    // ------------------------------------------------------------------
    // BTLE transmit: registers, PDU RAM, and the TX chain from the BTLE folder
    // ------------------------------------------------------------------
    reg        stream_en;
    reg        tx_go;
    reg  [6:0] pdu_len;
    reg        st_data_done, st_done;

    always @(posedge clk) begin
        tx_go <= 1'b0;
        if (rst) begin
            stream_en    <= 1'b0;
            pdu_len      <= 7'd2;
            st_data_done <= 1'b0;
            st_done      <= 1'b0;
        end else begin
            if (wr & s_btle & ~s_pdu & reg_a == 8'h00) stream_en <= wb_dat[0];
            if (wr & s_btle & ~s_pdu & reg_a == 8'h04) tx_go     <= 1'b1;
            if (wr & s_btle & ~s_pdu & reg_a == 8'h0C) pdu_len   <= wb_dat[6:0];

            if (tx_data_done_l) st_data_done <= 1'b1;
            else if (wr & s_btle & ~s_pdu & reg_a == 8'h08 & wb_dat[0]) st_data_done <= 1'b0;
            if (tx_done_l) st_done <= 1'b1;
            else if (wr & s_btle & ~s_pdu & reg_a == 8'h08 & wb_dat[1]) st_done <= 1'b0;
        end
    end

    // PDU RAM: 16 x 32, byte-writable from the CPU clock, read on bb_clk
    wire        bb_clk, slot;
    wire [3:0]  pdu_raddr;
    reg  [31:0] pdu_rdata;
    reg  [31:0] pdu_mem [0:15];
    wire [3:0]  pdu_waddr = wb_adr[5:2];
    integer k;

    always @(posedge clk) begin
        if (wr & s_pdu) begin
            for (k = 0; k < 4; k = k + 1)
                if (wb_sel[k]) pdu_mem[pdu_waddr][8*k +: 8] <= wb_dat[8*k +: 8];
        end
    end
    always @(posedge bb_clk) pdu_rdata <= pdu_mem[pdu_raddr];

    // resets and baseband clock
    wire rst_rx, rst_bb;
    rst_sync u_rst_rx (.clk(rxclk_in), .rst_in(rst), .rst_out(rst_rx));
    bb_clkgen u_bb (.rxclk(rxclk_in), .rst(rst_rx), .bb_clk(bb_clk), .slot(slot));
    rst_sync u_rst_bb (.clk(bb_clk), .rst_in(rst), .rst_out(rst_bb));

    // GO: CPU clock -> bb_clk
    wire go_tog, tx_start_bb;
    pulse2tog u_go_t (.clk(clk),    .rst(rst),    .pulse(tx_go),  .tog(go_tog));
    tog2pulse u_go_p (.clk(bb_clk), .rst(rst_bb), .tog(go_tog),  .pulse(tx_start_bb));

    wire tx_bit, tx_bit_valid, tx_bit_last;
    btle_tx_buf #(
        .ACCESS_ADDRESS(`CFG_ACCESS_ADDRESS),
        .CRC_INIT(`CFG_CRC_INIT),
        .CHANNEL(`CFG_BLE_CHANNEL)
    ) u_txb (
        .clk(bb_clk), .rst(rst_bb), .tx_start(tx_start_bb),
        .pdu_len(pdu_len), .pdu_raddr(pdu_raddr), .pdu_rdata(pdu_rdata),
        .bit_out(tx_bit), .bit_valid(tx_bit_valid), .bit_last(tx_bit_last), .busy()
    );

    wire signed [12:0] tx_i, tx_q;
    wire msk_data_done, msk_done;
    msk_modulator #(
        .AMP_SHIFT(`CFG_MSK_AMP_SHIFT),
        .FREQ_SIGN(`CFG_MSK_FREQ_SIGN),
        .PAD_MODE(`CFG_MSK_PAD_MODE),
        .PAD_SAMPLES(`CFG_MSK_PAD_US * 4),
        .PHASE_INIT(`CFG_MSK_PHASE_INIT)
    ) u_msk (
        .clk(bb_clk), .rst(rst_bb),
        .bit_in(tx_bit), .bit_valid(tx_bit_valid), .bit_last(tx_bit_last),
        .i_out(tx_i), .q_out(tx_q),
        .data_done(msk_data_done), .done(msk_done), .active()
    );

    // data_done / done: bb_clk -> CPU clock
    wire dd_tog, dn_tog;
    pulse2tog u_dd_t (.clk(bb_clk), .rst(rst_bb), .pulse(msk_data_done), .tog(dd_tog));
    pulse2tog u_dn_t (.clk(bb_clk), .rst(rst_bb), .pulse(msk_done),      .tog(dn_tog));
    tog2pulse u_dd_p (.clk(clk), .rst(rst), .tog(dd_tog), .pulse(tx_data_done_l));
    tog2pulse u_dn_p (.clk(clk), .rst(rst), .tog(dn_tog), .pulse(tx_done_l));

    lvds_tx #(
        .MIN_IDLE_WORDS(`CFG_LVDS_TX_MIN_IDLE_WORDS),
        .INVERT(`CFG_LVDS_TX_INVERT)
    ) u_ltx (
        .rxclk(rxclk_in), .rst(rst_rx), .slot(slot),
        .tx_i(tx_i), .tx_q(tx_q), .tx_ctrl(1'b0), .stream_en(stream_en),
        .txd(txd_out), .txclk(txclk_out), .tx_data_active()
    );

    // ------------------------------------------------------------------
    // SAR ADC (sar_adc_digital from sar_adc_digital/rtl)
    // ------------------------------------------------------------------
    reg  [7:0]  adc_div, adc_strobe_at;
    reg         adc_start, adc_new;
    wire [11:0] adc_result, adc_dac_neg;
    wire        adc_eoc, comp_s;

    sync_2ff u_comp_sync (.clk(clk), .d(adc_comp), .q(comp_s));

    always @(posedge clk) begin
        adc_start <= 1'b0;
        if (rst) begin
            adc_div       <= 8'd12;
            adc_strobe_at <= 8'd8;
            adc_new       <= 1'b0;
        end else begin
            if (wr & s_adc & reg_a == 8'h00) adc_start <= wb_dat[0];
            if (wr & s_adc & reg_a == 8'h04) begin
                adc_div       <= wb_dat[7:0];
                adc_strobe_at <= wb_dat[15:8];
            end
            if (adc_eoc)                          adc_new <= 1'b1;
            else if (rd & s_adc & reg_a == 8'h08) adc_new <= 1'b0;
        end
    end

    sar_adc_digital #(.N_MSB(6), .N_LSB(6), .SAMPLE_CYCLES(2)) u_adc (
        .clk(clk), .rst_n(~rst), .start(adc_start), .comp_out(comp_s),
        .div(adc_div), .strobe_at(adc_strobe_at),
        .sample(adc_sample), .comp_strobe(adc_strobe),
        .dac_pos(adc_dac), .dac_neg(adc_dac_neg),
        .result(adc_result), .eoc(adc_eoc)
    );

    // ------------------------------------------------------------------
    // read mux and ack
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            wb_ack <= 1'b0;
            wb_rdt <= 32'd0;
        end else begin
            wb_ack <= acc;
            wb_rdt <= 32'd0;
            if (s_gpio)  wb_rdt <= (reg_a == 8'h04) ? {31'd0, irq_s} : {28'd0, gpio_out};
            if (s_spi)   wb_rdt <= (reg_a == 8'h04) ? {30'd0, armed, spi_busy | spi_start}
                                                    : {24'd0, spi_rx};
            if (s_uart)  wb_rdt <= {31'd0, ut_busy};
            if (s_timer) wb_rdt <= us_cnt;
            if (s_btle)  wb_rdt <= (reg_a == 8'h00) ? {31'd0, stream_en} :
                                   (reg_a == 8'h08) ? {30'd0, st_done, st_data_done} :
                                   (reg_a == 8'h0C) ? {25'd0, pdu_len} : 32'd0;
            if (s_adc)   wb_rdt <= (reg_a == 8'h04) ? {16'd0, adc_strobe_at, adc_div}
                                                    : {adc_new, 19'd0, adc_result};
        end
    end

endmodule
