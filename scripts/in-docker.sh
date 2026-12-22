#!/usr/bin/env bash
# Run a command of this repository inside the Linux build environment.
#
# Usage: scripts/in-docker.sh scripts/build-all.sh --out /out --work /work
#        scripts/in-docker.sh scripts/test-qemu.py /work/image/disk.img
# /out is ./out on the host. /work is a Docker volume, not a host folder: the
# kernel sources contain files that differ only in case, which the default
# macOS file system cannot hold, and bind mounts are slow.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
docker build --quiet --platform linux/amd64 -t pentium-rootfs-build -f "$repo/Dockerfile.build" "$repo" >/dev/null
mkdir -p "$repo/out"
exec docker run --rm --platform linux/amd64 \
  -v "$repo":/repo:ro -v "$repo/out":/out -v pentium-rootfs-work:/work -w /repo \
  pentium-rootfs-build "$@"
