# Changelog

All notable changes to this image are documented here. The project follows
[Semantic Versioning](https://semver.org).

## [0.1.0] - 2026-12-22

First image for the PC104 boards of the gen2 and gen3 fleet (AMD Geode LX800, old
Celeron), built with pentium-llvm-linux-musl-toolchain 0.1.1.

- Linux 6.18.70 longterm, everything built in, compiled with clang and lld.
- BusyBox 1.38.0, Dropbear 2026.95 (public keys only), e2fsck and mke2fs 1.47.4.
- Bootable disk image: read-only root, separate persistent data partition.
- Boot test on an emulated Pentium, including SSH login.
