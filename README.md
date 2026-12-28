# mpc-lua-scripts

Lua controller scripts for **Akai MPC OS 3.11 or later** (standalone MPCs and Force), by Leirrhea.
Each script is released on its own: see [Releases](https://github.com/leirrhea/mpc-lua-scripts/releases).

| Script | What it does | Folder |
|---|---|---|
| **DupeTrack** | MPC's own Duplicate Track now also copies the track's MIDI (notes, automation, clip data) and event-mutes the duplicate so it does not sound twice. | `DupeTrack/` |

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
