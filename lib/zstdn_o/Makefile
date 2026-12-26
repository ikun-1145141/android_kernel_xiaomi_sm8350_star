# SPDX-License-Identifier: GPL-2.0+ OR BSD-3-Clause

obj-$(CONFIG_ZSTDN_O_CODEC) += zstdn_o.o

ccflags-y += -I$(srctree)/lib/zstdn_o/include -include $(srctree)/lib/zstdn_o/include/zstdn_o_prefix.h

zstdn_o-y := \
	zstdn_o_api.o \
	zstd_compress_module.o \
	zstd_decompress_module.o \
	xxhash.o \
	common/debug.o \
	common/entropy_common.o \
	common/error_private.o \
	common/fse_decompress.o \
	common/zstd_common.o \
	compress/fse_compress.o \
	compress/hist.o \
	compress/huf_compress.o \
	compress/zstd_compress.o \
	compress/zstd_compress_literals.o \
	compress/zstd_compress_sequences.o \
	compress/zstd_compress_superblock.o \
	compress/zstd_double_fast.o \
	compress/zstd_fast.o \
	compress/zstd_lazy.o \
	compress/zstd_ldm.o \
	compress/zstd_opt.o \
	decompress/huf_decompress.o \
	decompress/zstd_ddict.o \
	decompress/zstd_decompress.o \
	decompress/zstd_decompress_block.o
