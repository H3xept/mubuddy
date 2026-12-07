#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "cmd.h"

/*
 * Command line framing that every transport shares: bytes into lines, and the
 * replies that a transport sends without the command worker. No Zephyr
 * header: the host tests run this file.
 */

/* The reply to a line longer than CMD_LINE_MAX - 1 bytes. */
#define LINE_TOO_LONG_REPLY "? err line too long (max 255)"
_Static_assert(CMD_LINE_MAX == 256, "LINE_TOO_LONG_REPLY names CMD_LINE_MAX - 1");

/* The longest reply that line_busy_reply() writes, with its terminator. */
#define LINE_BUSY_REPLY_MAX sizeof("2147483647 err busy")

/* One transport's partial line. Each transport has its own. */
struct line_buf {
	/* CMD_LINE_MAX bytes, owned by the transport. */
	char *line;
	size_t len;
	/* The current line went past CMD_LINE_MAX - 1 bytes: it is dropped at its end. */
	bool overflow;
};

enum line_event {
	/* The byte is stored or ignored; no line is complete. */
	LINE_NONE,
	/* b->line holds a complete line, terminated, without its line ending. */
	LINE_READY,
	/* A line that was too long ended. It is dropped. */
	LINE_TOO_LONG,
};

/*
 * Adds one received byte. A line ends at '\n'; '\r' is ignored, and an empty
 * line is skipped. After LINE_READY, b->line is valid until the next call.
 */
enum line_event line_buf_put(struct line_buf *b, char c);

/* Drops the partial line, for example when its sender disconnects. */
void line_buf_reset(struct line_buf *b);

/*
 * Parses the id at the start of a command or reply line: leading spaces, then
 * decimal digits from 0 to 2147483647, then a space or the end. Returns the
 * text after the id and its spaces, or NULL when the line has no valid id.
 */
const char *line_id(const char *line, uint32_t *id);

/* Writes the reply to a line that found the command queue full: "<id> err busy" or "? err busy". */
void line_busy_reply(const char *line, char *reply, size_t reply_len);

/*
 * Copies the bytes of "line\n" from pos on, at most max, into out. line_len
 * is strlen(line). Returns the number of bytes copied, 0 past the end.
 */
size_t line_chunk(const char *line, size_t line_len, size_t pos, char *out, size_t max);
