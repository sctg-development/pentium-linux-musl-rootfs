# Design

## Boot chain

BIOS, then the syslinux MBR code, then syslinux on the FAT partition, then the
kernel, which mounts `root=PARTUUID=53505401-02` itself. There is no initramfs:
all drivers needed to reach the disk are built into the kernel. `53505401` is the
disk signature written by `assemble-rootfs.sh`; `check-pins.sh` verifies that it
matches `config/syslinux.cfg`.

At shutdown `busybox init` runs `/etc/init.d/rcK` before signalling anything, so
the script itself stops the application and waits for it (10 s at most), then
unmounts the data partition.

`busybox init` runs `/etc/init.d/rcS` once, then keeps the application
(`app-run`) and the serial shell alive.

The kernel keeps the 32-bit time system calls (`CONFIG_COMPAT_32BIT_TIME`).
Despite its name the option is indispensable here: musl uses the original
`nanosleep` for any short delay, and without it every sleep fails at once, which
BusyBox does not report. The boot test checks that a sleep really lasts.

## Read-only root and data partition

The instrument is switched off without warning. The root partition is mounted
read-only. Writable state is reached through links:

| Path | Target |
|------|--------|
| `/etc/spotsulf` | `/data/etc/spotsulf` |
| `/var/lib/spotsulf` | `/data/var/spotsulf` |
| `/etc/dropbear` | `/data/dropbear` |
| `/root/.ssh` | `/data/ssh` |
| `/etc/resolv.conf` | `/run/resolv.conf` |

Logs stay in memory. The data partition is repaired with `e2fsck -p` at boot and
is **never reformatted automatically**, because it holds calibration data: if it
cannot be mounted, the system runs from a temporary file system and says so on
the console.

## Security

- SSH accepts public keys only; no key is shipped.
- No password exists in the published image (`*` in `/etc/shadow`). The serial
  console then gives a root shell, which is needed to prepare a card.
- The maker of an instrument writes the fingerprints of two passwords in
  `/etc/shadow`, for `root` and `analysis`. The serial console then asks for them
  (`/etc/init.d/console`). Physical access stays a strong one: the CompactFlash
  can be read and written on any PC.
- The boot loader has no prompt and takes no option (`NOESCAPE`, `ALLOWOPTIONS`):
  `init=/bin/sh` would open the system without password.
- No shell on the VGA console: the keypad is a keyboard and would type into it.
- No `/dev/mem`, no kernel modules.

## Screen

A monitor shows one picture, or nothing. It never shows the start of Linux: this is
a matter of appearance, when an instrument is shown to visitors.

- `vga=0x314` makes the video BIOS choose 800x600 with 65536 colours before the
  kernel starts. One driver (`vesafb`) then serves the video chips of both boards.
- The kernel has no text console on this mode (`FRAMEBUFFER_CONSOLE` is off) and
  writes its messages on the serial port only.
- `rcS` starts `/usr/local/bin/boot-screen` with
  `/usr/local/share/boot-screen/picture.png` when they exist. Neither is part of
  this repository.

- The boot loader writes its name for an instant, then clears the screen.

Two limits. The messages of the BIOS come before: only its own settings can hide
them. A BIOS
without this mode makes the kernel wait **30 seconds**, then start in text mode:
the instrument works, without picture. **Not checked on a real board.**

## Hardware support

The configuration is `config/kernel.fragment` over `tinyconfig`. The CPU type is
Pentium with TSC, the common denominator of both boards; a Geode-specific build
would not run on the Celeron board.

| Need of the application | Kernel support |
|-------------------------|----------------|
| ISA I/O board at 0x300 | `/dev/port` (`CONFIG_DEVPORT`), right `CAP_SYS_RAWIO` |
| CrystalFontz display | FTDI USB serial, `/dev/ttyUSB0` |
| Keypad | evdev (PS/2 or USB HID) |
| Geode watchdog | `geodewdt` on the CS5536, `/dev/watchdog`, 3 s (`geodewdt.timeout=3`) |
| 10 ms sampling pause | high resolution timers (`CONFIG_HIGH_RES_TIMERS`) |
| PCM-3370 watchdog | driven by the application through `/dev/port` |
| Modbus TCP | RTL8139, VIA Rhine, e100 or NatSemi network |

The chipsets of the two boards are taken from their documentation; **the driver
list has not been verified on a real unit**. On first boot, check `dmesg` and
`/sys/bus/pci/devices` for unbound devices.

## The application

`assemble-rootfs.sh --app FILE` installs a static i586 `spotsulf` binary, audited
like every other program. `app-run` configures the display port (19200 8N1,
which the application cannot do itself) and restarts the application when it
exits.

It runs as the user `analysis` (1000), never as root. Two rights are written in its
file, in the attribute `security.capability`: `CAP_SYS_RAWIO`, without which Linux
refuses `/dev/port`, and `CAP_NET_BIND_SERVICE` for Modbus on port 502.
`assemble-rootfs.sh --app` writes them in `disk.img`; `rootfs.tar.xz` cannot carry
them, so a card made from it needs `setcap` on a PC. `device-access` gives the
devices to this user, at boot and when one is plugged in later.

**What this separation is worth.** A mistake of the application cannot damage the
system, and an intruder in it gets no password and no key. `CAP_SYS_RAWIO` stays a
strong right, because it reaches every port of the machine: an expert could use it
to go further. A driver in the kernel for the I/O board would be the real barrier.

The application handles the watchdog. The PC104 drivers exist in
spotsulf (`docs/developer/15-pc104-hal.md`); wiring them into its main program is
work of that repository.

Constraints for that wiring, set by this image:

- reload the watchdog far more often than every 3 s (the original software does
  it every 100 ms), and close it with the magic `V` on a clean stop;
- stop the motors and exit within 10 s of `SIGTERM`.

High resolution timers need a reliable timer source. On a real board check that
`/proc/timer_list` reports `.resolution: 1 nsecs`. If the kernel marks
the TSC unstable (see `dmesg`), it falls back to the `pit` clock source and the
10 ms sampling pause becomes 12 to 16 ms again. The boot test needs
`-icount shift=auto` for that reason: the emulated clocks otherwise disagree.

## Adding a component

1. Add its version and sha256 to `toolchain/versions.env` (compare with the
   upstream checksum file).
2. Write `scripts/build-<name>.sh` producing `<name>.tar`, ending with
   `check_userland`.
3. Add it to the CI matrix, to `build-all.sh`, to `assemble-rootfs.sh`, to
   `fetch-sources.sh` and to the README table.
