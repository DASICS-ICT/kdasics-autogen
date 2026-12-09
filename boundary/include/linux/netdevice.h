/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef _KDASICS_BOUNDARY_LINUX_NETDEVICE_H
#define _KDASICS_BOUNDARY_LINUX_NETDEVICE_H

#include_next <linux/netdevice.h>

#ifdef __KDASICS_ISOLATED__
/*
 * Redirect kernel-internal per-CPU inline helpers to cross-boundary calls so
 * isolated drivers never access task_struct or __per_cpu_offset directly.
 */
extern void kdasics_dev_lstats_add(struct net_device *dev, unsigned int len);
#define dev_lstats_add(dev, len) kdasics_dev_lstats_add((dev), (len))

extern void __percpu *kdasics_netdev_alloc_pcpu_stats(size_t size, size_t align,
						      size_t syncp_off);
#undef netdev_alloc_pcpu_stats
#define netdev_alloc_pcpu_stats(type) \
	((type __percpu *)kdasics_netdev_alloc_pcpu_stats( \
		sizeof(type), __alignof__(type), offsetof(type, syncp)))
#endif /* __KDASICS_ISOLATED__ */

#endif /* _KDASICS_BOUNDARY_LINUX_NETDEVICE_H */
