/* The last replies that result returns. docs/protocol.md "Verbs" (result) is the contract. */
#include <stdint.h>

#include "reply_ring.h"
#include "test.h"

static struct reply_ring ring;
static char text[REPLY_RING_TEXT];

static const char *get(uint32_t id)
{
	snprintf(text, sizeof(text), "(none)");
	reply_ring_get(&ring, id, text, sizeof(text));
	return text;
}

static void an_empty_ring_knows_no_id(void)
{
	ring = (struct reply_ring){0};
	CHECK(!reply_ring_get(&ring, 0, text, sizeof(text)));
	CHECK_STR(get(0), "(none)");
}

static void the_ninth_reply_evicts_the_first(void)
{
	char t[16];

	ring = (struct reply_ring){0};
	for (uint32_t id = 1; id <= REPLY_RING_LEN; id++) {
		snprintf(t, sizeof(t), "ok %u", (unsigned int)id);
		reply_ring_put(&ring, id, t);
	}
	CHECK_STR(get(1), "ok 1");
	CHECK_STR(get(8), "ok 8");

	reply_ring_put(&ring, 9, "err busy");
	CHECK(!reply_ring_get(&ring, 1, text, sizeof(text)));
	CHECK_STR(get(2), "ok 2");
	CHECK_STR(get(9), "err busy");

	/* Eviction keeps going round. */
	for (uint32_t id = 10; id <= 17; id++) {
		reply_ring_put(&ring, id, "ok");
	}
	CHECK(!reply_ring_get(&ring, 9, text, sizeof(text)));
	CHECK_STR(get(10), "ok");
	CHECK_STR(get(17), "ok");
}

static void a_repeated_id_returns_the_newest_reply(void)
{
	ring = (struct reply_ring){0};
	reply_ring_put(&ring, 5, "ok first");
	reply_ring_put(&ring, 6, "ok");
	reply_ring_put(&ring, 5, "err busy");
	CHECK_STR(get(5), "err busy");
	CHECK_STR(get(6), "ok");
}

static void a_long_text_is_cut_and_a_short_buffer_is_not_overrun(void)
{
	char long_text[REPLY_RING_TEXT + 40];
	char small[4];

	ring = (struct reply_ring){0};
	memset(long_text, 'y', sizeof(long_text) - 1);
	long_text[sizeof(long_text) - 1] = '\0';
	reply_ring_put(&ring, 1, long_text);
	CHECK_INT(strlen(get(1)), REPLY_RING_TEXT - 1);

	CHECK(reply_ring_get(&ring, 1, small, sizeof(small)));
	CHECK_STR(small, "yyy");
}

int main(void)
{
	an_empty_ring_knows_no_id();
	the_ninth_reply_evicts_the_first();
	a_repeated_id_returns_the_newest_reply();
	a_long_text_is_cut_and_a_short_buffer_is_not_overrun();
	return test_result("test_reply_ring");
}
