/*
 * The gestures, against a fake HID layer that records every report the phone
 * would get and can make one report fail. The fake clock counts the sleeps.
 */
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>

#include <zephyr/kernel.h>

#include "actions.h"
#include "hid.h"
#include "test.h"
#include "watchdog.h"

enum kind {
	MOVE,
	BUTTONS,
	WHEEL,
	KEYBOARD,
	CONSUMER,
};

struct report {
	enum kind kind;
	int a, b;
	int64_t at_ms;
};

/* The reports that reached the phone, in order. */
static struct report reports[1024];
static int report_count;
/* The report that failed, if fail_at hit. */
static struct report failed;
static bool phone_ready;
static uint8_t phone_buttons;
/* The 1-based number of the report that fails with -EIO. 0: none fails. */
static int fail_at;
static int attempts;
static int64_t now_ms;
/* The fake clock at the last watchdog feed, and the longest time between two feeds. */
static int64_t fed_at_ms;
static int64_t longest_unfed_ms;

static void reset(void)
{
	report_count = 0;
	failed = (struct report){0};
	phone_ready = true;
	phone_buttons = 0;
	fail_at = 0;
	attempts = 0;
	now_ms = 0;
	/* The worker feeds the watchdog right before it runs a command. */
	fed_at_ms = 0;
	longest_unfed_ms = 0;
}

int32_t k_msleep(int32_t ms)
{
	now_ms += ms;
	return 0;
}

void watchdog_feed(void)
{
	longest_unfed_ms = MAX(longest_unfed_ms, now_ms - fed_at_ms);
	fed_at_ms = now_ms;
}

static int send(enum kind kind, int a, int b)
{
	struct report r = {kind, a, b, now_ms};

	if (++attempts == fail_at) {
		failed = r;
		return -EIO;
	}
	reports[report_count++] = r;
	return 0;
}

bool hid_ready(void)
{
	return phone_ready;
}

uint8_t hid_buttons(void)
{
	return phone_buttons;
}

int hid_mouse_buttons(uint8_t buttons)
{
	int err = send(BUTTONS, buttons, 0);

	if (!err) {
		phone_buttons = buttons;
	}
	return err;
}

#if !defined(CONFIG_APP_POINTER_TOUCH)
int hid_mouse_wheel(int8_t wheel)
{
	return send(WHEEL, wheel, 0);
}
#endif

int hid_keyboard(uint8_t modifiers, uint8_t usage)
{
	return send(KEYBOARD, modifiers, usage);
}

int hid_consumer(uint16_t usage)
{
	return send(CONSUMER, usage, 0);
}

static void check_report(int index, enum kind kind, int a, int b)
{
	CHECK(index < report_count);
	if (index < report_count) {
		CHECK_INT(reports[index].kind, kind);
		CHECK_INT(reports[index].a, a);
		CHECK_INT(reports[index].b, b);
	}
}

static void keys_are_pressed_and_released(void)
{
	size_t typed;

	reset();
	CHECK_INT(act_key("cmd+space"), 0);
	CHECK_INT(report_count, 2);
	check_report(0, KEYBOARD, 0x08, 0x2C);
	check_report(1, KEYBOARD, 0, 0);

	reset();
	CHECK_INT(act_key("volup"), 0);
	CHECK_INT(report_count, 2);
	check_report(0, CONSUMER, 0x00E9, 0);
	check_report(1, CONSUMER, 0, 0);

	reset();
	CHECK_INT(act_type("aB", &typed), 0);
	CHECK_INT(typed, 2);
	CHECK_INT(report_count, 4);
	check_report(0, KEYBOARD, 0, 0x04);
	check_report(1, KEYBOARD, 0, 0);
	check_report(2, KEYBOARD, 0x02, 0x05);
	check_report(3, KEYBOARD, 0, 0);
}

static void bad_input_sends_nothing(void)
{
	reset();
	CHECK_INT(act_key("cmd+nosuchkey"), -EINVAL);
	CHECK_INT(report_count, 0);
}

static void typing_stops_at_a_character_without_a_key(void)
{
	size_t typed;

	reset();
	CHECK_INT(act_type("ab\x01z", &typed), -EINVAL);
	CHECK_INT(typed, 2);
	/* The two typed keys are up again. */
	CHECK_INT(report_count, 4);
	check_report(3, KEYBOARD, 0, 0);
}

static void typing_reports_how_far_it_got(void)
{
	size_t typed;

	reset();
	fail_at = 5;
	CHECK_INT(act_type("abc", &typed), -EIO);
	CHECK_INT(typed, 2);
}

static void a_phone_that_is_not_ready_gets_nothing(void)
{
	size_t typed;

	reset();
	phone_ready = false;
	CHECK_INT(act_press(), -ENOTCONN);
	CHECK_INT(act_release(), -ENOTCONN);
	CHECK_INT(act_click(), -ENOTCONN);
#if !defined(CONFIG_APP_POINTER_TOUCH)
	CHECK_INT(act_scroll(3), -ENOTCONN);
#endif
	CHECK_INT(act_move_by(10, 10), -ENOTCONN);
	CHECK_INT(act_key("return"), -ENOTCONN);
	CHECK_INT(act_type("a", &typed), -ENOTCONN);
#if !defined(CONFIG_APP_POINTER_RELATIVE)
	CHECK_INT(act_tap(1, 2), -ENOTCONN);
	CHECK_INT(act_move(1, 2), -ENOTCONN);
	CHECK_INT(act_longpress(1, 2, 500), -ENOTCONN);
	CHECK_INT(act_drag(1, 2, 3, 4, 0), -ENOTCONN);
	CHECK_INT(act_flick(1, 2, 3, 4), -ENOTCONN);
	CHECK_INT(act_home(), -ENOTCONN);
#endif
	CHECK_INT(report_count, 0);
}

#if defined(CONFIG_APP_POINTER_RELATIVE)

int hid_mouse_move(int8_t dx, int8_t dy)
{
	return send(MOVE, dx, dy);
}

/* A relative report holds -127 to 127 per axis: a longer move is a series of reports. */
static void a_long_relative_move_is_split(void)
{
	int sum_x = 0, sum_y = 0;

	reset();
	CHECK_INT(act_move_by(300, -10), 0);
	CHECK(report_count >= 3);
	for (int i = 0; i < report_count; i++) {
		CHECK_INT(reports[i].kind, MOVE);
		CHECK(reports[i].a >= -127 && reports[i].a <= 127);
		sum_x += reports[i].a;
		sum_y += reports[i].b;
	}
	CHECK_INT(sum_x, 300);
	CHECK_INT(sum_y, -10);
}

int main(void)
{
	keys_are_pressed_and_released();
	bad_input_sends_nothing();
	typing_stops_at_a_character_without_a_key();
	typing_reports_how_far_it_got();
	a_phone_that_is_not_ready_gets_nothing();
	a_long_relative_move_is_split();
	return test_result("test_actions_rel");
}

#else

int hid_mouse_move_to(uint16_t x, uint16_t y)
{
	return send(MOVE, x, y);
}

static void a_tap_moves_then_presses_then_releases(void)
{
	reset();
	CHECK_INT(act_tap(1000, 2000), 0);
	CHECK_INT(report_count, 3);
	check_report(0, MOVE, 1000, 2000);
	check_report(1, BUTTONS, HID_BUTTON_LEFT, 0);
	check_report(2, BUTTONS, 0, 0);
	/* iOS ignores the position in a report that changes a button: the move comes earlier. */
	CHECK(reports[1].at_ms > reports[0].at_ms);
}

static const struct report *first_of(enum kind kind, int a)
{
	for (int i = 0; i < report_count; i++) {
		if (reports[i].kind == kind && reports[i].a == a) {
			return &reports[i];
		}
	}
	return NULL;
}

/* The time from the press to the lift of one drag with the given MS. */
static int64_t drag_hold_ms(uint32_t ms)
{
	reset();
	CHECK_INT(act_drag(1000, 1000, 30000, 30000, ms), 0);
	const struct report *press = first_of(BUTTONS, HID_BUTTON_LEFT);
	const struct report *lift = &reports[report_count - 1];

	CHECK(press != NULL);
	check_report(report_count - 1, BUTTONS, 0, 0);
	/* The last position before the lift is the target. */
	check_report(report_count - 2, MOVE, 30000, 30000);
	return press ? lift->at_ms - press->at_ms : -1;
}

static void a_drag_takes_the_time_it_was_given(void)
{
	/* The stroke takes MS. The press hold and the rest before the lift add a fixed 150 ms. */
	for (uint32_t ms = 400; ms <= ACT_DRAG_MAX_MS; ms += 800) {
		int64_t hold = drag_hold_ms(ms);

		CHECK(hold >= ms && hold <= ms + 200);
	}
}

static void a_drag_sends_its_press_alone(void)
{
	/* The phone gets each report in a connection event of up to 15 ms. */
	reset();
	CHECK_INT(act_drag(1000, 1000, 30000, 30000, 400), 0);
	const struct report *press = first_of(BUTTONS, HID_BUTTON_LEFT);

	CHECK(press != NULL && press + 1 < &reports[report_count]);
	if (press) {
		CHECK(press[1].kind == MOVE);
		CHECK(press[1].at_ms - press->at_ms > 15);
	}
}

/* A flick's press and lift each have more than a connection event to themselves. */
static void check_press_and_lift_travel_alone(void)
{
	const struct report *press = first_of(BUTTONS, HID_BUTTON_LEFT);
	const struct report *lift = &reports[report_count - 1];

	CHECK(press != NULL && press + 1 < lift);
	if (press == NULL || press + 1 >= lift) {
		return;
	}
	check_report(report_count - 1, BUTTONS, 0, 0);
	CHECK(press[1].kind == MOVE);
	CHECK(press[1].at_ms - press->at_ms > 15);
	CHECK(lift[-1].kind == MOVE);
	CHECK(lift->at_ms - lift[-1].at_ms > 15);
}

static void a_flick_and_a_home_send_press_and_lift_alone(void)
{
	reset();
	CHECK_INT(act_flick(1000, 30000, 1000, 2000), 0);
	check_press_and_lift_travel_alone();

	reset();
	CHECK_INT(act_home(), 0);
	check_press_and_lift_travel_alone();
}

static void a_move_by_stays_on_the_screen(void)
{
	reset();
	CHECK_INT(act_move(32000, 100), 0);
	CHECK_INT(act_move_by(5000, -5000), 0);
	check_report(report_count - 1, MOVE, HID_ABS_MAX, 0);
}

static int run_drag(void)
{
	return act_drag(1000, 1000, 30000, 30000, 400);
}

static int run_flick(void)
{
	return act_flick(1000, 30000, 1000, 2000);
}

static int run_tap(void)
{
	return act_tap(1000, 2000);
}

static int run_longpress(void)
{
	return act_longpress(1000, 2000, 800);
}

/*
 * Whichever report of a gesture fails, the gesture reports the error and
 * does not leave the button down: either the phone saw the button go up, or
 * the failed report was that release (hid_poll() retries it on the board).
 */
static void no_failure_leaves_the_button_down(void)
{
	static int (*const gestures[])(void) = {run_tap,   run_longpress, run_drag,
						run_flick, act_home,      act_click};

	for (size_t g = 0; g < sizeof(gestures) / sizeof(gestures[0]); g++) {
		for (int n = 1;; n++) {
			reset();
			fail_at = n;
			int err = gestures[g]();

			if (attempts < n) {
				/* The gesture has fewer than n reports: every one was tried. */
				CHECK_INT(err, 0);
				break;
			}
			CHECK_INT(err, -EIO);
			CHECK(phone_buttons == 0 || (failed.kind == BUTTONS && failed.a == 0));
		}
	}
}

static int run_longest_longpress(void)
{
	return act_longpress(1000, 2000, ACT_LONGPRESS_MAX_MS);
}

static int run_longest_drag(void)
{
	return act_drag(1000, 1000, 30000, 30000, ACT_DRAG_MAX_MS);
}

/* A gesture longer than the watchdog timeout must not restart the board in its middle. */
static void long_gestures_keep_the_watchdog_fed(void)
{
	static int (*const gestures[])(void) = {run_longest_longpress, run_longest_drag};

	for (size_t g = 0; g < sizeof(gestures) / sizeof(gestures[0]); g++) {
		reset();
		CHECK_INT(gestures[g](), 0);
		/* The gesture outlasts the timeout, so only feeds inside it keep the board up. */
		CHECK(now_ms > WATCHDOG_TIMEOUT_MS);
		CHECK(MAX(longest_unfed_ms, now_ms - fed_at_ms) < WATCHDOG_TIMEOUT_MS);
	}
}

int main(void)
{
	keys_are_pressed_and_released();
	bad_input_sends_nothing();
	typing_stops_at_a_character_without_a_key();
	typing_reports_how_far_it_got();
	a_phone_that_is_not_ready_gets_nothing();
	a_tap_moves_then_presses_then_releases();
	a_drag_takes_the_time_it_was_given();
	a_drag_sends_its_press_alone();
	a_flick_and_a_home_send_press_and_lift_alone();
	a_move_by_stays_on_the_screen();
	no_failure_leaves_the_button_down();
	long_gestures_keep_the_watchdog_fed();
#if defined(CONFIG_APP_POINTER_TOUCH)
	return test_result("test_actions_touch");
#else
	return test_result("test_actions");
#endif
}

#endif
