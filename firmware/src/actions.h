#pragma once

#include <stddef.h>
#include <stdint.h>

/*
 * Gestures built from HID reports, with the timing iOS needs. Each call
 * blocks until the gesture is done and returns 0 or a negative errno:
 * -ENOTCONN when the phone is not ready, -ENOTSUP for a gesture this
 * pointer build cannot do, or the failed report's error. A gesture that
 * fails after a press releases the button before it returns.
 *
 * Coordinates are screen fractions from 0 to HID_ABS_MAX (absolute build).
 */
int act_tap(uint16_t x, uint16_t y);
int act_move(uint16_t x, uint16_t y);
int act_move_by(int dx, int dy);
int act_press(void);
int act_release(void);
int act_click(void);
int act_drag(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2, uint32_t ms);
int act_flick(uint16_t x1, uint16_t y1, uint16_t x2, uint16_t y2);
int act_longpress(uint16_t x, uint16_t y, uint32_t ms);
int act_home(void);
int act_scroll(int amount);
int act_key(const char *combo);

/* Types ASCII text. *typed is the number of characters sent. -EINVAL at a character with no key. */
int act_type(const char *text, size_t *typed);
