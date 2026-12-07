#include "status.h"

static void put_le32(uint32_t v, uint8_t *out)
{
	out[0] = (uint8_t)v;
	out[1] = (uint8_t)(v >> 8);
	out[2] = (uint8_t)(v >> 16);
	out[3] = (uint8_t)(v >> 24);
}

static uint8_t clamp_u8(long v)
{
	return v < 0 ? 0 : v > UINT8_MAX ? UINT8_MAX : (uint8_t)v;
}

void status_pack(const struct system_info *info, unsigned int queued, uint32_t last_id,
		 uint8_t out[STATUS_LEN])
{
	out[0] = STATUS_VERSION;
	out[1] = (info->ready ? STATUS_FLAG_READY : 0) | (info->buttons ? STATUS_FLAG_BUTTON : 0) |
		 (info->pairing ? STATUS_FLAG_PAIRING : 0) |
		 (info->pointer_absolute ? STATUS_FLAG_ABSOLUTE : 0);
	out[2] = clamp_u8((long)queued);
	out[3] = clamp_u8(info->bonds);
	put_le32((uint32_t)(info->uptime_ms / 1000), &out[4]);
	put_le32(last_id, &out[8]);
}

bool pair_window_open(int64_t uptime_ms, int bonds)
{
	return bonds == 0 || uptime_ms < PAIR_WINDOW_MS;
}
