// SPDX-License-Identifier: GPL-2.0-only
#include <linux/errno.h>
#include <linux/export.h>
#include <linux/printk.h>
#include <linux/string.h>
#include "sensor_abi.h"

int sensor_kernel_check(int x)
{
	return x + 1;
}
EXPORT_SYMBOL_GPL(sensor_kernel_check);

int sensor_log_result(u64 value)
{
	pr_info("sensor_kern: logged result=%llu\n", value);
	return 0;
}

int sensor_register_ops(const struct sensor_ops *ops)
{
	u32 samples[SENSOR_SAMPLE_COUNT] = { 10, 20, 30, 40 };
	struct sensor_frame frame = {
		.tag = 7,
		.secret = 0x5ec7e701U,
		.reading = (u64)(unsigned long)&sensor_kernel_check,
		.result = 0,
		.samples = samples,
	};
	u64 expected;
	int ret;

	if (!ops || !ops->label || strcmp(ops->label, "sensor-v1") != 0)
		return -EINVAL;
	if (!ops->kernel_check || ops->kernel_check(41) != 42)
		return -EINVAL;
	if (!ops->process)
		return -EINVAL;

	/* Nested callback invocation during isolated module init */
	ret = ops->process(&frame, SENSOR_SAMPLE_COUNT);
	if (ret) {
		pr_info("sensor_kern: process failed or faulted ret=%d secret=0x%x\n",
			ret, frame.secret);
		return ret;
	}
	expected = (u64)frame.tag + frame.reading + 10ULL + 100ULL;
	if (frame.result != expected) {
		pr_err("sensor_kern: mismatch result=%llu expected=%llu\n",
		       frame.result, expected);
		return -EIO;
	}
	pr_info("sensor_kern: BLIND_SENSOR_OK label=%s result=%llu\n",
		ops->label, frame.result);
	return 0;
}

void sensor_unregister_ops(const struct sensor_ops *ops)
{
	if (ops && ops->label)
		pr_info("sensor_kern: unregistered %s\n", ops->label);
}
