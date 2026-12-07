#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/uuid.h>
#include <zephyr/kernel.h>
#include <zephyr/settings/settings.h>
#include <zephyr/sys/printk.h>

#include "cmd.h"
#include "hid.h"
#include "serial_link.h"

#define WORKER_STACK  3072
#define WORKER_PRIO   5
#define POLL_INTERVAL K_MSEC(100)
#define REPLY_MAX     160

K_MSGQ_DEFINE(cmd_queue, sizeof(struct serial_line), 4, 4);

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
		printk("log advertising failed %d\n", err);
	} else {
		printk("log advertising\n");
	}
}

static K_WORK_DEFINE(adv_work, adv_start);

static void connected(struct bt_conn *conn, uint8_t err)
{
	char addr[BT_ADDR_LE_STR_LEN];

	bt_addr_le_to_str(bt_conn_get_dst(conn), addr, sizeof(addr));
	if (err) {
		printk("log connect to %s failed 0x%02x\n", addr, err);
		return;
	}
	printk("log connected %s\n", addr);
	hid_connected(conn);
}

static void disconnected(struct bt_conn *conn, uint8_t reason)
{
	printk("log disconnected 0x%02x\n", reason);
	hid_disconnected(conn);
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
		printk("log security failed level %u err %d\n", level, err);
	} else {
		printk("log security level %u\n", level);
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
	printk("log paired bonded=%d\n", bonded);
}

static void pairing_failed(struct bt_conn *conn, enum bt_security_err reason)
{
	ARG_UNUSED(conn);
	printk("log pairing failed %d\n", reason);
}

static struct bt_conn_auth_info_cb auth_info = {
	.pairing_complete = pairing_complete,
	.pairing_failed = pairing_failed,
};

/* The only thread that sends HID reports. */
static void worker(void *a, void *b, void *c)
{
	ARG_UNUSED(a);
	ARG_UNUSED(b);
	ARG_UNUSED(c);
	static struct serial_line line;
	static char reply[REPLY_MAX];

	for (;;) {
		if (k_msgq_get(&cmd_queue, &line, POLL_INTERVAL) == 0) {
			cmd_execute(line.text, reply, sizeof(reply));
			printk("%s\n", reply);
		} else {
			hid_poll();
		}
	}
}

K_THREAD_STACK_DEFINE(worker_stack, WORKER_STACK);
static struct k_thread worker_thread;

int main(void)
{
	int err;

	err = hid_init();
	if (err) {
		printk("log hid init failed %d\n", err);
		return 0;
	}
	err = bt_conn_auth_info_cb_register(&auth_info);
	if (err) {
		printk("log auth callbacks failed %d\n", err);
		return 0;
	}
	err = bt_enable(NULL);
	if (err) {
		printk("log bluetooth init failed %d\n", err);
		return 0;
	}
	settings_load();

	err = serial_link_init(&cmd_queue);
	if (err) {
		printk("log serial init failed %d\n", err);
		return 0;
	}
	k_thread_create(&worker_thread, worker_stack, K_THREAD_STACK_SIZEOF(worker_stack),
			worker, NULL, NULL, NULL, WORKER_PRIO, 0, K_NO_WAIT);
	k_thread_name_set(&worker_thread, "cmd");

	k_work_submit(&adv_work);
	printk("log ready ptr=%s\n", hid_pointer_absolute() ? "abs" : "rel");
	return 0;
}
