#!/usr/bin/env python3
"""Checks the DupeTrack package layout and device registration."""
import configparser
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "DupeTrack"


class DupeTrackPackageTests(unittest.TestCase):
    def test_ini_registration(self):
        cp = configparser.RawConfigParser(strict=True)
        cp.optionxform = str
        cp.read(SCRIPTS / "dupetrack.ini", encoding="utf-8")
        self.assertTrue(cp.has_section("info"))
        info = dict(cp.items("info"))
        self.assertEqual(info["device"], "MPC Track Duplicator")
        self.assertEqual(info["manufacturer"], "Leirrhea")
        self.assertEqual(info["script"], "dupetrack.lua")
        self.assertTrue(info["scriptVersion"])
        self.assertNotIn("checksum", info)
        self.assertTrue((SCRIPTS / info["script"]).is_file())
        for need in ("Pitch to MIDI", "MPC One + MPC Studio Live MIDI Port"):
            self.assertIn(need, info["input"])

    def test_script_callbacks_and_groups(self):
        src = (SCRIPTS / "dupetrack.lua").read_text(encoding="utf-8")
        for fn in ("OnLoad", "OnUnload", "HandleTimer", "HandleMIDINoteOn",
                   "HandleMIDINoteOff", "HandleMIDICC", "HandleMIDISysex"):
            self.assertIn("function dupetrack.%s" % fn, src)
        self.assertIn("local TRACK_MUTE_BANKS = {", src)
        for group in range(8):
            self.assertIn("-- A: T01..T16" if group == 0 else "-- %s: T%02d..T%02d" % (
                "BCDEFGH"[group - 1], group * 16 + 1, group * 16 + 16), src)
        self.assertIn("bank >= #TRACK_MUTE_BANKS", src)
        self.assertIn("local MUTE_SAMPLE_TICKS", src)

    def test_docs_assets_exist(self):
        for rel in ("docs/dupetrack-icon.png",
                    "docs/screenshots/dupetrack-track-mute.png",
                    "docs/screenshots/dupetrack-main-view.png"):
            p = ROOT / rel
            self.assertTrue(p.is_file(), rel)
            self.assertGreater(p.stat().st_size, 0, rel)
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("docs/screenshots/dupetrack-track-mute.png", readme)
        self.assertIn("docs/dupetrack-icon.png", readme)


if __name__ == "__main__":
    unittest.main()
