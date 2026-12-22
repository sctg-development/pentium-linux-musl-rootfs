#!/usr/bin/env bash
# Build e2fsck and mke2fs as static i586 programs.
#
# Usage: build-e2fsprogs.sh --out DIR --work DIR [--jobs N]
# Result: DIR/e2fsprogs.tar (/sbin/e2fsck, /sbin/mke2fs, /etc/mke2fs.conf).
#
# The instrument is switched off without warning. The data partition must be
# checked at every boot, and can be recreated if it is beyond repair.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions
parse_args "$@"
require_toolchain

archive="$WORK/e2fsprogs-$E2FSPROGS_VERSION.tar.xz"
fetch_verified "https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v$E2FSPROGS_VERSION/e2fsprogs-$E2FSPROGS_VERSION.tar.xz" \
  "$E2FSPROGS_SHA256" "$archive"
src="$WORK/e2fsprogs-src"
unpack "$archive" "$src"

# Only the two programs are wanted: translations, defragmenter, debugfs, the
# uuid daemon and the image tools are left out. BUILD_CC builds the generators.
mkdir -p "$src/build"
(
  cd "$src/build"
  CC="${CROSS}clang" BUILD_CC=gcc AR="${CROSS}ar" RANLIB="${CROSS}ranlib" CFLAGS=-Os LDFLAGS=-static \
    ../configure --host="$TARGET_TRIPLE" --prefix=/ --enable-libuuid --enable-libblkid \
      --disable-nls --disable-defrag --disable-debugfs --disable-imager --disable-resizer \
      --disable-uuidd --disable-fuse2fs >/dev/null
)
# Build the libraries, then only the two programs: a plain "make" would compile
# the whole suite for nothing.
make -C "$src/build" -j"$JOBS" libs >/dev/null
make -C "$src/build" -j"$JOBS" -C e2fsck e2fsck >/dev/null
make -C "$src/build" -j"$JOBS" -C misc mke2fs mke2fs.conf >/dev/null

# mke2fs.conf defines the ext4 features; without it mke2fs would create a
# plain ext2 file system. fsck.ext4 and mkfs.ext4 are the names people type.
install -D -m 755 "$src/build/e2fsck/e2fsck" "$OUT/root/sbin/e2fsck"
install -D -m 755 "$src/build/misc/mke2fs" "$OUT/root/sbin/mke2fs"
install -D -m 644 "$src/build/misc/mke2fs.conf" "$OUT/root/etc/mke2fs.conf"
"${CROSS}strip" "$OUT/root/sbin/e2fsck" "$OUT/root/sbin/mke2fs"
ln -sfn e2fsck "$OUT/root/sbin/fsck.ext4"
ln -sfn mke2fs "$OUT/root/sbin/mkfs.ext4"

check_userland "$OUT/root"
pack_component e2fsprogs
