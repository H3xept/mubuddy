/*
 * Line framing that both transports share: bytes into lines, the busy reply,
 * and the reply chunks of the Bluetooth transport. docs/protocol.md "Lines"
 * is the contract.
 */
#include <stdint.h>

#include "line.h"
#include "test.h"

static char storage[CMD_LINE_MAX];
static struct line_buf buf = {.line = storage};

/* The lines that the last feed() completed, as "[line]" or "[TOO LONG]". */
static char events[2048];

static void feed(const char *bytes, size_t len)
{
	for (size_t i = 0; i < len; i++) {
		size_t used = strlen(events);

		switch (line_buf_put(&buf, bytes[i])) {
		case LINE_READY:
			snprintf(events + used, sizeof(events) - used, "[%s]", buf.line);
			break;
		case LINE_TOO_LONG:
			snprintf(events + used, sizeof(events) - used, "[TOO LONG]");
			break;
		case LINE_NONE:
			break;
		}
	}
}

static void feed_str(const char *s)
{
	feed(s, strlen(s));
}

static void start(void)
{
	line_buf_reset(&buf);
	events[0] = '\0';
}

static void lines_join_across_writes(void)
{
	start();
	feed_str("1 pi");
	CHECK_STR(events, "");
	feed_str("ng\n2 in");
	CHECK_STR(events, "[1 ping]");
	feed_str("fo\n3 tap 1 2\n");
	CHECK_STR(events, "[1 ping][2 info][3 tap 1 2]");
}

static void carriage_returns_and_empty_lines_are_ignored(void)
{
	start();
	feed_str("1 ping\r\n\n\r\n2 in\rfo\n");
	CHECK_STR(events, "[1 ping][2 info]");
	/* A lone '\r' does not end a line. */
	feed_str("3 ping\r");
	CHECK_STR(events, "[1 ping][2 info]");
	feed_str("\n");
	CHECK_STR(events, "[1 ping][2 info][3 ping]");
}

static void a_line_holds_at_most_255_bytes(void)
{
	char line[CMD_LINE_MAX + 2];

	start();
	memset(line, 'a', 255);
	line[255] = '\n';
	feed(line, 256);
	CHECK_INT(strlen(events), 255 + 2);

	/* The '\r' does not count. */
	start();
	line[255] = '\r';
	line[256] = '\n';
	feed(line, 257);
	CHECK_INT(strlen(events), 255 + 2);

	/* 256 bytes, fed in two writes: dropped at its end, and the next line is whole. */
	start();
	line[255] = 'a';
	feed(line, 200);
	feed(line, 56);
	CHECK_STR(events, "");
	feed_str("\n7 ping\n");
	CHECK_STR(events, "[TOO LONG][7 ping]");
}

static void a_reset_drops_the_partial_line(void)
{
	start();
	feed_str("1 tap 1");
	line_buf_reset(&buf);
	feed_str("2 ping\n");
	CHECK_STR(events, "[2 ping]");
}

static const char *busy(const char *line)
{
	static char reply[LINE_BUSY_REPLY_MAX];

	line_busy_reply(line, reply, sizeof(reply));
	return reply;
}

static void a_full_queue_answers_busy_with_the_id(void)
{
	CHECK_STR(busy("7 tap 1 2"), "7 err busy");
	CHECK_STR(busy("   12   ping"), "12 err busy");
	CHECK_STR(busy("0 ping"), "0 err busy");
	CHECK_STR(busy("2147483647 ping"), "2147483647 err busy");
	CHECK_STR(busy("7"), "7 err busy");
	/* No valid id: the reply cannot name one. */
	CHECK_STR(busy("tap 1 2"), "? err busy");
	CHECK_STR(busy("7x ping"), "? err busy");
	CHECK_STR(busy("-1 ping"), "? err busy");
	CHECK_STR(busy("2147483648 ping"), "? err busy");
	CHECK_STR(busy("4294967303 ping"), "? err busy");
	CHECK_STR(busy("99999999999999999999 ping"), "? err busy");
	CHECK_STR(busy(""), "? err busy");
	CHECK_STR(busy("   "), "? err busy");
}

static void the_id_parser_returns_the_text_after_the_id(void)
{
	uint32_t id = 0;

	CHECK_STR(line_id("41 ok fw=1", &id), "ok fw=1");
	CHECK_INT(id, 41);
	CHECK_STR(line_id("5   err busy", &id), "err busy");
	CHECK_INT(id, 5);
	CHECK(line_id("? err busy", &id) == NULL);
}

/* The chunks of "line\n" at max bytes each, joined with '|'. */
static const char *chunks(const char *line, size_t max)
{
	static char out[256];
	char chunk[64];
	size_t used = 0, pos = 0, n;

	while ((n = line_chunk(line, strlen(line), pos, chunk, max)) > 0) {
		CHECK(n <= max);
		used += (size_t)snprintf(out + used, sizeof(out) - used, "%s%.*s", pos ? "|" : "",
					 (int)n, chunk);
		pos += n;
	}
	out[used] = '\0';
	return out;
}

static void replies_split_into_chunks_with_one_line_ending(void)
{
	CHECK_STR(chunks("1 ok", 20), "1 ok\n");
	CHECK_STR(chunks("12 ok", 6), "12 ok\n");
	CHECK_STR(chunks("12 ok", 5), "12 ok|\n");
	CHECK_STR(chunks("12 ok", 4), "12 o|k\n");
	CHECK_STR(chunks("abcdefghij", 3), "abc|def|ghi|j\n");
	CHECK_STR(chunks("", 20), "\n");
}

int main(void)
{
	lines_join_across_writes();
	carriage_returns_and_empty_lines_are_ignored();
	a_line_holds_at_most_255_bytes();
	a_reset_drops_the_partial_line();
	a_full_queue_answers_busy_with_the_id();
	the_id_parser_returns_the_text_after_the_id();
	replies_split_into_chunks_with_one_line_ending();
	return test_result("test_line");
}
