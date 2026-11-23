#!/usr/bin/env python3
"""Restore a missing X11 socket name using Hyprland's verified live listener."""

import os
import re
import socket
import stat
import struct
import sys
from pathlib import Path


def identity(info):
    return info.st_dev, info.st_ino, info.st_ctime_ns


def recover(display, socket_dir=Path("/tmp/.X11-unix"), lock_dir=Path("/tmp"), proc_dir=Path("/proc"), timeout=1):
    match = re.fullmatch(r"(?:unix/)?:(\d+)(?:\.\d+)?", display)
    if not match:
        raise ValueError("DISPLAY is not a local X11 display")
    number = int(match[1])
    endpoint = socket_dir / f"X{number}"
    alternate = socket_dir / f"X{number}_"
    if os.path.lexists(endpoint):
        return False

    uid = os.getuid()
    directory = socket_dir.lstat()
    if not stat.S_ISDIR(directory.st_mode) or directory.st_uid not in (0, uid):
        raise ValueError("X11 socket directory has unexpected ownership or type")
    if directory.st_mode & 0o022 and not directory.st_mode & stat.S_ISVTX:
        raise ValueError("X11 socket directory is writable without the sticky bit")
    original = alternate.lstat()
    if not stat.S_ISSOCK(original.st_mode) or original.st_uid != uid:
        raise ValueError("alternate endpoint is not a socket owned by this user")

    lock = lock_dir / f".X{number}-lock"
    descriptor = os.open(lock, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        lock_info = os.fstat(descriptor)
        if not stat.S_ISREG(lock_info.st_mode) or lock_info.st_uid != uid:
            raise ValueError("display lock is not a regular file owned by this user")
        owner = os.read(descriptor, 64).decode("ascii").strip()
    finally:
        os.close(descriptor)
    if not re.fullmatch(r"[0-9]{1,10}", owner) or int(owner) <= 1:
        raise ValueError("display lock contains an invalid process identity")
    owner = int(owner)
    command = (proc_dir / str(owner) / "comm").read_text().strip()
    if command not in ("Hyprland", ".Hyprland-wrapp", ".Hyprland-wrapped"):
        raise ValueError("display lock does not identify a Hyprland process")

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(timeout)
        connection.connect(str(alternate))
        peer_pid, peer_uid, _ = struct.unpack("3i", connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
        if (peer_pid, peer_uid) != (owner, uid):
            raise ValueError("alternate listener does not belong to the display-lock owner")
        # A surviving compositor listener alone cannot prove XWayland is alive.
        connection.sendall(struct.pack("<BBHHHHH", 108, 0, 11, 0, 0, 0, 0))
        reply = b""
        while len(reply) < 8:
            chunk = connection.recv(8 - len(reply))
            if not chunk:
                raise ValueError("alternate listener closed without an X11 setup reply")
            reply += chunk
        status, _, major, _, _ = struct.unpack("<BBHHH", reply)
        if status not in (0, 1, 2) or major != 11:
            raise ValueError("alternate listener did not answer the X11 setup protocol")

    if identity(alternate.lstat()) != identity(original) or identity(lock.lstat()) != identity(lock_info):
        raise ValueError("display endpoint or lock changed during verification")
    try:
        endpoint.symlink_to(alternate.name)
    except FileExistsError:
        return False
    return True


def main():
    display = os.environ.get("DISPLAY")
    if not display:
        return 0
    try:
        if recover(display):
            print(f"Restored missing X11 socket for {display} using the verified live Hyprland listener", flush=True)
    except FileNotFoundError:
        # The path unit may run while the graphical session starts or stops.
        return 0
    except (OSError, ValueError, UnicodeError) as error:
        print(f"X11 socket recovery refused: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
