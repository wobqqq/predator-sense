"""Tests for bin/predator-kb-usb against a fake sysfs; no keyboard is touched."""
import importlib.machinery
import importlib.util
import os
import tempfile
import unittest
from unittest import mock

PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bin", "predator-kb-usb")
loader = importlib.machinery.SourceFileLoader("kb_usb", PATH)
kb = importlib.util.module_from_spec(importlib.util.spec_from_loader("kb_usb", loader))
with mock.patch("sys.dont_write_bytecode", True):
    loader.exec_module(kb)


class KeyboardTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.sysfs = tmp.name

    def node(self, name, hid_id, descriptor):
        device = os.path.join(self.sysfs, "class/hidraw", name, "device")
        os.makedirs(device)
        with open(os.path.join(device, "uevent"), "w", encoding="utf-8") as f:
            f.write(f"HID_ID=0003:{hid_id}\n")
        with open(os.path.join(device, "report_descriptor"), "wb") as f:
            f.write(descriptor)

    def test_finds_only_the_lighting_interface(self):
        self.node("hidraw0", "0000054C:00000CE6", b"\x06\x02\xff")
        self.node("hidraw1", "000004F2:00000117", b"\x05\x01\x09\x06")
        self.assertIsNone(kb.find_device(self.sysfs))
        self.node("hidraw2", "000004F2:00000117", b"\x06\x02\xff\x09")
        self.assertEqual(kb.find_device(self.sysfs), "/dev/hidraw2")

    def test_zones(self):
        before, outputs, after = kb.zone_reports("ff0000,00ff00,0000ff,0000ff,40")
        self.assertEqual([r.hex() for r in before], ["8800000000000077", "12000008000000e5"])
        self.assertEqual([len(r) for r in outputs], [64] * 8)
        picture = b"".join(outputs)
        colours = [picture[c * 24:c * 24 + 4].hex() for c in (0, 6, 7, 12, 13, 20)]
        self.assertEqual(colours, ["00ff0000"] * 2 + ["0000ff00"] * 2 + ["000000ff"] * 2)
        self.assertEqual(after[0][:7].hex(), "08023305140801")

    def test_effects(self):
        before, outputs, after = kb.effect_reports("1,9,100,1,255,128,0")
        self.assertEqual((outputs, after), ([], []))
        self.assertEqual(before[0].hex(), "b10000000000004e")
        self.assertEqual(before[1][:7].hex(), "140000ff800000")
        self.assertEqual(before[2][:7].hex(), "08020200320101")
        # wave: no colour, and the driver's direction 1 (right to left) is the keyboard's 2
        before, _, _ = kb.effect_reports("3,0,1,1,255,128,0")
        self.assertEqual(before[1][:7].hex(), "14000000000000")
        self.assertEqual(before[2][:7].hex(), "0802030b010102")
        for mode in range(8):
            for report in kb.effect_reports(f"{mode},5,50,2,1,2,3")[0]:
                self.assertEqual(sum(report) & 0xFF, 0xFF)

    def test_refuses_bad_values(self):
        for value in ("", "ff0000,00ff00,0000ff,40", "red,00ff00,0000ff,0000ff,40",
                      "ff0000,00ff00,0000ff,0000ff,101", "ff0000,00ff00,0000ff,0000ff,-1"):
            self.assertRaises(ValueError, kb.zone_reports, value)
        for value in ("8,5,50,1,0,0,0", "1,10,50,1,0,0,0", "1,5,101,1,0,0,0", "1,5,50,3,0,0,0",
                      "1,5,50,1,256,0,0", "1,5,50,1,0,0", "1,5,50,1,0,0,x"):
            self.assertRaises(ValueError, kb.effect_reports, value)


if __name__ == "__main__":
    unittest.main()
