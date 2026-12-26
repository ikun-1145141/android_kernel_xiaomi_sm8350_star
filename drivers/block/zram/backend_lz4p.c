// SPDX-License-Identifier: GPL-2.0-or-later

#include <linux/kernel.h>
#include <linux/lz4.h>
#include <linux/vmalloc.h>

#include "../../../lib/lz4p/lz4p.h"
#include "backend_lz4p.h"

static void lz4p_release_params(struct zcomp_params *params)
{
}

static int lz4p_setup_params(struct zcomp_params *params)
{
	return 0;
}

static int lz4p_create(struct zcomp_params *params, struct zcomp_ctx *ctx)
{
	BUILD_BUG_ON(LZ4_MEM_COMPRESS <
		     sizeof(struct lz4_hash_entry_t) * LZ4_COMPRESS_HASH_ENTRIES);

	ctx->context = vmalloc(LZ4_MEM_COMPRESS);
	if (!ctx->context)
		return -ENOMEM;
	return 0;
}

static void lz4p_destroy(struct zcomp_ctx *ctx)
{
	vfree(ctx->context);
	ctx->context = NULL;
}

static int lz4p_compress(struct zcomp_params *params, struct zcomp_ctx *ctx,
			 struct zcomp_req *req)
{
	int ret;

	ret = LZ4P_compress_default(req->src, req->dst,
				    req->src_len, req->dst_len, ctx->context);
	if (ret == 0) {
		req->dst_len = req->src_len;
		return 0;
	}
	if (ret < 0 || (size_t)ret > req->dst_len)
		return -EINVAL;
	req->dst_len = ret;
	return 0;
}

static int lz4p_decompress(struct zcomp_params *params, struct zcomp_ctx *ctx,
			   struct zcomp_req *req)
{
	int ret;

	ret = LZ4P_decompress_safe(req->src, req->dst,
				   req->src_len, req->dst_len, NULL);
	if (ret < 0 || (size_t)ret != req->dst_len)
		return -EINVAL;
	return 0;
}

const struct zcomp_ops backend_lz4p = {
	.compress	= lz4p_compress,
	.decompress	= lz4p_decompress,
	.create_ctx	= lz4p_create,
	.destroy_ctx	= lz4p_destroy,
	.setup_params	= lz4p_setup_params,
	.release_params	= lz4p_release_params,
	.name		= "lz4p",
};
