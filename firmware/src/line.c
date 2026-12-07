#include "line.h"

#include <stdio.h>
#include <string.h>

#define ID_MAX 2147483647u

enum line_event line_buf_put(struct line_buf *b, char c)
{
	if (c == '\r') {
		return LINE_NONE;
	}
	if (c != '\n') {
		if (b->len < CMD_LINE_MAX - 1) {
			b->line[b->len++] = c;
		} else {
			b->overflow = true;
		}
		return LINE_NONE;
	}
	enum line_event event = LINE_NONE;

	if (b->overflow) {
		event = LINE_TOO_LONG;
	} else if (b->len > 0) {
		b->line[b->len] = '\0';
		event = LINE_READY;
	}
	line_buf_reset(b);
	return event;
}

void line_buf_reset(struct line_buf *b)
{
	b->len = 0;
	b->overflow = false;
}

const char *line_id(const char *line, uint32_t *id)
{
	const char *s = line;
	/* Wide enough that v * 10 + 9 cannot wrap while v <= ID_MAX. */
	uint64_t v = 0;

	while (*s == ' ') {
		s++;
	}
	if (*s < '0' || *s > '9') {
		return NULL;
	}
	for (; *s >= '0' && *s <= '9'; s++) {
		v = v * 10 + (uint64_t)(*s - '0');
		if (v > ID_MAX) {
			return NULL;
		}
	}
	if (*s && *s != ' ') {
		return NULL;
	}
	while (*s == ' ') {
		s++;
	}
	*id = (uint32_t)v;
	return s;
}

void line_busy_reply(const char *line, char *reply, size_t reply_len)
{
	uint32_t id;

	if (line_id(line, &id)) {
		snprintf(reply, reply_len, "%u err busy", (unsigned int)id);
	} else {
		snprintf(reply, reply_len, "? err busy");
	}
}

size_t line_chunk(const char *line, size_t line_len, size_t pos, char *out, size_t max)
{
	size_t total = line_len + 1;

	if (pos >= total) {
		return 0;
	}
	size_t n = total - pos < max ? total - pos : max;

	/* The copy can include the terminator at line[line_len]: it becomes the line ending. */
	memcpy(out, line + pos, n);
	if (pos + n == total) {
		out[n - 1] = '\n';
	}
	return n;
}
