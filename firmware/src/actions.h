#pragma once

#include <stddef.h>
#include <stdint.h>

/* The longest hold of act_longpress() and the longest stroke of act_drag(). */
#define ACT_LONGPRESS_MAX_MS 60000
#define ACT_DRAG_MAX_MS      10000

/*
 * Gestures built from HID reports, with the timing iOS needs. Each call
 * blocks until the gesture is done and returns 0 or a negative errno:
 * -ENOTCONN when the phone is not ready, or the failed report's error.
 * A gesture that fails after a press releases the button before it returns.
 * Call them from the command worker only.
 */
int act_press(void);
int act_release(void);
int act_click(void);
#if !defined(CONFIG_APP_POINTER_TOUCH)
/* Wheel steps from -127 to 127. The touch build has no wheel. */
int act_scroll(int8_t amount);
#endif
/* Aiming builds: units of the 0 to HID_ABS_MAX range, clamped to the screen. Relative: counts. */
int act_move_by(int dx, int dy);

/* A combo such as "cmd+space" or "volup" (see keys.h). -EINVAL when it does not parse. */
int act_key(const char *combo);

/*
 * Types ASCII text and stops at the first failure. *typed is the number of
 * characters sent. -EINVAL at a character that has no key.
 */
int act_type(const char *text, size_t *typed);

#if !defined(CONFIG_APP_POINTER_RELATIVE)
/*
 * Gestures that aim: the absolute mouse and the touch screen do them. Coordinates are
 * fractions from 0 to HID_ABS_MAX of the screen as shown on the absolute mouse, and of the
 * phone's natural orientation on the touch screen.
 */
int act_tap(uint16_t x, uint16_t y);
int act_move(uint16_t x, uint16_t y);
/* ms from 1 to ACT_LONGPRESS_MAX_MS. */
int act_longpress(uint16_t x, uint16_t y, uint32_t ms);
/* The stroke takes ms, up to ACT_DRAG_MAX_MS. With ms = 0 its length sets the time. */
int act_drag(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2, uint32_t ms);
int act_flick(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2);
/* Swipes up from the home bar: the bottom edge, of the natural orientation on the touch build. */
int act_home(void);
#endif
