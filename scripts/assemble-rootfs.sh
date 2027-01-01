#!/usr/bin/env bash
# Assemble the component archives into a root file system and a bootable
# CompactFlash image. Needs no root privilege.
#
# Usage: assemble-rootfs.sh --components DIR --out DIR --work DIR
#                           [--app FILE] [--site DIR]
#   --components  directory with busybox.tar, dropbear.tar, e2fsprogs.tar, bzImage
#   --app         analyser program (static i586), installed as /usr/local/bin/spotsulf
#   --site        files copied onto the data partition (network.conf, ssh keys,
#                 etc/spotsulf/spotsulf.toml...), see site.example/
# Results in --out: rootfs.tar.xz, bzImage, disk.img.xz, SHA256SUMS.
# The image is assembled on files only (mtools, mke2fs -d, sfdisk on a file):
# no loop device, mount or root privilege, so it works in CI and in containers.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions

# Own options are taken out here; the rest goes to the parser shared with the
# component scripts (--out, --work, --jobs).
COMPONENTS="" APP="" SITE="" rest=()
while [ $# -gt 0 ]; do
  case "$1" in
    --components) COMPONENTS="$2"; shift 2 ;;
    --app) APP="$2"; shift 2 ;;
    --site) SITE="$2"; shift 2 ;;
    *) rest+=("$1"); shift ;;
  esac
done
parse_args "${rest[@]}"
require_toolchain
[ -d "$COMPONENTS" ] || die "--components DIR is required"
# Fail before doing any work when the host lacks an image tool.
for tool in mke2fs debugfs mkfs.vfat mcopy sfdisk syslinux fakeroot xz; do
  command -v "$tool" >/dev/null 2>&1 || die "host tool missing: $tool"
done
mbr=/usr/lib/syslinux/mbr/mbr.bin
[ -f "$mbr" ] || die "syslinux MBR code not found (package syslinux-common)"

VERSION="$(cat "$REPO_ROOT/VERSION")"
# Two trees: the system (read-only on the device) and the initial content of the
# writable data partition. Both start empty, so a rebuild cannot keep old files.
tree="$WORK/tree"
data="$WORK/data"
rm -rf "$tree" "$data"
mkdir -p "$tree" "$data" "$WORK/parts"

# --- 1. Root file system ------------------------------------------------------
# Component archives first, then the overlay: files of the repository win over
# anything a package installed under the same name.
for name in busybox dropbear e2fsprogs; do
  tar -xf "$COMPONENTS/$name.tar" -C "$tree"
done
cp -R "$REPO_ROOT/rootfs/overlay/." "$tree/"
# Mount points, then the links that move writable state to /data or /run, the
# only places that can be written on a read-only root.
mkdir -p "$tree"/{dev,proc,sys,tmp,run,data,root,var/log,var/lib,usr/local/bin,etc}
ln -sfn /data/etc/spotsulf "$tree/etc/spotsulf"
ln -sfn /data/var/spotsulf "$tree/var/lib/spotsulf"
ln -sfn /data/dropbear "$tree/etc/dropbear"
ln -sfn /data/ssh "$tree/root/.ssh"
ln -sfn /run/resolv.conf "$tree/etc/resolv.conf"
ln -sfn /run "$tree/var/run"
echo "$VERSION" > "$tree/etc/rootfs-version"
if [ -n "$APP" ]; then
  install -m 755 "$APP" "$tree/usr/local/bin/spotsulf"
  log "application installed"
fi
# Last gate: the assembled tree, application included.
check_userland "$tree"

# --- 2. Data partition content ------------------------------------------------
mkdir -p "$data"/{etc/spotsulf,var/spotsulf,dropbear,ssh}
# Site files (keys, network, application settings) are optional: a published
# image contains none, so no key or address is ever shipped in a release.
[ -z "$SITE" ] || cp -R "$SITE/." "$data/"
chmod 700 "$data/ssh" "$data/dropbear"
[ ! -f "$data/ssh/authorized_keys" ] || chmod 600 "$data/ssh/authorized_keys"

# The plain tarball is for people who partition a card themselves.
# Ownership is forced to root, whatever user ran the build.
tar -C "$tree" --owner=0 --group=0 --numeric-owner --sort=name -cJf "$OUT/rootfs.tar.xz" .
cp "$COMPONENTS/bzImage" "$OUT/bzImage"

# --- 3. Disk image ------------------------------------------------------------
# Sizes in MiB. The total fits a 256 MB CompactFlash.
boot_mb=16 root_mb=64 data_mb=128
parts="$WORK/parts"
rm -f "$parts"/* "$WORK/disk.img"

# Boot partition: FAT16 with the kernel; syslinux installs into the file.
truncate -s "${boot_mb}M" "$parts/boot.img"
mkfs.vfat -F 16 -n BOOT "$parts/boot.img" >/dev/null
mcopy -i "$parts/boot.img" "$COMPONENTS/bzImage" ::vmlinuz
mcopy -i "$parts/boot.img" "$REPO_ROOT/config/syslinux.cfg" ::syslinux.cfg
# Form feed: clears the screen (config/syslinux.cfg).
printf '\014' >"$WORK/clear.msg"
mcopy -i "$parts/boot.img" "$WORK/clear.msg" ::clear.msg
syslinux --install "$parts/boot.img"

# ext4 partitions are populated from directories (-d). fakeroot records root as
# the owner of every file without running the build as root.
make_ext4() {
  local label="$1" dir="$2" size="$3" file="$4"
  truncate -s "${size}M" "$file"
  # shellcheck disable=SC2016  # expanded by the inner shell, on purpose
  fakeroot sh -c 'chown -R 0:0 "$1" && mke2fs -q -t ext4 -L "$2" -d "$1" "$3"' _ "$dir" "$label" "$file"
}
make_ext4 root "$tree" "$root_mb" "$parts/root.img"
if [ -n "$APP" ]; then
  # The two rights of the application (docs/design.md), as the kernel stores them:
  # version 2 with the "effective" flag, then permitted and inheritable, low words
  # first. 0x20400 is CAP_SYS_RAWIO (17) and CAP_NET_BIND_SERVICE (10).
  # Written in the image: fakeroot and tar do not carry this attribute.
  printf '\001\000\000\002\000\004\002\000\000\000\000\000\000\000\000\000\000\000\000\000' >"$WORK/rights"
  debugfs -w -R "ea_set -f $WORK/rights /usr/local/bin/spotsulf security.capability" "$parts/root.img" 2>/dev/null
  # debugfs always exits with 0: ask for the attribute instead.
  debugfs -R "ea_list /usr/local/bin/spotsulf" "$parts/root.img" 2>/dev/null | grep -q security.capability \
    || die "cannot give its rights to the application"
fi
make_ext4 data "$data" "$data_mb" "$parts/data.img"

# Partition table. The first partition starts at 1 MiB; "label-id" is the disk
# signature that config/syslinux.cfg refers to through PARTUUID.
truncate -s "$((1 + boot_mb + root_mb + data_mb))M" "$WORK/disk.img"
sfdisk --quiet "$WORK/disk.img" <<PART
label: dos
label-id: 0x53505401
unit: sectors
start=2048, size=$((boot_mb * 2048)), type=6, bootable
size=$((root_mb * 2048)), type=83
size=$((data_mb * 2048)), type=83
PART
# Boot code only (first 440 bytes): the partition table stays untouched.
dd if="$mbr" of="$WORK/disk.img" bs=440 count=1 conv=notrunc status=none
offset=1
# Copy each partition image at its offset; "sparse" keeps the file small.
for spec in "boot:$boot_mb" "root:$root_mb" "data:$data_mb"; do
  dd if="$parts/${spec%%:*}.img" of="$WORK/disk.img" bs=1M seek="$offset" conv=notrunc,sparse status=none
  offset=$((offset + ${spec##*:}))
done

xz -T0 -6 -c "$WORK/disk.img" > "$OUT/disk.img.xz"
(cd "$OUT" && sha256sum bzImage disk.img.xz rootfs.tar.xz > SHA256SUMS)
log "image ready: $OUT/disk.img.xz ($(du -h "$OUT/disk.img.xz" | cut -f1)), raw copy in $WORK/disk.img"
