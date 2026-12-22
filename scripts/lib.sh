#!/usr/bin/env bash
# Helpers shared by every build script of the rootfs. Source it, do not run it.
#
# It gives all component scripts the same command line (--out, --work, --jobs),
# the same verified download and the same toolchain discovery, so that each
# component can be built alone, on its own CI runner.
# shellcheck disable=SC2034  # variables are read by the sourcing scripts

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# log MESSAGE...: progress line, prefixed so it stands out in build noise.
log() { printf '[rootfs] %s\n' "$*"; }

# die MESSAGE...: print an error on stderr and abort the build.
die() { printf '[rootfs] ERROR: %s\n' "$*" >&2; exit 1; }

# load_versions: export the pins of toolchain/versions.env.
load_versions() {
  # "set -a" exports every assignment, so that child scripts see the pins too.
  set -a
  # shellcheck source=../toolchain/versions.env
  . "$REPO_ROOT/toolchain/versions.env"
  set +a
}

# parse_args ARGS...: set OUT (install tree), WORK (scratch) and JOBS.
# Paths are made absolute because the upstream build systems change directory.
parse_args() {
  # nproc exists on every Linux build host; 4 is a safe fallback elsewhere.
  OUT="" WORK="" JOBS="$(nproc 2>/dev/null || echo 4)"
  while [ $# -gt 0 ]; do
    case "$1" in
      --out) OUT="$2"; shift 2 ;;
      --work) WORK="$2"; shift 2 ;;
      --jobs) JOBS="$2"; shift 2 ;;
      *) die "unknown argument: $1" ;;
    esac
  done
  [ -n "$OUT" ] && [ -n "$WORK" ] || die "usage: $0 --out DIR --work DIR [--jobs N]"
  mkdir -p "$OUT" "$WORK"
  OUT="$(cd "$OUT" && pwd)"
  WORK="$(cd "$WORK" && pwd)"
}

# fetch_verified URL SHA256 DEST: download DEST unless it is already there with
# the right digest. A wrong digest removes the file and aborts: a source that
# does not match its pin is never built.
fetch_verified() {
  # Arguments are kept local: callers reuse the same variable names.
  local url="$1" expected="$2" dest="$3"
  if [ ! -f "$dest" ] || ! echo "$expected  $dest" | sha256sum -c --status; then
    # Retries cover the frequent transient errors of source mirrors.
    log "downloading $url"
    curl --fail --silent --show-error --location --retry 5 --retry-all-errors -o "$dest" "$url"
  fi
  echo "$expected  $dest" | sha256sum -c --status || { rm -f "$dest"; die "sha256 mismatch for $url"; }
}

# unpack ARCHIVE DIR: fresh extraction, without the top-level directory.
unpack() {
  # A previous, possibly patched or half-built, tree is never reused.
  rm -rf "$2"
  mkdir -p "$2"
  tar -xf "$1" -C "$2" --strip-components=1
}

# require_toolchain: set TC to the root of the activated C toolchain and check
# that it is the pinned one. scripts/fetch-toolchain.sh installs it.
require_toolchain() {
  TC="${PENTIUM_LLVM_ROOT:-}"
  [ -n "$TC" ] && [ -x "$TC/bin/$TARGET_TRIPLE-clang" ] \
    || die "toolchain not activated: run scripts/fetch-toolchain.sh and source its env.sh"
  CROSS="$TC/bin/$TARGET_TRIPLE-"
}

# check_userland OUT: verify that every ELF file of a staging tree is a static
# 32-bit x86 program without any instruction the target CPUs lack. Failing in
# the component job points at the guilty package directly.
check_userland() {
  # The pattern matches disassembled mnemonics and register names.
  local dir="$1" file count total=0
  local forbidden='\b(xmm[0-9]+|ymm[0-9]+|cmov[a-z]+|fcmov[a-z]*|movaps|movups|movdqa|movdqu|movss|movsd|addsd|mulsd|cvtsi2sd|pxor|fxsave|fxrstor|sfence|lfence|mfence)\b'
  while IFS= read -r -d '' file; do
    case "$(head -c 4 "$file" | od -An -tx1 | tr -d ' ')" in
      7f454c46) ;;
      *) continue ;;
    esac
    "${CROSS}readelf" -h "$file" | grep -q 'Intel 80386' || die "$file is not an i386 ELF"
    if "${CROSS}readelf" -l "$file" | grep -q INTERP; then die "$file is dynamically linked"; fi
    # A failing or empty disassembly would look like "0 hits": refuse it.
    "${CROSS}objdump" -d --no-show-raw-insn "$file" > "$WORK/audit.txt" || die "cannot disassemble $file"
    [ -s "$WORK/audit.txt" ] || die "empty disassembly of $file"
    # Any register or instruction of SSE, SSE2 or the CMOV family: none exists on
    # the target processors, so one hit is enough to reject the build.
    count="$(grep -c -E "$forbidden" "$WORK/audit.txt" || true)"
    [ "$count" -eq 0 ] || die "$count SSE/CMOV instructions in $file"
    total=$((total + 1))
  done < <(find "$dir" -type f -print0)
  [ "$total" -gt 0 ] || die "no program found in $dir"
  log "audit passed: $total static i586 program(s), no SSE/SSE2/CMOV"
}

# pack_component NAME: archive the staging tree $OUT/root as $OUT/NAME.tar.
# A tarball keeps permissions and symlinks through CI artifact transfers.
pack_component() {
  tar -C "$OUT/root" --owner=0 --group=0 --numeric-owner --sort=name -cf "$OUT/$1.tar" .
  log "component ready: $OUT/$1.tar"
}
