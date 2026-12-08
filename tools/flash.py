#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["pyserial>=3.5"]
# ///
"""Flashes a UF2 firmware file onto the HIDPhone board and checks that the new firmware answers.

    uv run tools/flash.py build/abs/zephyr/zephyr.uf2

The script asks the running firmware to restart into its UF2 bootloader
(the `bootloader` command), waits for the bootloader drive, copies the file,
and waits for the new firmware to answer `info`. Firmware 0.1.0 has no
`bootloader` command: short RST to GND twice when the script asks.
macOS only: the script finds the drive under /Volumes.
"""

from __future__ import annotations

import argparse
import glob
import re
import sys
import time
from pathlib import Path

import serial

# The firmware is linked for the flash layout of this SoftDevice (application at 0x26000).
# The bootloader writes the line as "SoftDevice: S140 version 6.1.1".
SOFTDEVICE = re.compile(r"S140\s+(version\s+)?6\.1\.1\b")
PORT_GLOB = "/dev/cu.usbmodem*"


class FlashError(Exception):
    pass


def wait_for(what: str, find, timeout: float):
    """Polls find() until it returns a value. Raises FlashError after timeout seconds."""
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        found = find()
        if found:
            return found
        time.sleep(0.25)
    raise FlashError(f"timed out after {timeout:.0f} s: {what}")


def bootloader_drive() -> Path | None:
    drives = [p.parent for p in Path("/Volumes").glob("*/INFO_UF2.TXT")]
    if len(drives) > 1:
        raise FlashError(f"more than one UF2 drive: {', '.join(map(str, drives))}. Disconnect the others.")
    return drives[0] if drives else None


def board_port(wanted: str | None) -> str | None:
    if wanted:
        return wanted if Path(wanted).exists() else None
    ports = sorted(glob.glob(PORT_GLOB))
    if len(ports) > 1:
        raise FlashError(f"more than one serial port: {', '.join(ports)}. Select one with --port.")
    return ports[0] if ports else None


def command(port: str, verb: str, timeout: float = 2.0) -> str:
    """Sends '1 <verb>' and returns the reply without its id. Lines of other kinds are skipped."""
    with serial.Serial(port, 115200, timeout=0.2) as ser:
        ser.reset_input_buffer()
        ser.write(f"1 {verb}\n".encode())
        deadline = time.monotonic() + timeout
        buf = b""
        while time.monotonic() < deadline:
            buf += ser.read(256)
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                text = line.decode(errors="replace").strip()
                if text.startswith("1 "):
                    return text[2:]
    raise FlashError(f"no reply to '{verb}' on {port}")


def enter_bootloader(port_arg: str | None) -> Path:
    drive = bootloader_drive()
    if drive:
        return drive
    port = board_port(port_arg)
    if not port:
        raise FlashError("no board found: no serial port and no UF2 drive. Check the cable.")
    reply = command(port, "bootloader")
    if reply == "ok":
        print(f"{port}: restarting into the bootloader")
    elif reply == "err unknown command":
        print(f"{port}: this firmware has no bootloader command. Short RST to GND twice within half a second.")
        # A person does this step by hand: the wait is long.
        return wait_for("the UF2 drive", bootloader_drive, timeout=180)
    else:
        raise FlashError(f"bootloader command failed: {reply}")
    return wait_for("the UF2 drive", bootloader_drive, timeout=30)


def check_layout(drive: Path) -> None:
    info = (drive / "INFO_UF2.TXT").read_text(errors="replace")
    # The first line names the bootloader version, which decides whether it feeds the watchdog.
    print(f"{drive}: {info.splitlines()[0] if info else 'empty INFO_UF2.TXT'}")
    if not SOFTDEVICE.search(info):
        raise FlashError(
            f"{drive}/INFO_UF2.TXT does not name SoftDevice S140 6.1.1. "
            f"The firmware start address may be wrong for this bootloader:\n{info}"
        )


def copy_firmware(uf2: Path, drive: Path) -> None:
    data = uf2.read_bytes()
    write_error = None
    try:
        (drive / uf2.name).write_bytes(data)
    except OSError as err:
        # The bootloader restarts the board when it has the last block. macOS
        # then fails the write with an I/O error, often while the drive is
        # still listed. The drive that goes away is the sign of success.
        write_error = err
    try:
        wait_for("the bootloader to restart the board", lambda: not drive.exists(), timeout=30)
    except FlashError as err:
        raise FlashError(f"{err} (write error: {write_error})") from write_error
    print(f"copied {uf2} ({len(data)} bytes)")


def firmware_info(port_arg: str | None, timeout: float = 30.0) -> tuple[str, str]:
    """Waits until the firmware answers `info`. Returns the port and the reply.

    The bootloader has a serial port of its own, so a port that exists does
    not show that the firmware runs. Only a reply does.
    """
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        port = board_port(port_arg)
        if port:
            try:
                return port, command(port, "info")
            except (FlashError, serial.SerialException):
                pass  # The firmware does not read the port yet.
        time.sleep(0.5)
    raise FlashError(f"the new firmware did not answer `info` within {timeout:.0f} s")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("uf2", type=Path, help="the firmware file, e.g. build/abs/zephyr/zephyr.uf2")
    parser.add_argument("--port", help=f"the board's serial port (default: the only {PORT_GLOB})")
    args = parser.parse_args()

    try:
        if not args.uf2.is_file():
            raise FlashError(f"{args.uf2} does not exist. Run `make build` first.")
        drive = enter_bootloader(args.port)
        check_layout(drive)
        copy_firmware(args.uf2, drive)
        port, info = firmware_info(args.port)
        print(f"{port}: {info}")
    except (FlashError, serial.SerialException) as err:
        print(f"flash failed: {err}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
