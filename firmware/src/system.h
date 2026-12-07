#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * Board state and control behind the info, unpair, and bootloader commands.
 * Call these from the command worker only.
 */
struct system_info {
	const char *fw_version;
	bool pointer_absolute;
	/* The phone is connected, encrypted, and subscribed to the mouse report. */
	bool ready;
	uint8_t buttons;
	int bonds;
	int64_t uptime_ms;
};

void system_info_get(struct system_info *info);

/* Deletes every bond and disconnects the phone. */
int system_unpair(void);

/*
 * Releases every input, then restarts the board into its UF2 bootloader.
 * Returns at once: the restart follows after the reply had time to go out.
 */
int system_bootloader(void);
