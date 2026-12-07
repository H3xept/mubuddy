#include "cmd.h"

#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/kernel.h>

#include "actions.h"
#include "hid.h"

#define FW_VERSION "0.1.0"
#define MAX_ARGS   5

struct args {
	long v[MAX_ARGS];
	int n;
};

/* Splits off the next space-separated word; *rest points after it. */
static char *next_word(char **rest)
{
	char *s = *rest;

	while (*s == ' ') {
		s++;
	}
	if (!*s) {
		*rest = s;
		return NULL;
	}
	char *end = s;

	while (*end && *end != ' ') {
		end++;
	}
	if (*end) {
		*end++ = '\0';
	}
	*rest = end;
	return s;
}

static bool parse_long(const char *s, long *out)
{
	char *end;

	if (!s || !*s) {
		return false;
	}
	*out = strtol(s, &end, 10);
	return *end == '\0';
}

/* Parses all remaining words as integers. False on a non-number or too many. */
static bool parse_args(char *rest, struct args *a)
{
	char *w;

	a->n = 0;
	while ((w = next_word(&rest))) {
		if (a->n == MAX_ARGS || !parse_long(w, &a->v[a->n])) {
			return false;
		}
		a->n++;
	}
	return true;
}

static bool in_range(const struct args *a)
{
	for (int i = 0; i < a->n; i++) {
		if (a->v[i] < 0 || a->v[i] > HID_ABS_MAX) {
			return false;
		}
	}
	return true;
}

static void count_bond(const struct bt_bond_info *info, void *user_data)
{
	ARG_UNUSED(info);
	(*(int *)user_data)++;
}

static const char *error_reason(int err)
{
	switch (err) {
	case -ENOTCONN:
		return "not ready: pair the board, turn on AssistiveTouch";
	case -ENOTSUP:
		return "not in this pointer build";
	case -EINVAL:
		return "bad argument";
	default:
		return NULL;
	}
}

/* Runs a verb whose args are already parsed. Returns 0, an errno, or 1 for "usage". */
static int run(const char *verb, char *rest, char *detail, size_t detail_len)
{
	struct args a;

	if (!strcmp(verb, "type")) {
		size_t typed = 0;

		while (*rest == ' ') {
			rest++;
		}
		int err = act_type(rest, &typed);

		if (err) {
			snprintf(detail, detail_len, "typed %u of %u", (unsigned)typed,
				 (unsigned)strlen(rest));
		}
		return err;
	}
	if (!strcmp(verb, "key")) {
		char *combo = next_word(&rest);

		return combo ? act_key(combo) : 1;
	}
	if (!parse_args(rest, &a)) {
		return 1;
	}
	if (!strcmp(verb, "ping")) {
		return 0;
	}
	if (!strcmp(verb, "info")) {
		int bonds = 0;

		bt_foreach_bond(BT_ID_DEFAULT, count_bond, &bonds);
		snprintf(detail, detail_len, "fw=%s ptr=%s ready=%d buttons=%u bonds=%d up=%lld",
			 FW_VERSION, hid_pointer_absolute() ? "abs" : "rel", hid_ready(),
			 hid_buttons(), bonds, k_uptime_get());
		return 0;
	}
	if (!strcmp(verb, "reset")) {
		return a.n == 0 ? hid_release_all() : 1;
	}
	if (!strcmp(verb, "unpair")) {
		return a.n == 0 ? bt_unpair(BT_ID_DEFAULT, NULL) : 1;
	}
	if (!strcmp(verb, "press")) {
		return a.n == 0 ? act_press() : 1;
	}
	if (!strcmp(verb, "release")) {
		return a.n == 0 ? act_release() : 1;
	}
	if (!strcmp(verb, "click")) {
		return a.n == 0 ? act_click() : 1;
	}
	if (!strcmp(verb, "home")) {
		return a.n == 0 ? act_home() : 1;
	}
	if (!strcmp(verb, "scroll")) {
		return a.n == 1 ? act_scroll((int)a.v[0]) : 1;
	}
	if (!strcmp(verb, "moveby")) {
		return a.n == 2 ? act_move_by((int)a.v[0], (int)a.v[1]) : 1;
	}
	/* Everything below takes screen coordinates. */
	if (!strcmp(verb, "tap")) {
		return a.n == 2 && in_range(&a) ? act_tap(a.v[0], a.v[1]) : 1;
	}
	if (!strcmp(verb, "move")) {
		return a.n == 2 && in_range(&a) ? act_move(a.v[0], a.v[1]) : 1;
	}
	if (!strcmp(verb, "longpress")) {
		if (a.n != 3 || a.v[2] < 1 || a.v[2] > 60000) {
			return 1;
		}
		a.n = 2;
		return in_range(&a) ? act_longpress(a.v[0], a.v[1], a.v[2]) : 1;
	}
	if (!strcmp(verb, "drag")) {
		if ((a.n != 4 && a.n != 5) || (a.n == 5 && (a.v[4] < 0 || a.v[4] > 10000))) {
			return 1;
		}
		uint32_t ms = a.n == 5 ? a.v[4] : 0;

		a.n = 4;
		return in_range(&a) ? act_drag(a.v[0], a.v[1], a.v[2], a.v[3], ms) : 1;
	}
	if (!strcmp(verb, "flick")) {
		return a.n == 4 && in_range(&a) ? act_flick(a.v[0], a.v[1], a.v[2], a.v[3]) : 1;
	}
	return -ENOENT;
}

static const char *usage(const char *verb)
{
	static const struct {
		const char *verb, *usage;
	} table[] = {
		{"tap", "tap X Y (0-32767)"},
		{"move", "move X Y (0-32767)"},
		{"moveby", "moveby DX DY"},
		{"longpress", "longpress X Y MS (X, Y 0-32767; MS 1-60000)"},
		{"drag", "drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)"},
		{"flick", "flick X1 Y1 X2 Y2 (0-32767)"},
		{"scroll", "scroll N"},
		{"key", "key COMBO (e.g. cmd+space, return, volup)"},
	};

	for (size_t i = 0; i < ARRAY_SIZE(table); i++) {
		if (!strcmp(verb, table[i].verb)) {
			return table[i].usage;
		}
	}
	return verb;
}

void cmd_execute(char *line, char *reply, size_t reply_len)
{
	char *rest = line;
	char *id_word = next_word(&rest);
	char *verb = next_word(&rest);
	long id;
	char detail[96] = "";

	if (!id_word || !verb || !parse_long(id_word, &id) || id < 0) {
		snprintf(reply, reply_len, "? err usage: <id> <verb> [args]");
		return;
	}
	int err = run(verb, rest, detail, sizeof(detail));

	if (err == 0) {
		snprintf(reply, reply_len, detail[0] ? "%ld ok %s" : "%ld ok", id, detail);
	} else if (err == 1) {
		snprintf(reply, reply_len, "%ld err usage: %s", id, usage(verb));
	} else if (err == -ENOENT) {
		snprintf(reply, reply_len, "%ld err unknown command", id);
	} else {
		const char *reason = error_reason(err);

		if (detail[0]) {
			snprintf(reply, reply_len, "%ld err %s: %s", id, detail,
				 reason ? reason : "report failed");
		} else if (reason) {
			snprintf(reply, reply_len, "%ld err %s", id, reason);
		} else {
			snprintf(reply, reply_len, "%ld err report failed (%d)", id, err);
		}
	}
}
