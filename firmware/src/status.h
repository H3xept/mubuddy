#pragma once

#include <stdbool.h>
#include <stdint.h>

#include "system.h"

/*
 * The value of the status characteristic and the pairing window rule.
 * docs/protocol.md is the contract. No Zephyr header: the host tests run this file.
 */

#define STATUS_LEN     12
#define STATUS_VERSION 1

#define STATUS_FLAG_READY    0x01
#define STATUS_FLAG_BUTTON   0x02
#define STATUS_FLAG_PAIRING  0x04
#define STATUS_FLAG_ABSOLUTE 0x08

/* last_id before the first completed command. */
#define STATUS_NO_ID UINT32_MAX

/* A new bond is accepted for this long after the start, or while no bond exists. */
#define PAIR_WINDOW_MS 120000

/*
 * Packs the 12-byte little-endian status value. queued counts the commands
 * that wait, without the running one. last_id is the id of the last
 * completed command, or STATUS_NO_ID.
 */
void status_pack(const struct system_info *info, unsigned int queued, uint32_t last_id,
		 uint8_t out[STATUS_LEN]);

/* True while the board accepts a new bond. */
bool pair_window_open(int64_t uptime_ms, int bonds);
