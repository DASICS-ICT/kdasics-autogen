/* SPDX-License-Identifier: GPL-2.0-only */
#ifndef _KDASICS_BOUNDARY_LINUX_SKBUFF_H
#define _KDASICS_BOUNDARY_LINUX_SKBUFF_H

#include_next <linux/skbuff.h>

#ifdef __KDASICS_ISOLATED__
/*
 * Redirect skb_shinfo-accessing inline helpers to cross-boundary calls so
 * isolated drivers never compute skb->head + skb->end directly.
 */
extern void kdasics_skb_tx_timestamp(struct sk_buff *skb);
#define skb_tx_timestamp(skb) kdasics_skb_tx_timestamp((skb))
#endif /* __KDASICS_ISOLATED__ */

#endif /* _KDASICS_BOUNDARY_LINUX_SKBUFF_H */
