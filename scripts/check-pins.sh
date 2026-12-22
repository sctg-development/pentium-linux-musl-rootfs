#!/usr/bin/env bash
# Fast consistency gate, run first by the CI.
#
# Usage: check-pins.sh [TAG]
# Checks that every pin is filled in, that the boot loader configuration and the
# image script agree on the disk signature, and, for a release tag, that TAG,
# VERSION and CHANGELOG.md name the same version.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions

for pin in TOOLCHAIN_SHA256_X86_64 TOOLCHAIN_SHA256_AARCH64 LINUX_SHA256 BUSYBOX_SHA256 \
  DROPBEAR_SHA256 E2FSPROGS_SHA256; do
  [[ "${!pin}" =~ ^[0-9a-f]{64}$ ]] || die "$pin is not a sha256 in toolchain/versions.env"
done

# A mismatch here only shows as a kernel that cannot find its root file system.
grep -q 'label-id: 0x53505401' "$REPO_ROOT/scripts/assemble-rootfs.sh" \
  || die "disk signature missing from assemble-rootfs.sh"
grep -q 'PARTUUID=53505401-02' "$REPO_ROOT/config/syslinux.cfg" \
  || die "disk signature differs between assemble-rootfs.sh and syslinux.cfg"

version="$(cat "$REPO_ROOT/VERSION")"
if [ $# -gt 0 ]; then
  [ "$1" = "v$version" ] || die "tag $1 does not match VERSION $version"
  grep -q "^## \[$version\]" "$REPO_ROOT/CHANGELOG.md" || die "CHANGELOG.md has no section for $version"
fi
log "pins are consistent (rootfs $version, Linux $LINUX_VERSION, toolchain $TOOLCHAIN_VERSION)"
