# mpc-lua-scripts

Lua controller scripts for **Akai MPC OS 3.11 or later** (standalone MPCs and Force), by Leirrhea.
Each script is released on its own: see [Releases](https://github.com/leirrhea/mpc-lua-scripts/releases).

[![Latest release](https://img.shields.io/github/v/release/leirrhea/mpc-lua-scripts?label=release&color=FF7A1A&style=for-the-badge&sort=semver)](https://github.com/leirrhea/mpc-lua-scripts/releases/latest)
[![Platforms](https://img.shields.io/badge/MPC%20OS%203.11%2B%20%C2%B7%20MPC%20One%2B%20%C2%B7%20Force-2C2C32?style=for-the-badge)](#requirements)
[![CI](https://img.shields.io/github/actions/workflow/status/leirrhea/mpc-lua-scripts/ci.yml?branch=main&label=tests&style=for-the-badge)](https://github.com/leirrhea/mpc-lua-scripts/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-2C2C32?style=for-the-badge)](LICENSE)

[**⬇&nbsp;Download DupeTrack**](https://github.com/leirrhea/mpc-lua-scripts/releases/latest) &nbsp;·&nbsp;
[**📖&nbsp;DupeTrack guide**](DupeTrack/README.md) &nbsp;·&nbsp;
[**🖼&nbsp;Screenshots**](#screenshots) &nbsp;·&nbsp;
[**⚙&nbsp;Install**](#install) &nbsp;·&nbsp;
[**☕&nbsp;Support**](https://buymeacoffee.com/leirrhea)

| | Script | What it does | Folder |
|---|---|---|---|
| ![DupeTrack icon](docs/dupetrack-icon.png) | **DupeTrack** | MPC's own Duplicate Track now also copies the track's MIDI (notes, automation, clip data) and event-mutes the duplicate so it does not sound twice. Works across Track Mute groups A-H (T01-T128). | `DupeTrack/` |
| ![Launchpad MK2 icon](docs/launchpad-mk2-icon.png) | **Launchpad MK2** | Novation Launchpad MK2 controller for the 8×8 Clip Matrix: launch clips with state LEDs, play/stop sequence rows from the right column, move/bank the MPC screen window with the arrows, and hold Mixer as Shift for clip select, track select, banking, Stop All, Play/Stop and Undo. | `LaunchpadMk2/` |

## Screenshots

**Track Mute, EVENT page** (MPC One+ / MPC OS 3.11.0.12): the source track T01 stays active; duplicated tracks
carry the orange **M** MIDI event-mute icon (for example T02-T04 and T06-T07). Unmuted tracks remain available for
editing or playback.

![DupeTrack event-mutes the duplicate tracks in the Track Mute EVENT page](docs/screenshots/dupetrack-track-mute.png)

**Main view**: a duplicated plugin track (`Plugin 001-8`), ready to unmute or edit in Track Mute.

![A duplicated plugin track selected in the main view](docs/screenshots/dupetrack-main-view.png)

**Launchpad MK2** (MPC One+ / MPC OS 3.11.0.12): the 8×8 grid drives the Clip Matrix, the right column plays/stops
sequence rows, and Mixer works as Shift. Base mapping:

![Launchpad MK2 base mapping: grid pads, right column row play/stop, top row](docs/screenshots/launchpad-mk2-base.png)

See [LaunchpadMk2/README.md](LaunchpadMk2/README.md) for the Shift layout and the LED colour legend.

## Install

1. On a standalone MPC turn on **Preferences > Enhancements > UNVERIFIED CONTROLLER SCRIPTS** (user scripts are not signed).
2. Copy the script's folder (for example `DupeTrack/`) into the `Devices` folder inside `MPC Documents` on the internal drive
   (the drive MPC's browser calls **User**; `Force Documents` on a Force).
3. Reload controller scripts: toggle **UNVERIFIED CONTROLLER SCRIPTS** off and on (standalone) or choose
   **Tools > Reload Controller Scripts** (desktop).

The same folders are what the release zips contain; unzip a release and copy its folder the same way.
Uninstall: delete the folder and reload the scripts.

## Requirements

- MPC OS 3.11 or later (the scripting interface is version 1.0).
- Standalone: UNVERIFIED CONTROLLER SCRIPTS enabled. Desktop: no enhancement needed.
- Pure Lua: the scripts run in MPC's sandbox and load no native code.

## Licence

MIT, see [LICENSE](LICENSE).
