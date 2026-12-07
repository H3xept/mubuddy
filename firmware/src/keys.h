#pragma once

#include <stdbool.h>
#include <stdint.h>

/* Maps an ASCII character to a US keyboard usage and modifiers. False if it has no key. */
bool keys_from_ascii(char c, uint8_t *modifiers, uint8_t *usage);

/*
 * Parses a combo such as "cmd+space", "shift+tab", "return", or "volup".
 * Sets either the keyboard pair (modifiers, usage) or a consumer usage,
 * and zeroes the other. Returns 0 or -EINVAL.
 */
int keys_parse_combo(const char *combo, uint8_t *modifiers, uint8_t *usage, uint16_t *consumer);
