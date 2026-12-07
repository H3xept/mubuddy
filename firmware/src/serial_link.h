#pragma once

#include <zephyr/kernel.h>

#define SERIAL_LINE_MAX 256

struct serial_line {
	char text[SERIAL_LINE_MAX];
};

/*
 * Reads command lines from the console UART (USB CDC ACM on this board)
 * and puts each one, without its line ending, into q. Replies go out with
 * printk on the same port.
 */
int serial_link_init(struct k_msgq *q);
