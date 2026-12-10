#pragma once

#include <stdbool.h>
#include <stdint.h>

struct bt_conn;

/* Absolute pointer range on both axes: a screen fraction times 32767. */
#define HID_ABS_MAX 32767

#define HID_BUTTON_LEFT 0x01

/* Registers the HID service. Call before bt_enable(). */
int hid_init(void);

/* Connection events from the Bluetooth callbacks. */
void hid_connected(struct bt_conn *conn);
void hid_disconnected(struct bt_conn *conn);

/* The phone is connected, encrypted, and subscribed to the pointer report. */
bool hid_ready(void);
/* The pointer aims: the absolute mouse and the touch screen do, the relative mouse does not. */
bool hid_pointer_absolute(void);
/* The pointer report of this build: "abs", "rel" or "touch", as `info` names it. */
const char *hid_pointer_name(void);

/*
 * The mouse buttons that the phone holds down, as far as the board knows.
 * Any thread: the worker writes this one byte, and a reader on another thread
 * (the status characteristic) can see a value that is one report old.
 */
uint8_t hid_buttons(void);

/*
 * Everything below belongs to one thread, the command worker: the HIDS
 * library is not thread safe, and the report state has no lock.
 */

/*
 * Report senders. Each returns 0 once the report is queued in the Bluetooth
 * stack, or a negative errno. A press that fails leaves the button state as
 * it was. A release that fails is retried by hid_poll().
 */
#if defined(CONFIG_APP_POINTER_RELATIVE)
int hid_mouse_move(int8_t dx, int8_t dy);
#else
int hid_mouse_move_to(uint16_t x, uint16_t y);
#endif
int hid_mouse_buttons(uint8_t buttons);
#if !defined(CONFIG_APP_POINTER_TOUCH)
/* A touch screen has no wheel. */
int hid_mouse_wheel(int8_t wheel);
#endif
int hid_keyboard(uint8_t modifiers, uint8_t usage);
int hid_consumer(uint16_t usage);

/* Releases every button and key. */
int hid_release_all(void);

/*
 * Safety work. Call it before every command and at least every 100 ms: it
 * forgets held inputs after a disconnect, retries a release that failed, and
 * releases a mouse button that was held for 5 s with no mouse report.
 */
void hid_poll(void);
