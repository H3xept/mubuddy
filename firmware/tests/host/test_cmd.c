/*
 * The command line protocol: which action a line runs, with which arguments,
 * and the reply text. docs/protocol.md is the contract. The actions and the
 * board are fakes that record their calls; result reads a real reply ring.
 */
#include <errno.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>

#include "actions.h"
#include "cmd.h"
#include "cmd_queue.h"
#include "hid.h"
#include "reply_ring.h"
#include "system.h"
#include "test.h"

/* The calls of one command, as "name arg arg; ". */
static char calls[256];
/* What the next action returns. */
static int action_result;
static size_t type_progress;

static int record(const char *fmt, ...)
{
	size_t used = strlen(calls);
	va_list ap;

	va_start(ap, fmt);
	vsnprintf(calls + used, sizeof(calls) - used, fmt, ap);
	va_end(ap);
	return action_result;
}

int act_press(void)
{
	return record("press; ");
}

int act_release(void)
{
	return record("release; ");
}

int act_click(void)
{
	return record("click; ");
}

#if !defined(CONFIG_APP_POINTER_TOUCH)
int act_scroll(int8_t amount)
{
	return record("scroll %d; ", amount);
}
#endif

int act_move_by(int dx, int dy)
{
	return record("moveby %d %d; ", dx, dy);
}

int act_key(const char *combo)
{
	return record("key [%s]; ", combo);
}

int act_type(const char *text, size_t *typed)
{
	*typed = type_progress;
	return record("type [%s]; ", text);
}

#if !defined(CONFIG_APP_POINTER_RELATIVE)
int act_tap(uint16_t x, uint16_t y)
{
	return record("tap %u %u; ", x, y);
}

int act_move(uint16_t x, uint16_t y)
{
	return record("move %u %u; ", x, y);
}

int act_longpress(uint16_t x, uint16_t y, uint32_t ms)
{
	return record("longpress %u %u %u; ", x, y, ms);
}

int act_drag(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2, uint32_t ms)
{
	return record("drag %u %u %u %u %u; ", x1, y1, x2, y2, ms);
}

int act_flick(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2)
{
	return record("flick %u %u %u %u; ", x1, y1, x2, y2);
}

int act_home(void)
{
	return record("home; ");
}
#endif

int hid_release_all(void)
{
	return record("release_all; ");
}

static struct system_info board = {
	.fw_version = "9.8.7",
	.pointer = "abs",
	.pointer_absolute = true,
	.ready = true,
	.buttons = 1,
	.bonds = 2,
	.pairing = true,
	.uptime_ms = 5000000000LL,
};

void system_info_get(struct system_info *info)
{
	*info = board;
}

static struct reply_ring results;

bool cmd_queue_result(uint32_t id, char *text, size_t text_len)
{
	return reply_ring_get(&results, id, text, text_len);
}

int system_unpair(void)
{
	return record("unpair; ");
}

int system_bootloader(void)
{
	return record("bootloader; ");
}

static char reply[160];

/* Runs one line with actions that return result. */
static const char *run_with(int result, const char *line)
{
	char buf[CMD_LINE_MAX];

	calls[0] = '\0';
	action_result = result;
	snprintf(buf, sizeof(buf), "%s", line);
	cmd_execute(buf, reply, sizeof(reply));
	return reply;
}

static const char *run(const char *line)
{
	return run_with(0, line);
}

static void check_usage(const char *line, const char *want_reply)
{
	CHECK_STR(run(line), want_reply);
	/* A line with wrong arguments must not reach the phone. */
	CHECK_STR(calls, "");
}

static void commands_without_arguments_run(void)
{
	CHECK_STR(run("1 ping"), "1 ok");
	CHECK_STR(calls, "");
	CHECK_STR(run("2 press"), "2 ok");
	CHECK_STR(calls, "press; ");
	CHECK_STR(run("3 release"), "3 ok");
	CHECK_STR(calls, "release; ");
	CHECK_STR(run("4 click"), "4 ok");
	CHECK_STR(calls, "click; ");
	CHECK_STR(run("5 reset"), "5 ok");
	CHECK_STR(calls, "release_all; ");
	CHECK_STR(run("6 unpair"), "6 ok");
	CHECK_STR(calls, "unpair; ");
	CHECK_STR(run("7 bootloader"), "7 ok");
	CHECK_STR(calls, "bootloader; ");
	check_usage("8 ping 1", "8 err usage: ping");
	check_usage("9 reset now", "9 err usage: reset");
}

static void info_reports_the_board_state(void)
{
	CHECK_STR(run("12 info"),
		  "12 ok fw=9.8.7 ptr=abs ready=1 buttons=1 bonds=2 pair=1 up=5000000000");
	board.pairing = false;
	board.ready = false;
	CHECK_STR(run("13 info"),
		  "13 ok fw=9.8.7 ptr=abs ready=0 buttons=1 bonds=2 pair=0 up=5000000000");
	board.pairing = true;
	board.ready = true;
}

static void result_returns_an_earlier_reply(void)
{
	char long_text[REPLY_RING_TEXT];

	CHECK_STR(run("5 result 41"), "5 err unknown id");

	reply_ring_put(&results, 41, "err busy");
	reply_ring_put(&results, 0, "ok");
	CHECK_STR(run("5 result 41"), "5 ok err busy");
	CHECK_STR(run("6 result 0"), "6 ok ok");
	CHECK_STR(run("7 result 40"), "7 err unknown id");
	/* result reads the ring and touches nothing else. */
	CHECK_STR(calls, "");

	/* The longest remembered text comes back whole, after the largest id. */
	memset(long_text, 'x', sizeof(long_text) - 1);
	long_text[sizeof(long_text) - 1] = '\0';
	reply_ring_put(&results, 9, long_text);
	CHECK(!strncmp(run("2147483647 result 9"), "2147483647 ok xxx", 17));
	CHECK_INT(strlen(reply), strlen("2147483647 ok ") + sizeof(long_text) - 1);

	check_usage("5 result", "5 err usage: result ID");
	check_usage("5 result -1", "5 err usage: result ID");
	check_usage("5 result 2147483648", "5 err usage: result ID");
	check_usage("5 result x", "5 err usage: result ID");
	check_usage("5 result 1 2", "5 err usage: result ID");
}

static void the_id_is_echoed_and_checked(void)
{
	CHECK_STR(run("0 ping"), "0 ok");
	CHECK_STR(run("2147483647 ping"), "2147483647 ok");
	CHECK_STR(run("   7   ping  "), "7 ok");
	CHECK_STR(run("2147483648 ping"), "? err usage: <id> <verb> [args]");
	CHECK_STR(run("-1 ping"), "? err usage: <id> <verb> [args]");
	CHECK_STR(run("ping"), "? err usage: <id> <verb> [args]");
	CHECK_STR(run("7x ping"), "? err usage: <id> <verb> [args]");
	CHECK_STR(run("7"), "? err usage: <id> <verb> [args]");
	CHECK_STR(run(""), "? err usage: <id> <verb> [args]");
}

static void unknown_verbs_are_named_as_such(void)
{
	CHECK_STR(run("3 fly"), "3 err unknown command");
	/* Arguments that are not numbers do not turn the reply into a usage error. */
	CHECK_STR(run("3 fly away"), "3 err unknown command");
	CHECK_STR(run("3 TAP 1 2"), "3 err unknown command");
}

#if defined(CONFIG_APP_POINTER_TOUCH)

static void scroll_is_refused(void)
{
	/* A touch screen has no wheel: no action runs, whether the phone is ready or not. */
	CHECK_STR(run("1 scroll 3"), "1 err not in this pointer build");
	CHECK_STR(calls, "");
	/* The argument is still checked first. */
	check_usage("1 scroll 128", "1 err usage: scroll N (-127 to 127)");
}

#else

static void scroll_runs_within_its_range(void)
{
	CHECK_STR(run("1 scroll -127"), "1 ok");
	CHECK_STR(calls, "scroll -127; ");
	CHECK_STR(run("1 scroll 127"), "1 ok");
	check_usage("1 scroll 128", "1 err usage: scroll N (-127 to 127)");
	check_usage("1 scroll -128", "1 err usage: scroll N (-127 to 127)");
	check_usage("1 scroll", "1 err usage: scroll N (-127 to 127)");
}

#endif

static void relative_moves_run_within_their_range(void)
{
	CHECK_STR(run("2 moveby -32767 32767"), "2 ok");
	CHECK_STR(calls, "moveby -32767 32767; ");
	check_usage("2 moveby 32768 0", "2 err usage: moveby DX DY (-32767 to 32767)");
	/* A number that does not fit in a long is not clamped into the range. */
	check_usage("2 moveby 99999999999999999999 0",
		    "2 err usage: moveby DX DY (-32767 to 32767)");
	check_usage("2 moveby 1", "2 err usage: moveby DX DY (-32767 to 32767)");
}

static void text_commands_get_their_text(void)
{
	CHECK_STR(run("1 type Hello, iPhone 42!"), "1 ok");
	CHECK_STR(calls, "type [Hello, iPhone 42!]; ");
	/* Leading spaces go. Spaces inside and at the end stay. */
	CHECK_STR(run("1 type   a  b "), "1 ok");
	CHECK_STR(calls, "type [a  b ]; ");
	check_usage("1 type", "1 err usage: type TEXT");
	check_usage("1 type   ", "1 err usage: type TEXT");

	CHECK_STR(run("2 key cmd+space"), "2 ok");
	CHECK_STR(calls, "key [cmd+space]; ");
	CHECK_STR(run("2 key   return  "), "2 ok");
	CHECK_STR(calls, "key [return]; ");
	check_usage("2 key", "2 err usage: key COMBO (e.g. cmd+space, return, volup)");
	check_usage("2 key cmd space", "2 err usage: key COMBO (e.g. cmd+space, return, volup)");
}

static void failures_name_their_reason(void)
{
	CHECK_STR(run_with(-ENOTCONN, "1 click"),
		  "1 err not ready: pair the board, turn on AssistiveTouch");
	CHECK_STR(run_with(-EINVAL, "1 key nosuchkey"), "1 err bad argument");
	CHECK_STR(run_with(-EIO, "1 click"), "1 err report failed (-5)");

	type_progress = 3;
	CHECK_STR(run_with(-EIO, "1 type hello"), "1 err typed 3 of 5: report failed (-5)");
	CHECK_STR(run_with(-EINVAL, "1 type hello"), "1 err typed 3 of 5: bad argument");
	type_progress = 0;
}

static void a_short_reply_buffer_is_not_overrun(void)
{
	char line[] = "12 info";
	char small[8];

	cmd_execute(line, small, sizeof(small));
	CHECK_STR(small, "12 ok f");
}

#if defined(CONFIG_APP_POINTER_RELATIVE)

static void aiming_gestures_are_refused(void)
{
	static const char *const lines[] = {
		"1 tap 1 2",      "1 move 1 2",      "1 longpress 1 2 500",
		"1 drag 1 2 3 4", "1 flick 1 2 3 4", "1 home",
	};

	for (size_t i = 0; i < sizeof(lines) / sizeof(lines[0]); i++) {
		CHECK_STR(run(lines[i]), "1 err not in this pointer build");
		CHECK_STR(calls, "");
	}
	/* The arguments are still checked first. */
	check_usage("1 tap 1", "1 err usage: tap X Y (0-32767)");
}

#else

static void aiming_gestures_run_within_the_screen(void)
{
	CHECK_STR(run("1 tap 0 32767"), "1 ok");
	CHECK_STR(calls, "tap 0 32767; ");
	CHECK_STR(run("1 move 16384 100"), "1 ok");
	CHECK_STR(calls, "move 16384 100; ");
	CHECK_STR(run("1 flick 1 2 3 4"), "1 ok");
	CHECK_STR(calls, "flick 1 2 3 4; ");
	CHECK_STR(run("1 home"), "1 ok");
	CHECK_STR(calls, "home; ");

	check_usage("1 tap 32768 0", "1 err usage: tap X Y (0-32767)");
	check_usage("1 tap 0 -1", "1 err usage: tap X Y (0-32767)");
	check_usage("1 tap 5", "1 err usage: tap X Y (0-32767)");
	check_usage("1 tap 5 6 7", "1 err usage: tap X Y (0-32767)");
	check_usage("1 tap 5 six", "1 err usage: tap X Y (0-32767)");
	check_usage("1 tap 5 6.5", "1 err usage: tap X Y (0-32767)");
	check_usage("1 flick 1 2 3 40000", "1 err usage: flick X1 Y1 X2 Y2 (0-32767)");
}

static void timed_gestures_check_their_duration(void)
{
	CHECK_STR(run("1 longpress 10 20 1"), "1 ok");
	CHECK_STR(calls, "longpress 10 20 1; ");
	CHECK_STR(run("1 longpress 10 20 60000"), "1 ok");
	check_usage("1 longpress 10 20 0",
		    "1 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)");
	check_usage("1 longpress 10 20 60001",
		    "1 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)");
	check_usage("1 longpress 10 20",
		    "1 err usage: longpress X Y MS (X, Y 0-32767; MS 1-60000)");

	/* Without MS, the stroke length sets the time: the action gets 0. */
	CHECK_STR(run("2 drag 1 2 3 4"), "2 ok");
	CHECK_STR(calls, "drag 1 2 3 4 0; ");
	CHECK_STR(run("2 drag 1 2 3 4 10000"), "2 ok");
	CHECK_STR(calls, "drag 1 2 3 4 10000; ");
	check_usage("2 drag 1 2 3 4 10001",
		    "2 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)");
	check_usage("2 drag 1 2 3", "2 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)");
	check_usage("2 drag 1 2 3 4 5 6",
		    "2 err usage: drag X1 Y1 X2 Y2 [MS] (0-32767; MS 0-10000)");
}

#endif

int main(void)
{
	commands_without_arguments_run();
	info_reports_the_board_state();
	result_returns_an_earlier_reply();
	the_id_is_echoed_and_checked();
	unknown_verbs_are_named_as_such();
	relative_moves_run_within_their_range();
	text_commands_get_their_text();
	failures_name_their_reason();
	a_short_reply_buffer_is_not_overrun();
#if defined(CONFIG_APP_POINTER_TOUCH)
	scroll_is_refused();
#else
	scroll_runs_within_its_range();
#endif
#if defined(CONFIG_APP_POINTER_RELATIVE)
	aiming_gestures_are_refused();
	return test_result("test_cmd_rel");
#else
	aiming_gestures_run_within_the_screen();
	timed_gestures_check_their_duration();
#if defined(CONFIG_APP_POINTER_TOUCH)
	return test_result("test_cmd_touch");
#else
	return test_result("test_cmd");
#endif
#endif
}
