# Launchpad MK2

**Play the MPC Clip Matrix from a Novation Launchpad MK2 — no app, no computer: the Launchpad plugs straight into the MPC's USB-A port.**

[![Latest release](https://img.shields.io/github/v/release/leirrhea/mpc-lua-scripts?label=Launchpad%20MK2&color=FF7A1A&style=for-the-badge&sort=semver)](https://github.com/leirrhea/mpc-lua-scripts/releases/latest)
[![Platforms](https://img.shields.io/badge/MPC%20OS%203.11%2B%20%C2%B7%20MPC%20One%2B%20%C2%B7%20Force-2C2C32?style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/blob/main/README.md#requirements)
[![CI](https://img.shields.io/github/actions/workflow/status/leirrhea/mpc-lua-scripts/ci.yml?branch=main&label=tests&style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-2C2C32?style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/blob/main/LICENSE)

[**What it does**](#what-it-does) &nbsp;·&nbsp;
[**Mapping**](#mapping) &nbsp;·&nbsp;
[**LED colours**](#led-colours) &nbsp;·&nbsp;
[**Install / use**](#use) &nbsp;·&nbsp;
[**Notes & limits**](#notes)

A Launchpad MK2 controller script for the MPC 3.11 Clip Matrix. The Launchpad's 8×8 grid becomes the 8×8 clip
matrix window shown on the MPC screen: pads launch and stop clips with the clip state shown on the LEDs, the
right-hand column plays/stops whole sequence rows, the cursor buttons move the MPC's clip matrix window, and the
**Mixer** button doubles as **SHIFT** for a second set of commands (clip select, track select, window banking,
Stop All, transport Play/Stop, Undo).

![Launchpad MK2 base mapping: grid pads, right column (row play/stop), top row](https://raw.githubusercontent.com/leirrhea/mpc-lua-scripts/main/docs/screenshots/launchpad-mk2-base.png)

## What it does

- **8×8 clip grid** — press a pad to launch the clip; press it again (playing) to stop that track's clips. Every pad
  shows the clip state with its colour (see [LED colours](#led-colours)).
- **Right column = sequence rows** — note 89 plays/stops row 0, 79 row 1, 69 row 2, 59 row 3, 49 row 4, 39 row 5,
  29 row 6, 19 row 7. A row that is playing/armed stops; otherwise the row launches (`TriggerRow`).
- **Cursor arrows** move the **MPC screen's clip-matrix window** by one row/column (up/down/left/right); the
  Launchpad's window follows the screen, so both always show the same rows/columns — scrolling the matrix on the
  MPC by touch also updates the Launchpad. Arrow LED is white when that move is possible, dark at the edge.
- **Row buttons 108 / 109 / 110** launch scene rows 4 / 5 / 6; a plain **Mixer tap** launches row 7.
- **SHIFT = hold Mixer (CC 111)** and press another control: clip select, track select, window banking (±8), Stop All
  Clips, transport Play/Stop, Undo. While Shift is held the grid dims to 55 % and the top row shows the Shift
  functions with their colours.
- **Window banking** — Shift + arrows move the 8×8 window 8 rows/columns at a time.
- Pure Lua, no native code; all actions go through the device aperture's local coordinates, so the mapping stays
  correct after moving/banking the window.

## Mapping

### Base (no Shift)

| Control | Action |
|---|---|
| grid pad (col, launchpad row) | MPC row = `7 − launchpad row` (top pad row = MPC row 0; set `FLIP_ROWS=false` at the top of the script to make the bottom pad row row 0). If the clip is `Will play`/`Playing` → stops that track's clips (`StopClipsOnTrack(col)`); else `TriggerClip(col, row)`. |
| right column (notes 89→19, top→bottom) | **play/stop sequence row**: 89→row 0, 79→row 1, 69→row 2, 59→row 3, 49→row 4, 39→row 5, 29→row 6, 19→row 7. If any clip in the row is `Will play`/`Playing` → the row's playing clips are stopped; otherwise `TriggerRow(row)` launches the row. |
| cursor arrows CC 104..107 | move the **MPC screen's clip-matrix window** by 1: ↑ `MoveUp(1)`, ↓ `MoveDown(1)`, ← `MoveLeft(1)`, → `MoveRight(1)`. LED white if `CanMove*`, dark at the edge. |
| 108 Session / 109 User 1 / 110 User 2 | `TriggerRow(4)` / `TriggerRow(5)` / `TriggerRow(6)` |
| 111 Mixer tap | `TriggerRow(7)` (only if no other button was pressed while held) |

### Shift = hold **Mixer** (CC 111) + press another control

| Shift + | Action | Shift-mode LED |
|---|---|---|
| grid pad | `SelectClip(col, row)` — select the slot/clip in MPC (no launch) | grid dims to 55 % |
| right column button | `SelectTrack(idx)` — select that track (idx 0 bottom … 7 top = track column) | right column dims |
| cursor 104 (up) | `BankUp(1)` — move the window up by 8 rows | white if `CanMoveUp` else dark |
| cursor 105 (down) | `BankDown(1)` | white if `CanMoveDown` else dark |
| cursor 106 (left) | `BankLeft(1)` — move the window left by 8 columns | white if `CanMoveLeft` else dark |
| cursor 107 (right) | `BankRight(1)` | white if `CanMoveRight` else dark |
| 108 (Session) | `mpc.clipMatrix.StopAllClips()` — stop everything | red |
| 109 (User 1) | `mpc.sequencer.TogglePlay()` — transport play/stop | green |
| 110 (User 2) | `mpc.commandManager.Undo()` | amber |
| 111 (Mixer, held) | SHIFT modifier (a tap on its own still launches row 7) | bright white |

![Launchpad MK2 Shift mapping](https://raw.githubusercontent.com/leirrhea/mpc-lua-scripts/main/docs/screenshots/launchpad-mk2-shift.png)

## LED colours

Grid pads follow the MPC clip state:

| State | Colour | State | Colour |
|---|---|---|---|
| 0 no slot | off | 6 will record | dark red |
| 1 empty | dim blue-grey | 7 recording | bright red |
| 2 ready | amber | 8 will stop recording | orange-red |
| 3 will play | dim green | 9 will overdub | dark magenta |
| 4 playing | bright green | 10 overdubbing | bright magenta |
| 5 will stop | orange | 11 will stop overdubbing | pink-magenta |

- **Right column** (row play/stop): the row's scene colour (`sceneProperties[row].Colour`) — dark if the row has no
  clips, dimmed (~62 %) when ready, brighter (+green) when any clip in the row is playing / about to play.
- **Top row** (rows 4..7 scene triggers): scene colour — dark if the row has no clip, brighter if the row is playing.
- **Shift held**: grid dims to 55 %, right column dims; top row switches to function colours (arrows white =
  possible / dark = edge, 108 Stop All = red, 109 Play/Stop = green, 110 Undo = amber, 111 Mixer = white).
- LEDs update every 150 ms; only changed LEDs are sent (RGB sysex, up to 80 LED entries per message).

![Launchpad MK2 LED colour legend](https://raw.githubusercontent.com/leirrhea/mpc-lua-scripts/main/docs/screenshots/launchpad-mk2-leds.png)

## Use

1. Turn on **Preferences > Enhancements > UNVERIFIED CONTROLLER SCRIPTS** (standalone).
2. Copy this folder (`LaunchpadMk2/`) into `Devices/` inside `MPC Documents` on the internal drive
   (the drive MPC's browser calls **User**; `Force Documents` on a Force).
3. Plug a Launchpad MK2 into the MPC's USB-A port.
4. Toggle **UNVERIFIED CONTROLLER SCRIPTS** off and on (or **Tools > Reload Controller Scripts** on desktop).
   The MPC shows **Launchpad MK2: clip matrix ready**; the Launchpad switches to Session layout and the grid lights up.
5. Open the Clip Matrix on the MPC and play.

The INI registers the script for the MIDI port names `Launchpad MK2 MIDI 1` (ALSA / Linux), `Launchpad MK2` and the
Windows/macOS variants `Launchpad MK2 Launchpad MK2 MIDI 1` / `... MIDI 2`.

## Notes

- **Requirements:** MPC OS 3.11 or later; Launchpad MK2 (USB ID `1235:0069`) in Session layout — the script sends
  the Session layout sysex on load. Tested on MPC One+ (ACVA2), MPC OS 3.11.0.12.
- **Window ↔ screen:** the Launchpad window follows the MPC screen's clip-matrix aperture (`SetFollowsTUI(true)`);
  the arrows / Shift+arrows move the MPC's own TUI aperture, so the screen and the Launchpad stay in sync.
- **Stopping a row** stops the tracks whose clip in that row is playing (`StopClipsOnTrack` for those columns);
  clips playing on other rows/tracks are not touched. A row has to have clips for its button LED to be lit.
- **Switching Shift off** (releasing Mixer) never launches row 7 by itself — row 7 only fires on a plain Mixer tap.
- **MIDI channel** 1 (zero-based 0). Note numbers: grid 11..88 (11 = bottom-left, +1 right, +10 up), right column
  19..89, top row CC 104..111. The script uses the device aperture's local coordinates for every clip action, so
  banking keeps the mapping correct.
- **Reloading / unplugging:** after changing the script, toggle UNVERIFIED CONTROLLER SCRIPTS off and on (or
  Tools > Reload Controller Scripts). If the Launchpad is unplugged and re-plugged the script is unloaded/loaded
  again for the device automatically.
- **Colours** are sent as RGB sysex (`F0 00 20 29 02 18 0B <led> <r> <g> <b> … F7`, 0..63 per channel, RGB mode);
  the layout is forced with `F0 00 20 29 02 18 22 00 F7`.
- **Tunables** at the top of `launchpadMk2.lua`: `FLIP_ROWS` (default `true` = top pad row is MPC row 0), `TICK_MS`
  (LED refresh period, default 150 ms), `SHIFT_CC` (default 111 = Mixer).

## Licence

MIT, see [LICENSE](../LICENSE).
