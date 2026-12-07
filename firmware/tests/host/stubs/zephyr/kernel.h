/* Host stand-in for the Zephyr header: only what the tested sources use. */
#pragma once

#include <stdint.h>
#include <zephyr/sys/util.h>

/* The test defines it. It advances a fake clock instead of sleeping. */
int32_t k_msleep(int32_t ms);
