#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["bleak>=0.22"]
# ///
"""Talk to the HIDPhone board over its Bluetooth LE command service, from the Mac.

The script connects to the board, subscribes to the reply and status
characteristics, sends board commands, and prints each reply and the decoded
status. docs/protocol.md section 1 is the contract.

    uv run tools/bench/ble.py info ping        # send commands, print the replies
    uv run tools/bench/ble.py                  # REPL: type commands without ids
    uv run tools/bench/ble.py --watch          # REPL, and print every status notification

The board allows one connection. While the iPhone is connected to it, the board
does not advertise and the Mac cannot find it: turn the iPhone's Bluetooth off
(or forget the board on the iPhone) while the Mac connects.

The command service needs an encrypted link. macOS pairs on the first
encrypted access, and the board accepts a new bond only inside its pairing
window: for 2 minutes after it starts, or while it has no bond. If macOS
cannot pair, reset the board (RST to GND once) and run the script again
within 2 minutes. The board keeps up to 3 bonds (an iPhone, an Android phone
and the Mac); with 3 other bonds stored, pairing fails until `unpair` deletes
them.

macOS also bonds with the board as a Bluetooth mouse and stays connected after
the script exits, so the iPhone cannot reconnect. Afterwards, forget the board
in the Mac's System Settings > Bluetooth (`blueutil --unpair` does not work on
current macOS). The board keeps the Mac's bond until `unpair`.

Every command except `ping`, `info`, and `result` can touch the phone.
"""

from __future__ import annotations

import argparse
import asyncio
import struct
import sys

from bleak import BleakClient, BleakScanner

NAME = "HIDPhone Board"
SERVICE = "b91c0001-1ca7-49cb-b10f-76d99e92d7d7"
CMD = "b91c0002-1ca7-49cb-b10f-76d99e92d7d7"
REPLY = "b91c0003-1ca7-49cb-b10f-76d99e92d7d7"
STATUS = "b91c0004-1ca7-49cb-b10f-76d99e92d7d7"
NO_ID = 0xFFFFFFFF
# The expected gesture length plus 2 s covers every command but a long longpress or drag.
REPLY_TIMEOUT = 15.0


def decode_status(value: bytes) -> str:
    """The 12-byte status value as text."""
    if len(value) != 12:
        return f"status: {len(value)} bytes, expected 12: {value.hex()}"
    version, flags, queued, bonds, uptime, last_id = struct.unpack("<BBBBII", value)
    names = ["ready", "button", "pairing", "abs"]
    set_flags = [n for bit, n in enumerate(names) if flags >> bit & 1] or ["-"]
    last = "none" if last_id == NO_ID else str(last_id)
    return (
        f"status v{version} flags={','.join(set_flags)} queued={queued} "
        f"bonds={bonds} up={uptime}s last={last}"
    )


class Board:
    """One connection to the board: sends command lines, matches replies by id."""

    def __init__(self, client: BleakClient, watch: bool) -> None:
        self.client = client
        self.watch = watch
        self.buf = b""
        self.next_id = 1
        self.waiting: dict[int, asyncio.Future[str]] = {}
        self.last_status: bytes | None = None

    def on_reply(self, _sender: object, data: bytearray) -> None:
        # The reply characteristic is a byte stream: join the chunks, split at '\n'.
        self.buf += bytes(data)
        while b"\n" in self.buf:
            raw, self.buf = self.buf.split(b"\n", 1)
            line = raw.decode(errors="replace").rstrip("\r")
            head = line.split(" ", 1)[0]
            future = self.waiting.pop(int(head), None) if head.isdigit() else None
            if future and not future.done():
                future.set_result(line)
            else:
                print(f"< {line}")

    def on_status(self, _sender: object, data: bytearray) -> None:
        value = bytes(data)
        # Without --watch, print a status only when more than the uptime changed.
        key = value[:4] + value[8:]
        if self.watch or self.last_status is None or key != self.last_status:
            print(decode_status(value))
        self.last_status = key

    async def send(self, command: str) -> str:
        cid = self.next_id
        self.next_id += 1
        future: asyncio.Future[str] = asyncio.get_running_loop().create_future()
        self.waiting[cid] = future
        data = f"{cid} {command}\n".encode()
        # A write may carry part of a line: the board joins them.
        step = max(self.client.mtu_size - 3, 20)
        for i in range(0, len(data), step):
            await self.client.write_gatt_char(CMD, data[i : i + step], response=True)
        try:
            return await asyncio.wait_for(future, REPLY_TIMEOUT)
        except TimeoutError:
            self.waiting.pop(cid, None)
            return f"{cid} (no reply in {REPLY_TIMEOUT:.0f} s; try: result {cid})"


async def find(address: str | None, timeout: float):
    if address:
        device = await BleakScanner.find_device_by_address(address, timeout=timeout)
    else:
        device = await BleakScanner.find_device_by_name(NAME, timeout=timeout)
    if device is None:
        sys.exit(
            f"{address or NAME!r} not found. Is the iPhone connected to the board? "
            "Turn the iPhone's Bluetooth off, or forget the board on it."
        )
    return device


async def repl(board: Board) -> None:
    loop = asyncio.get_running_loop()
    print("Commands without ids, e.g. `info` or `tap 16384 16384`. Ctrl-D quits.")
    while True:
        try:
            line = await loop.run_in_executor(None, input, "> ")
        except EOFError:
            return
        line = line.strip()
        if line:
            print(await board.send(line))


async def main() -> None:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "commands", nargs="*", help="board commands without ids, e.g. info"
    )
    parser.add_argument("--address", help="the board's address (a UUID on macOS)")
    parser.add_argument(
        "--scan-timeout", type=float, default=10.0, help="seconds to scan"
    )
    parser.add_argument(
        "--watch", action="store_true", help="print every status notification"
    )
    args = parser.parse_args()

    device = await find(args.address, args.scan_timeout)
    print(f"connecting to {device.name} ({device.address})")
    async with BleakClient(device) as client:
        if client.services.get_service(SERVICE) is None:
            sys.exit("The board has no command service: flash firmware 0.3.0 or later.")
        board = Board(client, args.watch)
        # The first encrypted access makes macOS pair.
        await client.start_notify(REPLY, board.on_reply)
        board.on_status(None, await client.read_gatt_char(STATUS))
        await client.start_notify(STATUS, board.on_status)
        if args.commands:
            for command in args.commands:
                print(await board.send(command))
        else:
            await repl(board)


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
