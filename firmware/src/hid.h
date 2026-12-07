#pragma once

#include <stdbool.h>
#include <stdint.h>
#include <zephyr/bluetooth/conn.h>

/* Absolute pointer range on both axes: a screen fraction times 32767. */
#define HID_ABS_MAX 32767

#define HID_BUTTON_LEFT 0x01

/* Registers the HID service. Call before bt_enable(). */
int hid_init(void);

/* Connection events from the Bluetooth callbacks. */
void hid_connected(struct bt_conn *conn);
void hid_disconnected(struct bt_conn *conn);

/* The phone is connected, encrypted, and subscribed to the mouse report. */
bool hid_ready(void);
bool hid_pointer_absolute(void);
uint8_t hid_buttons(void);

/*
 * Report senders. Call them from one thread only (the command worker): the
 * HIDS library is not thread safe. Each returns 0 once the report is queued
 * in the Bluetooth stack, or a negative errno.
 */
#if defined(CONFIG_APP_POINTER_RELATIVE)
int hid_mouse_move(int8_t dx, int8_t dy);
#else
int hid_mouse_move_to(uint16_t x, uint16_t y);
#endif
int hid_mouse_buttons(uint8_t buttons);
int hid_mouse_wheel(int8_t wheel);
int hid_keyboard(uint8_t modifiers, uint8_t usage);
int hid_consumer(uint16_t usage);

/* Releases every button and key. A failed release is retried by hid_poll(). */
int hid_release_all(void);

/*
 * Periodic safety work, called by the worker when idle: retries a pending
 * release, and releases a mouse button that was held for 5 s with no report.
 */
void hid_poll(void);
