#include "watchdog.h"

#include <errno.h>
#include <zephyr/device.h>
#include <zephyr/drivers/watchdog.h>

static const struct device *const wdt = DEVICE_DT_GET(DT_NODELABEL(wdt0));
static int channel;

int watchdog_start(void)
{
	const struct wdt_timeout_cfg cfg = {
		.window.max = WATCHDOG_TIMEOUT_MS,
		.flags = WDT_FLAG_RESET_SOC,
	};

	if (!device_is_ready(wdt)) {
		return -ENODEV;
	}
	int ch = wdt_install_timeout(wdt, &cfg);

	if (ch < 0) {
		return ch;
	}
	channel = ch;
	/* It keeps counting while the CPU sleeps: a worker that blocks forever is a hang too. */
	return wdt_setup(wdt, WDT_OPT_PAUSE_HALTED_BY_DBG);
}

void watchdog_feed(void)
{
	/* Before watchdog_start() succeeds, the driver refuses the feed: nothing to feed. */
	(void)wdt_feed(wdt, channel);
}
