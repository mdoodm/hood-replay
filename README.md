<p align="center">
  <img src="assets/screenshot-rec-vhs.jpg" alt="HOOD first-person view with the VHS filter on: scanlines and colour smear, and a red REC 00:02/05:00 badge in the top right" width="100%">
</p>

Watch your fights back from any angle, save every recording, and give it a VHS camcorder look. Single-player and visual only.

<a href="https://github.com/mdoodm/hood-replay/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/mdoodm/hood-replay?include_prereleases&label=release&color=d95fc8&labelColor=1a1e28"></a>
<img alt="HOOD 0.14.30" src="https://img.shields.io/badge/HOOD-0.14.30-e9e6df?labelColor=1a1e28">
<img alt="Godot 4.7" src="https://img.shields.io/badge/Godot-4.7-e9e6df?labelColor=1a1e28">
<img alt="Visual only" src="https://img.shields.io/badge/gameplay-unchanged-e9e6df?labelColor=1a1e28">

**[Download the latest release](https://github.com/mdoodm/hood-replay/releases/latest)** or read [how to install](#install)

> **Beta 3 (v1.1.0-beta3).** Saved replays, the replay browser, the VHS filter and rebindable keys are new and haven't had as much testing as v1.0.1. If something breaks, [open an issue](https://github.com/mdoodm/hood-replay/issues/new) with `logs/godot.log` (the lines that start with `[Replay]`). For the stable version, use [v1.0.1](https://github.com/mdoodm/hood-replay/releases/tag/v1.0.1).

---

## What you get

Made for **HOOD 0.14.30** (the full release on Steam, app 5165390, built on Godot 4.7). It's two scripts. They don't change gameplay, your saves or the network protocol, and the repo has no game files.

- **Instant replay.** Press **F6** to record, **F7** to watch it back. A rolling buffer keeps the last 60 seconds, and the game pauses while you watch.
- **Every recording is saved.** Clips go to a `replays` folder in the game folder. Browse, rename, delete and play them from a new **Replays** tile in the Esc menu.
- **Five cameras.** Free-fly, orbit, gun cam forward, gun cam back at the shooter, and first person. Slow motion from 0.125x to 4x.
- **VHS filter.** Scanlines, RGB smear, grain and a tracking glitch, with sliders for each. Off by default.
- **Forgetful? Covered.** Recording stops and saves itself after 5:00 (change it from 1:00 to 30:00), and when you leave the session. It pauses while the Esc menu has the game paused.
- **Your own keys.** Every hotkey can be rebound in the Esc menu.
- **Gun camera.** **F8** mounts a camera on your weapon, forward or looking back at you.

Recorded per character: movement, every bone, look direction, held item, clothing and ragdolls. Also recorded: cars with wheels and door and trunk panels, nearby physics objects, world doors, and gunshot effects (tracers, sound, muzzle flash, sparks, blood).

## Record and watch

| Key | Action |
|---|---|
| F6 | Start or stop recording |
| F7 | Start or stop the replay |
| F5 | Save the current buffer now |
| F2 | Cycle the VHS filter: off, recording and replay, always |
| F4 | Show or hide the controls panel |

A red blinking **REC [time/limit]** badge shows in the top right while you record. During a replay, a play or pause badge shows the time and speed.

| Key in a replay | Action |
|---|---|
| Space | Pause or play |
| Left / Right | Scrub 2 s |
| Home / End | Jump to start or end |
| `[` / `]` | Slower or faster |
| 1 | Free-fly camera (WASD, Q/E, mouse, wheel for speed) |
| 2 / 3 | Gun camera, forward or back at the shooter |
| 4 | Orbit camera |
| 5 | First person, with the game's own arms and weapon |
| T | Next target character |
| Shift or Ctrl + arrows, PgUp/PgDn | Adjust the mounted camera. F10 prints the offsets and F11 resets them |
| H | Show or hide the timeline |
| V | VHS filter off for this replay |
| P | Play badge on or off |
| Esc / F7 | Exit |

These are the defaults. Free-fly WASD/Q/E, Shift or Ctrl + arrows, Esc and the gun camera's F8/F9 can't be rebound.

### Saved replays

Open the Esc menu and click **Replays**.

- **Play** closes the menu and plays the clip with all the keys above. Esc or F7 takes you back. Your current recording is kept.
- **Name field.** Click it to rename. Press Enter or click away to keep the name.
- **Delete.** Click twice. The second click confirms.
- **Save current recording.** Saves with the name you type, or an automatic one.
- **Key bindings.** Click a key, then press the new one. A key that's already used is swapped with it. **Reset** restores the defaults.
- **Open folder** and **Close** (or Esc) take you back.

Files are `replay_<date>_<time>.hreplay` (zstd compressed) plus a small `.json` with the name, date, length and version. If the game folder can't be written to, the mod uses a `replays` folder in the user data folder and logs that. Saving runs in the background.

A saved replay can't move the original characters and cars, because they belonged to another session. It builds stand-ins from the recorded models instead: characters with their look, clothing and held item, vehicles with paint, and props. Live NPCs near the recording are hidden while it plays, so they don't show as extra copies.

### VHS filter

Three modes, cycled with **F2** or in Esc, Replays:

| Mode | When it's on |
|---|---|
| Off | Never (default) |
| Recording / replay | While you record and while a replay plays |
| Always | Gameplay too |

Four sliders, from 0% to 200%, tune the look live: **screen shake**, **RGB colour smear**, **grain** and **scanlines**. 100% is the default look.

### Replaying from far away

HOOD hides NPCs, parked cars and building interiors by their distance to you, and that check stops while the game is paused for a replay. The mod moves the game's culling viewpoint to the replay camera and runs those checks itself, so the area around the recording is drawn even if you died and respawned across the map. Everything is re-checked from your real position when you exit.

### Gun camera

| Key | Action |
|---|---|
| F8 | Toggle on and off |
| F9 / Shift+F9 | Next or previous preset |
| Shift + arrows, PgUp/PgDn | Move the camera |
| Ctrl + arrows, PgUp/PgDn | Rotate and roll the camera |
| F10 | Print the offsets to the log |
| F11 | Reset the current preset |

## Install

You need **HOOD 0.14.30**.

1. Download `hood-replay-v1.1.0-beta3.zip` from the [latest release](https://github.com/mdoodm/hood-replay/releases/latest) and unzip it.
2. Find the game's user data folder:
   - **Windows:** `%APPDATA%\Godot\app_userdata\HOOD\`
   - **Steam on Linux (Proton):** `<steam library>/steamapps/compatdata/5165390/pfx/drive_c/users/steamuser/AppData/Roaming/Godot/app_userdata/HOOD/`
3. Copy `hood_gun_cam.gd` and `hood_replay.gd` into a `mods` folder there. Create the folder if it isn't there.
4. Copy `override.cfg.example` to `override.cfg` next to `HOOD.exe` in the game folder, without the `.example`.
5. Start the game. The log (`logs/godot.log` in the user data folder) should show `[GunCam] loaded` and `[Replay] loaded v1.1.0-beta3`. Once you're in a game it also shows `[Replay] Replays button added to the pause menu`.

Updating? Replace the two `.gd` files. Your settings and saved replays carry over.

To uninstall, delete `override.cfg`. A game update can remove `override.cfg`. If the mods stop loading, copy it back.

> [!TIP]
> Edit a script and the game shows nothing? A GDScript parse error disables the autoload, so check the log first.

## Settings

Everything is in **Esc, Replays**. Settings are stored in `user://hood_replay.cfg`, in the user data folder.

| Setting | Default | What it does |
|---|---|---|
| Stop recording after | 5:00 | Auto-stop limit, from 1:00 to 30:00 |
| VHS filter | Off | Off, recording and replay, or always |
| VHS shake, smear, grain, scanlines | 100% | Strength of each effect, 0% to 200% |
| Playback icon | On | The play or pause badge during a replay |
| Key bindings | See above | Every hotkey except the fixed ones |

## Good to know

- Use it in single-player or on your own host. These are visual tools and not for competitive use.
- NPCs and traffic that the game has removed since the moment you recorded can't come back.
- Characters and cars in saved replays are rebuilt from the recorded models, so a few small cosmetic details can differ.
- Replays saved by an older beta don't have the newer clothing, held item and door data. Record a new one.
- Props without their own scene file can't be rebuilt in a saved replay. The log counts them.
- Sounds are reloaded from the game files. A game update that moves them makes them silent.
- Replays saved in an older or newer format are refused, with a log line.
- Rain follows your real position. Muzzle smoke and blood decals aren't replayed.
- Vehicle panels are matched by node name (`Door_FL`, `Trunk` and so on). NPC first person is approximate.

## Credits

Made by [mdoodm](https://github.com/mdoodm), with AI assistance. The scripts were developed by inspecting the game's own scenes. They contain no game files, assets or decompiled code.
