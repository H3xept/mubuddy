#include "reply_ring.h"

#include <stdio.h>

void reply_ring_put(struct reply_ring *r, uint32_t id, const char *text)
{
	struct reply_ring_entry *e = &r->entries[r->next];

	e->id = id;
	snprintf(e->text, sizeof(e->text), "%s", text);
	r->next = (r->next + 1) % REPLY_RING_LEN;
	if (r->count < REPLY_RING_LEN) {
		r->count++;
	}
}

bool reply_ring_get(const struct reply_ring *r, uint32_t id, char *text, size_t text_len)
{
	/* Newest first: the sender picks the ids and may repeat one. */
	for (unsigned int i = 1; i <= r->count; i++) {
		const struct reply_ring_entry *e =
			&r->entries[(r->next + REPLY_RING_LEN - i) % REPLY_RING_LEN];

		if (e->id == id) {
			snprintf(text, text_len, "%s", e->text);
			return true;
		}
	}
	return false;
}
