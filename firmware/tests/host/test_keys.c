#include <errno.h>

#include "keys.h"
#include "test.h"

#define SHIFT 0x02
#define GUI   0x08

static void check_ascii(char c, uint8_t want_modifiers, uint8_t want_usage)
{
	uint8_t modifiers = 0xff, usage = 0xff;

	CHECK(keys_from_ascii(c, &modifiers, &usage));
	CHECK_INT(modifiers, want_modifiers);
	CHECK_INT(usage, want_usage);
}

static void ascii_maps_to_the_us_layout(void)
{
	check_ascii('a', 0, 0x04);
	check_ascii('Z', SHIFT, 0x1D);
	check_ascii('1', 0, 0x1E);
	check_ascii('0', 0, 0x27);
	check_ascii('!', SHIFT, 0x1E);
	check_ascii(')', SHIFT, 0x27);
	check_ascii(' ', 0, 0x2C);
	check_ascii('\n', 0, 0x28);
	check_ascii('\t', 0, 0x2B);
	check_ascii('/', 0, 0x38);
	check_ascii('?', SHIFT, 0x38);
	check_ascii('\\', 0, 0x31);
	check_ascii('~', SHIFT, 0x35);
}

static void characters_without_a_key_are_refused(void)
{
	uint8_t modifiers, usage;

	CHECK(!keys_from_ascii('\0', &modifiers, &usage));
	CHECK(!keys_from_ascii('\x1b', &modifiers, &usage));
	CHECK(!keys_from_ascii((char)0xC3, &modifiers, &usage));
}

static void check_combo(const char *combo, uint8_t want_modifiers, uint8_t want_usage,
			uint16_t want_consumer)
{
	uint8_t modifiers = 0xff, usage = 0xff;
	uint16_t consumer = 0xffff;

	CHECK_INT(keys_parse_combo(combo, &modifiers, &usage, &consumer), 0);
	CHECK_INT(modifiers, want_modifiers);
	CHECK_INT(usage, want_usage);
	CHECK_INT(consumer, want_consumer);
}

static void combos_parse(void)
{
	check_combo("return", 0, 0x28, 0);
	check_combo("cmd+space", GUI, 0x2C, 0);
	check_combo("CMD+Shift+Tab", GUI | SHIFT, 0x2B, 0);
	check_combo("gui+v", GUI, 0x19, 0);
	/* A letter is the key itself: shift comes only from an explicit modifier. */
	check_combo("cmd+A", GUI, 0x04, 0);
	/* A trailing plus is the plus key, which is shift and the equals key. */
	check_combo("cmd++", GUI | SHIFT, 0x2E, 0);
	check_combo("volup", 0, 0, 0x00E9);
	check_combo("eject", 0, 0, 0x00B8);
}

static void check_refused(const char *combo)
{
	uint8_t modifiers, usage;
	uint16_t consumer;

	CHECK_INT(keys_parse_combo(combo, &modifiers, &usage, &consumer), -EINVAL);
}

static void bad_combos_are_refused(void)
{
	check_refused("");
	check_refused("cmd");
	check_refused("cmd+");
	check_refused("cmd+shift");
	check_refused("a+b");
	check_refused("cmd+nosuchkey");
	/* A media key takes no modifier. */
	check_refused("cmd+volup");
}

int main(void)
{
	ascii_maps_to_the_us_layout();
	characters_without_a_key_are_refused();
	combos_parse();
	bad_combos_are_refused();
	return test_result("test_keys");
}
