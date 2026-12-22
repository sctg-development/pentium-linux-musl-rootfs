#!/usr/bin/env bash
# Build the Dropbear SSH server and client as one static i586 binary.
#
# Usage: build-dropbear.sh --out DIR --work DIR [--jobs N]
# Result: DIR/dropbear.tar (/usr/sbin/dropbear, /usr/bin/{dbclient,scp,...}).
#
# SSH is the maintenance channel of an installed analyser. The service is
# started with password logins disabled (see rootfs/etc/init.d/rcS).
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
load_versions
parse_args "$@"
require_toolchain

archive="$WORK/dropbear-$DROPBEAR_VERSION.tar.bz2"
fetch_verified "https://matt.ucc.asn.au/dropbear/releases/dropbear-$DROPBEAR_VERSION.tar.bz2" \
  "$DROPBEAR_SHA256" "$archive"
src="$WORK/dropbear-src"
unpack "$archive" "$src"

# zlib is disabled (no compression needed on a LAN, one dependency less) and so
# are the login records, which a read-only root filesystem cannot store.
(
  cd "$src"
  CC="${CROSS}clang" AR="${CROSS}ar" RANLIB="${CROSS}ranlib" STRIP="${CROSS}strip" CFLAGS=-Os \
    ./configure --host="$TARGET_TRIPLE" --prefix=/usr --disable-zlib --enable-static \
      --disable-lastlog --disable-utmp --disable-utmpx --disable-wtmp --disable-wtmpx >/dev/null
)
# MULTI=1 links the listed programs into one binary, which shares the
# cryptography code between them and saves space on the card.
programs="dropbear dbclient dropbearkey dropbearconvert scp"
make -C "$src" -j"$JOBS" PROGRAMS="$programs" MULTI=1 >/dev/null
install -D -m 755 "$src/dropbearmulti" "$OUT/root/usr/bin/dropbearmulti"
"${CROSS}strip" "$OUT/root/usr/bin/dropbearmulti"
# The multi-call binary selects the program from the name it is invoked by.
mkdir -p "$OUT/root/usr/sbin"
ln -sfn ../bin/dropbearmulti "$OUT/root/usr/sbin/dropbear"
for name in dbclient dropbearkey dropbearconvert scp; do
  ln -sfn dropbearmulti "$OUT/root/usr/bin/$name"
done
ln -sfn dbclient "$OUT/root/usr/bin/ssh"

check_userland "$OUT/root"
pack_component dropbear
