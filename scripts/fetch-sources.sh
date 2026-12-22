#!/usr/bin/env bash
# Download the exact source archives of the components into a directory, so that
# a release can ship them beside its binaries (GPL "corresponding source").
#
# Usage: fetch-sources.sh DIR
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions
dir="${1:?usage: fetch-sources.sh DIR}"
mkdir -p "$dir"

fetch_verified "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VERSION%%.*}.x/linux-$LINUX_VERSION.tar.xz" \
  "$LINUX_SHA256" "$dir/linux-$LINUX_VERSION.tar.xz"
fetch_verified "https://busybox.net/downloads/busybox-$BUSYBOX_VERSION.tar.bz2" \
  "$BUSYBOX_SHA256" "$dir/busybox-$BUSYBOX_VERSION.tar.bz2"
fetch_verified "https://matt.ucc.asn.au/dropbear/releases/dropbear-$DROPBEAR_VERSION.tar.bz2" \
  "$DROPBEAR_SHA256" "$dir/dropbear-$DROPBEAR_VERSION.tar.bz2"
fetch_verified "https://mirrors.edge.kernel.org/pub/linux/kernel/people/tytso/e2fsprogs/v$E2FSPROGS_VERSION/e2fsprogs-$E2FSPROGS_VERSION.tar.xz" \
  "$E2FSPROGS_SHA256" "$dir/e2fsprogs-$E2FSPROGS_VERSION.tar.xz"
