#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Helpers for strict Venus Android boot-v3 images (no device I/O)."""
import ctypes
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import struct
import tempfile
import zlib

PAGE = 4096
V3_HEADER = 1580


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def align(size, boundary=PAGE):
    return (size + boundary - 1) // boundary * boundary


def stamp(path):
    s = path.stat()
    return (s.st_dev, s.st_ino, s.st_size, s.st_mtime_ns, s.st_ctime_ns)


def gzip_one(data, label):
    decoder = zlib.decompressobj(31)
    raw = decoder.decompress(data) + decoder.flush()
    require(decoder.eof and not decoder.unused_data and not decoder.unconsumed_tail,
            label + ': incomplete gzip or extra data/member')
    return raw


def parse_boot(data):
    require(len(data) >= PAGE and data[:8] == b'ANDROID!', 'invalid Android boot header')
    kernel_size, ramdisk_size = struct.unpack_from('<II', data, 8)
    header_size = struct.unpack_from('<I', data, 20)[0]
    version = struct.unpack_from('<I', data, 40)[0]
    require(version == 3 and header_size == V3_HEADER, 'only boot v3/header_size=1580 supported')
    require(kernel_size > 0 and ramdisk_size > 0, 'kernel and ramdisk must be nonempty')
    ramdisk_start = PAGE + align(kernel_size)
    end = ramdisk_start + align(ramdisk_size)
    require(len(data) == end, 'boot size mismatch: truncated image or unexpected trailing data')
    for label, padding in [('header', data[header_size:PAGE]),
                           ('kernel', data[PAGE + kernel_size:ramdisk_start]),
                           ('ramdisk', data[ramdisk_start + ramdisk_size:end])]:
        require(not any(padding), label + ': nonzero alignment padding unsupported')
    return data[:PAGE], data[PAGE:PAGE + kernel_size], data[ramdisk_start:ramdisk_start + ramdisk_size]


def kernel_info(data):
    raw = gzip_one(data, 'kernel') if data.startswith(b'\x1f\x8b') else data
    require(len(raw) >= 64 and raw[56:60] == b'ARM\x64', 'kernel: missing ARM64 Image magic')
    banners = [match.group().decode('utf-8', errors='replace') for match in
               re.finditer(rb'Linux version [0-9][^\x00\r\n]{1,2048}', raw)]
    numbered = list(dict.fromkeys(banner for banner in banners
                                 if re.search(r'#\d+\b', banner)))
    require(len(numbered) <= 1, 'kernel: conflicting numbered Linux banners')
    banner = numbered[0] if numbered else (banners[0] if banners else None)
    build = re.search(r'#(\d+)\b', banner or '')
    return {'banner': banner, 'expected_build': int(build.group(1)) if build else None,
            'uncompressed_bytes': len(raw), 'uncompressed_sha256': sha(raw)}


def rename_noreplace(source, target):
    libc = ctypes.CDLL(None, use_errno=True)
    rename = getattr(libc, 'renameat2', None)
    require(rename is not None, 'atomic no-replace publication requires Linux renameat2')
    rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    if rename(-100, os.fsencode(source), -100, os.fsencode(target), 1):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(target))


def publish(output, image, manifest):
    metadata = output.with_suffix('.json')
    require(output != metadata, '--output must not have a .json extension')
    require(output.parent.is_dir(), 'output parent directory must already exist')
    require(not os.path.lexists(output) and not os.path.lexists(metadata),
            'refusing to overwrite an existing image or manifest')
    temporaries, published_metadata, committed = [], None, False
    try:
        payloads = [json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True).encode() + b'\n', image]
        for target, payload in zip((metadata, output), payloads):
            with tempfile.NamedTemporaryFile(prefix='.' + target.name + '.', dir=target.parent,
                                             delete=False) as stream:
                temporary = Path(stream.name)
                temporaries.append(temporary)
                os.fchmod(stream.fileno(), 0o644)
                stream.write(payload)
                stream.flush()
                os.fsync(stream.fileno())
        published_metadata = stamp(temporaries[0])
        rename_noreplace(temporaries[0], metadata)
        rename_noreplace(temporaries[1], output)
        committed = True
        descriptor = os.open(output.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(descriptor)
        finally:
            os.close(descriptor)
    finally:
        for temporary in temporaries:
            temporary.unlink(missing_ok=True)
        if not committed and published_metadata and metadata.exists():
            if stamp(metadata)[:3] == published_metadata[:3]:
                metadata.unlink()
    return metadata
