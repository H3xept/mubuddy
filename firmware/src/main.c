#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/uuid.h>
#include <zephyr/kernel.h>
#include <zephyr/settings/settings.h>

#include "ble_link.h"
#include "cmd.h"
#include "cmd_queue.h"
#include "hid.h"
#include "serial_link.h"
#include "system.h"
#include "watchdog.h"

#define WORKER_STACK     3072
#define WORKER_PRIO      5
#define POLL_INTERVAL_MS 100
#define REPLY_MAX        160

static const struct bt_data ad[] = {
	BT_DATA_BYTES(BT_DATA_GAP_APPEARANCE, (CONFIG_BT_DEVICE_APPEARANCE >> 0) & 0xff,
		      (CONFIG_BT_DEVICE_APPEARANCE >> 8) & 0xff),
	BT_DATA_BYTES(BT_DATA_FLAGS, (BT_LE_AD_GENERAL | BT_LE_AD_NO_BREDR)),
	BT_DATA_BYTES(BT_DATA_UUID16_ALL, BT_UUID_16_ENCODE(BT_UUID_HIDS_VAL)),
};

static const struct bt_data sd[] = {
	BT_DATA(BT_DATA_NAME_COMPLETE, CONFIG_BT_DEVICE_NAME, sizeof(CONFIG_BT_DEVICE_NAME) - 1),
};

static void adv_start(struct k_work *work)
{
	ARG_UNUSED(work);
	int err = bt_le_adv_start(BT_LE_ADV_CONN_FAST_2, ad, ARRAY_SIZE(ad), sd, ARRAY_SIZE(sd));

	if (err && err != -EALREADY) {
		LINK_LOG("advertising failed %d", err);
	} else {
		LINK_LOG("advertising");
	}
}

static K_WORK_DEFINE(adv_work, adv_start);

static void connected(struct bt_conn *conn, uint8_t err)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));
	if (err) {
		LINK_LOG("connect to %s failed 0x%02x", addr, err);
		return;
	}
	LINK_LOG("connected %s", addr);
	hid_connected(conn);
	ble_link_connected(conn);
}

static void disconnected(struct bt_conn *conn, uint8_t reason)
{
	LINK_LOG("disconnected 0x%02x", reason);
	hid_disconnected(conn);
	ble_link_disconnected(conn);
}

/* The connection object is free again: advertising can restart (CONFIG_BT_MAX_CONN=1). */
static void recycled(void)
{
	k_work_submit(&adv_work);
}

static void security_changed(struct bt_conn *conn, bt_security_t level, enum bt_security_err err)
{
	ARG_UNUSED(conn);
	if (err) {
		LINK_LOG("security failed level %u err %d", level, err);
	} else {
		LINK_LOG("security level %u", level);
	}
}

BT_CONN_CB_DEFINE(conn_callbacks) = {
	.connected = connected,
	.disconnected = disconnected,
	.recycled = recycled,
	.security_changed = security_changed,
};

static void pairing_complete(struct bt_conn *conn, bool bonded)
{
	ARG_UNUSED(conn);
	LINK_LOG("paired bonded=%d", bonded);
}

static void pairing_failed(struct bt_conn *conn, enum bt_security_err reason)
{
	ARG_UNUSED(conn);
	LINK_LOG("pairing failed %d", reason);
}

static struct bt_conn_auth_info_cb auth_info = {
	.pairing_complete = pairing_complete,
	.pairing_failed = pairing_failed,
};

/* A new bond needs the pairing window; a bonded phone encrypts without pairing. */
static enum bt_security_err pairing_accept(struct bt_conn *conn,
					   const struct bt_conn_pairing_feat *const feat)
{
	ARG_UNUSED(conn);
	ARG_UNUSED(feat);
	if (system_pairing_open()) {
		return BT_SECURITY_ERR_SUCCESS;
	}
	LINK_LOG("pairing refused: the pairing window is closed");
	return BT_SECURITY_ERR_PAIR_NOT_ALLOWED;
}

static const struct bt_conn_auth_cb auth = {
	.pairing_accept = pairing_accept,
};

/* Brings up the HID service and Bluetooth, then advertises. Logs the step that fails. */
static int bluetooth_start(void)
{
	int err = hid_init();

	if (err) {
		LINK_LOG("hid init failed %d", err);
		return err;
	}
	err = bt_conn_auth_cb_register(&auth);
	if (!err) {
		err = bt_conn_auth_info_cb_register(&auth_info);
	}
	if (err) {
		LINK_LOG("auth callbacks failed %d", err);
		return err;
	}
	err = bt_enable(NULL);
	if (err) {
		LINK_LOG("bluetooth init failed %d", err);
		return err;
	}
	/* The bonds live in settings: without them, the phone cannot reconnect. */
	err = settings_load();
	if (err) {
		LINK_LOG("settings load failed %d", err);
		return err;
	}
	k_work_submit(&adv_work);
	return 0;
}

/* The only thread that sends HID reports. */
static void worker(void *a, void *b, void *c)
{
	ARG_UNUSED(a);
	ARG_UNUSED(b);
	ARG_UNUSED(c);
	static struct cmd_request request;
	static char reply[REPLY_MAX];

	for (;;) {
		bool received = cmd_queue_get(&request, POLL_INTERVAL_MS);

		watchdog_feed();
		/* Before every command too, so that a busy host cannot starve the safety work. */
		hid_poll();
		if (received) {
			cmd_execute(request.line, reply, sizeof(reply));
			cmd_queue_reply(&request, reply);
			if (IS_ENABLED(CONFIG_APP_HANG_DRILL) && hid_buttons()) {
				LINK_LOG("hang drill: the worker stops with a button held");
				k_sleep(K_FOREVER);
			}
		}
	}
}

K_THREAD_STACK_DEFINE(worker_stack, WORKER_STACK);
static struct k_thread worker_thread;

int main(void)
{
	int err = serial_link_init();

	if (err) {
		LINK_LOG("serial init failed %d", err);
		return err;
	}
	/* A start failure leaves the board usable, without the restart on a hang. */
	err = watchdog_start();
	if (err) {
		LINK_LOG("watchdog start failed %d", err);
	}
	/*
	 * The worker starts before Bluetooth: if Bluetooth fails, the host can
	 * still read the cause with info and reflash with bootloader.
	 */
	k_thread_create(&worker_thread, worker_stack, K_THREAD_STACK_SIZEOF(worker_stack), worker,
			NULL, NULL, NULL, WORKER_PRIO, 0, K_NO_WAIT);

	err = bluetooth_start();
	if (err) {
		return err;
	}
	LINK_LOG("ready ptr=%s", hid_pointer_absolute() ? "abs" : "rel");
	return 0;
}
