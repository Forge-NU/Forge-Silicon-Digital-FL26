// serv_btle_asic_sram.v  --  the SERV BTLE SoC for sky130 with an OpenRAM SRAM macro
//
// Same CPU, peripherals and firmware source as serv_btle_asic.v (the flip-flop version).
// The difference is the memory:
//
//   * program + data: one 2 KB OpenRAM macro, sky130_sram_2kbyte_1rw1r_32x512_8
//     (VLSIDA/sky130_sram_macros), 512 words x 32 bits with byte write masks.  Port 0
//     (read/write) is used; port 1 (read only) is tied off.
//       0x0000_0000 - 0x0000_07FF  SRAM (fw/link_sram.ld: code, constants, bss, stack)
//       0x4000_0000 and up         soc_periph (unchanged register map)
//   * boot: SRAM is blank at power-up, so spi_boot.v copies 2 KB from an external SPI flash
//     (READ 0x03 from address 0) into it while the CPU is held in reset, then lets SERV start
//     at address 0.  About 2.7 ms.  Firmware can change after the chip is made: reprogram
//     the flash with fw/firmware_sram.bin.
//   * CPU registers: serv_rf_ram in flip-flops, as in the flip-flop version.
//   * Reset: external active-low rst_n, async assert, sync release.
//
// The SRAM latches its inputs on the rising clock edge and has read data ready half a cycle
// later, so it answers in one cycle like the flip-flop RAM did.

module serv_btle_asic_sram #(
    parameter integer CLK_HZ = 12000000,
    parameter         SIM    = 0
)(
    input  wire        clk,          // 12 MHz
    input  wire        rst_n,

    output wire        flash_csn,    // boot flash (SPI mode 0)
    output wire        flash_sck,
    output wire        flash_mosi,
    input  wire        flash_miso,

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
    // boot: flash -> SRAM, CPU and peripherals held in reset until done
    // ------------------------------------------------------------------
    wire        boot_done, boot_wr;
    wire [8:0]  boot_addr;
    wire [31:0] boot_data;

    spi_boot #(.WORDS(512), .AW(9)) u_boot (
        .clk(clk), .rst(rst), .done(boot_done),
        .flash_csn(flash_csn), .flash_sck(flash_sck), .flash_mosi(flash_mosi),
        .flash_miso(flash_miso),
        .wr(boot_wr), .waddr(boot_addr), .wdata(boot_data)
    );

    reg cpu_rst;
    always @(posedge clk) cpu_rst <= rst | ~boot_done;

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
        .i_clk(clk), .i_rst(cpu_rst), .i_timer_irq(1'b0),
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
    // SRAM: boot loader first, then the CPU (one-cycle Wishbone, like serving)
    // ------------------------------------------------------------------
    wire        acc = mem_stb & ~mem_ack;
    wire [31:0] sram_q;

    wire        p0_csb   = boot_done ? ~acc        : ~boot_wr;
    wire        p0_web   = boot_done ? ~mem_we     : 1'b0;
    wire [3:0]  p0_wmask = boot_done ? mem_sel     : 4'hF;
    wire [8:0]  p0_addr  = boot_done ? mem_adr[10:2] : boot_addr;
    wire [31:0] p0_din   = boot_done ? mem_dat     : boot_data;

    sky130_sram_2kbyte_1rw1r_32x512_8 u_sram (
`ifdef USE_POWER_PINS
        .vccd1(1'b1), .vssd1(1'b0),
`endif
        .clk0(clk), .csb0(p0_csb), .web0(p0_web), .wmask0(p0_wmask),
        .addr0(p0_addr), .din0(p0_din), .dout0(sram_q),
        .clk1(clk), .csb1(1'b1), .addr1(9'd0), .dout1()
    );

    always @(*) mem_rdt = sram_q;

    always @(posedge clk)
        if (cpu_rst) mem_ack <= 1'b0;
        else         mem_ack <= acc;

    // ------------------------------------------------------------------
    // peripherals and the BLE transmit chain (unchanged from the FPGA build)
    // ------------------------------------------------------------------
    wire [2:0] led;

    soc_periph #(.CLK_HZ(CLK_HZ)) u_periph (
        .clk(clk), .rst(cpu_rst),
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
