// serv_btle_soc.v  --  SERV RISC-V CPU + BLE transmitter + SAR ADC on the iCE40UP5K
//
//   SAR ADC --> SERV firmware --> PDU RAM --> btle_tx_buf -> msk_modulator -> lvds_tx --> radio
//                    |
//                    +--> SPI --> AT86RF215 (reset, configure, TXPREP/TX commands)
//
// The CPU replaces both the RP2350 radio bring-up code (SPI Interface/spi_communication) and
// the hardware sequencer rf215_init.  The fast I/Q path stays in logic.
//
// CPU: `serving` from the SERV repo (SERV + one byte-wide RAM that holds the program, data and
// the CPU registers).  MEMSIZE bytes, preloaded from MEMFILE (one byte per line, made by
// fw/makehex.py).  The top 256 bytes hold the CPU registers; fw/link.ld keeps the stack below.
// Addresses below 0x4000_0000 are this RAM; everything else goes to soc_periph.
//
// Clock: clk_local (12 MHz from the RP2350 on pin 35), or define USE_HFOSC to run from the
// iCE40's internal 48 MHz oscillator / 4 = 12 MHz and need no RP2350 clock at all.
// The RP2350 still loads the bitstream on the pico2-ice.

module serv_btle_soc #(
    parameter         MEMFILE  = "firmware.hex",
    parameter integer MEMSIZE  = 8192,
    parameter integer CLK_HZ   = 12000000,
    parameter integer POR_BITS = 16,          // power-on reset length 2^POR_BITS clocks
    parameter         SIM      = 0            // 1: servile's simulation halt address works
)(
`ifndef USE_HFOSC
    input  wire        clk_local,
`endif
    output wire        rf_rstn,
    output wire        rf_seln,
    output wire        rf_sclk,
    output wire        rf_mosi,
    input  wire        rf_miso,
    input  wire        rf_irq,

    input  wire        rxclk_in,
    output wire        txd_out,
    output wire        txclk_out,

    output wire        uart_txd,

    input  wire        adc_comp,
    output wire        adc_sample,
    output wire        adc_strobe,
    output wire [11:0] adc_dac,

    output wire        led_r,
    output wire        led_g,
    output wire        led_b
);

    // ------------------------------------------------------------------
    // clock and power-on reset
    // ------------------------------------------------------------------
    wire clk;
`ifdef USE_HFOSC
    SB_HFOSC #(.CLKHF_DIV("0b10")) u_osc (.CLKHFPU(1'b1), .CLKHFEN(1'b1), .CLKHF(clk));
`else
    assign clk = clk_local;
`endif

    // rst starts at 0 and rises on the first clock: the radio-clock domains use rst_sync,
    // which needs a rising edge to reset (a register that starts at 1 gives none in
    // simulation).  One clock of "not in reset" at power-up is harmless on the iCE40,
    // where every flop starts at 0.
    reg [POR_BITS-1:0] por_cnt = {POR_BITS{1'b0}};
    reg                rst     = 1'b0;
    always @(posedge clk) begin
        if (!(&por_cnt)) por_cnt <= por_cnt + 1'b1;
        rst <= !(&por_cnt);
    end

    // ------------------------------------------------------------------
    // CPU
    // ------------------------------------------------------------------
    wire [31:0] wb_adr, wb_dat, wb_rdt;
    wire [3:0]  wb_sel;
    wire        wb_we, wb_stb, wb_ack;

    serving #(
        .memfile(MEMFILE),
        .memsize(MEMSIZE),
        .sim(SIM),
        .RESET_STRATEGY("MINI"),
        .WITH_CSR(1)
    ) u_cpu (
        .i_clk(clk), .i_rst(rst), .i_timer_irq(1'b0),
        .o_wb_adr(wb_adr), .o_wb_dat(wb_dat), .o_wb_sel(wb_sel),
        .o_wb_we(wb_we), .o_wb_stb(wb_stb),
        .i_wb_rdt(wb_rdt), .i_wb_ack(wb_ack)
    );

    // ------------------------------------------------------------------
    // peripherals and the BLE transmit chain
    // ------------------------------------------------------------------
    wire [2:0] led;

    soc_periph #(.CLK_HZ(CLK_HZ)) u_periph (
        .clk(clk), .rst(rst),
        .wb_adr(wb_adr), .wb_dat(wb_dat), .wb_sel(wb_sel), .wb_we(wb_we), .wb_stb(wb_stb),
        .wb_rdt(wb_rdt), .wb_ack(wb_ack),
        .rf_rstn(rf_rstn), .rf_seln(rf_seln), .rf_sclk(rf_sclk), .rf_mosi(rf_mosi),
        .rf_miso(rf_miso), .rf_irq(rf_irq),
        .rxclk_in(rxclk_in), .txd_out(txd_out), .txclk_out(txclk_out),
        .uart_txd(uart_txd),
        .adc_comp(adc_comp), .adc_sample(adc_sample), .adc_strobe(adc_strobe), .adc_dac(adc_dac),
        .led(led)
    );

    // ------------------------------------------------------------------
    // RGB LED: the iCE40's dedicated current drivers on pins 39 (G), 40 (B), 41 (R)
    // ------------------------------------------------------------------
`ifdef ICE40
    SB_RGBA_DRV #(
        .CURRENT_MODE("0b1"),
        .RGB0_CURRENT("0b000001"),
        .RGB1_CURRENT("0b000001"),
        .RGB2_CURRENT("0b000001")
    ) u_rgb (
        .CURREN(1'b1), .RGBLEDEN(1'b1),
        .RGB0PWM(led[1]), .RGB1PWM(led[2]), .RGB2PWM(led[0]),
        .RGB0(led_g), .RGB1(led_b), .RGB2(led_r)
    );
`else
    assign led_r = led[0];
    assign led_g = led[1];
    assign led_b = led[2];
`endif

endmodule
