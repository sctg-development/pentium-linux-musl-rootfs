#!/usr/bin/env bash
# Install the pinned C toolchain for the current Linux host.
#
# Usage: fetch-toolchain.sh --out DIR --work DIR
# Result: DIR/toolchain, to be activated with ". DIR/toolchain/env.sh".
#
# The release archive is checked against the sha256 of versions.env, so a
# replaced release asset cannot enter a build.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions
parse_args "$@"

# The two hosts able to build the kernel: the archive name carries the triple.
case "$(uname -s)/$(uname -m)" in
  Linux/x86_64) triple=x86_64-unknown-linux-gnu; sha="$TOOLCHAIN_SHA256_X86_64" ;;
  Linux/aarch64) triple=aarch64-unknown-linux-gnu; sha="$TOOLCHAIN_SHA256_AARCH64" ;;
  *) die "the rootfs is built on Linux (use scripts/in-docker.sh elsewhere)" ;;
esac
[ -n "$sha" ] || die "no toolchain sha256 pinned for $triple in toolchain/versions.env"

name="pentium-llvm-linux-musl-toolchain-$TOOLCHAIN_VERSION-$triple"
fetch_verified "https://github.com/$TOOLCHAIN_REPO/releases/download/v$TOOLCHAIN_VERSION/$name.tar.xz" \
  "$sha" "$WORK/$name.tar.xz"
unpack "$WORK/$name.tar.xz" "$OUT/toolchain"
log "toolchain installed: . $OUT/toolchain/env.sh"
