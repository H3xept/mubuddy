#pragma once

/*
 * The hardware watchdog restarts the board when the command worker stops
 * feeding it: the link drops, and iOS releases every held input. The worker
 * feeds it between commands and in every pause of a gesture, so a long
 * gesture keeps it fed. Once started, the watchdog runs until the next
 * power-on or watchdog reset: a soft reset leaves it running, and the UF2
 * bootloader feeds it.
 */

/* The longest stretch without a feed. It covers the worst bounded block of the worker. */
#define WATCHDOG_TIMEOUT_MS 8000
/* The longest single sleep of a gesture pause: a longer pause feeds between its parts. */
#define WATCHDOG_FEED_MS    1000

/* Starts the watchdog. Call once, before the command worker. */
int watchdog_start(void);

/* Command worker only: the watchdog then checks exactly that thread. */
void watchdog_feed(void);
