/*
 * main.c -- SERV firmware: read the SAR ADC, put the reading in a BLE advertisement,
 * and send it every 100 ms through the AT86RF215.
 *
 * The radio code is a port of "SPI Interface/spi_communication/main.c" (RP2350): same
 * register addresses and single-register SPI format.  The pico-sdk calls are replaced by
 * the memory-mapped registers in soc.h.  The transmit sequence and register values follow
 * "BTLE Hardware Adaptation/rf215_init.v" and btle_mvp_config.vh, which this firmware
 * replaces:
 *
 *   once : reset radio, check part number, wait for TRXOFF, configure, go to TXPREP
 *   loop : read ADC -> write the 2 bytes into the packet
 *          stream on (zero I/Q words), wait 50 us so the radio syncs to the link
 *          CMD=TX, wait for state TX, wait 20 us for the PA to ramp up
 *          arm "CMD=TXPREP" in the SPI block, then GO
 *          (the hardware sends CMD=TXPREP the moment the packet's data ends, while the
 *           modulator's 24 us of padding keeps the PA fed.  SERV is too slow to do that
 *           itself in time.)
 *          wait for TXPREP and for the padding to finish, stream off
 *
 * Build: see Makefile.  rv32i (no multiply/divide instructions); none are used here.
 * Program, data and stack fit in 8 KB of FPGA block RAM.
 */

#include <stdint.h>
#include "soc.h"

/* ---------------- radio registers (from spi_communication/main.c) ---------------- */
#define RF_PN         0x000D
#define RF_IQIFC0     0x000A
#define RF_IQIFC1     0x000B
#define RF24_STATE    0x0202
#define RF24_CMD      0x0203
#define RF24_CS       0x0204
#define RF24_CCF0L    0x0205
#define RF24_CCF0H    0x0206
#define RF24_CNL      0x0207
#define RF24_CNM      0x0208
#define RF24_RXDFE    0x020A
#define RF24_TXDFE    0x0213
#define RF24_PAC      0x0214

#define CMD_TRXOFF    0x2
#define CMD_TXPREP    0x3
#define CMD_TX        0x4

#define STATE_TRXOFF  0x2
#define STATE_TXPREP  0x3
#define STATE_TX      0x4

/* ---------------- settings (values from btle_mvp_config.vh) ---------------- */
#define IQIFC0_VAL    0x36      /* 1.2 V LVDS common mode, 4 mA drive, no loopback */
#define IQIFC1_VAL    0x12      /* CHPM = 1 (I/Q radio mode), SKEWDRV = 2 */
#define RXDFE_VAL     0x61
#define TXDFE_VAL     0x81      /* fs = 4 MHz */
#define PAC_VAL       0x71
/* BLE channel 37 = 2402 MHz.  CCF0 = (2402 - 1500) * 40 = 36080.  Must match
 * CFG_BLE_CHANNEL, which sets the whitening in hardware. */
#define CCF0          36080u

#define RST_LOW_US    100
#define BOOT_US       100
#define POLL_MAX      4096
#define SYNC_US       50
#define LEAD_US       20
#define TX_TIMEOUT_US 10000
#define TX_PERIOD_US  100000
#define RETRY_US      100000

/* ---------------- packet ----------------
 * ADV_NONCONN_IND, random address C0:FF:EE:00:00:01, flags, name "BTLE"
 * (the same 17 bytes as CFG_TX_PDU), plus manufacturer data with the ADC reading:
 *   len 5, type 0xFF, company 0xFFFF (reserved for testing), ADC low byte, ADC high byte.
 * A phone running nRF Connect shows the last two bytes changing. */
#define PDU_LEN       23
#define ADC_BYTE      21        /* index of the ADC low byte */
static const uint8_t pdu_init[PDU_LEN] = {
    0x42, PDU_LEN - 2,                         /* header: ADV_NONCONN_IND, TxAdd=1; length */
    0x01, 0x00, 0x00, 0xEE, 0xFF, 0xC0,        /* AdvA, least significant byte first */
    0x02, 0x01, 0x06,                          /* flags */
    0x05, 0x09, 'B', 'T', 'L', 'E',            /* complete local name */
    0x05, 0xFF, 0xFF, 0xFF, 0x00, 0x00         /* manufacturer data: company, ADC lo, hi */
};

/* ---------------- small helpers ---------------- */
static uint32_t gpio_shadow;

static void gpio_set(uint32_t bits, int on)
{
    if (on) gpio_shadow |= bits; else gpio_shadow &= ~bits;
    GPIO_OUT = gpio_shadow;
}

static void delay_us(uint32_t us)
{
    uint32_t t0 = TIMER_US;
    while ((uint32_t)(TIMER_US - t0) < us) { }
}

static void uart_putc(char c)
{
    while (UART_STAT & UART_BUSY) { }
    UART_DATA = (uint8_t)c;
}

static void uart_puts(const char *s)
{
    while (*s) uart_putc(*s++);
}

static void uart_hex(uint32_t v, int digits)
{
    for (int i = digits - 1; i >= 0; i--) {
        uint32_t d = (v >> (4 * i)) & 0xF;
        uart_putc((char)(d < 10 ? '0' + d : 'A' + d - 10));
    }
}

/* ---------------- SPI (replaces spi_write_blocking / spi_write_read_blocking) ----------------
 * One 24-bit transaction: [mode|addr_hi] [addr_lo] [data].  Write mode = 0b10. */
static void spi_wait(void)
{
    while (SPI_STAT & SPI_BUSY) { }
}

static uint32_t rf_write_word(uint16_t addr, uint8_t val)
{
    return 0x800000u | ((uint32_t)(addr & 0x3FFF) << 8) | val;
}

static void rf_write(uint16_t addr, uint8_t val)
{
    spi_wait();
    SPI_DATA = rf_write_word(addr, val);
    spi_wait();
}

static uint8_t rf_read(uint16_t addr)
{
    spi_wait();
    SPI_DATA = (uint32_t)(addr & 0x3FFF) << 8;
    spi_wait();
    return (uint8_t)(SPI_DATA & 0xFF);
}

static int rf_wait_state(uint8_t state)
{
    for (int i = 0; i < POLL_MAX; i++) {
        if ((rf_read(RF24_STATE) & 0x07) == state) return 1;
    }
    return 0;
}

static void fail(const char *msg)
{
    BTLE_CTRL = 0;
    SPI_ARM = 0;
    gpio_set(GPIO_LED_G | GPIO_LED_B, 0);
    gpio_set(GPIO_LED_R, 1);
    uart_puts("FAULT: ");
    uart_puts(msg);
    uart_puts("\r\n");
}

/* ---------------- radio bring-up ---------------- */
static int radio_init(void)
{
    gpio_set(GPIO_RF_RSTN, 0);
    delay_us(RST_LOW_US);
    gpio_set(GPIO_RF_RSTN, 1);
    delay_us(BOOT_US);

    uint8_t pn = rf_read(RF_PN);
    uart_puts("RF_PN=");
    uart_hex(pn, 2);
    uart_puts("\r\n");
    if (pn != 0x34 && pn != 0x35) { fail("part number (0x34/0x35 expected)"); return 0; }

    if (!rf_wait_state(STATE_TRXOFF)) { fail("no TRXOFF after reset"); return 0; }

    rf_write(RF_IQIFC0,  IQIFC0_VAL);
    rf_write(RF_IQIFC1,  IQIFC1_VAL);
    rf_write(RF24_CS,    0x08);
    rf_write(RF24_CCF0L, CCF0 & 0xFF);
    rf_write(RF24_CCF0H, CCF0 >> 8);
    rf_write(RF24_CNL,   0x00);
    rf_write(RF24_CNM,   0x00);            /* written last: applies the channel */
    rf_write(RF24_RXDFE, RXDFE_VAL);
    rf_write(RF24_TXDFE, TXDFE_VAL);
    rf_write(RF24_PAC,   PAC_VAL);

    rf_write(RF24_CMD, CMD_TXPREP);
    if (!rf_wait_state(STATE_TXPREP)) { fail("no TXPREP"); return 0; }

    gpio_set(GPIO_LED_R, 0);
    uart_puts("radio ready\r\n");
    return 1;
}

/* ---------------- ADC ---------------- */
static int adc_read(uint32_t *code)
{
    (void)ADC_RES;                         /* clear a stale "new" flag */
    ADC_CTRL = ADC_START;
    uint32_t t0 = TIMER_US;
    for (;;) {
        uint32_t r = ADC_RES;              /* this read clears the flag, so keep the value */
        if (r & ADC_NEW) { *code = r & 0xFFF; return 1; }
        if ((uint32_t)(TIMER_US - t0) > 1000) return 0;
    }
}

/* ---------------- one packet ---------------- */
static int wait_btle(uint32_t bit)
{
    uint32_t t0 = TIMER_US;
    while (!(BTLE_STAT & bit)) {
        if ((uint32_t)(TIMER_US - t0) > TX_TIMEOUT_US) return 0;
    }
    return 1;
}

static int send_packet(uint32_t adc)
{
    /* packet RAM may only change while no packet is being sent */
    BTLE_PDU[ADC_BYTE]     = (uint8_t)(adc & 0xFF);
    BTLE_PDU[ADC_BYTE + 1] = (uint8_t)(adc >> 8);
    BTLE_STAT = BTLE_DATA_DONE | BTLE_DONE;

    BTLE_CTRL = BTLE_STREAM;               /* zero words: radio syncs to the I/Q link */
    delay_us(SYNC_US);

    rf_write(RF24_CMD, CMD_TX);
    if (!rf_wait_state(STATE_TX)) { fail("no TX state"); return 0; }
    delay_us(LEAD_US);                     /* PA ramp-up */

    SPI_ARM = SPI_ARM_EN | rf_write_word(RF24_CMD, CMD_TXPREP);
    BTLE_GO = 1;

    if (!wait_btle(BTLE_DATA_DONE)) { fail("packet did not finish"); return 0; }
    while (SPI_STAT & (SPI_ARMED | SPI_BUSY)) { }
    if (!rf_wait_state(STATE_TXPREP)) { fail("no TXPREP after TX"); return 0; }
    if (!wait_btle(BTLE_DONE)) { fail("padding did not finish"); return 0; }

    BTLE_CTRL = 0;
    return 1;
}

int main(void)
{
    gpio_shadow = 0;
    GPIO_OUT = 0;
    uart_puts("\r\nSERV BTLE SoC\r\n");

    for (int i = 0; i < PDU_LEN; i++) BTLE_PDU[i] = pdu_init[i];
    BTLE_LEN = PDU_LEN;
    ADC_CFG = (8u << 8) | 12u;             /* div 12, strobe at 8 (<= div - 4) */

    for (;;) {
        if (!radio_init()) { delay_us(RETRY_US); continue; }

        uint32_t next = TIMER_US;
        for (;;) {
            uint32_t adc = 0;
            if (!adc_read(&adc)) uart_puts("ADC timeout\r\n");

            if (!send_packet(adc)) break;  /* fault: reset the radio and start again */

            gpio_shadow ^= GPIO_LED_G;     /* green toggles once per packet */
            GPIO_OUT = gpio_shadow;
            uart_puts("ADC=");
            uart_hex(adc, 3);
            uart_puts("\r\n");

            next += TX_PERIOD_US;
            while ((int32_t)(TIMER_US - next) < 0) { }
        }
        delay_us(RETRY_US);
    }
}
