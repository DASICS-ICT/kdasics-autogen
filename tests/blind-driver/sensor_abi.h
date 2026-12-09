/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef _KDASICS_BLIND_SENSOR_ABI_H
#define _KDASICS_BLIND_SENSOR_ABI_H

#include <linux/types.h>

#define SENSOR_SAMPLE_COUNT 4

struct sensor_frame {
	u32 tag;
	u32 secret;	/* unauthorized adjacent field inside the SAME struct */
	u64 reading;
	u64 result;
	u32 *samples;	/* SEQ array pointer (SENSOR_SAMPLE_COUNT elements) */
};

struct sensor_ops {
	const char *label;
	int (*process)(struct sensor_frame *frame, int count);
	int (*kernel_check)(int x);
};

int sensor_kernel_check(int x);
int sensor_register_ops(const struct sensor_ops *ops);
void sensor_unregister_ops(const struct sensor_ops *ops);
int sensor_log_result(u64 value);

#endif /* _KDASICS_BLIND_SENSOR_ABI_H */
