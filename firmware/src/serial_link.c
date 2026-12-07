#include "serial_link.h"

#include <errno.h>
#include <zephyr/device.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/sys/printk.h>

static const struct device *const uart = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

static struct k_msgq *lines;
static struct serial_line rx;
static size_t rx_len;
static bool rx_overflow;

static void end_line(void)
{
	if (rx_overflow) {
		printk("? err line too long (max %d)\n", SERIAL_LINE_MAX - 1);
	} else if (rx_len > 0) {
		rx.text[rx_len] = '\0';
		if (k_msgq_put(lines, &rx, K_NO_WAIT)) {
			printk("? err busy: command dropped\n");
		}
	}
	rx_len = 0;
	rx_overflow = false;
}

static void uart_isr(const struct device *dev, void *user_data)
{
	ARG_UNUSED(user_data);

	while (uart_irq_update(dev) && uart_irq_rx_ready(dev)) {
		uint8_t buf[32];
		int n = uart_fifo_read(dev, buf, sizeof(buf));

		for (int i = 0; i < n; i++) {
			uint8_t c = buf[i];

			if (c == '\n' || c == '\r') {
				end_line();
			} else if (rx_len < SERIAL_LINE_MAX - 1) {
				rx.text[rx_len++] = c;
			} else {
				rx_overflow = true;
			}
		}
		if (n <= 0) {
			break;
		}
	}
}

int serial_link_init(struct k_msgq *q)
{
	if (!device_is_ready(uart)) {
		return -ENODEV;
	}
	lines = q;
	int err = uart_irq_callback_user_data_set(uart, uart_isr, NULL);

	if (err) {
		return err;
	}
	uart_irq_rx_enable(uart);
	return 0;
}
