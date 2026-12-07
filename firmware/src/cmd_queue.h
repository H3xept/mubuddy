#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "cmd.h"
#include "line.h"

/*
 * The command queue that every transport shares, and the replies that the
 * board remembers for the result command. The queue holds CMD_QUEUE_LEN
 * commands; the command worker takes them in arrival order.
 */

#define CMD_QUEUE_LEN 4

/* One transport's receive state: its partial line and the reply function of its commands. */
struct cmd_receiver {
	struct cmd_request req;
	struct line_buf buf;
};

#define CMD_RECEIVER_INIT(name, reply_fn)                                                          \
	{                                                                                          \
		.req = {.reply = (reply_fn)},                                                      \
		.buf = {.line = (name).req.line},                                                  \
	}

/*
 * Feeds received bytes into rx and queues each complete line. A line that is
 * too long, or that finds the queue full, is dropped, and its "? err" or
 * "<id> err busy" reply goes out from the system work queue. Any context,
 * interrupts included, but one caller per receiver at a time.
 */
void cmd_queue_receive(struct cmd_receiver *rx, const uint8_t *data, size_t len);

/* Command worker: waits up to timeout_ms for the next command. False on a timeout. */
bool cmd_queue_get(struct cmd_request *req, int32_t timeout_ms);

/* Command worker: remembers the reply to req and sends it to req's transport. */
void cmd_queue_reply(const struct cmd_request *req, const char *reply);

/* The number of commands that wait, without the running one. Any thread. */
unsigned int cmd_queue_waiting(void);

/* The id of the last completed command, or UINT32_MAX before the first. Any thread. */
uint32_t cmd_queue_last_id(void);

/*
 * Copies the remembered reply to command id, without its id, into text. False
 * when none of the last replies has that id. Any thread.
 */
bool cmd_queue_result(uint32_t id, char *text, size_t text_len);
