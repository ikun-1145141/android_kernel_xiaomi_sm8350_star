// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * OPlus/DSLAB ZSTDn_o 4KB ZRAM backend (isolated ZSTD 1.4.10 with
 * OPLUS_ZSTD_4K_OPT fixed Huffman table, DSLAB_OPTIMIZE_COMPRESS packed
 * 64-bit hash table, and DSLAB_OPTIMIZE_GOLOMB Exp-Golomb sequence coder).
 */

#include <linux/kernel.h>
#include <linux/zstdn_o.h>

#include "backend_zstdn_o.h"

#define ZSTDN_O_DEF_LEVEL	1

static void zstdn_o_release_params(struct zcomp_params *params)
{
}

static int zstdn_o_setup_params(struct zcomp_params *params)
{
	if (params->dict_sz != 0)
		return -EOPNOTSUPP;
	if (params->level == ZCOMP_PARAM_NOT_SET)
		params->level = ZSTDN_O_DEF_LEVEL;
	return 0;
}

static void zstdn_o_destroy(struct zcomp_ctx *ctx)
{
	zstdn_o_ctx_destroy(ctx->context);
	ctx->context = NULL;
}

static int zstdn_o_create(struct zcomp_params *params, struct zcomp_ctx *ctx)
{
	ctx->context = zstdn_o_ctx_create(params->level, PAGE_SIZE);
	if (!ctx->context)
		return -ENOMEM;
	return 0;
}

static int zstdn_o_compress_op(struct zcomp_params *params,
			       struct zcomp_ctx *ctx, struct zcomp_req *req)
{
	size_t out_len = 0;
	int ret;

	ret = zstdn_o_compress(ctx->context, req->src, req->src_len,
			       req->dst, req->dst_len, &out_len);
	if (ret)
		return ret;
	req->dst_len = out_len;
	return 0;
}

static int zstdn_o_decompress_op(struct zcomp_params *params,
				 struct zcomp_ctx *ctx, struct zcomp_req *req)
{
	return zstdn_o_decompress(ctx->context, req->src, req->src_len,
				  req->dst, req->dst_len);
}

const struct zcomp_ops backend_zstdn_o = {
	.compress	= zstdn_o_compress_op,
	.decompress	= zstdn_o_decompress_op,
	.create_ctx	= zstdn_o_create,
	.destroy_ctx	= zstdn_o_destroy,
	.setup_params	= zstdn_o_setup_params,
	.release_params	= zstdn_o_release_params,
	.name		= "zstdn_o",
};
