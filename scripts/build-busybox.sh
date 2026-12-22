#!/usr/bin/env bash
# Build BusyBox as one static i586 binary with its applet links.
#
# Usage: build-busybox.sh --out DIR --work DIR [--jobs N]
# Result: DIR/busybox.tar (/bin, /sbin, /usr/bin, /usr/sbin).
#
# BusyBox provides init, the shell, the file and network tools, mdev, ntpd and
# the i2c tools: one program to audit instead of dozens of packages.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions
parse_args "$@"
require_toolchain

archive="$WORK/busybox-$BUSYBOX_VERSION.tar.bz2"
fetch_verified "https://busybox.net/downloads/busybox-$BUSYBOX_VERSION.tar.bz2" "$BUSYBOX_SHA256" "$archive"
src="$WORK/busybox-src"
unpack "$archive" "$src"

# Start from the upstream default configuration, then force the few options of
# config/busybox.config. Each line replaces the default of the same symbol.
make -C "$src" HOSTCC=gcc defconfig >/dev/null
while IFS= read -r line; do
  case "$line" in
    CONFIG_*=*) symbol="${line%%=*}" ;;
    "# CONFIG_"*" is not set") symbol="${line#\# }"; symbol="${symbol%% *}" ;;
    *) continue ;;
  esac
  sed -i -E "/^(# )?${symbol}[ =]/d" "$src/.config"
  printf '%s\n' "$line" >> "$src/.config"
done < "$REPO_ROOT/config/busybox.config"
# "yes" feeds the default answer to symbols that a forced option has revealed.
# It dies of SIGPIPE when make exits, which pipefail would report as an error.
(set +o pipefail; yes "" | make -C "$src" HOSTCC=gcc oldconfig >/dev/null)

# A symbol silently dropped by Kconfig (renamed upstream) must not go unnoticed.
while IFS= read -r line; do
  case "$line" in
    CONFIG_*=y) grep -qx "$line" "$src/.config" || die "BusyBox lost the option $line" ;;
  esac
done < "$REPO_ROOT/config/busybox.config"

# CC is the toolchain wrapper: target, musl sysroot, -march and -static all come
# from its .cfg file. HOSTCC builds the generators that run on the build host.
make -C "$src" -j"$JOBS" HOSTCC=gcc CC="${CROSS}clang" AR="${CROSS}ar" NM="${CROSS}nm" \
  STRIP="${CROSS}strip" OBJCOPY="${CROSS}objcopy" OBJDUMP="${CROSS}objdump" SKIP_STRIP=n busybox
make -C "$src" HOSTCC=gcc CC="${CROSS}clang" CONFIG_PREFIX="$OUT/root" install >/dev/null
"${CROSS}strip" "$OUT/root/bin/busybox"

check_userland "$OUT/root"
pack_component busybox
