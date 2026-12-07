/*
 * The status characteristic value and the pairing window. docs/protocol.md
 * "Transport: Bluetooth LE command service" and "Pairing" are the contract.
 */
#include <stdint.h>

#include "status.h"
#include "test.h"

static void check_bytes(const uint8_t *actual, const uint8_t *expected, size_t len)
{
	for (size_t i = 0; i < len; i++) {
		if (actual[i] != expected[i]) {
			printf("byte %zu is 0x%02x, expected 0x%02x\n", i, actual[i], expected[i]);
			test_failures++;
		}
	}
}

static void the_value_is_12_little_endian_bytes(void)
{
	struct system_info info = {
		.pointer_absolute = true,
		.ready = true,
		.buttons = 1,
		.bonds = 2,
		.pairing = true,
		.uptime_ms = 0x01020304LL * 1000 + 999,
	};
	uint8_t v[STATUS_LEN];

	status_pack(&info, 3, 0xA1B2C3D4, v);
	check_bytes(v,
		    (const uint8_t[STATUS_LEN]){1, 0x0F, 3, 2, 0x04, 0x03, 0x02, 0x01, 0xD4, 0xC3,
						0xB2, 0xA1},
		    STATUS_LEN);
}

static void each_flag_has_its_own_bit(void)
{
	uint8_t v[STATUS_LEN];
	struct system_info info = {0};

	status_pack(&info, 0, STATUS_NO_ID, v);
	CHECK_INT(v[1], 0x00);
	check_bytes(&v[8], (const uint8_t[]){0xFF, 0xFF, 0xFF, 0xFF}, 4);

	info = (struct system_info){.ready = true};
	status_pack(&info, 0, 0, v);
	CHECK_INT(v[1], 0x01);
	/* Any held button sets the flag, not only the left one. */
	info = (struct system_info){.buttons = 0x04};
	status_pack(&info, 0, 0, v);
	CHECK_INT(v[1], 0x02);
	info = (struct system_info){.pairing = true};
	status_pack(&info, 0, 0, v);
	CHECK_INT(v[1], 0x04);
	info = (struct system_info){.pointer_absolute = true};
	status_pack(&info, 0, 0, v);
	CHECK_INT(v[1], 0x08);
}

static void counts_saturate_at_one_byte(void)
{
	uint8_t v[STATUS_LEN];
	struct system_info info = {.bonds = 300};

	status_pack(&info, 1000, 0, v);
	CHECK_INT(v[2], 255);
	CHECK_INT(v[3], 255);
}

static void the_pairing_window_closes_after_120_s_with_a_bond(void)
{
	CHECK(pair_window_open(0, 1));
	CHECK(pair_window_open(119900, 1));
	CHECK(!pair_window_open(120000, 1));
	CHECK(!pair_window_open(10LL * 24 * 3600 * 1000, 2));
}

static void the_pairing_window_stays_open_without_a_bond(void)
{
	CHECK(pair_window_open(0, 0));
	CHECK(pair_window_open(119900, 0));
	CHECK(pair_window_open(120000, 0));
	CHECK(pair_window_open(10LL * 24 * 3600 * 1000, 0));
}

int main(void)
{
	the_value_is_12_little_endian_bytes();
	each_flag_has_its_own_bit();
	counts_saturate_at_one_byte();
	the_pairing_window_closes_after_120_s_with_a_bond();
	the_pairing_window_stays_open_without_a_bond();
	return test_result("test_status");
}
