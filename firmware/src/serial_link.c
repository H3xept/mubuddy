#include "serial_link.h"

#include <errno.h>
#include <stdarg.h>
#include <zephyr/device.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/sys/printk.h>

#include "cmd_queue.h"

static void reply(const char *line);

static const struct device *const uart = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

static K_MUTEX_DEFINE(tx_lock);

static struct cmd_receiver rx = CMD_RECEIVER_INIT(rx, reply);

void serial_link_send(const char *fmt, ...)
{
	va_list ap;

	k_mutex_lock(&tx_lock, K_FOREVER);
	va_start(ap, fmt);
	vprintk(fmt, ap);
	va_end(ap);
	printk("\n");
	k_mutex_unlock(&tx_lock);
}

static void reply(const char *line)
{
	serial_link_send("%s", line);
}

static void uart_isr(const struct device *dev, void *user_data)
{
	ARG_UNUSED(user_data);

	while (uart_irq_update(dev) && uart_irq_rx_ready(dev)) {
		uint8_t buf[32];
		int n = uart_fifo_read(dev, buf, sizeof(buf));

		if (n <= 0) {
			break;
		}
		cmd_queue_receive(&rx, buf, (size_t)n);
	}
}

int serial_link_init(void)
{
	if (!device_is_ready(uart)) {
		return -ENODEV;
	}
	int err = uart_irq_callback_user_data_set(uart, uart_isr, NULL);

	if (err) {
		return err;
	}
	uart_irq_rx_enable(uart);
	return 0;
}
