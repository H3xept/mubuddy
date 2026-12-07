#include "serial_link.h"

#include <errno.h>
#include <stdarg.h>
#include <zephyr/device.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/sys/printk.h>

#include "cmd.h"

enum {
	RX_ERR_TOO_LONG,
	RX_ERR_BUSY,
};

static void reply(const char *line);

static const struct device *const uart = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

static K_MUTEX_DEFINE(tx_lock);

static struct k_msgq *requests;
static struct cmd_request rx = {.reply = reply};
static size_t rx_len;
static bool rx_overflow;
static atomic_t rx_errors;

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

/* The receive callback can run in interrupt context, where it must not send: it defers here. */
static void report_rx_errors(struct k_work *work)
{
	ARG_UNUSED(work);

	if (atomic_test_and_clear_bit(&rx_errors, RX_ERR_TOO_LONG)) {
		serial_link_send("? err line too long (max %d)", CMD_LINE_MAX - 1);
	}
	if (atomic_test_and_clear_bit(&rx_errors, RX_ERR_BUSY)) {
		serial_link_send("? err busy: command dropped");
	}
}

static K_WORK_DEFINE(rx_error_work, report_rx_errors);

static void rx_error(int bit)
{
	atomic_set_bit(&rx_errors, bit);
	k_work_submit(&rx_error_work);
}

static void end_line(void)
{
	if (rx_overflow) {
		rx_error(RX_ERR_TOO_LONG);
	} else if (rx_len > 0) {
		rx.line[rx_len] = '\0';
		if (k_msgq_put(requests, &rx, K_NO_WAIT)) {
			rx_error(RX_ERR_BUSY);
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

		if (n <= 0) {
			break;
		}
		for (int i = 0; i < n; i++) {
			uint8_t c = buf[i];

			if (c == '\n' || c == '\r') {
				end_line();
			} else if (rx_len < CMD_LINE_MAX - 1) {
				rx.line[rx_len++] = c;
			} else {
				rx_overflow = true;
			}
		}
	}
}

int serial_link_init(struct k_msgq *q)
{
	if (!device_is_ready(uart)) {
		return -ENODEV;
	}
	requests = q;
	int err = uart_irq_callback_user_data_set(uart, uart_isr, NULL);

	if (err) {
		return err;
	}
	uart_irq_rx_enable(uart);
	return 0;
}
