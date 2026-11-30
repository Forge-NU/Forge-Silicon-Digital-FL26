/* soc.h -- SERV SoC register map.  Must match rtl/soc_periph.v. */
#ifndef SOC_H
#define SOC_H

#include <stdint.h>

#define REG(a) (*(volatile uint32_t *)(a))

/* GPIO */
#define GPIO_OUT      REG(0x40000000)
#define GPIO_IN       REG(0x40000004)
#define GPIO_RF_RSTN  (1u << 0)
#define GPIO_LED_R    (1u << 1)
#define GPIO_LED_G    (1u << 2)
#define GPIO_LED_B    (1u << 3)
#define GPIO_IN_IRQ   (1u << 0)

/* SPI to the AT86RF215: one 24-bit transaction per write */
#define SPI_DATA      REG(0x41000000)
#define SPI_STAT      REG(0x41000004)
#define SPI_ARM       REG(0x41000008)
#define SPI_BUSY      (1u << 0)
#define SPI_ARMED     (1u << 1)
#define SPI_ARM_EN    (1u << 31)

/* UART transmit */
#define UART_DATA     REG(0x42000000)
#define UART_STAT     REG(0x42000004)
#define UART_BUSY     (1u << 0)

/* microsecond counter */
#define TIMER_US      REG(0x43000000)

/* BLE transmitter */
#define BTLE_CTRL     REG(0x50000000)
#define BTLE_GO       REG(0x50000004)
#define BTLE_STAT     REG(0x50000008)
#define BTLE_LEN      REG(0x5000000C)
#define BTLE_PDU      ((volatile uint8_t *)0x50000100)
#define BTLE_STREAM   (1u << 0)
#define BTLE_DATA_DONE (1u << 0)
#define BTLE_DONE     (1u << 1)

/* SAR ADC */
#define ADC_CTRL      REG(0x60000000)
#define ADC_CFG       REG(0x60000004)
#define ADC_RES       REG(0x60000008)
#define ADC_START     (1u << 0)
#define ADC_NEW       (1u << 31)

#endif
