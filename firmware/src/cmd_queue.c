#include "cmd_queue.h"

#include <string.h>
#include <zephyr/kernel.h>

#include "reply_ring.h"

/* Replies that a transport sends without the worker: a line too long, a full queue. */
#define NOTICE_LEN 8
#define NOTICE_MAX MAX(sizeof(LINE_TOO_LONG_REPLY), LINE_BUSY_REPLY_MAX)

struct notice {
	void (*reply)(const char *line);
	char line[NOTICE_MAX];
};

K_MSGQ_DEFINE(requests, sizeof(struct cmd_request), CMD_QUEUE_LEN, 4);
/* A notice that finds this queue full is dropped: its sender floods the board. */
K_MSGQ_DEFINE(notices, sizeof(struct notice), NOTICE_LEN, 4);

/* The ring and last_id: the worker and the system work queue write them, any thread reads them. */
static struct k_spinlock ring_lock;
static struct reply_ring ring;
static uint32_t last_id = UINT32_MAX;

/* Stores a reply that has an id. completed: the reply ends a command that the worker ran. */
static void remember(const char *reply, bool completed)
{
	uint32_t id;
	const char *text = line_id(reply, &id);

	if (!text) {
		return;
	}
	k_spinlock_key_t key = k_spin_lock(&ring_lock);

	reply_ring_put(&ring, id, text);
	if (completed) {
		last_id = id;
	}
	k_spin_unlock(&ring_lock, key);
}

/* Runs on the system work queue: the receive side can be an interrupt, which must not send. */
static void send_notices(struct k_work *work)
{
	ARG_UNUSED(work);
	struct notice n;

	while (k_msgq_get(&notices, &n, K_NO_WAIT) == 0) {
		remember(n.line, false);
		n.reply(n.line);
	}
}

static K_WORK_DEFINE(notice_work, send_notices);

static void notify(void (*reply)(const char *line), const char *line)
{
	struct notice n = {.reply = reply};

	strncpy(n.line, line, sizeof(n.line) - 1);
	if (k_msgq_put(&notices, &n, K_NO_WAIT) == 0) {
		k_work_submit(&notice_work);
	}
}

void cmd_queue_receive(struct cmd_receiver *rx, const uint8_t *data, size_t len)
{
	char busy[LINE_BUSY_REPLY_MAX];

	for (size_t i = 0; i < len; i++) {
		switch (line_buf_put(&rx->buf, (char)data[i])) {
		case LINE_READY:
			if (k_msgq_put(&requests, &rx->req, K_NO_WAIT)) {
				line_busy_reply(rx->req.line, busy, sizeof(busy));
				notify(rx->req.reply, busy);
			}
			break;
		case LINE_TOO_LONG:
			notify(rx->req.reply, LINE_TOO_LONG_REPLY);
			break;
		case LINE_NONE:
			break;
		}
	}
}

bool cmd_queue_get(struct cmd_request *req, int32_t timeout_ms)
{
	return k_msgq_get(&requests, req, K_MSEC(timeout_ms)) == 0;
}

void cmd_queue_reply(const struct cmd_request *req, const char *reply)
{
	remember(reply, true);
	req->reply(reply);
}

unsigned int cmd_queue_waiting(void)
{
	return k_msgq_num_used_get(&requests);
}

uint32_t cmd_queue_last_id(void)
{
	k_spinlock_key_t key = k_spin_lock(&ring_lock);
	uint32_t id = last_id;

	k_spin_unlock(&ring_lock, key);
	return id;
}

bool cmd_queue_result(uint32_t id, char *text, size_t text_len)
{
	k_spinlock_key_t key = k_spin_lock(&ring_lock);
	bool found = reply_ring_get(&ring, id, text, text_len);

	k_spin_unlock(&ring_lock, key);
	return found;
}
