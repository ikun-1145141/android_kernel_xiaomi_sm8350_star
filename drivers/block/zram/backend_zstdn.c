// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Fast level-1 ZSTD backend ("zstdn") built directly on mainline lib/zstd
 * (1.5.7). Reproduces the 5.4 crypto_zstdn ZSTD_DEF_LEVEL=1 ZSTD_fast profile
 * without duplicating stock ZSTD 1.4.10 code; distinct from backend_zstd
 * which defaults to level 3 (ZSTD_dfast).
 */

#include <linux/kernel.h>
#include <linux/slab.h>
#include <linux/vmalloc.h>
#include <linux/zstd.h>

#include "backend_zstdn.h"

#define ZSTDN_DEF_LEVEL	1

struct zstdn_ctx {
	zstd_cctx *cctx;
	zstd_dctx *dctx;
	void *cctx_mem;
	void *dctx_mem;
};

struct zstdn_params {
	zstd_parameters cprm;
};

static void zstdn_release_params(struct zcomp_params *params)
{
	kfree(params->drv_data);
	params->drv_data = NULL;
}

static int zstdn_setup_params(struct zcomp_params *params)
{
	struct zstdn_params *zp;

	if (params->dict_sz != 0)
		return -EOPNOTSUPP;

	zp = kzalloc(sizeof(*zp), GFP_KERNEL);
	if (!zp)
		return -ENOMEM;

	if (params->level == ZCOMP_PARAM_NOT_SET)
		params->level = ZSTDN_DEF_LEVEL;

	zp->cprm = zstd_get_params(params->level, PAGE_SIZE);
	params->drv_data = zp;
	return 0;
}

static void zstdn_destroy(struct zcomp_ctx *ctx)
{
	struct zstdn_ctx *zctx = ctx->context;

	if (!zctx)
		return;

	vfree(zctx->cctx_mem);
	vfree(zctx->dctx_mem);
	kfree(zctx);
	ctx->context = NULL;
}

static int zstdn_create(struct zcomp_params *params, struct zcomp_ctx *ctx)
{
	struct zstdn_params *zp = params->drv_data;
	struct zstdn_ctx *zctx;
	size_t sz;

	zctx = kzalloc(sizeof(*zctx), GFP_KERNEL);
	if (!zctx)
		return -ENOMEM;

	ctx->context = zctx;
	sz = zstd_cctx_workspace_bound(&zp->cprm.cParams);
	zctx->cctx_mem = vzalloc(sz);
	if (!zctx->cctx_mem)
		goto err;

	zctx->cctx = zstd_init_cctx(zctx->cctx_mem, sz);
	if (!zctx->cctx)
		goto err;

	sz = zstd_dctx_workspace_bound();
	zctx->dctx_mem = vzalloc(sz);
	if (!zctx->dctx_mem)
		goto err;

	zctx->dctx = zstd_init_dctx(zctx->dctx_mem, sz);
	if (!zctx->dctx)
		goto err;

	return 0;

err:
	zstdn_destroy(ctx);
	return -ENOMEM;
}

static int zstdn_compress(struct zcomp_params *params, struct zcomp_ctx *ctx,
			  struct zcomp_req *req)
{
	struct zstdn_params *zp = params->drv_data;
	struct zstdn_ctx *zctx = ctx->context;
	size_t ret;

	ret = zstd_compress_cctx(zctx->cctx, req->dst, req->dst_len,
				 req->src, req->src_len, &zp->cprm);
	if (zstd_is_error(ret)) {
		if (zstd_get_error_code(ret) == ZSTD_error_dstSize_tooSmall) {
			req->dst_len = req->src_len;
			return 0;
		}
		return -EINVAL;
	}
	req->dst_len = ret;
	return 0;
}

static int zstdn_decompress(struct zcomp_params *params, struct zcomp_ctx *ctx,
			    struct zcomp_req *req)
{
	struct zstdn_ctx *zctx = ctx->context;
	size_t ret;

	ret = zstd_decompress_dctx(zctx->dctx, req->dst, req->dst_len,
				   req->src, req->src_len);
	if (zstd_is_error(ret) || ret != req->dst_len)
		return -EINVAL;
	return 0;
}

const struct zcomp_ops backend_zstdn = {
	.compress	= zstdn_compress,
	.decompress	= zstdn_decompress,
	.create_ctx	= zstdn_create,
	.destroy_ctx	= zstdn_destroy,
	.setup_params	= zstdn_setup_params,
	.release_params	= zstdn_release_params,
	.name		= "zstdn",
};
