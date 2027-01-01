# Changelog

All notable changes to this image are documented here. The project follows
[Semantic Versioning](https://semver.org).

## [0.2.0] - not published

- The application runs as the user `analysis`, with two rights only
  (`CAP_SYS_RAWIO`, `CAP_NET_BIND_SERVICE`). **An application that is added to the
  image without these rights cannot open `/dev/port`**: see `docs/design.md`.
- VGA output in graphic mode, without any message of Linux; place for the picture
  of the instrument.
- The serial console asks for a password once `/etc/shadow` has one. The boot
  loader takes no option.

## [0.1.0] - 2026-12-22

First image for the PC104 boards of the gen2 and gen3 fleet (AMD Geode LX800, old
Celeron), built with pentium-llvm-linux-musl-toolchain 0.1.1.

- Linux 6.18.70 longterm, everything built in, compiled with clang and lld.
- BusyBox 1.38.0, Dropbear 2026.95 (public keys only), e2fsck and mke2fs 1.47.4.
- Bootable disk image: read-only root, separate persistent data partition.
- Boot test on an emulated Pentium, including SSH login.
