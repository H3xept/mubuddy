#include "system.h"

#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/reboot.h>
#include <app_version.h>
#include <hal/nrf_power.h>

#include "hid.h"
#include "status.h"

/* The Adafruit nRF52 bootloader stays in UF2 mode when it finds this value in GPREGRET. */
#define UF2_RESET_MAGIC 0x57
/* Lets the command's reply reach the host before the restart. */
#define RESTART_DELAY   K_MSEC(250)

static void count_bond(const struct bt_bond_info *info, void *user_data)
{
	ARG_UNUSED(info);
	(*(int *)user_data)++;
}

static int bond_count(void)
{
	int bonds = 0;

	bt_foreach_bond(BT_ID_DEFAULT, count_bond, &bonds);
	return bonds;
}

void system_info_get(struct system_info *info)
{
	info->fw_version = APP_VERSION_STRING;
	info->pointer = hid_pointer_name();
	info->pointer_absolute = hid_pointer_absolute();
	info->ready = hid_ready();
	info->buttons = hid_buttons();
	info->bonds = bond_count();
	info->uptime_ms = k_uptime_get();
	info->pairing = pair_window_open(info->uptime_ms, info->bonds);
}

bool system_pairing_open(void)
{
	return pair_window_open(k_uptime_get(), bond_count());
}

int system_unpair(void)
{
	return bt_unpair(BT_ID_DEFAULT, NULL);
}

static void restart_to_bootloader(struct k_work *work)
{
	ARG_UNUSED(work);
	nrf_power_gpregret_set(NRF_POWER, 0, UF2_RESET_MAGIC);
	sys_reboot(SYS_REBOOT_COLD);
}

static K_WORK_DELAYABLE_DEFINE(bootloader_work, restart_to_bootloader);

int system_bootloader(void)
{
	/* Without this, the phone holds a pressed button until the link times out. */
	(void)hid_release_all();
	k_work_schedule(&bootloader_work, RESTART_DELAY);
	return 0;
}
