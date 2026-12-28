# DupeTrack

**MPC's own Duplicate Track, now with the track's MIDI.**

Select a track and duplicate it the usual way. DupeTrack notices the new duplicate and copies the source track's full
clip content into it, so you keep working with the same MIDI you duplicated. The duplicate's events are then muted
(Track Mute screen, EVENT mode: the orange MIDI icon), so the source and the copy do not sound twice in a live ambient.
Unmute it when you are ready to edit or use it.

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
- **Event mute on the duplicate**: after the copy, the duplicate's track pad is toggled in the Track Mute screen's
  EVENT page (the orange MIDI icon), leaving audio mute alone. This uses MPC's own Mute Events state, so the copied
  MIDI is silent until you unmute it.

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
**DupeTrack: <name> copied with MIDI (N events), events muted**. If the source has no clip events, nothing is done and
the stock duplicate stays as it is (there is no MIDI to mute).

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
- Event mute uses the Track Mute screen's EVENT tab and the track's pad T01..T16 (normal tracks 0-15). Tracks beyond
  the 16th are skipped with a log line instead of tapping the wrong pad; the screen layout is the 1280x800 MPC OS 3.11
  one. Tested on MPC One+ with MPC OS 3.11.0.12 (standalone); other models/screen layouts not tested.
- Tested on MPC One+ with MPC OS 3.11.0.12 (standalone).

## Files

| File | |
|---|---|
| `dupetrack.ini` | Device registration; names `dupetrack.lua` and the input port names (Pitch to MIDI, hardware MIDI ports as fallbacks) |
| `dupetrack.lua` | The script |

## Version

- **1.0.2** (2026-12-28): duplicate's MIDI events are muted automatically via Track Mute -> EVENT (orange MIDI icon),
  instead of muting the duplicate's audio; batch track additions on project load are ignored.
- **1.0.1** (2026-12-27): `.ini` input line adds MPC hardware MIDI port names as fallbacks (no change to the Lua).
- **1.0.0** (2026-12-27): first release.
