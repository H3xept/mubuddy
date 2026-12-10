#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * Board state and control behind the info, unpair, and bootloader commands,
 * and the status characteristic.
 */
struct system_info {
	const char *fw_version;
	/* "abs", "rel" or "touch": the pointer report of this build. */
	const char *pointer;
	/* The pointer aims: abs or touch. */
	bool pointer_absolute;
	/* The phone is connected, encrypted, and subscribed to the pointer report. */
	bool ready;
	uint8_t buttons;
	int bonds;
	/* The pairing window is open: the board accepts a new bond. */
	bool pairing;
	int64_t uptime_ms;
};

/* Any thread. */
void system_info_get(struct system_info *info);

/* True while the board accepts a new bond. Any thread. */
bool system_pairing_open(void);

/* The calls below belong to the command worker. */

/* Deletes every bond and disconnects the phone. */
int system_unpair(void);

/*
 * Releases every input, then restarts the board into its UF2 bootloader.
 * Returns at once: the restart follows after the reply had time to go out.
 */
int system_bootloader(void);
