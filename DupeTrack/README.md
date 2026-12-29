# DupeTrack

**MPC's own Duplicate Track, now with the track's MIDI.**

[![Latest release](https://img.shields.io/github/v/release/leirrhea/mpc-lua-scripts?label=DupeTrack&color=FF7A1A&style=for-the-badge&sort=semver)](https://github.com/leirrhea/mpc-lua-scripts/releases/latest)
[![Platforms](https://img.shields.io/badge/MPC%20OS%203.11%2B%20%C2%B7%20MPC%20One%2B%20%C2%B7%20Force-2C2C32?style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/blob/main/README.md#requirements)
[![CI](https://img.shields.io/github/actions/workflow/status/leirrhea/mpc-lua-scripts/ci.yml?branch=main&label=tests&style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-2C2C32?style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/blob/main/LICENSE)

[**⬇&nbsp;Download**](https://github.com/leirrhea/mpc-lua-scripts/releases/latest) &nbsp;·&nbsp;
[**📖&nbsp;What it copies**](#what-it-copies) &nbsp;·&nbsp;
[**⚙&nbsp;Install / use**](#use) &nbsp;·&nbsp;
[**📝&nbsp;Notes & limits**](#notes) &nbsp;·&nbsp;
[**🖼&nbsp;More screenshots**](https://github.com/leirrhea/mpc-lua-scripts#screenshots) &nbsp;·&nbsp;
[**☕&nbsp;Support**](https://buymeacoffee.com/leirrhea)

Select a track and duplicate it the usual way. DupeTrack notices the new duplicate and copies the source track's full
clip content into it, so you keep working with the same MIDI you duplicated. The duplicate's events are then muted
(Track Mute screen, EVENT mode: the orange MIDI icon), so the source and the copy do not sound twice in a live ambient.
Unmute it when you are ready to edit or use it.

![DupeTrack event-mutes the duplicate tracks in the Track Mute EVENT page](https://raw.githubusercontent.com/leirrhea/mpc-lua-scripts/main/docs/screenshots/dupetrack-track-mute.png)

Classic and expanded track groups (A-H, T01-T128) are covered. The screenshot shows MPC One+ / MPC OS 3.11.0.12:
source T01 stays active; duplicated tracks carry the orange **M** MIDI event-mute icon (for example T02-T04 and
T06-T07), while unmuted tracks stay available for editing or playback.

## Stock "Duplicate Track With Events"

MPC OS 3.11 also has a stock **Duplicate Track With Events** command (Track Edit menu, the pencil next to the track).
DupeTrack makes the plain **Duplicate Track** command copy the events too. In a device test the stock With Events
command copied the same clip events with the same timing, both in one sequence and across all three sequences of a
multi-sequence project; if you only use that command, you do not need DupeTrack. Shared clips (`sharedClipMap`) were
not present in the test projects and remain untested. The visible difference found: stock keeps the source clip name
on the duplicate, while DupeTrack restores the duplicate's own clip name and event-mutes the duplicate (stock does not).

## What it copies

DupeTrack saves the source track with `mpc.project.SaveTrack` and loads that track file onto the duplicate with
`mpc.project.LoadTrack(path, true, true)`. The track file is MPC's own: everything in it is copied back.

- **MIDI notes** with velocity, length, probability, ratchet, articulation and note modifiers
- **All clip events**: track/program/instrument automation, CC, pitch bend, aftertouch, sustain pedal, program change,
  mute/solo events
- **Clip data**: start/end, loop points, legato, launch, quantisation, per-clip parameters, time signature
- **All clip rows**: `arrangementClipMap` (every sequence, not only the current one) and `sharedClipMap`
- **The track itself**: program/instrument state, inserts/FX, volume, pan, sends, mute, velocity scale, transposition,
  colour, MIDI routing, bank/program number, record arm, MIDI event filter
- **Event mute on the duplicate**: after the copy, DupeTrack opens the Track Mute screen's EVENT page (the orange
  MIDI icon), leaving audio mute alone. The Track Mute page has 16-track groups A-H (A = T01-T16, B = T17-T32, ...,
  H = T113-T128); DupeTrack selects the duplicate's group and reads its pad LED state (unmuted = green or another
  track colour, already event-muted = orange/off). It taps pad 1-16 only when the duplicate is unmuted, so the copy
  is event-muted whether the source was muted or unmuted (works for plugin and MIDI tracks). This uses MPC's own
  Mute Events state, so the copied MIDI is silent until you unmute it.

Event times are preserved exactly, so MIDI that does not start at the beginning of a clip still lands where it was.

Not copied (outside the track object, as with MPC's own Duplicate Track): sequence-level data (tempo, locators, song
steps), row properties (row name, colour, tempo trigger), global settings.

## Use

1. Turn on **Preferences > Enhancements > UNVERIFIED CONTROLLER SCRIPTS** (standalone).
2. Copy this folder (`DupeTrack/`) into `Devices/` inside `MPC Documents` on the internal drive.
3. Toggle **UNVERIFIED CONTROLLER SCRIPTS** off and on (or **Tools > Reload Controller Scripts** on desktop).
   The MPC briefly shows **DupeTrack: ready**.
4. Select a track and use MPC's **Duplicate Track** as usual.

When the source track has clip events, MPC pauses for a few seconds while the MIDI is copied, then shows
**DupeTrack: <name> copied with MIDI (N events), muting events...** and mutes the duplicate's events about half a
second later (the Track Mute screen steps advance in the script timer). If the source has no clip events, nothing is
done and the stock duplicate stays as it is (there is no MIDI to mute).

## Notes

- Works on normal tracks: MIDI, plugin, drum, keygroup and audio tracks whose clips have events. Master tracks
  (submix, send, output) are not watched.
- The script's `.ini` lists MPC's built-in **Pitch to MIDI** virtual MIDI input first (it is present even when the
  Pitch to MIDI feature itself is off, so no preference has to be enabled), then the MPC hardware MIDI port names of
  the Gen1 models as fallbacks. It adds no MIDI mappings and consumes no MIDI, so nothing is blocked.
- A temporary track file is written to the first writable of `/storage`, `/nvme`, `/sdcard`, `/data`
  (`dupetrack_tmp.xtk`); it is reused on every copy.
- The copy replaces the duplicate's content in place; MPC's undo may not reverse all of it, so delete the duplicate
  if you do not want it.
- Event mute uses the Track Mute screen's EVENT tab, selects the 16-track group A-H for the duplicate's track
  index (A = T01-T16, B = T17-T32, ..., H = T113-T128) and taps pad 1-16 in that group only when the duplicate is
  event-unmuted. Tracks beyond T128 are skipped with a log line.
- The EVENT pad LED exposes the state through `mpc.controlSurface.pads.LightRGBColor(pad)` (or `pads[pad-1].Colour`):
  unmuted is steady green `{406600}`, but with some track colours the live LED is another colour (observed
  `{2C0066}` / `{000D66}`); event-muted pulses orange `{ff7700}` / off `{000000}`. A coloured (non-black,
  non-orange) pad is treated as event-unmuted, and the Track Mute screen needs a moment to settle after switching
  mode, EVENT tab and track group, so the steps run from the script timer with short delays. If the LED cannot be
  read, DupeTrack falls back to tapping the pad once (the old toggle behavior).
- Tested on MPC One+ with MPC OS 3.11.0.12: groups A and B, including tracks beyond T16 (T17, T18; group B pad
  1/2), plugin and MIDI tracks. Repeating duplicates across T16/T17 kept the copies event-muted; duplicating an
  already event-muted source stayed event-muted (T07/T17 and the MIDI/plugin chain across T17/T18). Earlier tests
  also covered T17-T19 and the group C switch on the 1280x800 screen. Other models/screen layouts and groups D-H
  are untested (same layout, not exercised).
- Tested on MPC One+ with MPC OS 3.11.0.12 (standalone).

## Files

| File | |
|---|---|
| `dupetrack.ini` | Device registration; names `dupetrack.lua` and the input port names (Pitch to MIDI, hardware MIDI ports as fallbacks) |
| `dupetrack.lua` | The script |

## Version

- **1.0.3** (2026-12-29): event mute selects the Track Mute group A-H for tracks beyond T16 (T01-T16 = A,
  T17-T32 = B, ...), reads the duplicate pad LED state in a timer-stepped sequence to avoid unmuting an already
  event-muted copy, and keeps plugin and MIDI duplicates event-muted regardless of the source's event-mute state.
  Tested T17-T19, group B pad 1/2 and group C switch; timer-stepped LED check verified with plugin and MIDI tracks
  across T16/T17.
- **1.0.2** (2026-12-28): duplicate's MIDI events are muted automatically via Track Mute -> EVENT (orange MIDI icon),
  instead of muting the duplicate's audio; batch track additions on project load are ignored.
- **1.0.1** (2026-12-27): `.ini` input line adds MPC hardware MIDI port names as fallbacks (no change to the Lua).
- **1.0.0** (2026-12-27): first release.
