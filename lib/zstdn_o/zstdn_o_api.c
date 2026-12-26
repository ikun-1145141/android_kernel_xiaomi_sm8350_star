// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Isolated kernel API wrapper for the OPlus/DSLAB ZSTDn_o 4KB codec.
 * Compiled with -include zstdn_o_prefix.h so no internal symbols collide
 * with mainline lib/zstd (1.5.7) or lib/xxhash.
 */

#include <linux/errno.h>
#include <linux/slab.h>
#include <linux/vmalloc.h>
#include <linux/zstdn_o.h>

#include "include/zstd.h"

struct zstdn_o_ctx {
	zstd_cctx *cctx;
	zstd_dctx *dctx;
	void *cctx_mem;
	void *dctx_mem;
	zstd_parameters cprm;
};

struct zstdn_o_ctx *zstdn_o_ctx_create(int level, size_t src_len)
{
	struct zstdn_o_ctx *ctx;
	size_t sz;

	ctx = kzalloc(sizeof(*ctx), GFP_KERNEL);
	if (!ctx)
		return NULL;

	ctx->cprm = zstd_get_params(level, src_len);
	sz = zstd_cctx_workspace_bound(&ctx->cprm.cParams);
	ctx->cctx_mem = vzalloc(sz);
	if (!ctx->cctx_mem)
		goto err;

	ctx->cctx = zstd_init_cctx(ctx->cctx_mem, sz);
	if (!ctx->cctx)
		goto err;

	sz = zstd_dctx_workspace_bound();
	ctx->dctx_mem = vzalloc(sz);
	if (!ctx->dctx_mem)
		goto err;

	ctx->dctx = zstd_init_dctx(ctx->dctx_mem, sz);
	if (!ctx->dctx)
		goto err;

	return ctx;

err:
	zstdn_o_ctx_destroy(ctx);
	return NULL;
}

void zstdn_o_ctx_destroy(struct zstdn_o_ctx *ctx)
{
	if (!ctx)
		return;
	vfree(ctx->cctx_mem);
	vfree(ctx->dctx_mem);
	kfree(ctx);
}

int zstdn_o_compress(struct zstdn_o_ctx *ctx, const void *src, size_t src_len,
		     void *dst, size_t dst_cap, size_t *out_len)
{
	size_t ret;

	ret = zstd_compress_cctx(ctx->cctx, dst, dst_cap, src, src_len,
				 &ctx->cprm);
	if (zstd_is_error(ret)) {
		if (zstd_get_error_code(ret) == ZSTD_error_dstSize_tooSmall) {
			*out_len = src_len;
			return 0;
		}
		return -EINVAL;
	}
	*out_len = ret;
	return 0;
}

int zstdn_o_decompress(struct zstdn_o_ctx *ctx, const void *src, size_t src_len,
		       void *dst, size_t dst_len)
{
	size_t ret;

	ret = zstd_decompress_dctx(ctx->dctx, dst, dst_len, src, src_len);
	if (zstd_is_error(ret) || ret != dst_len)
		return -EINVAL;
	return 0;
}
