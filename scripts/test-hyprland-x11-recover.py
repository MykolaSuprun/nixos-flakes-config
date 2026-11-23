#!/usr/bin/env python3
"""Exercise recovery against private sockets; never use a desktop endpoint."""

import importlib.util
import os
import socket
import struct
import tempfile
import threading
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("recovery", Path(__file__).with_name("hyprland-x11-recover.py"))
recovery = importlib.util.module_from_spec(spec)
spec.loader.exec_module(recovery)
SETUP_REPLY = struct.pack("<BBHHH", 1, 0, 11, 0, 0)


class RecoveryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.sockets = self.root / "sockets"
        self.sockets.mkdir()
        self.proc = self.root / "proc"
        process = self.proc / str(os.getpid())
        process.mkdir(parents=True)
        (process / "comm").write_text("Hyprland\n")
        (self.root / ".X99-lock").write_text(f"{os.getpid():010d}\n")
        self.alternate = self.sockets / "X99_"
        self.endpoint = self.sockets / "X99"

    def recover(self, display=":99"):
        return recovery.recover(display, self.sockets, self.root, self.proc, timeout=0.2)

    def server(self, reply=SETUP_REPLY):
        listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        listener.bind(str(self.alternate))
        listener.listen(1)
        listener.settimeout(1)
        self.addCleanup(listener.close)

        def answer():
            try:
                with listener.accept()[0] as connection:
                    request = b""
                    while len(request) < 12:
                        data = connection.recv(12 - len(request))
                        if not data:
                            return
                        request += data
                    connection.sendall(reply)
            except (TimeoutError, OSError):
                pass  # Refusal cases deliberately never connect or close early.

        thread = threading.Thread(target=answer)
        thread.start()
        self.addCleanup(thread.join, 2)

    def test_verified_live_server_restores_link_and_preserves_listener(self):
        self.server()
        original = self.alternate.stat().st_ino
        self.assertTrue(self.recover())
        self.assertEqual(self.endpoint.readlink(), Path("X99_"))
        self.assertEqual(self.endpoint.stat().st_ino, original)
        self.assertFalse(self.recover())

    def test_existing_path_and_broken_symlink_are_preserved(self):
        self.endpoint.write_text("existing endpoint")
        self.assertFalse(self.recover())
        self.assertEqual(self.endpoint.read_text(), "existing endpoint")
        self.endpoint.unlink()
        self.endpoint.symlink_to("missing")
        self.assertFalse(self.recover())
        self.assertEqual(self.endpoint.readlink(), Path("missing"))

    def test_non_socket_and_symlink_alternates_are_rejected(self):
        self.alternate.write_text("not a socket")
        with self.assertRaisesRegex(ValueError, "not a socket"):
            self.recover()
        self.alternate.unlink()
        self.alternate.symlink_to("elsewhere")
        with self.assertRaisesRegex(ValueError, "not a socket"):
            self.recover()
        self.assertFalse(os.path.lexists(self.endpoint))

    def test_lock_symlink_is_rejected(self):
        self.server()
        lock = self.root / ".X99-lock"
        lock.rename(self.root / "other-lock")
        lock.symlink_to("other-lock")
        with self.assertRaises(OSError):
            self.recover()

    def test_wrong_process_and_peer_identity_are_rejected(self):
        self.server()
        process = self.proc / str(os.getpid()) / "comm"
        process.write_text("Xvfb\n")
        with self.assertRaisesRegex(ValueError, "Hyprland process"):
            self.recover()
        process.write_text("Hyprland\n")
        other = os.getpid() + 10000
        (self.root / f"proc/{other}").mkdir()
        (self.root / f"proc/{other}/comm").write_text("Hyprland\n")
        (self.root / ".X99-lock").write_text(str(other))
        with self.assertRaisesRegex(ValueError, "display-lock owner"):
            self.recover()
        self.assertFalse(os.path.lexists(self.endpoint))

    def test_invalid_or_empty_x11_response_is_rejected(self):
        self.server(reply=b"not-x11!")
        with self.assertRaisesRegex(ValueError, "X11 setup protocol"):
            self.recover()
        self.assertFalse(os.path.lexists(self.endpoint))

    def test_listener_without_xwayland_times_out(self):
        listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.addCleanup(listener.close)
        listener.bind(str(self.alternate))
        listener.listen(1)
        with self.assertRaises(TimeoutError):
            self.recover()
        self.assertFalse(os.path.lexists(self.endpoint))

    def test_remote_or_malformed_display_is_rejected(self):
        for display in ("host:99", ":-1", ":99/../0", "", "wayland-1"):
            with self.subTest(display=display), self.assertRaises(ValueError):
                self.recover(display)


if __name__ == "__main__":
    unittest.main()
