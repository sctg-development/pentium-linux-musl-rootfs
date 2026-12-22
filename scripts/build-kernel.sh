#!/usr/bin/env bash
# Build the Linux longterm kernel for the analyser boards with clang and lld.
#
# Usage: build-kernel.sh --out DIR --work DIR [--jobs N]
# Result: DIR/bzImage and DIR/kernel.config (the final configuration).
#
# The configuration is "tinyconfig" plus config/kernel.fragment: every enabled
# feature is listed in one reviewable file instead of a full .config.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions
parse_args "$@"
require_toolchain

archive="$WORK/linux-$LINUX_VERSION.tar.xz"
fetch_verified "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VERSION%%.*}.x/linux-$LINUX_VERSION.tar.xz" \
  "$LINUX_SHA256" "$archive"
src="$WORK/linux-src"
unpack "$archive" "$src"

# LLVM="<bin>/" makes Kbuild use clang, ld.lld and llvm-* of the toolchain, not
# whatever the host has. The host programs of the build itself use gcc: the
# toolchain only targets i586.
kmake() {
  make -C "$src" ARCH=x86 LLVM="$TC/bin/" HOSTCC=gcc HOSTLD=ld HOSTAR=ar "$@"
}

kmake tinyconfig >/dev/null
# merge_config applies the fragment over tinyconfig; olddefconfig then resolves
# the dependencies.
(cd "$src" && ./scripts/kconfig/merge_config.sh -m .config "$REPO_ROOT/config/kernel.fragment" >/dev/null)
kmake olddefconfig >/dev/null

# Kconfig silently drops a symbol whose dependency is missing or which was
# renamed upstream. A missing disk or watchdog driver would only be noticed on
# the device, so every "=y" line must survive.
missing=""
while IFS= read -r line; do
  case "$line" in
    CONFIG_*=y) grep -qx "$line" "$src/.config" || missing="$missing $line" ;;
  esac
done < "$REPO_ROOT/config/kernel.fragment"
[ -z "$missing" ] || die "the kernel configuration lost:$missing"

kmake -j"$JOBS" bzImage >/dev/null
cp "$src/arch/x86/boot/bzImage" "$OUT/bzImage"
cp "$src/.config" "$OUT/kernel.config"
log "kernel ready: $OUT/bzImage ($(du -h "$OUT/bzImage" | cut -f1))"
