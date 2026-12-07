#pragma once

struct bt_conn;

/*
 * The Bluetooth LE command service: the cmd, reply, and status
 * characteristics of docs/protocol.md. The service is static, so it needs no
 * registration, and its handles come before those of the HID service.
 *
 * Each command line written to cmd goes into the command queue (cmd_queue.h)
 * with a reply function that notifies reply. The status value goes out every
 * second while the central subscribes to it.
 */

/* Connection events from the Bluetooth callbacks. */
void ble_link_connected(struct bt_conn *conn);
void ble_link_disconnected(struct bt_conn *conn);
