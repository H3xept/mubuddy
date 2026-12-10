#include "actions.h"

#include <errno.h>
#include <stdlib.h>
#include <zephyr/kernel.h>

#include "hid.h"
#include "keys.h"
#include "watchdog.h"

/* Timing from upstream ESP32 iPhone Agent, measured on iPhones and iPads. */
#define SETTLE_MS     60 /* move -> press: iOS ignores X/Y in a report that changes a button */
#define CLICK_HOLD_MS 60
#define PRESS_MS      30   /* press -> first drag step: more than one connection interval (15 ms) */
#define LIFT_MS       20   /* last flick step -> lift: with STEP_MS, more than one interval */
#define STEP_MS       8    /* one report per step while gliding */
#define GLIDE_STEP    245  /* of 32767 per step: a list scrolls as far as it is dragged */
#define FLICK_STEP    2000 /* a fast stroke for system gestures (Home) */
#define MAX_REPORTS   250  /* the most reports in one glide: about 2 s at STEP_MS */
#define STILL_DELTA   16   /* about one pixel: rest moves before a lift stop inertia */
#define STILL_REPORTS 4
#define STILL_MS      30
#define KEY_MS        8
#define COMBO_HOLD_MS 30

#define TRY(expr)                                                                                  \
	do {                                                                                       \
		int _err = (expr);                                                                 \
		if (_err) {                                                                        \
			return _err;                                                               \
		}                                                                                  \
	} while (0)

/* Inside a gesture that pressed the button: release it, then fail. */
#define TRY_PRESSED(expr)                                                                          \
	do {                                                                                       \
		int _err = (expr);                                                                 \
		if (_err) {                                                                        \
			(void)hid_mouse_buttons(0);                                                \
			return _err;                                                               \
		}                                                                                  \
	} while (0)

static int ready(void)
{
	return hid_ready() ? 0 : -ENOTCONN;
}

/* Every pause of a gesture: a hold of up to a minute keeps the watchdog fed. */
static void wait_ms(uint32_t ms)
{
	do {
		uint32_t part = MIN(ms, WATCHDOG_FEED_MS);

		watchdog_feed();
		k_msleep(part);
		ms -= part;
	} while (ms);
}

int act_press(void)
{
	TRY(ready());
	return hid_mouse_buttons(HID_BUTTON_LEFT);
}

int act_release(void)
{
	TRY(ready());
	return hid_mouse_buttons(0);
}

int act_click(void)
{
	TRY(ready());
	TRY(hid_mouse_buttons(HID_BUTTON_LEFT));
	wait_ms(CLICK_HOLD_MS);
	return hid_mouse_buttons(0);
}

#if !defined(CONFIG_APP_POINTER_TOUCH)
int act_scroll(int8_t amount)
{
	TRY(ready());
	return hid_mouse_wheel(amount);
}
#endif

int act_key(const char *combo)
{
	uint8_t modifiers, usage;
	uint16_t consumer;

	TRY(keys_parse_combo(combo, &modifiers, &usage, &consumer));
	TRY(ready());
	if (consumer) {
		TRY(hid_consumer(consumer));
		wait_ms(COMBO_HOLD_MS);
		return hid_consumer(0);
	}
	TRY(hid_keyboard(modifiers, usage));
	wait_ms(COMBO_HOLD_MS);
	return hid_keyboard(0, 0);
}

int act_type(const char *text, size_t *typed)
{
	*typed = 0;
	TRY(ready());
	for (const char *c = text; *c; c++) {
		uint8_t modifiers, usage;

		if (!keys_from_ascii(*c, &modifiers, &usage)) {
			return -EINVAL;
		}
		TRY(hid_keyboard(modifiers, usage));
		wait_ms(KEY_MS);
		TRY(hid_keyboard(0, 0));
		wait_ms(KEY_MS);
		(*typed)++;
	}
	return 0;
}

#if defined(CONFIG_APP_POINTER_RELATIVE)

int act_move_by(int dx, int dy)
{
	TRY(ready());
	while (dx || dy) {
		int sx = CLAMP(dx, -127, 127);
		int sy = CLAMP(dy, -127, 127);

		TRY(hid_mouse_move((int8_t)sx, (int8_t)sy));
		dx -= sx;
		dy -= sy;
		wait_ms(STEP_MS);
	}
	return 0;
}

#else /* absolute pointer or touch screen */

static uint16_t cur_x, cur_y;

static int jump(uint16_t x, uint16_t y)
{
	TRY(hid_mouse_move_to(x, y));
	cur_x = x;
	cur_y = y;
	return 0;
}

/* Moves to (x, y) in n evenly spaced reports, one every step_ms. */
static int glide_reports(uint16_t x, uint16_t y, int n, uint32_t step_ms)
{
	int x0 = cur_x, y0 = cur_y;
	int dx = x - x0, dy = y - y0;

	for (int i = 1; i <= n; i++) {
		TRY(jump(x0 + dx * i / n, y0 + dy * i / n));
		wait_ms(step_ms);
	}
	return 0;
}

static int glide(uint16_t x, uint16_t y, int step)
{
	int dist = MAX(abs(x - cur_x), abs(y - cur_y));

	return glide_reports(x, y, MIN(dist / step + 1, MAX_REPORTS), STEP_MS);
}

/* Small still moves before a lift, so a dragged list stops where it is. */
static int rest_still(void)
{
	uint16_t base = cur_y;
	uint16_t off = MIN(base + STILL_DELTA, HID_ABS_MAX);

	for (int i = 0; i < STILL_REPORTS; i++) {
		TRY(jump(cur_x, (i % 2 == 0) ? off : base));
		wait_ms(STILL_MS);
	}
	return 0;
}

static int point(uint16_t x, uint16_t y)
{
	TRY(jump(x, y));
	wait_ms(SETTLE_MS);
	return 0;
}

int act_move(uint16_t x, uint16_t y)
{
	TRY(ready());
	if (hid_buttons()) {
		return glide(x, y, GLIDE_STEP);
	}
	return point(x, y);
}

int act_move_by(int dx, int dy)
{
	return act_move(CLAMP(cur_x + dx, 0, HID_ABS_MAX), CLAMP(cur_y + dy, 0, HID_ABS_MAX));
}

int act_tap(uint16_t x, uint16_t y)
{
	TRY(ready());
	TRY(point(x, y));
	TRY(hid_mouse_buttons(HID_BUTTON_LEFT));
	wait_ms(CLICK_HOLD_MS);
	return hid_mouse_buttons(0);
}

int act_longpress(uint16_t x, uint16_t y, uint32_t ms)
{
	TRY(ready());
	TRY(point(x, y));
	TRY(hid_mouse_buttons(HID_BUTTON_LEFT));
	wait_ms(ms);
	return hid_mouse_buttons(0);
}

int act_drag(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2, uint32_t ms)
{
	TRY(ready());
	TRY(point(x1, y1));
	TRY(hid_mouse_buttons(HID_BUTTON_LEFT));
	/* The press travels alone: in a connection event with the first step, iOS once saw a
	 * second press at that step.
	 */
	wait_ms(PRESS_MS);
	if (ms) {
		/* A stroke longer than MAX_REPORTS steps keeps its duration: the steps spread out.
		 */
		uint32_t step_ms = MAX(STEP_MS, DIV_ROUND_UP(ms, MAX_REPORTS));

		TRY_PRESSED(glide_reports(x2, y2, MAX(ms / step_ms, 1), step_ms));
	} else {
		TRY_PRESSED(glide(x2, y2, GLIDE_STEP));
	}
	TRY_PRESSED(rest_still());
	return hid_mouse_buttons(0);
}

/* The press, a fast stroke from where the pointer is to (x, y), and the lift. */
static int flick_to(uint16_t x, uint16_t y)
{
	TRY(hid_mouse_buttons(HID_BUTTON_LEFT));
	/* As in a drag, the press travels alone. */
	wait_ms(PRESS_MS);
	TRY_PRESSED(glide(x, y, FLICK_STEP));
	/* The lift travels alone too. It came STEP_MS after the last step, so both could share a
	 * connection event, and after 1 of 7 Home swipes iOS kept the touch down where the stroke
	 * ended. The pause stays short: a lingering stroke opens the App Switcher.
	 */
	wait_ms(LIFT_MS);
	return hid_mouse_buttons(0);
}

int act_flick(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2)
{
	TRY(ready());
	TRY(point(x1, y1));
	return flick_to(x2, y2);
}

int act_home(void)
{
	const uint16_t mid = HID_ABS_MAX / 2;

	TRY(ready());
	/* Park on the home bar, then down into the edge, as upstream does: a press
	 * parked just above the edge did not always start the swipe.
	 */
	TRY(point(mid, HID_ABS_MAX * 995 / 1000));
	TRY(point(mid, HID_ABS_MAX));
	return flick_to(mid, HID_ABS_MAX * 15 / 100);
}

#endif
