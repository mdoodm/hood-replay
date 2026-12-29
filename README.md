<p align="center">
  <img src="assets/screenshot-rec-vhs.jpg" alt="HOOD first-person view with the VHS filter on: scanlines and colour smear, and a red REC 00:02/05:00 badge in the top right" width="100%">
</p>

Watch your fights back from any angle, save every recording, and give it a VHS camcorder look. Single-player and visual only.

<a href="https://github.com/mdoodm/hood-replay/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/mdoodm/hood-replay?include_prereleases&label=release&color=d95fc8&labelColor=1a1e28"></a>
<img alt="HOOD 0.14.38" src="https://img.shields.io/badge/HOOD-0.14.38-e9e6df?labelColor=1a1e28">
<img alt="Godot 4.7" src="https://img.shields.io/badge/Godot-4.7-e9e6df?labelColor=1a1e28">
<img alt="Visual only" src="https://img.shields.io/badge/gameplay-unchanged-e9e6df?labelColor=1a1e28">

**[Download the latest release](https://github.com/mdoodm/hood-replay/releases/latest)** or read [how to install](#install)

> **Beta 6 (v1.1.0-beta6).** Saved replays, the replay browser, the VHS filter and the settings window are new and haven't had as much testing as v1.0.1. If something breaks, [open an issue](https://github.com/mdoodm/hood-replay/issues/new) with `logs/godot.log` (the lines that start with `[Replay]`). For the stable version, use [v1.0.1](https://github.com/mdoodm/hood-replay/releases/tag/v1.0.1).

---

## What you get

Made for **HOOD 0.14.38** (the full release on Steam, app 5165390, built on Godot 4.7). It's two scripts. They don't change gameplay, your saves or the network protocol, and the repo has no game files.

- **Instant replay.** Press **F6** to record, **F7** to watch it back. A rolling buffer keeps the last 60 seconds, and the game pauses while you watch.
- **Every recording is saved.** Clips go to a `replays` folder in the game folder. Browse, rename, delete and play them from a new **Replays** tile in the Esc menu.
- **Five cameras.** Free-fly, orbit, gun cam forward, gun cam back at the shooter, and first person. Slow motion from 0.125x to 4x.
- **VHS filter.** Scanlines, RGB smear, grain and a tracking glitch, with sliders for each. Off by default.
- **Forgetful? Covered.** Recording stops and saves itself after 5:00 (change it from 1:00 to 30:00), and when you leave the session. It pauses while the Esc menu has the game paused.
- **Its own settings window.** Esc menu, **Replay Settings**: auto-stop, VHS filter, playback icon and every key, including the gun camera's. Keys can be combinations such as Ctrl+F6, so they don't clash with other mods.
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
| 5 | First person, with the game's own arms and weapon. On a skateboard or in third person: the camera the game used |
| T | Next target character |
| Shift or Ctrl + arrows, PgUp/PgDn | Adjust the mounted camera. F10 prints the offsets and F11 resets them |
| H | Show or hide the timeline |
| V | VHS filter off for this replay |
| P | Play badge on or off |
| Esc / F7 | Exit |

These are the defaults. Change any of them in [Replay Settings](#settings). Free-fly W A S D Q E, Shift or Ctrl + arrows and PgUp/PgDn, and Esc are fixed.

### Saved replays

Open the Esc menu and click **Replays**.

- **Play** closes the menu and plays the clip with all the keys above. Esc or F7 takes you back. Your current recording is kept.
- **Name field.** Click it to rename. Press Enter or click away to keep the name.
- **Delete.** Click twice. The second click confirms.
- **Save current recording.** Saves with the name you type, or an automatic one.
- **Settings** opens [Replay Settings](#settings).
- **Open folder** and **Close** (or Esc) take you back.

Files are `replay_<date>_<time>.hreplay` (zstd compressed) plus a small `.json` with the name, date, length and version. If the game folder can't be written to, the mod uses a `replays` folder in the user data folder and logs that. Saving runs in the background.

A saved replay can't move the original characters and cars, because they belonged to another session. It builds stand-ins from the recorded models instead: characters with their look, clothing and held item, vehicles with paint, and props. Live NPCs near the recording are hidden while it plays, so they don't show as extra copies.

### VHS filter

Three modes, cycled with **F2** or in Esc, Replay Settings:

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

All gun camera keys except the Shift/Ctrl adjust keys can be changed in [Replay Settings](#settings).

## Install

You need **HOOD 0.14.38** or newer. The mod uses the game's own mod loader, so there's no `override.cfg` to edit and no "Unchecked scripts" notice.

1. Download `hood-replay-v1.1.0-beta6.zip` from the [latest release](https://github.com/mdoodm/hood-replay/releases/latest).
2. In HOOD's main menu, open **Mods** and click **Open mods folder**. Put the zip there as it is, or unzip it there so you get a `hood_replay` folder with `mod.json` inside.
   - That folder is `mods` next to `HOOD.exe` if you made one, otherwise `mods` in the game's user data folder (Windows: `%APPDATA%\Godot\app_userdata\HOOD\mods`; Steam on Linux: `<steam library>/steamapps/compatdata/5165390/pfx/drive_c/users/steamuser/AppData/Roaming/Godot/app_userdata/HOOD/mods`).
3. In **Mods**, turn on **Instant Replay & Gun Cam**. The game asks once before it runs a mod's scripts. It lists two things this mod does:
   - **Files outside the game's data folder:** replays are saved in a `replays` folder next to `HOOD.exe`.
   - **Opens files and links:** the **Open folder** button opens that folder.
4. It starts right away. Once you're in a game, the Esc menu has **Replays** and **Replay Settings** tiles.

It's a client mod: it doesn't change gameplay, and the people you play with don't need it.

Updating? Replace the zip or the `hood_replay` folder. The game asks once more, because the files changed. Your settings, keys and saved replays carry over.

To uninstall, turn it off in **Mods** or delete the folder.

### Moving from the old install

Earlier versions were installed with an `override.cfg` next to `HOOD.exe` and two scripts in the user data `mods` folder. Remove the `GunCam` and `Replay` lines from that `override.cfg` (or delete the file if nothing else uses it) and delete the loose `hood_replay.gd` and `hood_gun_cam.gd`. If you leave the old install in place, the new one notices it and doesn't start a second copy.

The old method still works on older game versions: see `override.cfg.example`.

> [!TIP]
> Problems? The game's mod log is `mods_log.txt` in the user data folder, and the mod's own lines are in `logs/godot.log` (they start with `[Replay]`).

## Settings

Open the Esc menu and click **Replay Settings** (or **Settings** in the Replays window). Changes apply and save straight away, in `user://hood_replay.cfg` in the user data folder.

| Setting | Default | What it does |
|---|---|---|
| Stop recording after | 5:00 | Auto-stop limit, from 1:00 to 30:00 |
| VHS filter | Off | Off, recording and replay, or always |
| VHS shake, smear, grain, scanlines | 100% | Strength of each effect, 0% to 200% |
| Playback icon | On | The play or pause badge during a replay |
| Key bindings | See above | Every hotkey of both mods except the fixed ones |

### Changing keys

The **Key bindings** section has three groups: **Recording** (works in game and in a replay), **In a replay**, and **Gun camera**.

- Click a key, then press the new key or a combination: **Ctrl**, **Shift** and **Alt** work, so **Ctrl+F6** can sit next to another mod's F6.
- **Esc** cancels. **x** unbinds an action, so it does nothing.
- One key does one thing. If you pick a key another action already uses, that action is unbound and the window tells you.
- Gun camera keys can share keys with in-replay keys, because the gun camera is off while a replay plays.
- If the game itself uses the key (Settings > Controls), the window warns you.
- **Reset keys to default** puts them all back.

When a mod key fires, the mod takes it, so the game and the gun camera don't also act on it.

## Good to know

- Use it in single-player or on your own host. These are visual tools and not for competitive use.
- NPCs and traffic that the game has removed since the moment you recorded can't come back.
- Characters and cars in saved replays are rebuilt from the recorded models, so a few small cosmetic details can differ.
- Replays saved by an older beta don't have the newer clothing, held item and door data. Record a new one.
- Skateboard rides recorded before beta 6 play back without the board, and NPCs in those recordings can still glide. Record a new one.
- The wheel trail behind a skateboard is not replayed.
- The gun cam steps aside while you ride a skateboard and comes back when you step off.
- The nearest 24 characters within 50 m are recorded. Other NPCs are hidden during a replay.
- Props without their own scene file can't be rebuilt in a saved replay. The log counts them.
- Sounds are reloaded from the game files. A game update that moves them makes them silent.
- Replays saved in an older or newer format are refused, with a log line.
- Rain follows your real position. Muzzle smoke and blood decals aren't replayed.
- Vehicle panels are matched by node name (`Door_FL`, `Trunk` and so on). NPC first person is approximate.

## Credits

Made by [mdoodm](https://github.com/mdoodm), with AI assistance. The scripts were developed by inspecting the game's own scenes. They contain no game files, assets or decompiled code.
