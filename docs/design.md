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
- No password exists for `root` (`*` in `/etc/shadow`).
- The serial console gives a root shell (physical access is already full control).
- No shell on the VGA console: the keypad is a keyboard and would type into it.
- No `/dev/mem`, no kernel modules.

## Hardware support

The configuration is `config/kernel.fragment` over `tinyconfig`. The CPU type is
Pentium with TSC, the common denominator of both boards; a Geode-specific build
would not run on the Celeron board.

| Need of the application | Kernel support |
|-------------------------|----------------|
| ISA I/O board at 0x300 | `/dev/port` (`CONFIG_DEVPORT`) |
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
exits. The application handles the watchdog. The PC104 drivers exist in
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
