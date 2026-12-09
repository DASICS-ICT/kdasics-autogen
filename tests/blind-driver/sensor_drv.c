// SPDX-License-Identifier: GPL-2.0-only
/* Independent blind-test driver: exercises byte-granular intra-struct
 * isolation, SEQ array pointer, ops table with non-function data member +
 * kernel function member, nested callback during init, and mutable global.
 */
#include <linux/init.h>
#include <linux/module.h>
#include <linux/moduleparam.h>
#include "sensor_abi.h"

static int bias = 10;
module_param(bias, int, 0);

static int sensor_process(struct sensor_frame *frame, int count)
{
	u64 total = (u64)frame->tag + frame->reading + (u64)bias;
	int i;

#if defined(SENSOR_ATTACK_MODE) && (SENSOR_ATTACK_MODE == 1)
	/* Byte-granular intra-struct OOB read: 4 bytes past &frame->tag hits frame->secret */
	{
		volatile u32 *adj = (volatile u32 *)((unsigned long)&frame->tag + 4UL);
		total += *adj;
	}
#elif defined(SENSOR_ATTACK_MODE) && (SENSOR_ATTACK_MODE == 2)
	/* Byte-granular RO violation: attempt to write read-only frame->tag */
	{
		volatile u32 *ro = (volatile u32 *)&frame->tag;
		*ro = 0xdeadbeefU;
	}
#elif defined(SENSOR_ATTACK_MODE) && (SENSOR_ATTACK_MODE == 3)
	/* Control-flow violation: direct jump to trusted kernel address in frame->reading */
	{
		unsigned long target = frame->reading;
		asm volatile("jr %0" : : "r"(target) : "memory");
	}
#endif

	for (i = 0; i < count; i++)
		total += frame->samples[i];
	frame->result = total;
	return sensor_log_result(total);
}

static const struct sensor_ops drv_sensor_ops = {
	.label = "sensor-v1",
	.process = sensor_process,
	.kernel_check = sensor_kernel_check,
};

static int __init sensor_drv_init(void)
{
	return sensor_register_ops(&drv_sensor_ops);
}

static void __exit sensor_drv_exit(void)
{
	sensor_unregister_ops(&drv_sensor_ops);
}

module_init(sensor_drv_init);
module_exit(sensor_drv_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Blind-test isolated sensor driver");
