#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
out=${OUT_DIR:-"${root}-star-out"}

if [[ -z ${TOOLCHAIN_BIN:-} ]]; then
    for candidate in \
        "/mnt/skssd/mi11u-kernel/work-6.18-star-20261215/toolchains/android-ndk-r29/toolchains/llvm/prebuilt/linux-x86_64/bin" \
        "${ANDROID_NDK_BIN:-}" \
        "${ANDROID_NDK_HOME:-}/toolchains/llvm/prebuilt/linux-x86_64/bin" \
        "$HOME/Android/Sdk/ndk/29.0.14206865/toolchains/llvm/prebuilt/linux-x86_64/bin"; do
        if [[ -n "$candidate" && -x "$candidate/clang" && -x "$candidate/ld.lld" ]]; then
            TOOLCHAIN_BIN=$candidate
            break
        fi
    done
fi
if [[ -n ${TOOLCHAIN_BIN:-} ]]; then
    export PATH="$TOOLCHAIN_BIN:$PATH"
fi

if ! command -v clang >/dev/null 2>&1; then
    echo "clang not found; install Android NDK r29 or set TOOLCHAIN_BIN" >&2
    exit 1
fi
clang_version=$(clang --version 2>&1 | head -1)
if [[ "$clang_version" != *"clang version 21.0.0"* ]]; then
    echo "Expected Android NDK Clang 21.0.0, found: $clang_version" >&2
    exit 1
fi

mkdir -p "$out"
out=$(cd "$out" && pwd)
rm -f "$out/build-final.log"
build_log="$out/build.log"
exec > >(tee "$build_log") 2>&1

echo "Build started: $(date --iso-8601=seconds)"
echo "Source root: $root"
echo "Output directory: $out"

# Pass RUSTC=false so host rustc does not alter KCFI integer normalization or enable HAVE_RUST
args=(-C "$root" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1 RUSTC=false LOCALVERSION=)
jobs=${JOBS:-$(nproc)}
localversion=${STAR_LOCALVERSION:-"-android17-20261219-ikun-NekoMake-star-abogki576585092-4k"}

if [[ -f "$root/configs/star_6.18.65_verified.config" && ${REGEN_STAR_CONFIG:-0} != 1 ]]; then
    cp "$root/configs/star_6.18.65_verified.config" "$out/.config"
else
    cp "$root/configs/venus_6.18.65_verified.config" "$out/.config"
fi

"$root/scripts/config" --file "$out/.config" \
    --set-str LOCALVERSION "$localversion" \
    --disable LOCALVERSION_AUTO \
    --set-str CMDLINE "cgroup_disable=pressure mitigations=off sched_proxy_exec=0 androidboot.selinux=permissive" \
    --disable VENUS_BOOTTRACE \
    --disable KASAN \
    --disable DEBUG_INFO \
    --disable DEBUG_INFO_DWARF5 \
    --disable DEBUG_INFO_BTF \
    --disable DEBUG_INFO_BTF_MODULES \
    --enable DEBUG_INFO_NONE \
    --disable SCHED_CLASS_EXT \
    --disable WERROR \
    --set-str LD_ORPHAN_WARN_LEVEL "warn" \
    --enable MACH_XIAOMI \
    --enable MACH_XIAOMI_VENUS \
    --enable MACH_XIAOMI_STAR \
    --enable I2C_MUX \
    --enable I2C_QUP \
    --enable QCOM_GPI_DMA \
    --enable REGULATOR_QCOM_SPMI \
    --enable MFD_QCOM_PM8008 \
    --disable REGULATOR_QCOM_PM8008 \
    --enable MFD_I2C_PMIC \
    --enable REGULATOR_QTI_PM8008 \
    --enable QCOM_Q6V5_MSS \
    --enable QCOM_Q6V5_PAS \
    --enable QCOM_SYSMON \
    --enable QCOM_FASTRPC \
    --enable QCOM_TSENS \
    --enable QCOM_AOSS_QMP \
    --enable ZRAM_BACKEND_LZ4 \
    --enable ZRAM_DEF_COMP_LZ4 \
    --disable ZRAM_DEF_COMP_LZORLE \
    --set-str ZRAM_DEF_COMP "lz4"

make "${args[@]}" olddefconfig

# Verify critical Star config invariants before building
python3 - "$out/.config" "$localversion" <<'PYVERIFY'
import pathlib, sys
cfg_path, want_lv = pathlib.Path(sys.argv[1]), f'"{sys.argv[2]}"'
vals = {}
for line in cfg_path.read_text().splitlines():
    if line.startswith('CONFIG_') and '=' in line:
        k, v = line.split('=', 1)
        vals[k] = v
        if k.startswith('CONFIG_KSU'):
            raise SystemExit(f'Unexpected KSU config present: {line}')
    elif line.startswith('# CONFIG_') and line.endswith(' is not set'):
        vals[line[2:-11]] = 'n'

expected = {
    'CONFIG_MACH_XIAOMI_STAR': 'y',
    'CONFIG_MACH_XIAOMI_VENUS': 'y',
    'CONFIG_ANDROID_BINDER_IPC': 'y',
    'CONFIG_ANDROID_BINDERFS': 'y',
    'CONFIG_REGULATOR_RPMH': 'y',
    'CONFIG_REGULATOR_QCOM_SPMI': 'y',
    'CONFIG_REGULATOR_QTI_PM8008': 'y',
    'CONFIG_MFD_I2C_PMIC': 'y',
    'CONFIG_I2C_QUP': 'y',
    'CONFIG_QCOM_GPI_DMA': 'y',
    'CONFIG_QCOM_FASTRPC': 'y',
    'CONFIG_QCOM_Q6V5_PAS': 'y',
    'CONFIG_QCOM_Q6V5_MSS': 'y',
    'CONFIG_USB_DWC3_MSM': 'y',
    'CONFIG_CFI': 'y',
    'CONFIG_CFI_ICALL_NORMALIZE_INTEGERS': 'y',
    'CONFIG_HAVE_RUST': 'n',
    'CONFIG_HAVE_CFI_ICALL_NORMALIZE_INTEGERS_RUSTC': 'n',
    'CONFIG_KASAN': 'n',
    'CONFIG_DEBUG_INFO_BTF': 'n',
    'CONFIG_DEBUG_INFO_NONE': 'y',
    'CONFIG_SCHED_CLASS_EXT': 'n',
    'CONFIG_ZRAM_BACKEND_LZ4': 'y',
    'CONFIG_ZRAM_DEF_COMP': '"lz4"',
    'CONFIG_LOCALVERSION': want_lv,
    'CONFIG_LOCALVERSION_AUTO': 'n',
}
bad = {k: (w, vals.get(k, 'n')) for k, w in expected.items() if vals.get(k, 'n') != w}
if bad:
    raise SystemExit('Star 6.18 config verification FAILED: ' + repr(bad))
print('Star 6.18 profile config verification: PASS')
PYVERIFY

make "${args[@]}" KBUILD_MODPOST_WARN= -j"$jobs" Image Image.gz modules

{
    echo "Build completed: $(date --iso-8601=seconds)"
    echo "Runtime kernel release: $(cat "$out/include/config/kernel.release")"
    echo "Image: $out/arch/arm64/boot/Image ($(stat -c '%s' "$out/arch/arm64/boot/Image") bytes)"
    echo "Image SHA-256: $(sha256sum "$out/arch/arm64/boot/Image" | awk '{print $1}')"
    echo "Image.gz: $out/arch/arm64/boot/Image.gz ($(stat -c '%s' "$out/arch/arm64/boot/Image.gz") bytes)"
    echo "Image.gz SHA-256: $(sha256sum "$out/arch/arm64/boot/Image.gz" | awk '{print $1}')"
    echo "modules.order entries: $(wc -l < "$out/modules.order")"
} | tee "$out/build-final.log"
