// SPDX-License-Identifier: GPL-2.0-only
/*
 * Trusted kernel-side implementations of redirected Linux static inline
 * helpers. Compiled without __KDASICS_ISOLATED__ against native kernel headers.
 */
#include <linux/netdevice.h>
#include <linux/percpu.h>
#include <linux/skbuff.h>
#include <linux/u64_stats_sync.h>

void kdasics_dev_lstats_add(struct net_device *dev, unsigned int len)
{
	dev_lstats_add(dev, len);
}

void __percpu *kdasics_netdev_alloc_pcpu_stats(size_t size, size_t align,
					       size_t syncp_off)
{
	void __percpu *pcpu = __alloc_percpu_gfp(size, align, GFP_KERNEL);

	if (pcpu) {
		int cpu;

		for_each_possible_cpu(cpu) {
			char *base = (char *)per_cpu_ptr(pcpu, cpu);

			u64_stats_init((struct u64_stats_sync *)(base + syncp_off));
		}
	}
	return pcpu;
}

void kdasics_skb_tx_timestamp(struct sk_buff *skb)
{
	skb_tx_timestamp(skb);
}
