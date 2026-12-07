#pragma once

#include <zephyr/kernel.h>

/*
 * The host link on the console UART (USB CDC ACM on this board).
 *
 * Starts the receiver: each command line goes into q as a struct cmd_request,
 * without its line ending, with a reply function that answers on this link.
 * A line that does not fit in CMD_LINE_MAX, or that finds q full, is dropped
 * and answered with a "? err ..." line.
 */
int serial_link_init(struct k_msgq *q);

/*
 * Sends one line to the host and appends the line ending. Lines from different
 * threads do not mix. Thread context only: the call can block for a short time.
 */
void serial_link_send(const char *fmt, ...) __printf_like(1, 2);

/* A status line that belongs to no command. The host shows it and matches no reply to it. */
#define LINK_LOG(fmt, ...) serial_link_send("log " fmt, ##__VA_ARGS__)
