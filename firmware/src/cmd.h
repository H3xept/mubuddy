#pragma once

#include <stddef.h>

/*
 * Runs one command line, "<id> <verb> [args]", and writes the reply
 * "<id> ok [detail]" or "<id> err <reason>" into reply. Blocks for the
 * length of the gesture. Modifies line.
 */
void cmd_execute(char *line, char *reply, size_t reply_len);
