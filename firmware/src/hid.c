#include "hid.h"

#include <errno.h>
#include <zephyr/bluetooth/conn.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/sys/byteorder.h>
#include <bluetooth/services/hids.h>

#include "serial_link.h"

#define BASE_USB_HID_SPEC_VERSION 0x0101

enum {
	REP_MOUSE,
	REP_KEYBOARD,
	REP_CONSUMER,
	REP_COUNT
};

#if defined(CONFIG_APP_POINTER_RELATIVE)
#define MOUSE_REP_LEN 4 /* buttons, dX, dY, wheel */
#elif defined(CONFIG_APP_POINTER_TOUCH)
#define MOUSE_REP_LEN 6 /* tip, X lo, X hi, Y lo, Y hi, contact id */
#else
#define MOUSE_REP_LEN 6 /* buttons, X lo, X hi, Y lo, Y hi, wheel */
#endif
#define KEYBOARD_REP_LEN 8 /* modifiers, reserved, 6 keys */
#define CONSUMER_REP_LEN 2 /* one 16-bit usage */
#define LED_REP_LEN      1

/* A notification that finds no free buffer is retried for this long. */
#define SEND_RETRY_MS   1000
/* A mouse button held with no report for this long is released. */
#define IDLE_RELEASE_MS 5000

BT_HIDS_DEF(hids_obj, MOUSE_REP_LEN, KEYBOARD_REP_LEN, CONSUMER_REP_LEN, LED_REP_LEN);

/* One HID item per group, as in the HID specification. clang-format would put one byte per line. */
/* clang-format off */
static const uint8_t report_map[] = {
#if defined(CONFIG_APP_POINTER_RELATIVE)
	0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, /* Generic Desktop, Mouse, Application */
	0x85, 0x01,                         /*   Report ID 1 */
	0x09, 0x01, 0xA1, 0x00,             /*   Pointer, Physical */
	0x05, 0x09, 0x19, 0x01, 0x29, 0x03, /*     Buttons 1-3 */
	0x15, 0x00, 0x25, 0x01, 0x95, 0x03, 0x75, 0x01, 0x81, 0x02,
	0x95, 0x01, 0x75, 0x05, 0x81, 0x03, /*     padding */
	0x05, 0x01, 0x09, 0x30, 0x09, 0x31, 0x09, 0x38, /* X, Y, Wheel: relative */
	0x15, 0x81, 0x25, 0x7F, 0x75, 0x08, 0x95, 0x03, 0x81, 0x06,
	0xC0, 0xC0,
#elif defined(CONFIG_APP_POINTER_TOUCH)
	/* A touch screen with one finger, for Android, whose input reader gives an absolute mouse
	 * no pointer. The Contact Identifier makes Linux bind hid-multitouch, which marks a Touch
	 * Screen application as direct: Android then takes it as a touch screen, not a touchpad.
	 * No Button usage (it would make a touchpad) and no Contact Count (with one contact, each
	 * report is one frame). docs/firmware.md, "The touch build".
	 */
	0x05, 0x0D, 0x09, 0x04, 0xA1, 0x01, /* Digitizer, Touch Screen, Application */
	0x85, 0x01,                         /*   Report ID 1 */
	0x09, 0x22, 0xA1, 0x02,             /*   Finger, Logical */
	0x09, 0x42, 0x15, 0x00, 0x25, 0x01, /*     Tip Switch */
	0x75, 0x01, 0x95, 0x01, 0x81, 0x02,
	0x95, 0x07, 0x81, 0x03,             /*     padding */
	0x05, 0x01, 0x09, 0x30, 0x09, 0x31, /*     X, Y: absolute, 0-32767 */
	0x26, 0xFF, 0x7F, 0x35, 0x00, 0x46, 0xFF, 0x7F,
	0x75, 0x10, 0x95, 0x02, 0x81, 0x02,
	0x05, 0x0D, 0x09, 0x51, 0x25, 0x01, /*     Contact Identifier: always 0 */
	0x75, 0x08, 0x95, 0x01, 0x81, 0x02,
	0xC0, 0xC0,
#else
	/* The absolute mouse that upstream ESP32 iPhone Agent runs on iOS. */
	0x05, 0x01, 0x09, 0x02, 0xA1, 0x01, /* Generic Desktop, Mouse, Application */
	0x85, 0x01,                         /*   Report ID 1 */
	0x09, 0x01, 0xA1, 0x00,             /*   Pointer, Physical */
	0x05, 0x09, 0x19, 0x01, 0x29, 0x03, /*     Buttons 1-3 */
	0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x03, 0x81, 0x02,
	0x95, 0x05, 0x81, 0x03,             /*     padding */
	0x05, 0x01, 0x09, 0x30, 0x09, 0x31, /*     X, Y: absolute, 0-32767 */
	0x15, 0x00, 0x26, 0xFF, 0x7F, 0x35, 0x00, 0x46, 0xFF, 0x7F,
	0x75, 0x10, 0x95, 0x02, 0x81, 0x02,
	0x09, 0x38, 0x15, 0x81, 0x25, 0x7F, 0x35, 0x00, 0x45, 0x00, /* Wheel: relative */
	0x75, 0x08, 0x95, 0x01, 0x81, 0x06,
	0xC0, 0xC0,
#endif
	/* Keyboard: report ID 2. */
	0x05, 0x01, 0x09, 0x06, 0xA1, 0x01, 0x85, 0x02,
	0x05, 0x07, 0x19, 0xE0, 0x29, 0xE7, 0x15, 0x00, 0x25, 0x01, /* modifiers */
	0x95, 0x08, 0x75, 0x01, 0x81, 0x02,
	0x95, 0x01, 0x75, 0x08, 0x81, 0x01,                         /* reserved */
	0x05, 0x08, 0x19, 0x01, 0x29, 0x05, 0x95, 0x05, 0x75, 0x01, /* LEDs out */
	0x91, 0x02, 0x95, 0x01, 0x75, 0x03, 0x91, 0x01,
	0x05, 0x07, 0x19, 0x00, 0x2A, 0xFF, 0x00, 0x15, 0x00,       /* 6 keys */
	0x26, 0xFF, 0x00, 0x95, 0x06, 0x75, 0x08, 0x81, 0x00,
	0xC0,
	/* Consumer control: report ID 3. */
	0x05, 0x0C, 0x09, 0x01, 0xA1, 0x01, 0x85, 0x03,
	0x15, 0x01, 0x26, 0xFF, 0x03, 0x19, 0x01, 0x2A, 0xFF, 0x03,
	0x75, 0x10, 0x95, 0x01, 0x81, 0x00,
	0xC0,
};
/* clang-format on */

static struct k_spinlock conn_lock;
static struct bt_conn *active_conn;
static atomic_t mouse_subscribed;
/* Set by the Bluetooth thread on a disconnect, cleared by the worker in hid_poll(). */
static atomic_t link_dropped;

/* Report state, owned by the worker thread. */
/* The buttons in the last mouse report that the phone took, or 0 while a release is pending. */
static uint8_t buttons;
#if !defined(CONFIG_APP_POINTER_RELATIVE)
static uint16_t abs_x, abs_y;
#endif
static bool release_pending;
static int64_t last_mouse_report_ms;

static void mouse_notify(uint8_t report_id, enum bt_hids_notify_evt evt)
{
	ARG_UNUSED(report_id);
	atomic_set(&mouse_subscribed, evt == BT_HIDS_CCCD_EVT_NOTIFY_ENABLED);
	LINK_LOG("hid mouse notify %s", evt == BT_HIDS_CCCD_EVT_NOTIFY_ENABLED ? "on" : "off");
}

int hid_init(void)
{
	struct bt_hids_init_param p = {0};
	struct bt_hids_inp_rep *in = p.inp_rep_group_init.reports;

	p.rep_map.data = report_map;
	p.rep_map.size = sizeof(report_map);
	p.info.bcd_hid = BASE_USB_HID_SPEC_VERSION;
	p.info.b_country_code = 0x00;
	p.info.flags = BT_HIDS_REMOTE_WAKE | BT_HIDS_NORMALLY_CONNECTABLE;

	in[REP_MOUSE] = (struct bt_hids_inp_rep){
		.id = 1, .size = MOUSE_REP_LEN, .handler_ext = mouse_notify};
	in[REP_KEYBOARD] = (struct bt_hids_inp_rep){.id = 2, .size = KEYBOARD_REP_LEN};
	in[REP_CONSUMER] = (struct bt_hids_inp_rep){.id = 3, .size = CONSUMER_REP_LEN};
	p.inp_rep_group_init.cnt = REP_COUNT;

	/* iOS writes the keyboard LED state. The board has no LEDs for it: no handler. */
	p.outp_rep_group_init.reports[0] =
		(struct bt_hids_outp_feat_rep){.id = 2, .size = LED_REP_LEN};
	p.outp_rep_group_init.cnt = 1;

	return bt_hids_init(&hids_obj, &p);
}

void hid_connected(struct bt_conn *conn)
{
	int err = bt_hids_connected(&hids_obj, conn);

	if (err) {
		LINK_LOG("hid connect failed %d", err);
		return;
	}
	k_spinlock_key_t key = k_spin_lock(&conn_lock);

	active_conn = bt_conn_ref(conn);
	k_spin_unlock(&conn_lock, key);
}

void hid_disconnected(struct bt_conn *conn)
{
	struct bt_conn *old = NULL;
	k_spinlock_key_t key = k_spin_lock(&conn_lock);

	if (active_conn == conn) {
		old = active_conn;
		active_conn = NULL;
	}
	k_spin_unlock(&conn_lock, key);

	(void)bt_hids_disconnected(&hids_obj, conn);
	atomic_set(&mouse_subscribed, 0);
	atomic_set(&link_dropped, 1);
	if (old) {
		bt_conn_unref(old);
	}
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

bool hid_ready(void)
{
	struct bt_conn *conn = conn_get();
	bool ready = false;

	if (conn) {
		ready = bt_conn_get_security(conn) >= BT_SECURITY_L2 &&
			atomic_get(&mouse_subscribed);
		bt_conn_unref(conn);
	}
	return ready;
}

bool hid_pointer_absolute(void)
{
	return !IS_ENABLED(CONFIG_APP_POINTER_RELATIVE);
}

const char *hid_pointer_name(void)
{
	if (IS_ENABLED(CONFIG_APP_POINTER_RELATIVE)) {
		return "rel";
	}
	return IS_ENABLED(CONFIG_APP_POINTER_TOUCH) ? "touch" : "abs";
}

uint8_t hid_buttons(void)
{
	return buttons;
}

static int send_report(uint8_t index, const uint8_t *data, uint8_t len)
{
	struct bt_conn *conn = conn_get();
	int err;

	if (!conn) {
		return -ENOTCONN;
	}
	int64_t deadline = k_uptime_get() + SEND_RETRY_MS;

	for (;;) {
		err = bt_hids_inp_rep_send(&hids_obj, conn, index, data, len, NULL);
		/* Only a full buffer pool is worth waiting for. */
		if (err != -ENOMEM && err != -ENOBUFS && err != -EAGAIN) {
			break;
		}
		if (k_uptime_get() >= deadline) {
			break;
		}
		k_sleep(K_MSEC(2));
	}
	bt_conn_unref(conn);
	if (err) {
		LINK_LOG("hid report %u failed %d", index, err);
	}
	return err;
}

static int send_mouse(int8_t dx, int8_t dy, int8_t wheel)
{
	uint8_t r[MOUSE_REP_LEN];

#if defined(CONFIG_APP_POINTER_RELATIVE)
	r[0] = buttons;
	r[1] = (uint8_t)dx;
	r[2] = (uint8_t)dy;
	r[3] = (uint8_t)wheel;
#else
	ARG_UNUSED(dx);
	ARG_UNUSED(dy);
	r[0] = buttons;
	sys_put_le16(abs_x, &r[1]);
	sys_put_le16(abs_y, &r[3]);
#if defined(CONFIG_APP_POINTER_TOUCH)
	ARG_UNUSED(wheel);
	r[5] = 0; /* the contact id of the one finger */
#else
	r[5] = (uint8_t)wheel;
#endif
#endif
	int err = send_report(REP_MOUSE, r, sizeof(r));

	if (!err) {
		last_mouse_report_ms = k_uptime_get();
	}
	return err;
}

#if defined(CONFIG_APP_POINTER_RELATIVE)
int hid_mouse_move(int8_t dx, int8_t dy)
{
	return send_mouse(dx, dy, 0);
}
#else
int hid_mouse_move_to(uint16_t x, uint16_t y)
{
	abs_x = MIN(x, HID_ABS_MAX);
	abs_y = MIN(y, HID_ABS_MAX);
	return send_mouse(0, 0, 0);
}
#endif

int hid_mouse_buttons(uint8_t b)
{
	uint8_t before = buttons;

	buttons = b;
	int err = send_mouse(0, 0, 0);

	if (err) {
		if (b == 0) {
			release_pending = true;
		} else {
			/* The phone never saw the press: the next move must not carry it. */
			buttons = before;
		}
	}
	return err;
}

#if !defined(CONFIG_APP_POINTER_TOUCH)
int hid_mouse_wheel(int8_t wheel)
{
	return send_mouse(0, 0, wheel);
}
#endif

int hid_keyboard(uint8_t modifiers, uint8_t usage)
{
	uint8_t r[KEYBOARD_REP_LEN] = {modifiers, 0, usage};
	int err = send_report(REP_KEYBOARD, r, sizeof(r));

	if (err && modifiers == 0 && usage == 0) {
		release_pending = true;
	}
	return err;
}

int hid_consumer(uint16_t usage)
{
	uint8_t r[CONSUMER_REP_LEN];

	sys_put_le16(usage, r);
	int err = send_report(REP_CONSUMER, r, sizeof(r));

	if (err && usage == 0) {
		release_pending = true;
	}
	return err;
}

int hid_release_all(void)
{
	release_pending = false;
	int err = hid_mouse_buttons(0);
	int kb = hid_keyboard(0, 0);
	int cc = hid_consumer(0);

	return err ? err : (kb ? kb : cc);
}

void hid_poll(void)
{
	/* iOS releases everything when the link drops. */
	if (atomic_clear(&link_dropped)) {
		buttons = 0;
		release_pending = false;
	}
	if (!hid_ready()) {
		return;
	}
	if (release_pending) {
		if (!hid_release_all()) {
			LINK_LOG("hid released after a failed report");
		}
		return;
	}
	if (buttons && k_uptime_get() - last_mouse_report_ms >= IDLE_RELEASE_MS) {
		LINK_LOG("hid button held %d ms idle: released", IDLE_RELEASE_MS);
		(void)hid_release_all();
	}
}
