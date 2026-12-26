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
[[ ! -d "$HOME/.cargo/bin" ]] || export PATH="$HOME/.cargo/bin:$PATH"

if ! command -v clang >/dev/null 2>&1; then
    echo "clang not found; install Android NDK r29 or set TOOLCHAIN_BIN" >&2
    exit 1
fi
clang_version=$(clang --version 2>&1 | head -1)
if [[ "$clang_version" != *"clang version 21.0.0"* ]]; then
    echo "Expected Android NDK Clang 21.0.0, found: $clang_version" >&2
    exit 1
fi

# Official GKI 6.18 LKM Split-BTF ABI requires pahole >= 1.27 and host rustc for KCFI integer normalization
pahole_cmd=${PAHOLE:-pahole}
if ! command -v "$pahole_cmd" >/dev/null 2>&1; then
    echo "pahole >= 1.27 is required for GKI 6.18 LKM BTF compatibility" >&2
    exit 1
fi
if ! command -v rustc >/dev/null 2>&1; then
    echo "rustc is required on PATH for GKI 6.18 KCFI integer normalization compatibility" >&2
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
echo "Clang: $(command -v clang) ($clang_version)"
echo "pahole: $(command -v "$pahole_cmd") ($("$pahole_cmd" --version))"
echo "rustc: $(command -v rustc) ($(rustc --version))"

args=(-C "$root" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1 PAHOLE="$pahole_cmd" LOCALVERSION=)
jobs=${JOBS:-$(nproc)}
# yymmdd placeholder is replaced with the build date (utsrelease max 64 chars)
build_date=${STAR_BUILD_DATE:-$(date +%y%m%d)}
if [[ ${#build_date} -eq 8 && $build_date =~ ^[0-9]{8}$ ]]; then
    build_date=${build_date: -6}
fi
localversion=${STAR_LOCALVERSION:-"-android17-5-${build_date}-ikun-NekoMake-star-abogki576585092-4k"}

if [[ -f "$root/configs/star_6.18.65_verified.config" && ${REGEN_STAR_CONFIG:-0} != 1 ]]; then
    cp "$root/configs/star_6.18.65_verified.config" "$out/.config"
else
    cp "$root/configs/venus_6.18.65_verified.config" "$out/.config"
fi

"$root/scripts/config" --file "$out/.config" \
    --set-str LOCALVERSION "$localversion" \
    --disable LOCALVERSION_AUTO \
    --set-str CMDLINE "cgroup_disable=pressure mitigations=off sched_proxy_exec=0" \
    --enable CMDLINE_EXTEND \
    --disable VENUS_BOOTTRACE \
    --disable WERROR \
    --set-str LD_ORPHAN_WARN_LEVEL "warn" \
    --enable MODULES \
    --enable MODULE_UNLOAD \
    --disable MODVERSIONS \
    --enable BOOT_CONFIG \
    --disable BOOT_CONFIG_FORCE \
    --disable BOOT_CONFIG_EMBED \
    --enable KALLSYMS \
    --enable KALLSYMS_ALL \
    --enable KPROBES \
    --enable FORTIFY_SOURCE \
    --enable SLAB_BUCKETS \
    --enable MEM_ALLOC_PROFILING \
    --disable MEM_ALLOC_PROFILING_ENABLED_BY_DEFAULT \
    --disable MEM_ALLOC_PROFILING_DEBUG \
    --enable KASAN \
    --enable KASAN_HW_TAGS \
    --disable KASAN_GENERIC \
    --disable KASAN_SW_TAGS \
    --enable KASAN_VMALLOC \
    --disable KASAN_EXTRA_INFO \
    --enable VIRTUALIZATION \
    --enable KVM \
    --enable STACKTRACE_BUILD_ID \
    --enable DYNAMIC_DEBUG_CORE \
    --module KUNIT \
    --disable KUNIT_ALL_TESTS \
    --disable KUNIT_TEST \
    --disable KUNIT_EXAMPLE_TEST \
    --disable DEBUG_INFO_NONE \
    --enable DEBUG_INFO \
    --enable DEBUG_INFO_DWARF5 \
    --enable DEBUG_INFO_BTF \
    --enable DEBUG_INFO_BTF_MODULES \
    --disable MODULE_ALLOW_BTF_MISMATCH \
    --disable LTO_NONE \
    --enable LTO_CLANG_THIN \
    --enable CFI \
    --enable CFI_ICALL_NORMALIZE_INTEGERS \
    --disable CFI_PERMISSIVE \
    --enable SHADOW_CALL_STACK \
    --enable SCHED_CLASS_EXT \
    --enable SCHED_PROXY_EXEC \
    --enable SCHED_WALT \
    --enable GKI_DYNAMIC_TASK_STRUCT_SIZE \
    --set-val GKI_TASK_STRUCT_VENDOR_SIZE_MAX 1280 \
    --enable MEMCG_V1 \
    --enable MACH_XIAOMI \
    --enable MACH_XIAOMI_VENUS \
    --enable MACH_XIAOMI_STAR \
    --enable BQ2597X \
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
    --set-str ZRAM_DEF_COMP "lz4" \
    --set-str EXTRA_FIRMWARE "" \
    --set-str EXTRA_FIRMWARE_DIR "" \
    --enable KSU_SUSFS \
    --enable KSU_SUSFS_SUS_PATH \
    --enable KSU_SUSFS_SUS_MOUNT \
    --enable KSU_SUSFS_SUS_KSTAT \
    --enable KSU_SUSFS_SPOOF_UNAME \
    --enable KSU_SUSFS_ENABLE_LOG \
    --enable KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
    --enable KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
    --enable KSU_SUSFS_OPEN_REDIRECT \
    --enable KSU_SUSFS_SUS_MAP \
    --enable KSU_SUSFS_PRIORITY_UID_FILTER

make "${args[@]}" olddefconfig

# Verify both Star hardware drivers AND GKI 6.18 LKM binary ABI invariants
python3 - "$out/.config" "$localversion" <<'PYVERIFY'
import pathlib, sys
cfg_path, want_lv = pathlib.Path(sys.argv[1]), f'"{sys.argv[2]}"'
vals = {}
for line in cfg_path.read_text().splitlines():
    if line.startswith('CONFIG_') and '=' in line:
        k, v = line.split('=', 1)
        vals[k] = v
        if k == 'CONFIG_KSU' or (k.startswith('CONFIG_KSU_') and not k.startswith('CONFIG_KSU_SUSFS')):
            raise SystemExit(f'Unexpected built-in KSU config present: {line}')
    elif line.startswith('# CONFIG_') and line.endswith(' is not set'):
        vals[line[2:-11]] = 'n'

expected = {
    'CONFIG_MACH_XIAOMI_STAR': 'y',
    'CONFIG_MACH_XIAOMI_VENUS': 'y',
    'CONFIG_BQ2597X': 'y',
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
    'CONFIG_ZRAM_BACKEND_LZ4': 'y',
    'CONFIG_ZRAM_DEF_COMP': '"lz4"',
    'CONFIG_EXTRA_FIRMWARE': '""',
    'CONFIG_LOCALVERSION': want_lv,
    'CONFIG_LOCALVERSION_AUTO': 'n',
    # GKI 6.18 Official LKM ABI invariants (SukiSU / ReSukiSU / KernelSU LKM)
    'CONFIG_MODULES': 'y',
    'CONFIG_MODULE_UNLOAD': 'y',
    'CONFIG_MODVERSIONS': 'n',
    'CONFIG_BOOT_CONFIG': 'y',
    'CONFIG_BOOT_CONFIG_FORCE': 'n',
    'CONFIG_KALLSYMS_ALL': 'y',
    'CONFIG_KPROBES': 'y',
    'CONFIG_KASAN': 'y',
    'CONFIG_KASAN_HW_TAGS': 'y',
    'CONFIG_KASAN_VMALLOC': 'y',
    'CONFIG_DEBUG_INFO_DWARF5': 'y',
    'CONFIG_DEBUG_INFO_BTF': 'y',
    'CONFIG_DEBUG_INFO_BTF_MODULES': 'y',
    'CONFIG_LTO_CLANG_THIN': 'y',
    'CONFIG_CFI': 'y',
    'CONFIG_CFI_ICALL_NORMALIZE_INTEGERS': 'y',
    'CONFIG_HAVE_RUST': 'y',
    'CONFIG_HAVE_CFI_ICALL_NORMALIZE_INTEGERS_RUSTC': 'y',
    'CONFIG_SCHED_CLASS_EXT': 'y',
    'CONFIG_SCHED_PROXY_EXEC': 'y',
    'CONFIG_GKI_DYNAMIC_TASK_STRUCT_SIZE': 'y',
    'CONFIG_STACKTRACE_BUILD_ID': 'y',
    'CONFIG_DYNAMIC_DEBUG_CORE': 'y',
    # Standalone SUSFS v2.4.0 invariants
    'CONFIG_KSU_SUSFS': 'y',
    'CONFIG_KSU_SUSFS_SUS_PATH': 'y',
    'CONFIG_KSU_SUSFS_SUS_MOUNT': 'y',
    'CONFIG_KSU_SUSFS_SUS_KSTAT': 'y',
    'CONFIG_KSU_SUSFS_SPOOF_UNAME': 'y',
    'CONFIG_KSU_SUSFS_ENABLE_LOG': 'y',
    'CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS': 'y',
    'CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG': 'y',
    'CONFIG_KSU_SUSFS_OPEN_REDIRECT': 'y',
    'CONFIG_KSU_SUSFS_SUS_MAP': 'y',
    'CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER': 'y',
}
bad = {k: (w, vals.get(k, 'n')) for k, w in expected.items() if vals.get(k, 'n') != w}
if bad:
    raise SystemExit('Star 6.18 LKM-ABI config verification FAILED: ' + repr(bad))
print('Star 6.18 hardware + GKI LKM-ABI config verification: PASS')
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
