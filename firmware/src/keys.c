#include "keys.h"

#include <errno.h>
#include <string.h>
#include <strings.h>
#include <zephyr/sys/util.h>

#define MOD_CTRL  0x01
#define MOD_SHIFT 0x02
#define MOD_ALT   0x04
#define MOD_GUI   0x08

/* US layout, HID usage page 0x07. */
static const char unshifted_punct[] = "-=[]\\;'`,./";
static const char shifted_punct[] = "_+{}|:\"~<>?";
static const uint8_t punct_usage[] = {0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33,
				      0x34, 0x35, 0x36, 0x37, 0x38};
static const char shifted_digits[] = ")!@#$%^&*(";

bool keys_from_ascii(char c, uint8_t *modifiers, uint8_t *usage)
{
	const char *p;

	*modifiers = 0;
	if (c >= 'a' && c <= 'z') {
		*usage = 0x04 + (c - 'a');
	} else if (c >= 'A' && c <= 'Z') {
		*modifiers = MOD_SHIFT;
		*usage = 0x04 + (c - 'A');
	} else if (c >= '1' && c <= '9') {
		*usage = 0x1E + (c - '1');
	} else if (c == '0') {
		*usage = 0x27;
	} else if (c == ' ') {
		*usage = 0x2C;
	} else if (c == '\n') {
		*usage = 0x28;
	} else if (c == '\t') {
		*usage = 0x2B;
	} else if ((p = strchr(unshifted_punct, c)) && c) {
		*usage = punct_usage[p - unshifted_punct];
	} else if ((p = strchr(shifted_punct, c)) && c) {
		*modifiers = MOD_SHIFT;
		*usage = punct_usage[p - shifted_punct];
	} else if ((p = strchr(shifted_digits, c)) && c) {
		*modifiers = MOD_SHIFT;
		*usage = (p == shifted_digits) ? 0x27 : 0x1E + (p - shifted_digits - 1);
	} else {
		return false;
	}
	return true;
}

static const struct {
	const char *name;
	uint8_t usage;
} named_keys[] = {
	{"return", 0x28},        {"enter", 0x28},  {"escape", 0x29}, {"esc", 0x29},
	{"backspace", 0x2A},     {"delete", 0x2A}, {"tab", 0x2B},    {"space", 0x2C},
	{"right", 0x4F},         {"left", 0x50},   {"down", 0x51},   {"up", 0x52},
	{"home", 0x4A},          {"end", 0x4D},    {"pageup", 0x4B}, {"pagedown", 0x4E},
	{"forwarddelete", 0x4C},
};

static const struct {
	const char *name;
	uint16_t usage;
} consumer_keys[] = {
	{"volup", 0x00E9},
	{"voldown", 0x00EA},
	{"mute", 0x00E2},
	{"playpause", 0x00CD},
	{"next", 0x00B5},
	{"prev", 0x00B6},
	/* Eject toggles the iOS software keyboard while a hardware keyboard is connected. */
	{"eject", 0x00B8},
};

static const struct {
	const char *name;
	uint8_t bit;
} modifier_names[] = {
	{"cmd", MOD_GUI}, {"gui", MOD_GUI}, {"ctrl", MOD_CTRL},
	{"alt", MOD_ALT}, {"opt", MOD_ALT}, {"shift", MOD_SHIFT},
};

/* Matches one word of a combo, of length len, against the tables. */
static int parse_word(const char *w, size_t len, bool last, uint8_t *modifiers, uint8_t *usage,
		      uint16_t *consumer)
{
	for (size_t i = 0; i < ARRAY_SIZE(modifier_names); i++) {
		if (strlen(modifier_names[i].name) == len &&
		    !strncasecmp(w, modifier_names[i].name, len)) {
			*modifiers |= modifier_names[i].bit;
			return 0;
		}
	}
	if (!last) {
		return -EINVAL;
	}
	for (size_t i = 0; i < ARRAY_SIZE(named_keys); i++) {
		if (strlen(named_keys[i].name) == len && !strncasecmp(w, named_keys[i].name, len)) {
			*usage = named_keys[i].usage;
			return 0;
		}
	}
	for (size_t i = 0; i < ARRAY_SIZE(consumer_keys); i++) {
		if (strlen(consumer_keys[i].name) == len &&
		    !strncasecmp(w, consumer_keys[i].name, len)) {
			*consumer = consumer_keys[i].usage;
			return 0;
		}
	}
	if (len == 1) {
		uint8_t m;

		/* "cmd+a" means the a key; shift comes only from an explicit modifier. */
		char c = (w[0] >= 'A' && w[0] <= 'Z') ? w[0] - 'A' + 'a' : w[0];

		if (keys_from_ascii(c, &m, usage)) {
			*modifiers |= m;
			return 0;
		}
	}
	return -EINVAL;
}

int keys_parse_combo(const char *combo, uint8_t *modifiers, uint8_t *usage, uint16_t *consumer)
{
	const char *w = combo;

	*modifiers = 0;
	*usage = 0;
	*consumer = 0;
	if (!*combo) {
		return -EINVAL;
	}
	for (;;) {
		/* A trailing "+" is the plus key, e.g. "cmd++". */
		const char *plus = strchr(w + 1, '+');
		size_t len = plus ? (size_t)(plus - w) : strlen(w);
		bool last = !plus;
		int err = parse_word(w, len, last, modifiers, usage, consumer);

		if (err) {
			return err;
		}
		if (last) {
			break;
		}
		w = plus + 1;
		if (!*w) {
			return -EINVAL;
		}
	}
	if (*consumer && *modifiers) {
		return -EINVAL;
	}
	if (!*consumer && !*usage) {
		return -EINVAL; /* modifiers alone */
	}
	return 0;
}
