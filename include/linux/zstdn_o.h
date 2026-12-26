/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef _LINUX_ZSTDN_O_H
#define _LINUX_ZSTDN_O_H

#include <linux/types.h>

struct zstdn_o_ctx;

struct zstdn_o_ctx *zstdn_o_ctx_create(int level, size_t src_len);
void zstdn_o_ctx_destroy(struct zstdn_o_ctx *ctx);
int zstdn_o_compress(struct zstdn_o_ctx *ctx, const void *src, size_t src_len,
		     void *dst, size_t dst_cap, size_t *out_len);
int zstdn_o_decompress(struct zstdn_o_ctx *ctx, const void *src, size_t src_len,
		       void *dst, size_t dst_len);

#endif /* _LINUX_ZSTDN_O_H */
