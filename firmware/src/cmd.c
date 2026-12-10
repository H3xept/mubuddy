#include "cmd.h"

#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "actions.h"
#include "cmd_queue.h"
#include "hid.h"
#include "reply_ring.h"
#include "system.h"

#define MAX_ARGS       5
/* Holds a remembered reply for result. */
#define DETAIL_MAX     REPLY_RING_TEXT
/* A command's result when the line does not match its synopsis. */
#define CMD_USAGE      1
/* The result of result when no remembered reply has the id. */
#define CMD_UNKNOWN_ID 2
#define ID_MAX         2147483647

enum verb {
	V_PING,
	V_INFO,
	V_RESET,
	V_UNPAIR,
	V_BOOTLOADER,
	V_PRESS,
	V_RELEASE,
	V_CLICK,
	V_HOME,
	V_SCROLL,
	V_MOVEBY,
	V_TAP,
	V_MOVE,
	V_LONGPRESS,
	V_DRAG,
	V_FLICK,
	V_TYPE,
	V_KEY,
	V_RESULT,
};

struct range {
	long min, max;
};

#define COORD {0, HID_ABS_MAX}
#define DELTA {-HID_ABS_MAX, HID_ABS_MAX}

static const struct command {
	const char *name;
	/* Shown after "usage: ". */
	const char *synopsis;
	enum verb verb;
	/* A text command gets the rest of the line as it is. The others get integers. */
	bool text;
	uint8_t min_args, max_args;
	struct range range[MAX_ARGS];
} commands[] = {
	{"ping", "ping", V_PING},
	{"info", "info", V_INFO},
	{"reset", "reset", V_RESET},
	{"unpair", "unpair", V_UNPAIR},
	{"bootloader", "bootloader", V_BOOTLOADER},
	{"press", "press", V_PRESS},
	{"release", "release", V_RELEASE},
	{"click", "click", V_CLICK},
	{"home", "home", V_HOME},
	{"scroll", "scroll N (-127 to 127)", V_SCROLL, false, 1, 1, {{-127, 127}}},
	{"moveby", "moveby DX DY (-32767 to 32767)", V_MOVEBY, false, 2, 2, {DELTA, DELTA}},
	{"tap", "tap X Y (0-32767)", V_TAP, false, 2, 2, {COORD, COORD}},
	{"move", "move X Y (0-32767)", V_MOVE, false, 2, 2, {COORD, COORD}},
	{"longpress",
	 "longpress X Y MS (X, Y 0-32767; MS 1-60000)",
	 V_LONGPRESS,
	 false,
	 3,
	 3,
	 {COORD, COORD, {1, ACT_LONGPRESS_MAX_MS}}},
	{"drag",
	 "drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)",
	 V_DRAG,
	 false,
	 4,
	 5,
	 {COORD, COORD, COORD, COORD, {0, ACT_DRAG_MAX_MS}}},
	{"flick",
	 "flick X1 Y1 X2 Y2 (0-32767)",
	 V_FLICK,
	 false,
	 4,
	 4,
	 {COORD, COORD, COORD, COORD}},
	{"type", "type TEXT", V_TYPE, true},
	{"key", "key COMBO (e.g. cmd+space, return, volup)", V_KEY, true},
	{"result", "result ID", V_RESULT, false, 1, 1, {{0, ID_MAX}}},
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

/* True when the whole word is a decimal integer from INT32_MIN to INT32_MAX. */
static bool parse_long(const char *s, long *out)
{
	char *end;

	errno = 0;
	*out = strtol(s, &end, 10);
	return end != s && *end == '\0' && errno == 0 && *out >= INT32_MIN && *out <= INT32_MAX;
}

/* Parses the rest of the line as the command's integers. False when they break its synopsis. */
static bool parse_args(const struct command *c, char *rest, long *v, int *n)
{
	char *w;

	*n = 0;
	while ((w = next_word(&rest))) {
		const struct range *r = &c->range[*n];

		if (*n == c->max_args || !parse_long(w, &v[*n]) || v[*n] < r->min ||
		    v[*n] > r->max) {
			return false;
		}
		(*n)++;
	}
	return *n >= c->min_args;
}

static int run_type(const char *text, char *detail, size_t detail_len)
{
	size_t typed;

	/* The text starts at the first character that is not a space. */
	while (*text == ' ') {
		text++;
	}
	if (!*text) {
		return CMD_USAGE;
	}
	int err = act_type(text, &typed);

	if (err) {
		snprintf(detail, detail_len, "typed %u of %u", (unsigned int)typed,
			 (unsigned int)strlen(text));
	}
	return err;
}

static int run_key(char *text)
{
	char *combo = next_word(&text);

	if (!combo || next_word(&text)) {
		return CMD_USAGE;
	}
	return act_key(combo);
}

static void info_detail(char *detail, size_t detail_len)
{
	struct system_info info;

	system_info_get(&info);
	snprintf(detail, detail_len, "fw=%s ptr=%s ready=%d buttons=%u bonds=%d pair=%d up=%lld",
		 info.fw_version, info.pointer, info.ready, info.buttons, info.bonds, info.pairing,
		 (long long)info.uptime_ms);
}

/*
 * Returns 0, a negative errno, CMD_USAGE, or CMD_UNKNOWN_ID. On an error,
 * detail can say how far the command got.
 */
static int run(const struct command *c, char *rest, char *detail, size_t detail_len)
{
	long v[MAX_ARGS];
	int n;

	if (c->verb == V_TYPE) {
		return run_type(rest, detail, detail_len);
	}
	if (c->verb == V_KEY) {
		return run_key(rest);
	}
	if (!parse_args(c, rest, v, &n)) {
		return CMD_USAGE;
	}
	switch (c->verb) {
	case V_PING:
		return 0;
	case V_INFO:
		info_detail(detail, detail_len);
		return 0;
	case V_RESULT:
		return cmd_queue_result((uint32_t)v[0], detail, detail_len) ? 0 : CMD_UNKNOWN_ID;
	case V_RESET:
		return hid_release_all();
	case V_UNPAIR:
		return system_unpair();
	case V_BOOTLOADER:
		return system_bootloader();
	case V_PRESS:
		return act_press();
	case V_RELEASE:
		return act_release();
	case V_CLICK:
		return act_click();
	case V_SCROLL:
#if defined(CONFIG_APP_POINTER_TOUCH)
		/* A touch screen has no wheel: a drag scrolls. */
		return -ENOTSUP;
#else
		return act_scroll((int8_t)v[0]);
#endif
	case V_MOVEBY:
		return act_move_by((int)v[0], (int)v[1]);
#if defined(CONFIG_APP_POINTER_RELATIVE)
	default:
		/* The other gestures aim, and a relative pointer cannot. */
		return -ENOTSUP;
#else
	case V_HOME:
		return act_home();
	case V_TAP:
		return act_tap(v[0], v[1]);
	case V_MOVE:
		return act_move(v[0], v[1]);
	case V_LONGPRESS:
		return act_longpress(v[0], v[1], v[2]);
	case V_DRAG:
		return act_drag(v[0], v[1], v[2], v[3], n == 5 ? v[4] : 0);
	case V_FLICK:
		return act_flick(v[0], v[1], v[2], v[3]);
	default:
		return -ENOTSUP;
#endif
	}
}

static const struct command *find_command(const char *name)
{
	for (size_t i = 0; i < sizeof(commands) / sizeof(commands[0]); i++) {
		if (!strcmp(name, commands[i].name)) {
			return &commands[i];
		}
	}
	return NULL;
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
	case CMD_UNKNOWN_ID:
		return "unknown id";
	default:
		return NULL;
	}
}

void cmd_execute(char *line, char *reply, size_t reply_len)
{
	char *rest = line;
	char *id_word = next_word(&rest);
	char *name = next_word(&rest);
	char detail[DETAIL_MAX] = "";
	long id;

	if (!name || !parse_long(id_word, &id) || id < 0) {
		snprintf(reply, reply_len, "? err usage: <id> <verb> [args]");
		return;
	}
	const struct command *c = find_command(name);

	if (!c) {
		snprintf(reply, reply_len, "%ld err unknown command", id);
		return;
	}
	int err = run(c, rest, detail, sizeof(detail));

	if (err == 0) {
		snprintf(reply, reply_len, "%ld ok%s%s", id, detail[0] ? " " : "", detail);
	} else if (err == CMD_USAGE) {
		snprintf(reply, reply_len, "%ld err usage: %s", id, c->synopsis);
	} else {
		const char *reason = error_reason(err);
		char code[24];

		if (!reason) {
			snprintf(code, sizeof(code), "report failed (%d)", err);
			reason = code;
		}
		snprintf(reply, reply_len, "%ld err %s%s%s", id, detail, detail[0] ? ": " : "",
			 reason);
	}
}
