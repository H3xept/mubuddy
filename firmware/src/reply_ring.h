#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * The last replies, for the result command. No lock and no Zephyr header:
 * the caller serializes access, and the host tests run this file.
 */

#define REPLY_RING_LEN  8
/* The longest stored text, with its terminator. A longer text is cut. */
#define REPLY_RING_TEXT 128

struct reply_ring {
	struct reply_ring_entry {
		uint32_t id;
		char text[REPLY_RING_TEXT];
	} entries[REPLY_RING_LEN];
	/* The slot that the next reply overwrites. */
	uint8_t next;
	uint8_t count;
};

/*
 * Stores the reply text after its id ("ok", "err busy"). The oldest reply
 * goes when the ring is full.
 */
void reply_ring_put(struct reply_ring *r, uint32_t id, const char *text);

/*
 * Copies the newest stored text for id into text. False, and text unchanged,
 * when no stored reply has that id.
 */
bool reply_ring_get(const struct reply_ring *r, uint32_t id, char *text, size_t text_len);
