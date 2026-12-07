#include "ble_link.h"

#include <errno.h>
#include <string.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/bluetooth/gatt.h>
#include <zephyr/bluetooth/uuid.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/atomic.h>

#include "cmd_queue.h"
#include "serial_link.h"
#include "status.h"
#include "system.h"

/* A notification that finds no free buffer is retried for this long. */
#define SEND_RETRY_MS  1000
#define STATUS_PERIOD  K_SECONDS(1)
/* An ATT notification carries at most ATT MTU - 3 bytes, and the ATT MTU is at most this. */
#define NOTIFY_MAX     (CONFIG_BT_L2CAP_TX_MTU - 3)
#define ATT_NOTIFY_HDR 3

/* B91C000n-1CA7-49CB-B10F-76D99E92D7D7 */
#define CMD_SVC_UUID(n) BT_UUID_128_ENCODE(0xB91C0000 + (n), 0x1CA7, 0x49CB, 0xB10F, 0x76D99E92D7D7)

static const struct bt_uuid_128 svc_uuid = BT_UUID_INIT_128(CMD_SVC_UUID(1));
static const struct bt_uuid_128 cmd_uuid = BT_UUID_INIT_128(CMD_SVC_UUID(2));
static const struct bt_uuid_128 reply_uuid = BT_UUID_INIT_128(CMD_SVC_UUID(3));
static const struct bt_uuid_128 status_uuid = BT_UUID_INIT_128(CMD_SVC_UUID(4));

/* The CCCs need an encrypted link too: only a bonded central subscribes. */
#define CCC_PERM (BT_GATT_PERM_READ_ENCRYPT | BT_GATT_PERM_WRITE_ENCRYPT)

static void reply(const char *line);

static struct cmd_receiver rx = CMD_RECEIVER_INIT(rx, reply);

static K_MUTEX_DEFINE(tx_lock);
static struct k_spinlock conn_lock;
static struct bt_conn *active_conn;
static atomic_t status_subscribed;

static void status_send(struct k_work *work);
static K_WORK_DELAYABLE_DEFINE(status_work, status_send);

/* Bluetooth RX thread, like the connection callbacks that reset rx. */
static ssize_t write_cmd(struct bt_conn *conn, const struct bt_gatt_attr *attr, const void *buf,
			 uint16_t len, uint16_t offset, uint8_t flags)
{
	ARG_UNUSED(conn);
	ARG_UNUSED(attr);
	ARG_UNUSED(flags);
	/* cmd is a byte stream: each write appends. */
	if (offset) {
		return BT_GATT_ERR(BT_ATT_ERR_INVALID_OFFSET);
	}
	cmd_queue_receive(&rx, buf, len);
	return len;
}

static void status_get(uint8_t value[STATUS_LEN])
{
	struct system_info info;

	system_info_get(&info);
	status_pack(&info, cmd_queue_waiting(), cmd_queue_last_id(), value);
}

static ssize_t read_status(struct bt_conn *conn, const struct bt_gatt_attr *attr, void *buf,
			   uint16_t len, uint16_t offset)
{
	uint8_t value[STATUS_LEN];

	status_get(value);
	return bt_gatt_attr_read(conn, attr, buf, len, offset, value, sizeof(value));
}

static void status_ccc_changed(const struct bt_gatt_attr *attr, uint16_t value)
{
	ARG_UNUSED(attr);
	bool on = value & BT_GATT_CCC_NOTIFY;

	atomic_set(&status_subscribed, on);
	if (on) {
		k_work_reschedule(&status_work, K_NO_WAIT);
	} else {
		k_work_cancel_delayable(&status_work);
	}
}

/* Its handles come before the HID service's: static services precede registered ones. */
BT_GATT_SERVICE_DEFINE(cmd_svc, BT_GATT_PRIMARY_SERVICE(&svc_uuid),
		       BT_GATT_CHARACTERISTIC(&cmd_uuid.uuid,
					      BT_GATT_CHRC_WRITE | BT_GATT_CHRC_WRITE_WITHOUT_RESP,
					      BT_GATT_PERM_WRITE_ENCRYPT, NULL, write_cmd, NULL),
		       BT_GATT_CHARACTERISTIC(&reply_uuid.uuid, BT_GATT_CHRC_NOTIFY,
					      BT_GATT_PERM_NONE, NULL, NULL, NULL),
		       BT_GATT_CCC(NULL, CCC_PERM),
		       BT_GATT_CHARACTERISTIC(&status_uuid.uuid,
					      BT_GATT_CHRC_READ | BT_GATT_CHRC_NOTIFY,
					      BT_GATT_PERM_READ_ENCRYPT, read_status, NULL, NULL),
		       BT_GATT_CCC(status_ccc_changed, CCC_PERM));

/* The value attributes, by their place in cmd_svc. */
#define REPLY_ATTR  (&cmd_svc.attrs[4])
#define STATUS_ATTR (&cmd_svc.attrs[7])

static void status_send(struct k_work *work)
{
	uint8_t value[STATUS_LEN];

	if (!atomic_get(&status_subscribed)) {
		return;
	}
	status_get(value);
	/* A missed second is not retried: the next one follows. */
	(void)bt_gatt_notify(NULL, STATUS_ATTR, value, sizeof(value));
	k_work_reschedule(k_work_delayable_from_work(work), STATUS_PERIOD);
}

static struct bt_conn *conn_get(void)
{
	struct bt_conn *conn = NULL;
	k_spinlock_key_t key = k_spin_lock(&conn_lock);

	if (active_conn) {
		conn = bt_conn_ref(active_conn);
	}
	k_spin_unlock(&conn_lock, key);
	return conn;
}

static int notify_retry(struct bt_conn *conn, const void *data, uint16_t len)
{
	int64_t deadline = k_uptime_get() + SEND_RETRY_MS;

	for (;;) {
		int err = bt_gatt_notify(conn, REPLY_ATTR, data, len);

		/* Only a full buffer pool is worth waiting for. */
		if ((err != -ENOMEM && err != -ENOBUFS && err != -EAGAIN) ||
		    k_uptime_get() >= deadline) {
			return err;
		}
		k_sleep(K_MSEC(2));
	}
}

/*
 * The reply function of the commands that came over cmd. It runs on the
 * worker, or on the system work queue for a busy reply. A reply whose
 * central is gone is lost; result recovers it.
 */
static void reply(const char *line)
{
	struct bt_conn *conn = conn_get();

	if (!conn) {
		return;
	}
	k_mutex_lock(&tx_lock, K_FOREVER);
	uint16_t mtu = bt_gatt_get_uatt_mtu(conn);

	if (mtu > ATT_NOTIFY_HDR && bt_gatt_is_subscribed(conn, REPLY_ATTR, BT_GATT_CCC_NOTIFY)) {
		size_t max = MIN(mtu - ATT_NOTIFY_HDR, NOTIFY_MAX);
		size_t line_len = strlen(line);
		char chunk[NOTIFY_MAX];
		size_t pos = 0;
		size_t n;

		while ((n = line_chunk(line, line_len, pos, chunk, max)) > 0) {
			int err = notify_retry(conn, chunk, (uint16_t)n);

			if (err) {
				LINK_LOG("ble reply failed %d", err);
				break;
			}
			pos += n;
		}
	}
	k_mutex_unlock(&tx_lock);
	bt_conn_unref(conn);
}

void ble_link_connected(struct bt_conn *conn)
{
	k_spinlock_key_t key = k_spin_lock(&conn_lock);

	if (!active_conn) {
		active_conn = bt_conn_ref(conn);
	}
	k_spin_unlock(&conn_lock, key);
	line_buf_reset(&rx.buf);
}

void ble_link_disconnected(struct bt_conn *conn)
{
	struct bt_conn *old = NULL;
	k_spinlock_key_t key = k_spin_lock(&conn_lock);

	if (active_conn == conn) {
		old = active_conn;
		active_conn = NULL;
	}
	k_spin_unlock(&conn_lock, key);
	/* A partial line must not prefix the next central's first command. */
	line_buf_reset(&rx.buf);
	if (old) {
		bt_conn_unref(old);
	}
}
