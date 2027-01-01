#!/usr/bin/env python3
"""Boot the disk image in QEMU on an emulated Pentium and check the system.

Usage: test-qemu.py DISK_IMAGE [--timeout SECONDS]

The image boots through the BIOS and syslinux, exactly like the CompactFlash on
a real board. ``-cpu pentium`` has no SSE and no CMOV, so an instruction the
target lacks raises "invalid opcode" instead of passing unnoticed. The test
talks to the maintenance shell on the serial console and finally logs in over
SSH with a freshly generated key. It needs qemu-system-i386 and OpenSSH.
The image file is modified (QEMU snapshot mode is used to avoid that).
"""

import argparse
import os
import re
import secrets
import select
import shutil
import socket
import subprocess
import sys
import tempfile
import time


class Console:
    """Line-oriented dialogue with the serial console of the QEMU process."""

    def __init__(self, process):
        """Wrap ``process``, a QEMU started with ``-serial stdio``."""
        # Everything received so far, printed when the test fails.
        self.process = process
        self.log = ""

    # The console output is accumulated; "_read" remembers how far it has been
    # consumed, so an old marker can never satisfy a new wait.
    def wait_for(self, pattern, timeout):
        """Read until ``pattern`` (a regex) appears in the unread output.

        Returns the match. Raises SystemExit with the console log when QEMU
        stops, when the kernel panics or faults, or after ``timeout`` seconds.
        """
        # A monotonic clock: a time jump on the runner must not end the wait.
        deadline = time.monotonic() + timeout
        start = getattr(self, "_read", 0)
        while True:
            match = re.compile(pattern).search(self.log, start)
            if match:
                self._read = match.end()
                return match
            # Fail at once instead of waiting for the timeout. "invalid opcode" is what an
            # SSE instruction produces on the emulated Pentium.
            if re.search(r"Kernel panic|invalid opcode", self.log):
                self.fail("the kernel reported a fatal error")
            if time.monotonic() > deadline:
                self.fail(f"timeout waiting for {pattern!r}")
            # Poll with a one second limit so that the deadline is honoured even when the
            # guest prints nothing.
            if select.select([self.process.stdout], [], [], 1)[0]:
                # os.read returns what is available; a buffered readline would block on a
                # shell prompt, which has no newline.
                chunk = os.read(self.process.stdout.fileno(), 4096)
                # End of file: the emulator stopped, for instance after a guest reboot.
                if not chunk:
                    self.fail("QEMU exited")
                self.log += chunk.decode("utf-8", "replace")

    def run(self, command, timeout=60):
        """Run a shell ``command`` and return (exit status, output).

        The end marker is assembled by the shell, so that the echo of the typed
        line can never be mistaken for the result.
        """
        self._read = len(self.log)
        # The shell prints <<status:done>> after the command.
        line = f"{command}; echo \"<<$?:\"done\">>\"\n"
        os.write(self.process.stdin.fileno(), line.encode())
        begin = self._read
        match = self.wait_for(r"<<(\d+):done>>", timeout)
        return int(match.group(1)), self.log[begin:match.start()]

    def fail(self, reason):
        """Print the console log and abort the test with ``reason``."""
        # The end of the log is where the cause of a failed boot shows.
        sys.stdout.write(self.log[-8000:])
        raise SystemExit(f"\nboot test FAILED: {reason}")


def free_port():
    """Return a TCP port of the host that is currently unused."""
    with socket.socket() as sock:
        # Port 0 asks the operating system for any free port.
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def checks(console):
    """Verify the booted system; each entry is (description, command, regex)."""
    # The order matters only for DHCP, last because the lease is obtained in the
    # background while the other checks run.
    table = [
        ("CPU is an i586", "uname -m", r"i586"),
        ("root is read-only", "grep ' / ext4' /proc/mounts", r"ext4 ro"),
        ("data partition mounted", "grep ' /data ext4' /proc/mounts", r"ext4 rw"),
        ("/dev/port exists", "test -c /dev/port && echo yes", r"yes"),
        ("watchdog device", "test -c /dev/watchdog && echo yes", r"yes"),
        ("Geode watchdog delay is 3 s", "cat /proc/cmdline", r"geodewdt\.timeout=3\b"),
        # "1 nsecs" is reported only when the high resolution mode is active.
        ("high resolution timers", "grep -m1 '\\.resolution' /proc/timer_list", r": 1 nsecs"),
        # A sleep that returns early breaks every wait loop without any error.
        ("sleep really sleeps",
         "a=$(cut -d. -f1 /proc/uptime); sleep 3; b=$(cut -d. -f1 /proc/uptime); echo slept=$((b-a))",
         r"slept=[2-9]"),
        # init restarting app-run in a loop would leave hundreds of log lines.
        ("init is not respawning in a loop",
         "echo starts=$(grep -c 'starting pid.*app-run' /var/log/messages)", r"starts=[0-3]\b"),
        ("e2fsck runs", "e2fsck -V 2>&1", r"e2fsck 1\."),
        ("dropbear runs", "dropbear -V 2>&1", r"Dropbear v"),
        # A second console would show the messages of the kernel to a visitor.
        ("messages on the serial port only", "echo consoles=$(cut -d' ' -f1 /proc/consoles)", r"consoles=ttyS0\s"),
        ("graphic mode of the screen", "cat /sys/class/graphics/fb0/virtual_size", r"800,600"),
        # What the application opens, and what it must not read.
        ("devices of the application",
         "stat -c '%G %a %n' /dev/port /dev/watchdog /dev/input/event0", r"(?s)(analysis 660 \S+\s+){3}"),
        ("the maintenance console is not one of them", "stat -c '%G' /dev/ttyS0", r"^(?s:.*)\broot\b"),
        ("/dev/null is open to everybody", "setuidgid analysis sh -c 'echo x >/dev/null && id -un'", r"analysis"),
        # Without the rights written in its file, a program of this user has no way to the hardware.
        ("no hardware without the rights", "setuidgid analysis dd if=/dev/port bs=1 count=1 2>&1 | cat", r"not permitted"),
        ("DHCP lease", "sleep 5; ifconfig eth0", r"inet addr:10\.0\.2\."),
    ]
    for description, command, expected in table:
        # Both the exit status and the output must match: some tools print an error
        # and still exit with 0.
        status, output = console.run(command)
        if status != 0 or not re.search(expected, output):
            console.fail(f"{description}: status {status}, output {output!r}")
        print(f"ok  {description}")


def ssh_login(console, port, tmp):
    """Authorise a new key over the console, then run a command through SSH."""
    # A throwaway key: nothing secret is stored in the repository.
    key = os.path.join(tmp, "id_ed25519")
    subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", key], check=True)
    with open(key + ".pub", encoding="ascii") as public:
        console.run(f"echo '{public.read().strip()}' > /data/ssh/authorized_keys; chmod 600 /data/ssh/authorized_keys")
    # Host key checking is off: the host keys are created by this very boot.
    result = subprocess.run(
        ["ssh", "-i", key, "-p", str(port), "-o", "StrictHostKeyChecking=no",
         "-o", "UserKnownHostsFile=/dev/null", "-o", "BatchMode=yes",
         "-o", "ConnectTimeout=60", "root@127.0.0.1", "cat /etc/rootfs-version"],
        capture_output=True, text=True, timeout=180, check=False,
    )
    # An empty answer would mean that the command did not really run.
    if result.returncode != 0 or not result.stdout.strip():
        console.fail(f"SSH login: {result.returncode} {result.stderr}")
    print(f"ok  SSH public key login (rootfs {result.stdout.strip()})")


def screen(monitor, tmp):
    """Look at the VGA output: graphic mode, and nothing written on it.

    ``monitor`` is the path of the QEMU monitor socket. The image has no picture,
    which the maker of an instrument adds: every pixel must be black.
    """
    # The monitor writes the file; its prompt comes back when this is done.
    picture = os.path.join(tmp, "screen.ppm")
    with socket.socket(socket.AF_UNIX) as link:
        link.connect(monitor)
        link.settimeout(20)
        link.sendall(f"screendump {picture}\n".encode())
        answer = b""
        while answer.count(b"(qemu) ") < 2:
            answer += link.recv(4096)
    with open(picture, "rb") as file:
        # Binary PPM: format, size, largest value, then three bytes for each pixel.
        kind, size, _, pixels = file.read().split(b"\n", 3)
    if kind != b"P6" or size != b"800 600":
        raise SystemExit(f"boot test FAILED: screen {kind!r} {size!r}")
    lit = len(pixels) - pixels.count(0)
    if lit:
        raise SystemExit(f"boot test FAILED: {lit} bytes of the screen are not black")
    print("ok  nothing is written on the screen")


def password(console):
    """Give root a password, as the maker of an instrument does, and log in with it.

    The shell was open until now. It must close by itself: a card that keeps an open
    console although it has a password would only be noticed by an intruder.
    """
    # New at each run: a fixed one in a public repository could end up on a real card.
    word_of_the_run = secrets.token_hex(12)
    # The root is read-only on purpose; "-snapshot" throws this change away.
    status, _ = console.run(f"mount -o remount,rw / && echo 'root:{word_of_the_run}' | chpasswd -c sha512 && mount -o remount,ro /")
    if status != 0:
        console.fail("the password of the test could not be set")

    def answer(text):
        """Type one line, without waiting for a result."""
        console._read = len(console.log)
        os.write(console.process.stdin.fileno(), text.encode() + b"\n")

    answer("exit")
    for word, expected in (("wrong", r"[Ll]ogin incorrect"), (word_of_the_run, r"~ # |/ # ")):
        console.wait_for(r"login: ", 60)
        answer("root")
        console.wait_for(r"assword: ", 60)
        answer(word)
        console.wait_for(expected, 60)
    print("ok  the serial console asks for the password, and refuses a wrong one")


def shutdown(console):
    """Reboot and check that a busy application does not prevent the unmount.

    A stand-in named ``spotsulf`` keeps its current directory on the data
    partition and needs two seconds to stop, like the real application stopping
    its motors. The unmount succeeds only if the shutdown script waits for it.
    """
    console.run(
        "printf '#!/bin/sh\\ntrap \"sleep 2; echo ok >stopped; exit 0\" TERM\\n"
        "while :; do sleep 1; done\\n' >/tmp/spotsulf; chmod +x /tmp/spotsulf; "
        "(cd /var/lib/spotsulf && /tmp/spotsulf >/dev/null 2>&1 &); sleep 1"
    )
    status, _ = console.run("pidof spotsulf")
    if status != 0:
        console.fail("the stand-in application did not start")
    os.write(console.process.stdin.fileno(), b"reboot\n")
    console.wait_for(r"rootfs-stopped: data partition unmounted", 60)
    print("ok  application stopped and data partition unmounted at reboot")


def main():
    """Boot the image, run the checks, and power the machine off."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("image", help="raw disk image")
    parser.add_argument("--timeout", type=int, default=300, help="seconds allowed to boot")
    args = parser.parse_args()
    # Socket of the monitor, which takes the picture of the screen.
    folder = tempfile.mkdtemp()
    monitor = os.path.join(folder, "monitor")
    # A random free port lets several tests run on the same machine.
    port = free_port()
    qemu = [
        "qemu-system-i386", "-cpu", "pentium", "-m", "128", "-display", "none",
        # Time derived from the executed instructions: without it the emulated
        # TSC and PIT disagree, the kernel discards the TSC at calibration and
        # the high resolution timers cannot start.
        "-icount", "shift=auto",
        "-serial", "stdio", "-monitor", f"unix:{monitor},server=on,wait=off", "-no-reboot", "-snapshot",
        "-drive", f"file={args.image},format=raw,if=ide",
        # The PCM-3370 has an RTL8139; i6300esb provides a testable watchdog.
        "-nic", f"user,model=rtl8139,hostfwd=tcp:127.0.0.1:{port}-:22",
        "-device", "i6300esb",
    ]
    # "-snapshot" discards all writes, so the tested image stays identical to the
    # one that is published.
    with subprocess.Popen(qemu, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        console = Console(process)
        try:
            # Printed by the last line of rcS: BIOS, loader, kernel and init all worked.
            console.wait_for(r"rootfs-ready: \S+", args.timeout)
            print("ok  booted to rootfs-ready")
            # Let getty start its shell before typing.
            time.sleep(3)
            # Serial checks first; SSH needs the network configured by then.
            checks(console)
            with tempfile.TemporaryDirectory() as tmp:
                screen(monitor, tmp)
                ssh_login(console, port, tmp)
            password(console)
            # Last: the machine is gone afterwards.
            shutdown(console)
        # Always stop the emulator, also when a check raised.
        finally:
            process.kill()
            shutil.rmtree(folder)
    print("boot test passed")


if __name__ == "__main__":
    main()
