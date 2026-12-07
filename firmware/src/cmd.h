#pragma once

#include <stddef.h>

/* The longest command line, with its terminator. */
#define CMD_LINE_MAX 256

/*
 * One command line on its way to the command worker. Each transport puts
 * these into the worker's queue and names its own way back for the reply.
 */
struct cmd_request {
	char line[CMD_LINE_MAX];
	/* Sends one reply line, without a line ending, to the sender of this command. */
	void (*reply)(const char *line);
};

/*
 * Runs one command line, "<id> <verb> [args]", and writes the reply
 * "<id> ok [detail]" or "<id> err <reason>" into reply, without a line
 * ending. Blocks for the length of the gesture. Modifies line.
 * docs/protocol.md is the contract for the verbs and the replies.
 */
void cmd_execute(char *line, char *reply, size_t reply_len);
