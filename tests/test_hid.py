"""Run from the repo root: python3 tests/test_hid.py"""
import importlib.machinery
import importlib.util
import os
import pathlib
import struct
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
PATH = pathlib.Path(__file__).parent.parent / "steam-controller/bin/steam-controller-hid"
loader = importlib.machinery.SourceFileLoader("sch", str(PATH))
sch = importlib.util.module_from_spec(importlib.util.spec_from_loader("sch", loader))
loader.exec_module(sch)

BATTERY = struct.pack("<BBBHHHHHH", 0x43, 1, 68, 3924, 3900, 0, 65436, 0, 24300)


class Decode(unittest.TestCase):
    def test_battery(self):
        self.assertEqual(sch.decode_battery(BATTERY), {
            "percent": 68, "status": "discharging", "volts": 3.924,
            "milliamps": -100, "celsius": 24.3})

    def test_rejects(self):
        self.assertIsNone(sch.decode_battery(BATTERY[:10]))
        self.assertIsNone(sch.decode_battery(b"\x42" + BATTERY[1:]))
        self.assertIsNone(sch.decode_battery(b"\x43\x01\xff" + BATTERY[3:]))


class Discovery(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = self.tmp.name

    def node(self, name, intf, device, descriptor=b"\x05\x01\x09\x02\xa1"):
        path = f"{self.root}/devices/{intf}/{device}"
        os.makedirs(path)
        pathlib.Path(path, "report_descriptor").write_bytes(descriptor)
        os.makedirs(f"{self.root}/class/hidraw/{name}")
        os.symlink(path, f"{self.root}/class/hidraw/{name}/device")

    def test_puck(self):
        self.node("hidraw0", "8-2:1.2", "0003:28DE:1304.000C")
        self.node("hidraw1", "8-2:1.3", "0003:28DE:1304.000D")
        self.node("hidraw3", "8-2:1.6", "0003:28DE:1304.0005", sch.POGO_DESCRIPTOR)
        self.node("hidraw5", "9-1:1.0", "0003:046D:C548.0001")
        self.node("hidraw6", "9-2:1.0", "0003:28DE:1142.0001")
        os.makedirs(f"{self.root}/devices/8-2:1.2/0003:28DE:1304.0001/power_supply/steam-FXA0")
        nodes = sch.find_nodes(self.root)
        self.assertEqual(nodes, {"hidraw0": ["steam-FXA0"], "hidraw1": []})
        self.assertEqual(sch.resolve("steam-FXA0", nodes), "hidraw0")
        self.assertEqual(sch.resolve("hidraw1", nodes), "hidraw1")
        for bad in ("hidraw5", "steam-NOPE", "../sda"):
            with self.assertRaises(SystemExit):
                sch.resolve(bad, nodes)

    def test_held(self):
        os.makedirs(f"{self.root}/123/fd")
        os.symlink("/dev/hidraw1", f"{self.root}/123/fd/7")
        pathlib.Path(self.root, "123/cmdline").write_bytes(b"steam\0")
        os.makedirs(f"{self.root}/456/fd")
        os.symlink("/dev/hidraw0", f"{self.root}/456/fd/3")
        pathlib.Path(self.root, "456/cmdline").write_bytes(b"python3\0/x/bin/steam-controller-hid\0watch\0")
        self.assertEqual(sch.held_nodes(["hidraw0", "hidraw1"], self.root), {"hidraw1"})


class Watch(unittest.TestCase):
    def test_never_opens_unheld_node(self):
        with mock.patch.object(sch, "find_nodes", return_value={"hidraw0": []}), \
             mock.patch.object(sch, "held_links", return_value={}), \
             mock.patch.object(sch, "emit") as emit, \
             mock.patch.object(sch.os, "open") as opened:
            sch.watch()
            opened.assert_not_called()
            emit.assert_called_once_with(False, [])

    def test_reads_then_lets_go(self):
        r, w = os.pipe()
        os.set_blocking(r, False)
        self.addCleanup(os.close, w)
        os.write(w, BATTERY)
        with mock.patch.object(sch, "find_nodes", return_value={"hidraw0": []}), \
             mock.patch.object(sch, "held_links", side_effect=[{"/x": "hidraw0"}, {}]), \
             mock.patch.object(sch, "still_held", return_value=False), \
             mock.patch.object(sch, "HOLD_CHECK_SECONDS", 0.05), \
             mock.patch.object(sch, "emit") as emit, \
             mock.patch.object(sch.os, "open", return_value=r):
            sch.watch()
        self.assertEqual(emit.call_args_list[0].args[1][0]["percent"], 68)
        self.assertEqual(emit.call_args_list[-1].args, (False, []))
        with self.assertRaises(OSError):
            os.fstat(r)

    def test_off_and_on_again(self):
        t = sch.Tracker()
        t.feed("hidraw0", BATTERY, 0)
        self.assertEqual(t.controllers()[0]["percent"], 68)
        t.feed("hidraw0", b"\x79\x01", 1)
        self.assertEqual(t.controllers(), [])
        t.feed("hidraw0", b"\x79\x02", 4)
        self.assertEqual(t.controllers(), [{"node": "hidraw0"}])
        t.feed("hidraw0", BATTERY, 7)
        self.assertEqual(t.controllers()[0]["percent"], 68)
        t.expire(20)
        self.assertEqual(len(t.controllers()), 1)
        t.expire(28)
        self.assertEqual(t.controllers(), [])


class Identify(unittest.TestCase):
    def test_struct_sizes(self):
        self.assertEqual(sch.FF_EFFECT.size, 48)
        self.assertEqual(sch.INPUT_EVENT.size, 24)
        self.assertEqual(sch.EVIOCSFF, 0x40304580)

    def test_find_gamepad(self):
        with tempfile.TemporaryDirectory() as root:
            for n, ff in ((1, "0"), (2, "107030000 0")):
                base = f"{root}/class/power_supply/steam-A/device/input/input{n}"
                os.makedirs(f"{base}/event{n}")
                os.makedirs(f"{base}/capabilities")
                pathlib.Path(base, "capabilities/ff").write_text(ff + "\n")
            self.assertEqual(sch.find_gamepad(["steam-A"], root), "event2")
            self.assertIsNone(sch.find_gamepad([], root))

    def opened_path(self, gamepad, held):
        with mock.patch.object(sch, "find_nodes", return_value={"hidraw0": ["steam-A"]}), \
             mock.patch.object(sch, "find_gamepad", return_value=gamepad), \
             mock.patch.object(sch, "held_nodes", return_value=held), \
             mock.patch.object(sch, "rumble"), mock.patch.object(sch, "haptic_pulses"), \
             mock.patch.object(sch.os, "close"), \
             mock.patch.object(sch.os, "open", return_value=99) as opened:
            try:
                sch.identify("steam-A")
            except SystemExit:
                pass
            return opened.call_args and opened.call_args.args[0]

    def test_never_opens_unheld_hidraw(self):
        self.assertEqual(self.opened_path("event2", set()), "/dev/input/event2")
        self.assertEqual(self.opened_path(None, {"hidraw0"}), "/dev/hidraw0")
        self.assertIsNone(self.opened_path(None, set()))


class PowerOff(unittest.TestCase):
    def send(self, *reports):
        r, w = os.pipe()
        self.addCleanup(os.close, r)
        self.addCleanup(os.close, w)
        for report in reports:
            os.write(w, report)
        with mock.patch.object(sch.fcntl, "ioctl"), \
             mock.patch.object(sch.time, "monotonic", side_effect=[0, 1, 5]):
            sch.send_poweroff(r)

    def test_disconnect_is_success(self):
        self.send(b"\x79\x01")

    def test_staying_on_is_an_error(self):
        with self.assertRaises(SystemExit):
            self.send(b"\x42\x00")


unittest.main()
