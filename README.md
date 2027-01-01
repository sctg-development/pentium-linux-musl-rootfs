# Pentium Linux / musl root file system

A small, bootable Linux system for the PC104 boards of the gen2 and gen3
analyser fleet: **Advantech PCM-3370** (old Celeron) and **VersaLogic Geode LX800**. Those
processors have no SSE/SSE2, so every program and the kernel are built for the
original Pentium with
[`pentium-llvm-linux-musl-toolchain`](https://github.com/sctg-development/pentium-llvm-linux-musl-toolchain).

It runs the [SPOTSULF](docs/design.md#the-application) analyser application, which
is **not** part of this repository.

## What is in the image

| Component | Version | Role |
|-----------|---------|------|
| Linux (longterm) | 6.18.70 | everything built in: CompactFlash/IDE, serial, USB (FTDI display), keypad, `/dev/port`, Geode watchdog, RTL8139/VIA/e100 network |
| BusyBox | 1.38.0 | init, shell, coreutils, DHCP, NTP, syslog, i2c tools |
| Dropbear | 2026.95 | SSH, public keys only |
| e2fsprogs | 1.47.4 | `e2fsck`, `mke2fs` |

All programs are static. The compressed image is about 4 MB.

## Disk layout

| Partition | Size | Content |
|-----------|------|---------|
| 1, FAT16 | 16 MiB | syslinux, kernel |
| 2, ext4 | 64 MiB | root file system, **read-only** |
| 3, ext4 `data` | 128 MiB | settings, SSH keys, application data (`/data`) |

A 256 MB CompactFlash is enough.

## Write a card

Download `disk.img.xz` from the releases, verify it, then write it to the card.

```sh
gh attestation verify disk.img.xz --repo sctg-development/pentium-linux-musl-rootfs
xz -dc disk.img.xz | sudo dd of=/dev/sdX bs=4M conv=fsync    # /dev/sdX: the card!
```

**Never write over the original CompactFlash of an instrument**: it holds the
Windows system and the calibration. Use a second card.

## Configure

Put your files on the `data` partition (label `data`), or build an image that
already contains them with `--site DIR`, using [`site.example/`](site.example) as
a model:

| File on `/data` | Effect |
|-----------------|--------|
| `ssh/authorized_keys` | public keys allowed to log in as `root` (none by default) |
| `network.conf` | fixed address; without it the network uses DHCP |
| `ntp.conf` | first line is the NTP server; without it only the RTC is used |
| `etc/spotsulf/spotsulf.toml` | application configuration |

A root shell is available on the first serial port (115200 8N1). It asks for a
password as soon as `/etc/shadow` has one: see [Security](docs/design.md#security).
A monitor on the VGA output shows no message: see [Screen](docs/design.md#screen).

## Build

On Linux x86_64 (Ubuntu 26.04):

```sh
sudo sh scripts/install-build-deps.sh
scripts/build-all.sh --out out --work work [--app path/to/spotsulf] [--site site]
scripts/test-qemu.py work/image/disk.img
```

On macOS (Docker):

```sh
scripts/in-docker.sh scripts/build-all.sh --out /out --work /work
scripts/in-docker.sh scripts/test-qemu.py /work/image/disk.img
```

## CI and releases

The kernel, BusyBox, Dropbear and e2fsprogs are built on **four parallel
runners**; a fifth job assembles the image and boots it. A `vX.Y.Z` tag
additionally publishes a release with the image, the kernel configuration, the
component sources and a signed build-provenance attestation. To release: update
`VERSION` and `CHANGELOG.md`, push, wait for a green run, then push the tag.

## Quality gates

- Every ELF file is disassembled; an SSE, SSE2 or CMOV instruction fails the build.
- The image must boot under `qemu-system-i386 -cpu pentium`, run the tools,
  obtain a DHCP lease and accept an SSH key login. Nothing may be written on its
  screen, and its console must ask for a password once it has one.
- The kernel build fails if a requested configuration option is dropped.

QEMU is not the real board: check the ADC, relays, motors, display, keypad and
watchdog on a unit before field use, with the alarm relays disconnected.

## License

The scripts of this repository are under Apache-2.0 ([LICENSE](LICENSE)). The
image contains software under its own licences (Linux, BusyBox and e2fsprogs:
GPL-2.0; Dropbear: MIT-style; musl: MIT); releases ship the corresponding sources.
