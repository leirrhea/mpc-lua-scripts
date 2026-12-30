#!/usr/bin/env python3
"""Checks the LaunchpadMk2 package layout and device registration."""
import configparser
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "LaunchpadMk2"


class LaunchpadMk2PackageTests(unittest.TestCase):
    def test_ini_registration(self):
        cp = configparser.RawConfigParser(strict=True)
        cp.optionxform = str
        cp.read(SCRIPTS / "launchpadMk2.ini", encoding="utf-8")
        self.assertTrue(cp.has_section("info"))
        info = dict(cp.items("info"))
        self.assertEqual(info["device"], "Novation Launchpad MK2")
        self.assertEqual(info["manufacturer"], "Novation")
        self.assertEqual(info["script"], "launchpadMk2.lua")
        self.assertTrue(info["scriptVersion"])
        self.assertNotIn("checksum", info)
        self.assertTrue((SCRIPTS / info["script"]).is_file())
        self.assertIn("Launchpad MK2 MIDI 1", info["input"])
        self.assertIn("Launchpad MK2 MIDI 1", info["output"])

    def test_script_callbacks_and_constants(self):
        src = (SCRIPTS / "launchpadMk2.lua").read_text(encoding="utf-8")
        for fn in ("OnLoad", "OnUnload", "HandleTimer", "HandleMIDINoteOn",
                   "HandleMIDINoteOff", "HandleMIDICC", "HandleMIDISysex"):
            self.assertIn("function launchpadMk2.%s" % fn, src)
        self.assertIn("local FLIP_ROWS = true", src)
        self.assertIn("local SHIFT_CC = 111", src)
        self.assertIn("local function row_state(row)", src)
        self.assertIn("local function toggle_row(row)", src)
        self.assertIn("toggle_row(7 - idx)", src)
        self.assertIn("a_select_track(idx)", src)
        self.assertTrue(all(ord(c) < 128 for c in src))

    def test_docs_assets_exist(self):
        for rel in ("docs/launchpad-mk2-icon.png",
                    "docs/screenshots/launchpad-mk2-base.png",
                    "docs/screenshots/launchpad-mk2-shift.png",
                    "docs/screenshots/launchpad-mk2-leds.png"):
            p = ROOT / rel
            self.assertTrue(p.is_file(), rel)
            self.assertGreater(p.stat().st_size, 0, rel)
        self.assertTrue((SCRIPTS / "README.md").is_file())
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("docs/launchpad-mk2-icon.png", readme)
        self.assertIn("LaunchpadMk2/", readme)


if __name__ == "__main__":
    unittest.main()
