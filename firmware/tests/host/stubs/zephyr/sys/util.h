/* Host stand-in for the Zephyr header: only what the tested sources use. */
#pragma once

#include <stddef.h>

#define ARRAY_SIZE(a)       (sizeof(a) / sizeof((a)[0]))
#define MIN(a, b)           ((a) < (b) ? (a) : (b))
#define MAX(a, b)           ((a) > (b) ? (a) : (b))
#define CLAMP(v, low, high) ((v) <= (low) ? (low) : (v) >= (high) ? (high) : (v))
#define DIV_ROUND_UP(n, d)  (((n) + (d) - 1) / (d))
#define ARG_UNUSED(x)       (void)(x)
