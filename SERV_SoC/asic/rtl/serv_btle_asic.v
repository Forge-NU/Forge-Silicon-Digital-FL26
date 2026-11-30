// serv_btle_asic.v  --  the SERV BTLE SoC for an ASIC (sky130), not the FPGA
//
// Same CPU, same peripherals (soc_periph.v), same firmware source (fw/main.c) as
// rtl/serv_btle_soc.v.  What changes for silicon:
//
//   * Memory.  The FPGA build keeps program, data and CPU registers in one 8 KB block RAM
//     that the bitstream preloads.  This PDK has no SRAM macro and a chip has no preload, so:
//       - program : fw_rom, a ROM made of logic, generated from the firmware
//                   (fw/makerom.py).  The program is fixed when the chip is made.
//       - data    : 256 bytes of flip-flop RAM (bss + stack; the firmware needs ~120).
//       - CPU regs: serv_rf_ram, 36 registers x 32 bits, 2 bits wide, in flip-flops.
//     Memory map (servile sends addresses with bits 31:30 = 0 here):
//       0x0000_0000 - 0x0000_0FFF  ROM  (fw/link_asic.ld)
//       0x0000_1000 - 0x0000_10FF  RAM
//       0x4000_0000 and up         soc_periph (unchanged register map)
//   * Reset.  An external active-low pin, rst_n, replaces the FPGA power-on counter (flip-
//     flops on a chip do not start at a known value).  Asserted asynchronously, released
//     synchronously to clk.
//   * No iCE40 primitives: no internal oscillator, LED outputs are plain pins.
//
// The DDR output in lvds_tx (ddr_io.v, generic version) is two flops and a clock-select
// mux; see asic/README.md for what that means for the 64 MHz timing.

module serv_btle_asic #(
    parameter integer CLK_HZ = 12000000,
    parameter         SIM    = 0
)(
    input  wire        clk,          // 12 MHz
    input  wire        rst_n,

    output wire        rf_rstn,
    output wire        rf_seln,
    output wire        rf_sclk,
    output wire        rf_mosi,
    input  wire        rf_miso,
    input  wire        rf_irq,

    input  wire        rxclk_in,     // 64 MHz from the radio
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
    // reset: async assert, sync release
    // ------------------------------------------------------------------
    reg [1:0] rst_ff;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) rst_ff <= 2'b00;
        else        rst_ff <= {rst_ff[0], 1'b1};
    wire rst = ~rst_ff[1];

    // ------------------------------------------------------------------
    // CPU
    // ------------------------------------------------------------------
    localparam RF_W  = 2;
    localparam REGS  = 32 + 4;                         // with CSRs
    localparam RF_AW = $clog2(REGS * 32 / RF_W);

    wire [RF_AW-1:0] rf_waddr, rf_raddr;
    wire [RF_W-1:0]  rf_wdata, rf_rdata;
    wire             rf_wen, rf_ren;

    wire [31:0] mem_adr, mem_dat;
    wire [3:0]  mem_sel;
    wire        mem_we, mem_stb;
    reg  [31:0] mem_rdt;
    reg         mem_ack;

    wire [31:0] wb_adr, wb_dat, wb_rdt;
    wire [3:0]  wb_sel;
    wire        wb_we, wb_stb, wb_ack;

    servile #(
        .reset_pc(32'h0000_0000),
        .reset_strategy("MINI"),
        .rf_width(RF_W),
        .sim(SIM),
        .with_csr(1)
    ) u_cpu (
        .i_clk(clk), .i_rst(rst), .i_timer_irq(1'b0),
        .o_wb_mem_adr(mem_adr), .o_wb_mem_dat(mem_dat), .o_wb_mem_sel(mem_sel),
        .o_wb_mem_we(mem_we), .o_wb_mem_stb(mem_stb),
        .i_wb_mem_rdt(mem_rdt), .i_wb_mem_ack(mem_ack),
        .o_wb_ext_adr(wb_adr), .o_wb_ext_dat(wb_dat), .o_wb_ext_sel(wb_sel),
        .o_wb_ext_we(wb_we), .o_wb_ext_stb(wb_stb),
        .i_wb_ext_rdt(wb_rdt), .i_wb_ext_ack(wb_ack),
        .o_rf_waddr(rf_waddr), .o_rf_wdata(rf_wdata), .o_rf_wen(rf_wen),
        .o_rf_raddr(rf_raddr), .o_rf_ren(rf_ren), .i_rf_rdata(rf_rdata)
    );

    serv_rf_ram #(.width(RF_W), .csr_regs(4)) u_rf (
        .i_clk(clk),
        .i_waddr(rf_waddr), .i_wdata(rf_wdata), .i_wen(rf_wen),
        .i_raddr(rf_raddr), .i_ren(rf_ren), .o_rdata(rf_rdata)
    );

    // ------------------------------------------------------------------
    // program ROM and data RAM (one-cycle Wishbone, like serving)
    // ------------------------------------------------------------------
    wire        sel_ram = mem_adr[12];
    wire        acc     = mem_stb & ~mem_ack;
    wire [31:0] rom_q;

    fw_rom u_rom (.clk(clk), .addr(mem_adr[11:2]), .q(rom_q));

    reg  [31:0] ram [0:63];
    reg  [31:0] ram_q;
    reg         rd_ram;
    always @(posedge clk) begin
        if (acc & mem_we & sel_ram) begin
            if (mem_sel[0]) ram[mem_adr[7:2]][7:0]   <= mem_dat[7:0];
            if (mem_sel[1]) ram[mem_adr[7:2]][15:8]  <= mem_dat[15:8];
            if (mem_sel[2]) ram[mem_adr[7:2]][23:16] <= mem_dat[23:16];
            if (mem_sel[3]) ram[mem_adr[7:2]][31:24] <= mem_dat[31:24];
        end
        ram_q  <= ram[mem_adr[7:2]];
        rd_ram <= sel_ram;
    end

    always @(*) mem_rdt = rd_ram ? ram_q : rom_q;

    always @(posedge clk)
        if (rst) mem_ack <= 1'b0;
        else     mem_ack <= acc;

    // ------------------------------------------------------------------
    // peripherals and the BLE transmit chain (unchanged from the FPGA build)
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

    assign led_r = led[0];
    assign led_g = led[1];
    assign led_b = led[2];

endmodule
