# Rocksmith 2014 Visual Overhaul

![Realistic crowd, ultrawide 5120x2160](media/preview_realistic_1280x720.jpg)

**English** | [한국어](README_KO.md)

An unofficial fan mod for **Rocksmith 2014 Remastered (Steam)**. One installer adds a new crowd, reworked venues and lighting, a sharper highway UI and lyrics, and (on ultrawide screens) a picture that fills the whole screen. The same installer removes all of it again.

- Download: see **Releases** (four zip files, one per bundle).
- Video: https://www.youtube.com/watch?v=XucvfOLorIc

> Not affiliated with or endorsed by Ubisoft. Rocksmith is a trademark of Ubisoft Entertainment. You need your own copy of the game; the installer builds the changed files from your own original game files.

## What it changes

### At every resolution
- **Crowd**: a new crowd (anime or realistic style) that reacts to how you play; the crowd sound is there from the start of a song.
- **17 venues**: new wall, floor and ceiling textures, a new light rig layout, the song's light beam colours on the venue and the crowd, lasers.
- **Highway UI**: the highway's digit and letter textures at 4x resolution.
- **Sharper lyrics**: English/romaji lyrics drawn at game start from the vector font Jost.
- **Song grade table**: each song gets a grade (1/2/3) and laser times from your own song files (see below).

### Ultrawide only (5120x2160 and 3440x1440)
- The stage, crowd and venue are widened to the screen edges (21:9) instead of the game's 16:9 picture.
- The amp placement in the widened picture (F5 changes the amp size).
- Keys: F5 amp size / F6 instrument head see-through / F7 widening on-off / F8 wall walk / Ctrl+F12 off for this run. Hold Shift while the game starts to skip it once.

## Ultrawide conditions
- 5120x2160 (fullscreen; windowed inner size 5120x2146) and 3440x1440 (fullscreen, windowed). 3440x1440 borderless fullscreen on a larger monitor is supported too. At other resolutions the game stays 16:9.
- The installer adds the ultrawide part only when this PC's display mode list has 5120x2160 or 3440x1440. On a usual 16:9 monitor it skips it and adds no dinput8.dll.
- Recommended game graphics settings (Rocksmith.ini in the game folder): `VisualQuality=3`, `MsaaSamples=4`, `EnablePostEffects=1`. With other values some screens may stay 16:9. The installer never edits this file.
- After changing the resolution inside the game, restart the game to widen at the new resolution.

## Which bundle

| Bundle | Crowd pictures | Free space needed (plus about 280 MB for the original backup) |
|---|---|---|
| `RS2014_VisualOverhaul_Anime_20261129` | anime, 1024 cells | about 2 GB |
| `RS2014_VisualOverhaul_Realistic_20261129` | realistic, 1024 cells | about 1.6 GB |
| `RS2014_VisualOverhaul_Anime_512_20261129` | anime, 512 cells | about 1 GB |
| `RS2014_VisualOverhaul_Realistic_512_20261129` | realistic, 512 cells | about 0.9 GB |

The anime and realistic bundles differ only in the crowd pictures. The 512 bundles have the same people, sizes and edges at a quarter of the picture size, for graphics cards with less video memory.

**Video memory used by the game** (measured 2026-11-29 at 5120x2160 on one 16 GB card, RTX 5080; songs played without playing guitar for the 512 bundles):

| | Typical during a song | Highest |
|---|---|---|
| Game without the mod | about 1.3 GB | |
| 1024 bundles | about 4.5 GB | about 7.9 GB for a moment when a song starts |
| 512 bundles | about 2.1 GB right after a song starts | about 2.9 GB once the whole crowd is loaded (2.86 GB measured) |

On an 8 GB card the 1024 bundle's peak reaches about 8 GB and can be tight; with less than 12 GB of video memory, use a 512 bundle. Cards with less memory than 16 GB were not checked.

## Supported game
- Rocksmith 2014 Remastered, **Steam build 16576867** only. The installer works only when the SHA-256 of the 21 original game files and Rocksmith2014.exe match; otherwise it changes nothing and tells you. With the older 2017 exe it stops.
- 64-bit Windows 10/11. The installer runs on Windows PowerShell 5.1, which Windows already has.
- The game exe is not changed (no 4 GB memory flag; the current Steam exe does not start when its header is edited).

## Install, uninstall, status
1. Close the game. The first time, back up your profile (copy `Steam\userdata\<number>\221680\remote`).
2. Unzip a bundle and double-click `INSTALL.cmd`. It finds the game folder through your Steam libraries, or give it the folder: `INSTALL.cmd "D:\SteamLibrary\steamapps\common\Rocksmith2014"`. Under Program Files, Windows asks for administrator rights.
3. It takes 1-3 minutes, then makes the song grade table (about 2 minutes the first time). Do not click in the window.
4. Start the game from Steam.

- The originals are kept in the game folder's `HDModBackup`; on any failure the installer puts them back.
- `UNINSTALL.cmd` puts the original game files back and removes the mod's files. The song grade table and your override file are kept.
- `STATUS.cmd` shows what is installed, changed user settings, the ultrawide part, whether Windows Update needs a reinstall, and other mods' files.
- After a Windows Update that changes d3d9.dll, or Steam's "Verify integrity of game files", run `INSTALL.cmd` again.
- Files of other mods (e.g. RS_ASIO) are never touched. Another mod's d3d9.dll (ReShade etc.) stops the install with a message.

## Song grade table
- The crowd DLL reads each song's grade and laser times from `crowd_song_energy.csv` in the game folder.
  - Grade 1 (acoustic, or slow with few notes): the crowd warms up slowly; its top reaction and the light beams are weaker.
  - Grade 3 (driven tone, fast with many notes): the crowd reacts quickly and strongly, and the beams are stronger. Grade 2 is in between.
  - Lasers: 2 at the first beat, all 6 at the first chorus (or the first strong section). Songs not in the table use grade 2 and the default laser time.
- The install reads your song files (songs.psarc and the dlc folder: base game, DLC, CDLC) **read only** and makes the table. The only file written is `crowd_song_energy.csv`.
- After adding CDLC, run `tools\UPDATE_SONG_TABLE.cmd`: rows already in the table (hand edits included) stay, only new songs are added. `UPDATE_SONG_TABLE.cmd -Rebuild` makes every row again.
- Your own values: `crowd_song_energy_override.csv` in the game folder (columns `key,grade,laser_2,laser_4,laser_6`) is applied last.
- Song files are never changed; each song's own light flow is the song's original data.

## Switching bundles
- Run the other bundle's `INSTALL.cmd`. With a valid original backup it rebuilds only the crowd picture files and leaves the rest; no uninstall first. This works between anime and realistic and between 1024 and 512.

## Checked in the real game (maker's PC, 2026-11-29, Steam build 16576867, 5120x2160, RTX 5080 16 GB)
- 1024 bundles: with the ultrawide part, 5120x2160 fullscreen, 3440x1440 fullscreen and windowed, without a crash; install -> play a song -> uninstall -> install the other style -> play a song, both styles. The anime crowd shows 24 of its 25 people.
- 512 bundles: realistic 512 installed over a 1024 install, then anime 512 over it, without uninstalling; a song played each time (without playing guitar). Every crowd picture went to video memory without an error; both styles looked fine.
- Song grade table: the install read 1,838 song files in 6 s and added 8 new songs to an existing 2,084-row table; the game log showed the game using the table's grades and laser times.
- Exclusive fullscreen (`Fullscreen=2`) was not run. Only one 16 GB graphics card was checked.

## Known issues
- Ultrawide: for about 4 seconds after a song starts, before the wall opens, the screen edges (outside 16:9) can flicker. It is the game's own effect showing in the widened area.
- While the ultrawide part is on, changing Depth of Field in the game's options can close the game. Turn the ultrawide part off with Ctrl+F12 in the main menu first, change it, then restart the game.
- The first start right after the install may not apply the ultrawide part (Windows compatibility check). Start once more.
- When memory is short at game start, that run shows the game's own lyrics font.
- When two or more CDLC files have the same key, the song grade table uses the one that comes last by file name.
- No tone volume correction, amp input gain tools or riff repeater sound changes (these are not part of this release).

## Where the pictures and fonts come from
- **Crowd (all AI-generated)**
  - Realistic crowd: the people were drawn with OpenAI image generation (gpt-image); their motion videos were made with PixVerse (on a paid plan).
  - Anime crowd: the people were drawn with Animagine XL 4.0 and animated with Wan-Animate-2 and other tools, following the motion of the PixVerse videos above.
- **Venues**: the game's own venue models and their texture layout were kept. New colour textures were baked in Blender (Cycles) from CC0 material textures from [ambientCG](https://ambientcg.com) (CC0 1.0) onto the game's original texture layout.
- **Lyrics font**: Jost, Copyright 2020 The Jost Project Authors, SIL Open Font License 1.1 (`crowd_fonts\OFL.txt` in each bundle).
- The bundles' delta files build the changed game files from your own original files; they hold data derived from the original game files.

## This repository
- `installer\`: copies of the scripts in every bundle (`INSTALL/UNINSTALL/STATUS.cmd`, `setup\rsmod.ps1`, `tools\`). The four bundles have identical scripts.
- `manifests\<bundle>\`: each bundle's `patch.json` (every hash the installer checks), `version.json` and `SHA256SUMS.txt` (hash of every file in the bundle).
- The bundles themselves (deltas, crowd DLL, ultrawide files) are in the Releases zips. The crowd DLL and ultrawide source code are not published at this time.
- License: none. No license is granted for the contents of this repository or the release bundles.
