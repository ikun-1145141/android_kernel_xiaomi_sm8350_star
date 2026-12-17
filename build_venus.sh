#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
# The ROM-compatible profile is the default output. Keep experimental builds
# separate by setting OUT_DIR explicitly.
out=${OUT_DIR:-"${root}-rom-compat-out"}

# Reuse the toolchain that produced the verified Venus Android 17 kernel:
# NDK r29 / Clang 21. Honor explicit paths first, then discover local SDKs.
if [[ -z ${TOOLCHAIN_BIN:-} ]]; then
    ndk_candidates=()
    [[ -z ${ANDROID_NDK_BIN:-} ]] || ndk_candidates+=("$ANDROID_NDK_BIN")
    for sdk_root in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}"; do
        [[ -n "$sdk_root" ]] || continue
        ndk_candidates+=("$sdk_root/ndk/29.0.14206865/toolchains/llvm/prebuilt/linux-x86_64/bin")
    done
    for ndk_root in "${ANDROID_NDK_HOME:-}" "$HOME/Android/Sdk/ndk/29.0.14206865" \
                    "$HOME/android_kernel_xiaomi_sm8350_venus/Sdk/ndk/29.0.14206865"; do
        [[ -n "$ndk_root" ]] || continue
        ndk_candidates+=("$ndk_root/toolchains/llvm/prebuilt/linux-x86_64/bin" "$ndk_root/bin" "$ndk_root")
    done
    for candidate in "${ndk_candidates[@]}"; do
        if [[ -x "$candidate/clang" && -x "$candidate/ld.lld" ]]; then
            TOOLCHAIN_BIN=$candidate
            break
        fi
    done
fi
if [[ -n ${TOOLCHAIN_BIN:-} ]]; then
    export PATH="$TOOLCHAIN_BIN:$PATH"
fi
# Kconfig records the Rust toolchain version when it is available.
[[ ! -d "$HOME/.cargo/bin" ]] || export PATH="$HOME/.cargo/bin:$PATH"
if ! command -v clang >/dev/null 2>&1; then
    echo "clang not found; install Android NDK r29 or set TOOLCHAIN_BIN" >&2
    exit 1
fi
clang_version=$(clang --version 2>&1 | head -1)
if [[ "$clang_version" != *"clang version 21.0.0"* ]]; then
    echo "Expected the verified Android NDK Clang 21.0.0, found: $clang_version" >&2
    echo "Set TOOLCHAIN_BIN to NDK r29's toolchains/llvm/prebuilt/linux-x86_64/bin" >&2
    exit 1
fi

mkdir -p "$out"
out=$(cd "$out" && pwd)
# Keep the active output directory self-describing; never leave an old success
# summary beside a failed or interrupted build.
rm -f "$out/build-final.log"
build_log="$out/build.log"
exec > >(tee "$build_log") 2>&1
echo "Build started: $(date --iso-8601=seconds)"
echo "Source root: $root"
echo "Output directory: $out"
args=(-C "$root" O="$out" ARCH=arm64 LLVM=1 LLVM_IAS=1)
jobs=${JOBS:-$(nproc)}
version=$(make -s --no-print-directory "${args[@]}" kernelversion)
if [[ $version != 6.18.65 ]]; then
    echo "Expected Linux 6.18.65, found $version" >&2
    exit 1
fi

# Reproduce the requested boot identity without changing the source version,
# compiler selection or board configuration. Use "none" for native metadata.
identity_profile=${VENUS_BUILD_IDENTITY:-"$root/scripts/venus_18p_build_identity.json"}
if [[ $identity_profile != none ]]; then
    identity_env=$(python3 -B "$root/scripts/venus_kernel_identity.py" \
        --profile "$identity_profile" --emit-shell)
    eval "$identity_env"
    args+=(KERNELRELEASE="$VENUS_KERNEL_RELEASE")
    echo "Kernel display identity: $VENUS_KERNEL_RELEASE"
    echo "Actual source version: $version"
fi

# First build uses the complete ROM configuration. Older output directories
# may still have the Venus /metadata logger enabled.
# REUSE_CONFIG=0 explicitly regenerates the board defconfig.
if [[ ${REUSE_CONFIG:-1} == 1 ]]; then
    if [[ ! -f $out/.config ]]; then
        cp "$root/configs/venus_6.18.65_verified.config" "$out/.config"
    elif grep -Fxq 'CONFIG_VENUS_BOOTTRACE=y' "$out/.config"; then
        "$root/scripts/config" --file "$out/.config" --disable VENUS_BOOTTRACE
    fi
    make "${args[@]}" olddefconfig
else
    make "${args[@]}" venus_defconfig
fi

check_venus_profile_config() {
    python3 - "$out/.config" <<'PYCONFIG'
import pathlib, sys
values = {}
for line in pathlib.Path(sys.argv[1]).read_text().splitlines():
    if line.startswith('CONFIG_') and '=' in line:
        key, value = line.split('=', 1)
        values[key] = value
    elif line.startswith('# CONFIG_') and line.endswith(' is not set'):
        values[line[2:-11]] = 'n'
expected = {
    'CONFIG_VENUS_BOOTTRACE': 'n',
    'CONFIG_LOCALVERSION': '"-venus-bsp618"',
    'CONFIG_LOCALVERSION_AUTO': 'y',
    'CONFIG_MODULES': 'y',
    'CONFIG_XIAOMI_METIS_PERSIST_VIP': 'y',
    'CONFIG_XIAOMI_MINET': 'y',
    'CONFIG_VENUS_POWERINSIGHT_GPU': 'y',
    'CONFIG_VENUS_POWERINSIGHT_MODEM': 'y',
}
bad = {key: (want, values.get(key, 'n')) for key, want in expected.items()
       if values.get(key, 'n') != want}
if bad:
    raise SystemExit('Not the verified Venus ROM-compatible config: ' + repr(bad))
print('Venus ROM profile config: PASS')
PYCONFIG
}
check_venus_profile_config

make "${args[@]}" KBUILD_MODPOST_WARN= -j"$jobs" Image.gz modules
identity_result="SKIPPED"
if [[ $identity_profile != none ]]; then
    python3 -B "$root/scripts/venus_kernel_identity.py" \
        --profile "$identity_profile" --verify-out "$out"
    identity_result="PASS"
fi
image_sha=$(sha256sum "$out/arch/arm64/boot/Image.gz" | awk '{print $1}')
config_sha=$(sha256sum "$out/.config" | awk '{print $1}')
source_branch=$(git -C "$root" branch --show-current 2>/dev/null || echo unknown)
source_commit=$(git -C "$root" rev-parse HEAD 2>/dev/null || echo unknown)
if [[ -z $(git -C "$root" status --porcelain 2>/dev/null) ]]; then
    source_state=clean
else
    source_state=dirty
fi
{
    echo "Build completed: $(date --iso-8601=seconds)"
    echo "Source root: $root"
    echo "Source branch: $source_branch"
    echo "Source commit: $source_commit"
    echo "Source worktree: $source_state"
    echo "Source kernelversion: $version"
    echo "Runtime kernel release: $(cat "$out/include/config/kernel.release")"
    echo "Clang: $(command -v clang) ($clang_version)"
    echo "Kernel identity verification: $identity_result"
    echo "Config SHA-256: $config_sha"
    echo "Image.gz: $out/arch/arm64/boot/Image.gz"
    echo "Image.gz SHA-256: $image_sha"
    echo "modules.order entries: $(wc -l < "$out/modules.order")"
} | tee "$out/build-final.log"
