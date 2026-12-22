#!/usr/bin/env bash
# Build the whole image on a Linux x86_64 machine, one component after another.
#
# Usage: build-all.sh --out DIR --work DIR [--jobs N] [--app FILE] [--site DIR]
# The CI runs the same component scripts, each on its own runner.
# Meant for developers: one command from a clean checkout to the disk image.
# The toolchain is downloaded into --work and reused by later runs.
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions

# --app and --site are forwarded to the assembly step only.
extra=() rest=()
while [ $# -gt 0 ]; do
  case "$1" in
    --app | --site) extra+=("$1" "$2"); shift 2 ;;
    *) rest+=("$1"); shift ;;
  esac
done
parse_args "${rest[@]}"

# Install the pinned toolchain once, unless one is already activated.
if [ -z "${PENTIUM_LLVM_ROOT:-}" ]; then
  [ -x "$WORK/tc/toolchain/bin/$TARGET_TRIPLE-clang" ] \
    || "$REPO_ROOT/scripts/fetch-toolchain.sh" --out "$WORK/tc" --work "$WORK/tc"
  export PENTIUM_LLVM_ROOT="$WORK/tc/toolchain"
fi

# Each component gets its own output and work directory, as on its CI runner:
# no component can depend on files left by another one.
mkdir -p "$WORK/components"
for name in kernel busybox dropbear e2fsprogs; do
  "$REPO_ROOT/scripts/build-$name.sh" --out "$WORK/out/$name" --work "$WORK/$name" --jobs "$JOBS"
done
# Gather the same file layout that the CI obtains by downloading its artifacts.
cp "$WORK/out/kernel/bzImage" "$WORK/out"/{busybox/busybox,dropbear/dropbear,e2fsprogs/e2fsprogs}.tar \
  "$WORK/components/"
"$REPO_ROOT/scripts/assemble-rootfs.sh" --components "$WORK/components" \
  --out "$OUT" --work "$WORK/image" "${extra[@]}"
