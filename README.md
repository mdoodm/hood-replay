# HOOD: gun camera and instant replay

> **Beta: v1.1.0-beta1.** This branch adds saved replays, a replay browser in the Esc menu
> and a fix for the area around a recording disappearing when you replay from far away.
> It has not been tested in game as much as v1.0.1. Report problems with the log
> (`logs/godot.log`, lines starting with `[Replay]`). For the stable release, use v1.0.1.

Two client-side, visual-only GDScript mods for the Steam game **HOOD** (full release, build 0.14.13; the Playtest build also works)
(Godot 4.7). They are single-player tools. They don't change gameplay, saves or the
network protocol.

This repo contains only my own scripts. It has no game files, assets or decompiled code.

## What's in it

| File | What it does |
|---|---|
| `hood_gun_cam.gd` | Press **F8** for a camera mounted on your weapon. It can face forward or look back at you, canted, with live adjustment. |
| `hood_replay.gd` | An instant replay of the last 60 s with manual start and stop, free camera tools and a hidden HUD. |
| `override.cfg.example` | Autoload entries that load both scripts. |

### Gun camera
| Key | Action |
|---|---|
| F8 | Toggle on and off |
| F9 / Shift+F9 | Next / previous preset |
| Shift + arrows, PgUp/PgDn | Move the camera |
| Ctrl + arrows, PgUp/PgDn | Rotate and roll the camera |
| F10 | Print the offsets to the log |
| F11 | Reset the current preset |

### Instant replay
- **F6** starts or stops recording. A rolling buffer keeps the last 60 s.
- **F7** starts or stops the replay. The game is paused and the HUD is hidden while it plays.
- **F4** shows or hides the controls panel.

| Key | In replay |
|---|---|
| Space | Pause / play |
| Left / Right | Scrub 2 s |
| Home / End | Jump to start / end |
| `[` / `]` | Slower / faster (0.125x to 4x) |
| 1 | Free-fly camera (WASD, Q/E, mouse) |
| 2 / 3 | Gun camera, forward / back at the shooter |
| 4 | Orbit camera |
| 5 | First person: the player's body is hidden and the game's own arms and weapon animate |
| T | Next target character |
| Shift/Ctrl + arrows, PgUp/PgDn | Adjust the mounted camera. F10 prints the offsets and F11 resets them. |
| H | Show / hide the timeline |
| Esc / F7 | Exit |

Recorded, per character: transform, every bone pose, look direction, held item and
ragdolls. Also recorded: nearby physics bodies, vehicles with wheels and door/trunk
panels, the player's first-person view, and the effects of gunshots (tracers, sound,
muzzle flash, sparks, blood).

Vehicles that are far from you are still shown in the replay (the game's distance culling is overridden while it plays).

#### Replaying from far away (beta fix)
HOOD keeps the whole city loaded, but it hides NPCs, parked cars and building interiors
by their distance to you, and that check stops while the game is paused for the replay.
While a replay plays, the mod moves the game's culling viewpoint to the replay camera and
runs those checks itself, so the area around the recording is drawn even if you died and
respawned somewhere else. If you are far away, the free camera starts at the recorded
view. Everything is re-checked from your real position when you exit.

Limits: NPCs and traffic that the game has removed since then (it removes them when
nobody is near) can't come back. Recorded characters and cars are rebuilt as stand-ins.
Unrecorded NPCs and cars near the recording are shown where they are now, not where
they were. Rain follows your real position.

### Saved replays (beta)
- **Every recording is saved automatically** when it ends (F6 to stop, or when you press F7 or start a new recording). **F5** also saves the current buffer on demand.
  You can do this while recording or after you stop.
- **Auto-stop:** a recording stops and saves itself after 5:00 by default, in case you forget it. Change the limit (1:00 to 30:00) in Esc, Replays. It is stored in `user://hood_replay.cfg`. A red blinking **REC [time/limit]** badge shows in the top right while recording.
- **VHS filter:** a full-screen effect (scanlines, colour smear, noise, tracking glitch). Three modes, cycled with **F2** or in Esc, Replays: **off** (default), **recording / replay** (on while you record and while a replay plays) and **always** (gameplay too). **V** turns it off for the current replay. Four sliders in Esc, Replays (0% to 200%) tune it: screen shake/jitter, RGB colour smear, grain and scanlines. They apply live and are saved in `user://hood_replay.cfg`.
- **Playback badge:** during a replay, a play or pause icon with `PLAY [time/total]` (and the speed when it isn't 1x) shows in the top right. Turn it off with **P** or in Esc, Replays.
- **Rebindable keys:** in Esc, Replays, click **Key bindings**, click a key and press the new one. Record, replay, save, VHS, pause, scrub, speed, camera modes, target and the rest can all be changed. A key that is already used is swapped. Free camera WASD/Q/E, Shift/Ctrl+arrows, Esc and the gun cam keys stay fixed. Saved in `user://hood_replay.cfg`. The key tables above show the defaults.
- World doors (apartment, shop, garage) now open and close during replays.
- **Esc menu, Replays tile**: opens the replay browser. It lists saved replays (name,
  date, length) and has these controls:
  - **Play** closes the menu and plays the saved replay with all the replay keys above.
    Esc / F7 returns to the game. Your current recording is kept.
  - **Name field**: click it to rename. Press Enter or click away to keep the name.
  - **Delete**: click twice. The second click confirms.
  - **Save current recording**: saves with the name you type, or an automatic name.
  - **Open folder** and **Close** (or Esc) to go back to the menu.
- Files go to a `replays` folder in the game folder (next to `HOOD.exe`):
  `replay_<date>_<time>.hreplay` (zstd compressed) plus a small `.json` file with the name, date,
  length, map and version, which the browser reads. If the game folder can't be
  written to, the mod uses `replays` in the user data folder and logs that.
  The file size depends on how many characters were recorded. Saving runs in the
  background.

A saved replay can't move the original characters and cars, because they belonged to
another session. Instead it builds stand-ins from the recorded models: characters
(base character with the recorded model and face/body look), vehicles (with paint) and
props. The live player is hidden while it plays. If a live copy of a recorded car or prop
is still standing where the replay starts, it is hidden so the two don't overlap.
Caveats for saved replays:
- Clothing and some cosmetic details of characters may not match the recording.
- First person (key 5) uses your current first-person arms and weapon models.
- Props without their own scene file can't be rebuilt and are left out (the log counts them).
- Sounds are reloaded from the game files. A game update that moves them makes them silent.
- Replays from an older or newer save format are refused with a log line.

Known limits:
- Muzzle smoke and blood decals aren't replayed.
- Vehicle panels are matched by node name (`Door_FL`, `Trunk`, etc.).
- NPC first person is approximate.

## Install
1. Find the game's user data folder. On Proton it is:
   `<steam library>/steamapps/compatdata/5165390/pfx/drive_c/users/steamuser/AppData/Roaming/Godot/app_userdata/HOOD/`
   On Windows it is `%APPDATA%\Godot\app_userdata\HOOD\`.
2. Copy `hood_gun_cam.gd` and `hood_replay.gd` into a `mods` folder there.
3. Copy `override.cfg.example` to `override.cfg` next to `HOOD.exe` in the game folder.
4. Start the game. The log (`logs/godot.log` in the user data folder) should show
   `[GunCam] loaded` and `[Replay] loaded v1.1.0-beta1`. Once you are in a
   game, it should also show `[Replay] Replays button added to the pause menu`.
   If the game changes its menu, the mod adds a plain button or logs that it couldn't,
   and F5 still saves.

To uninstall, delete `override.cfg`. A game update may remove `override.cfg`; if the mods stop loading, copy it back.

## Notes
- Use single-player or your own host only. These are visual tools and not for competitive use.
- The scripts were developed by inspecting the game's own scenes. GDScript parse errors
  disable the autoload, so check the log after editing.
- Assisted with AI tools.
