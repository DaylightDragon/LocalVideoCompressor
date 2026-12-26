# VideoCompressor

**English** | [Русский](README.ru.md)

A prototype of a local pipeline for compressing trimmed videos to fit Discord's upload limit (default **20 MB** — the limit on a regular unboosted server; the limit is configurable).
Cross-platform desktop app built with **Flutter** (Windows / Linux / macOS): no browser, no queues, no third-party upload services and no Qt.
The interface picks its language automatically from the system language: Russian on Russian systems, English for all others (see [Interface language](#interface-language)).

## Where to download a ready build (GitHub Actions)

Ready builds for Windows, Linux, macOS and Android are assembled on GitHub — you do not need to install Flutter or anything else. Builds start manually, not automatically.

**If a build has already been run:**

1. Open the repository page on GitHub: `https://github.com/DaylightDragon/LocalVideoCompressor`.
2. At the very top of the page, in the tab row (`Code`, `Issues`, `Pull requests`, …), click **Actions**.
3. In the list of runs (in the middle of the page) click the **topmost** run with a green check mark.
4. Scroll the run page to the very bottom — there is an **Artifacts** section. It contains the ready archives:
   - **VideoCompressor-windows-x64** — for Windows;
   - **VideoCompressor-linux-x64** — for Linux;
   - **VideoCompressor-macos** — for macOS;
   - **VideoCompressor-android-arm64-v8a** — for an Android phone (the zip contains one file, `VideoCompressor-android-arm64-v8a.apk`).
5. Click the archive you need — it downloads as a zip file. Unpack it:
   - Windows: run `videocompressor.exe`;
   - Linux: run `./videocompressor` from the extracted folder;
   - macOS: open `VideoCompressor.app`;
   - Android: open the `.apk` on your phone and allow installs from unknown sources.

**If there are no runs in Actions yet (or you want a fresh build):**

1. Open the repository and click the **Actions** tab (if GitHub asks to enable Actions, click **I understand my workflows, go ahead and enable them**).
2. In the workflow list on the left click **build-desktop**.
3. On the right click **Run workflow**, choose the `master` branch and click the green **Run workflow** button again.
4. Wait 10–20 minutes and refresh the page — a run will appear. Wait for the green check mark and download archives from the **Artifacts** section at the bottom of the run page as described above.

GitHub always serves artifacts as zip archives. The **Artifacts** build is basic (without bundled `yt-dlp` and `README_USER`); fully portable Windows and Linux archives with `yt-dlp` are built locally by `tools\build_windows.ps1` and `./tools/build_linux.sh` (see "Building and development"). ARMv7 (`armeabi-v7a`) is not built for Android because the project has no native FFmpeg/libmpv libraries for 32-bit ARM; x86_64 is only needed by emulators.

If you prefer the terminal and have the [GitHub CLI](https://cli.github.com/) installed:

```bash
gh workflow run build.yml --ref master
gh run watch
gh run download -n VideoCompressor-linux-x64
```

## What problem it solves

The old workflow looked like this: open the exports folder → open an online compressor → drag the file → wait in the queue → download → rename → find it in Downloads → drag it into Discord.

Now:

1. Export the trimmed video to any folder. The built-in browser opens the **last opened folder** on its own, and useful folders can be added to **Favorites** with the `+` button in the sidebar (the list is empty by default — a hint is shown in its place). If there is no saved folder yet or it is unavailable, the browser opens the Videos folder → home folder → root / first drive.
2. Press **Alt + Numpad 7** in any app.
3. VideoCompressor opens with the **newest** video file in the opened folder already selected.
4. Press **Enter**.
   - If the file is still rendering, VideoCompressor waits for it to finish and only then starts compression.
   - If the file is already smaller than the limit, it is not re-encoded at all — it is simply copied to the clipboard.
5. A few seconds later the finished file is **on the clipboard as a file**. Open Discord and press **Ctrl+V** (if you copied something else in the meantime, click **Copy file** in VideoCompressor).
6. The original is never modified. The result initially stays in a temporary session folder; press **Save** on the result screen to copy it into `outbox`.

You do not have to look for the file in Explorer either: you can **drag it from any folder straight into the window** — it becomes selected immediately (marked as coming from another folder), and all that is left is to press **Compress**.

## Built Github Releases

They are just for Windows, uploaded manually. You can build it for Linux/macOS from sources. Future releases might at some point automate release publishing and add other platforms, but for now this is how it is.  

## Quick start (Windows)

The project lives at `D:\Stuff\Development\Tools\LocalVideoCompressor`.
Ready build: `dist\windows\VideoCompressor\VideoCompressor.exe` (a portable folder that can be moved as a whole; archive — `dist\VideoCompressor-windows-x64.zip`).

Requirements:
- Windows 10/11 x64.
- **FFmpeg and ffprobe on `PATH`** (or their paths in `config.json` → `ffmpegPath` / `ffprobePath`). Check: `ffmpeg -version`.
  If FFmpeg or ffprobe is not found at startup, a slim ribbon appears under the header: "FFmpeg not found — previews and compression are unavailable" with "How to set up" and "Check again" buttons. "How to set up" opens a dialog with steps (download an FFmpeg build, add it to `PATH` or set the paths in `config.json`) and buttons "Download FFmpeg", "Show config.json", "Check again"; after fixing it the config is reloaded on the fly and previews/compression work without a restart.

First launch:
- VideoCompressor appears as a window and stays in the system tray.
- Press **Alt + Numpad 7** (NumLock on) — the window comes to the front and refreshes the list. **Pressing it again** while VideoCompressor is focused hides it back to the tray. If the window is merely covered by another app, the press brings VideoCompressor to the foreground.
- The shortcut can be changed right in the app: click the hotkey chip in the top-right corner of the header, enter a new combination (at least one of `Ctrl` / `Alt` / `Shift` / `Win` is required) and click **Save**. The new key is registered immediately and saved in `config.json`.
- The folder for finished files can be changed in the settings card by clicking the **OUTPUT FOLDER** row (the choice is saved in `config.json`).
- The window has no standard Windows frame: Minimize, Maximize/Restore and Hide to tray (X) buttons are built into the app header on the right, above the hotkey chip. Drag the header to move the window, double-click it to maximize/restore; resize from the window edges.
- Closing with the X or **Esc** hides the window to the tray; the hotkey keeps working.
- Tray icon context menu: "Open VideoCompressor", "Open last folder", "Open output folder", "Launch at system startup", "Exit".
- "Launch at system startup" starts VideoCompressor **in the background** (hidden, without showing a window at login): Windows Startup shortcut / macOS LaunchAgent / Linux XDG autostart entry all pass `--autostart` (the same can be tested manually with `--hidden` or `--minimized`). To show the hidden window use the tray icon, the global hotkey (X11 sessions), or simply launch VideoCompressor again — the single-instance activation shows the existing window and keeps autostart launches silent.
- Launching `VideoCompressor.exe` again does not create a second window; it shows the running one.

In-window shortcuts: `Enter` — compress the selected video / confirm an action (on a folder — open it), `Esc` — cancel compression or hide to tray, `F5` — refresh the current folder, `Ctrl+O` — pick a file via the system dialog. In the browser arrows work, `Backspace` / `Alt+←` — go up one level, `Tab` — move between controls.

## Settings and paths

The config is created on first launch. The limit, resolution ceiling, favorite folders, last opened folder, output folder and hotkey are stored in it and survive restarts:

| OS | config.json | Log |
|---|---|---|
| Windows | `%APPDATA%\VideoCompressor\config.json` | `%APPDATA%\VideoCompressor\videocompressor.log` |
| macOS | `~/Library/Application Support/VideoCompressor/config.json` | `videocompressor.log` next to it |
| Linux | `~/.config/videocompressor/config.json` (or `$XDG_CONFIG_HOME/videocompressor`) | `videocompressor.log` next to it |

The `VIDEOCOMPRESSOR_CONFIG_DIR` environment variable overrides the config folder (the legacy `CLIP8_CONFIG_DIR` name is also accepted).

Default folders (clean install, no hard-coded paths like `E:\...`): there are no favorite folders, and results are copied to a separate `outbox` folder by default when you press **Save**:

| OS | Default favorite folders | Where Save writes results |
|---|---|---|
| Windows | none (empty list with a hint) | `%USERPROFILE%\Videos\VideoCompressor\outbox` |
| macOS | none | `~/Movies/VideoCompressor/outbox` |
| Linux | none | `~/Videos/VideoCompressor/outbox` |

The output folder is created automatically; no "inbox" folder is created anymore.

**Browser starting folder:** last successfully opened folder (`lastOpenedFolder`) → Videos folder (`%USERPROFILE%\Videos`; on macOS `~/Movies`, on Linux `~/Videos` respecting `XDG_VIDEOS_DIR`) → home folder → root (`/`) on Unix or the first existing drive on Windows. Only existing directories are chosen; the final fallback is always returned. If a folder is unavailable, the browser shows an error, and you can always pick Home, Videos, Output files or another drive/volume on the left.

**Migrating from the old Clip8 version:** close the old Clip8 from the tray ("Exit") before the first launch, otherwise it will keep holding the hotkey. On first launch VideoCompressor looks for the old config (`%APPDATA%\Clip8\config.json`; on macOS/Linux — the equivalent old folder), copies it to the new folder and keeps the old one as a backup. The old default limits of 8 and 50 MB are replaced with the current 20 MB; a non-default choice (10, 12, 25, 100, a custom size), the ceiling and `outputFolder` are preserved. The old single `sourceFolder` field becomes the last opened folder (`lastOpenedFolder`), so the browser opens in the same place; the favorites list (`favoriteFolders`) stays empty — folders are added to it manually with the `+` button. The preview cache is copied too. An old `sourceFolder` in an existing `config.json` is upgraded in place on first launch.

Example `config.json` (clean install):

```json
{
  "outputFolder": "C:\\Users\\Ivan\\Videos\\VideoCompressor\\outbox",
  "favoriteFolders": [],
  "lastOpenedFolder": "",
  "targetMB": 20.0,
  "maxHeight": 720,
  "hotkey": "Alt+Numpad7",
  "preset": "medium",
  "audioKbps": 96,
  "audioMode": "source",
  "previewVolume": 0.1,
  "ffmpegPath": "ffmpeg",
  "ffprobePath": "ffprobe",
  "ytDlpPath": "yt-dlp",
  "youtubeCookiesFile": "",
  "maxListedFiles": 40
}
```

- `favoriteFolders` — list of favorite folders in the sidebar (empty by default). In the UI: `+` adds any folder via the system dialog, `×` next to a folder removes it from favorites. Order is preserved, duplicates are dropped. The folders themselves are never deleted from disk.
- `lastOpenedFolder` — last folder successfully opened in the browser; updated on every navigation and survives restarts. An empty string on a clean install enables the fallback chain above.
- `targetMB` — limit in decimal megabytes, **20** by default (the limit on a regular Discord server without boosts). In the UI: `8 / 10 / 12 / 20 / 25 / 50 / 100 MB` and **"Custom size…"** (any value from 0.5 to 2000 MB in 0.1 steps; saved in the config).
- `maxHeight` — **resolution ceiling** of the result: caps the frame **height** for any aspect ratio. In the UI: "Ceiling: 4K / 1440p / 1080p / 720p / 480p / 360p", default `720`; the choice is remembered between launches. VideoCompressor **never upscales**: if the source is smaller, it stays as it is. Proportions are preserved: with a 720p ceiling a 16:9 1920×1080 clip becomes 1280×720, 4:3 1440×1080 → 960×720, square 1080×1080 → 720×720, vertical 1080×1920 → 404×720, ultrawide 21:9 2560×1080 → 1706×720. Width and height are always even (a `yuv420p` requirement); if rounding the pixel width cannot represent the exact ratio, FFmpeg sets SAR so the display aspect ratio stays the source's. A non-standard value (e.g. `900`) sets a tier with height 900: 16:9 1920×1080 → 1600×900, 4:3 1440×1080 → 1200×900.
- `preset` — x264 preset (`medium` by default; `slow` etc. can be set in the config).
- `audioKbps` — preferred/fixed audio bitrate (96 by default). In `auto` mode it can be reduced on long or tight clips (down to 48–96 kbps); in `bitrate` mode exactly this bitrate is reserved for audio (a clear error is shown if no room is left for video). Values above the source audio bitrate are capped to the source, and the effective bitrate is used in the plan.
- `audioMode` — how the audio bitrate is chosen: `source` (default, "Same as source": `min(source audio bitrate, 320 kbps)`), `auto` (adaptive balance) or `bitrate` (fixed `audioKbps`). Exposed in the UI as the **Audio** dropdown.
- `previewVolume` - editor preview volume from `0.0` to `1.0`, default `0.1` (10%) on desktop and `0.5` (50%) on Android. Set by the volume slider in the timeline toolbar and remembered between launches; it only affects preview playback, never the encoded output's loudness. Android configs still at the old untouched 10% default are upgraded once to 50%.
- `ytDlpPath` — yt-dlp executable (name in PATH or a full path), default `yt-dlp`. The portable Windows build also ships an official `yt-dlp.exe` next to `VideoCompressor.exe`, which is used automatically when PATH has none.
- `youtubeCookiesFile` — optional path to a Netscape-format `cookies.txt` passed to yt-dlp as `--cookies`; useful for age-restricted videos or when YouTube asks to confirm you are not a bot.
- Fresh-install defaults: **20 MB** limit, **720p** ceiling, **"Same as source"** audio. Values already stored in `config.json` are preserved on upgrade.
- `hotkey` — global hotkey, `Alt+Numpad7` by default. The easiest way to change it is right in VideoCompressor (click the hotkey chip in the header), but `config.json` works too. Supports `Ctrl/Alt/Shift/Win` modifiers and letters, digits, Numpad, F1–F12, Space, Enter, arrows, Home/End/PageUp/PageDown/Insert/Delete, etc. If the string is invalid or the key is taken, VideoCompressor shows a warning and stays available from the tray.
- `maxListedFiles` — internal limit for auto-selecting the newest export on startup / hotkey (40 by default). The built-in browser shows all files in the current folder; this value does not affect it.

## Interface language

- On startup VideoCompressor detects the system language (`PlatformDispatcher.locale`): Russian (`ru`, `ru-RU`, etc.) enables the **Russian** interface; any other system language falls back to **English**.
- The language is chosen once at startup; restart VideoCompressor to apply a system language change.
- Both languages localize every screen, dialog, tooltip, tray menu, window title, error and warning message (FFmpeg, browser, config, clipboard), as well as units, decimal separator, dates, durations and pluralized counters ("3 папки" / "3 folders"). Standard Flutter widgets are localized via `flutter_localizations`.
- For testing or screenshots you can force the language with the `VIDEOCOMPRESSOR_LANG=en` or `VIDEOCOMPRESSOR_LANG=ru` environment variable before launch. The language is not stored in `config.json` — without the variable it always follows the system.

## Built-in browser and previews

The main part of the window is a custom file manager, not just a list of recent videos:

- **Navigation:** back/forward, up one level, clickable breadcrumbs (`Computer → E: → Capture → Renders → …`; click any parent folder to open it), an **"Open in system file manager"** button (folder icon next to copy path — opens the current folder in Explorer / Finder / the OS file manager without changing the app's browser folder), a sidebar with three sections: **Favorites** (empty by default — shows the hint "No folders yet. Press + to add any folder"; `+` adds any folder, `×` removes it from favorites; favorite folders also appear as quick links in the empty state of the browser), **Places** (Home, Videos, Output files) and the list of drives/volumes. On Windows these are drive letters (`C:`, `D:`, `E:`, …); on Linux the "Volumes" section is built from `/proc/mounts` (real filesystems: ext4, btrfs, xfs, vfat, ntfs, cifs, nfs, FUSE volumes, etc. plus `/`), on macOS — `/` and mount points from `/Volumes/*`. Any mount point opens as a regular folder; you can navigate to any other folder or drive and return to the last opened folder via the tray item "Open last folder" or by reopening with the hotkey.
- **Copying and selecting the path:** text in the address bar can be selected with the mouse and copied with `Ctrl+C` (or the context menu), and the copy button to the right of the address bar (next to refresh) immediately puts the full current folder path on the clipboard and shows a "Path copied to clipboard" notification.
- **Physical navigation buttons:** mouse side buttons Back/Forward (`XButton1`/`XButton2`) and the `Browser Back`/`Browser Forward`/`Browser Refresh`/`Browser Home` keys found on multimedia keyboards work like in a browser: back/forward through the browser history, refresh the current folder and go to the home folder. They are ignored during compression and on the result screen.
- **What is shown:** all folders (at the top, alphabetically) and all files in the current folder (by modification time, newest first). Videos are detected by extension `mp4, mov, mkv, webm, avi, m4v, wmv, flv, ts, mts, m2ts, mpg, mpeg, 3gp, ogv`; other files are visible too but marked with a gray icon and an extension tag. The **Videos** filter in the toolbar hides everything except folders and videos.
- **Two views:** **list** ("Name / Size / Modified" table) and **tiles** (card grid, column count adapts to window width). The switch is two square buttons on the right of the toolbar; the choice lasts until the end of the session. Click the "Name", "Size" or "Modified" header to sort; clicking the active column flips the direction, and the sort choice is remembered per directory in `config.json` (`folderSorts`). Default for every directory, folders included, is modified date newest first; folders now show their modification date too. Sorting also applies in tiles view.
- **Video previews:** for visible video files FFmpeg lazily renders a 320×180 frame (at 1 s, or from the start for short clips) and stores it in the `%APPDATA%\VideoCompressor\thumbnails` cache (macOS/Linux — next to `config.json`). At most three previews are generated at once; folders and non-videos get flat placeholder tiles. The cache is reused between launches; its key includes path, size and modification time.
- **Selection and opening:** a single click on a video's preview (the thumbnail in list or tile view) selects the file like clicking its row; hovering a preview overlays a faint play icon. **Double-clicking a preview** opens the original in the system default media player (tooltip: "Double-click to open in system player"). A single click on the video name/row selects it (highlight, details line and compress button update); a single click on a folder/file just moves the cursor. Double click on a folder or drive opens it; double click on a video name/row selects it and starts compression immediately. Arrows move the cursor (respecting columns in tile view), `Enter` on a folder opens it, on a video starts compression, `Backspace` / `Alt+←` goes up one level.
- **Drag & drop from any folder:** drag a video file from Explorer / Finder / a file manager onto anywhere in the window. While dragging, a dark overlay "Drop the video" appears over the workspace; on drop the file is selected immediately, even if its folder is not open in the browser — no need to navigate to it, just press Compress. The browser then shows a pinned blue bar **"File selected outside the current folder"** with the name, full path and buttons "Go to folder" (opens its directory) and "Clear selection". If the file is in the current folder, no bar appears — it is simply highlighted in the list/tiles. Dropping a folder opens it in the browser; dropping several files selects the first video file. Dropping during compression is ignored (the overlay warns); from the result screen dropping immediately selects a new file and returns to selection.
- During compression and on the result screen the browser is disabled and dimmed. From the result screen you can return to the browser with the **Next file** button, by clicking anywhere in the browser, settings bar or details line — the selected file, current folder and scroll position stay exactly as they were (nothing is re-scanned or re-selected). Showing the window again with the hotkey still jumps to the last opened folder and highlights the newest file. While compression is running, clicks in the browser are ignored.

## Editing before compression

The **Edit** button next to Compress opens a separate edit mode for the selected file; "Back to compress" (or Esc) returns. Edits live only in memory for the current app session, are stored per file (including files picked via drag & drop or the system dialog) and never modify the original. You can reset the current file's edit or all edits at once from the editor and from the main screen ("Reset all edits (N)").

- **Timeline and export segment:** asynchronous source thumbnails, zoom in/out (buttons, Fit, and the mouse wheel; zoom is anchored under the cursor, or at the playhead when the cursor is near it, all the way to 1000 px/s / a ~1 s window; Shift+wheel, horizontal wheel, trackpad horizontal scroll and the bottom scrollbar pan, trackpad pinch works too). Zoom and pan commit in one frame, so the ruler, thumbnails, playhead and trim handles never drift apart; the ruler only draws visible ticks, and the filmstrip reuses cached thumbnails (with a nearest cached frame as a temporary stand-in) while a new zoom level loads. Small **⏮ / ⏭** icon buttons next to the time jump the playhead to the start/end of the selected segment while keeping playback running; the **A-B** toggle stops playback automatically at the end of the segment and shows the exact last frame there (visually distinct from **Start here** / **End here**, which assign the segment bounds at the playhead). Click or drag on the ruler to move the independent playhead (this pauses live playback); drag the segment edges or use "Start here" / "End here" to set the start/end at the playhead. Play starts real streaming playback with sound through libmpv (`media_kit`) with hardware decoding; the playhead follows the player's clock, and a zoomed-in timeline auto-follows it. Timeline thumbnails and paused frames still come from FFmpeg.
- **Playback keyboard and volume:** **Space** toggles playback (ignoring key repeat), **Left/Right arrows** and **,** / **.** step one frame back/forward (snapped to the frame grid of the source fps; works on the Russian layout too). A volume slider in the timeline toolbar (0-100%, **10% by default on desktop, 50% on Android**) controls preview loudness and is saved between launches as `previewVolume` in `config.json`. The selected volume is applied before playback starts, so a preview never briefly blips at the player's 100% default. Minimizing or unfocusing the window keeps desktop playback running; hiding the window to the tray automatically pauses live playback.
- **Frame and sync status:** the preview above the timeline shows the frame at the playhead. While the requested frame is being extracted, the previous frame is dimmed with a "Syncing frame…" spinner; once the frame matches the playhead (tolerance 0.06 s), a green check appears. During streaming playback the tolerance is wider (0.45 s, since the player clock drives the timeline), and the indicator only switches to "Starting playback…" / "Buffering…" / "Syncing playback…" when the player is actually not ready or out of sync.
- **Crop and crop viewport:** a rectangle with handles is drawn over the full frame; drag it to move, drag corners or edges to resize. In "Free" mode each edge moves independently; with a fixed aspect ratio dragging an edge moves that edge while the opposite one stays anchored and the two adjacent sides scale together around the crop's center along the other axis. Aspect presets: "Original", "Free", 16:9, 9:16, 4:3, 1:1, 21:9. The crop viewport itself zooms 1×–8× with the mouse wheel over the frame (anchored under the cursor; trackpad pinch works too), pans with the middle/right mouse button (or left-drag outside the crop rectangle when zoomed), shows a zoom badge and can be reset with "Reset view". The crop rectangle stays attached to the frame, moves/resizes account for zoom, and playback uses the same zoomed viewport. Moving the playhead or zooming the timeline does not move the crop. Paused preview frames are extracted at up to source resolution (capped at 1920 px wide) so zooming stays sharp. Crop pixels are rounded to even dimensions (yuv420p requirement). In canvas mode the blurred background has a **Background zoom** slider (100–300%) applied to both the preview and final FFmpeg composition; the **Average color** fill instead fills the empty area with the average color of each current frame and updates during playback.
- **Audio tracks:** the side panel has a narrow icon rail on the right; the first tab is frame/crop/canvas and the second is audio. The audio tab lists all source audio streams (codec, channels, sample rate, bitrate, language/title) and gives each a **M** (mute), **S** (exclusive solo — only this track) and a **Gain** slider + numeric dB field (-60…+60). Enabled tracks are mixed into one stereo AAC stream on export (`amix normalize=0`); the preview plays the track currently being adjusted (or the first audible/soloed track) with its gain. Each track also has a **Peak** bar: FFmpeg analyzes the first 45 seconds, then the bar shows the track peak with its Gain applied (green → yellow → red) and flags clipping above 0 dBFS. By default only the first track is exported (further tracks start muted); muting all tracks exports video without audio.
- **Effect on compression:** selected segment duration drives the bitrate budget (a short segment gets bitrate for its own size instead of producing a file far smaller than the limit), and crop dimensions drive resolution tiers and aspect ratio; FFmpeg gets `-ss`/`-t`, `crop=w:h:x:y` and `scale`. The strict "never over the limit" guarantee and retries stay in place. A file with edits is always re-encoded, even if the original already fits the limit. The plan summary shows segment duration (`10:00 (of 10:08)`) and cropped resolution.

## YouTube / Shorts sources

The browser sidebar has a dedicated **YouTube** section with two sub-tabs: **Link** and **Downloaded (N)**.

- **Links:** paste a video or Shorts URL into the field (or press **Ctrl+V anywhere in the window**, or drag a link into the window — the local `desktop_drop` fork now forwards plain text/URLs on Windows as well as files). Supported forms include `youtube.com/watch?v=…`, `youtu.be/…`, `/shorts/…`, `/live/…`, `/embed/…`, `/v/…`, `m.youtube.com`, `music.youtube.com` and `youtube-nocookie.com`; playlists are reduced to the linked video.
- **Metadata:** fetched with yt-dlp (`--dump-single-json --skip-download`). The card shows title, channel, duration, source resolution/fps, codecs, estimated size and available video qualities/audio bitrates. The source is chosen below the resolution ceiling with enough headroom for the configured output ceiling (exact yt-dlp format IDs, e.g. `400+251-2`), and the **After compression** box previews the planned output resolution, video/audio bitrates and target limit using the same `CompressionPlanner` as real compression. The source box has a **Source ceiling** dropdown: by default it follows the main **Ceiling** setting (and automatically adopts a new main value every time); choosing another ceiling there affects only YouTube downloads and never changes the main setting.
- **Audio languages:** when YouTube provides separate audio tracks (original/default, dubs), the Source box shows selectable chips such as `English original (default)`, `Spanish`, `Turkish`. Picking another language updates the source selector (for example `400+140-0`), audio bitrate and forecast without refetching metadata. Downloading another language creates a separate library entry with the language suffix in its filename; the original/current track stays cached.
- **Partial video download (range):** under the link row the **Range** fields `start` / `end` accept `H:MM:SS`, `MM:SS`, seconds or fractional seconds (e.g. `1:23.5` or `5`). Both empty (the default after every new link check and after restart) downloads the whole video; fields are session-only and never saved to config. A filled range makes yt-dlp download only that part (`--download-sections "*start-end"`; stream copy at keyframes, original codecs preserved, no re-encode); the clip gets a range suffix in its filename (e.g. `[1.1-5s]`), and the manifest stores `rangeStart`, `rangeEnd` and `sourceDurationSeconds` (full downloads keep no timecode fields). The duration/size estimate and compression forecast use the clip length. A cached full video or a wider already-downloaded segment that contains the requested range at the same or better quality (matching audio language and bitrate) is reused instead of downloading again; when the cached file is larger than requested, the requested range is applied as a trim so compression covers exactly that part.
- **No duplicate downloads:** downloads are looked up by the extracted video ID (so `watch`, `youtu.be`, Shorts, `embed`, `live` links of the same video are identical for the cache) plus compatible quality and a stored range that contains the requested one. Re-inspecting the same link, pressing Download again or double-clicking reuses the existing file instead of downloading it twice; a containing segment at lower quality or another audio language is not reused. An in-flight download also blocks starting a second one.
- **Downloading:** the fixed bottom bar always shows the primary action: Download and prepare → live progress (percent, downloaded/total bytes, speed, ETA, Cancel) → a prominent green “File downloaded and selected for compression · size” bar. Progress values are marked `≈` when the total is only an estimate (ranged downloads or yt-dlp's approximate sizes); speed/ETA keep the last valid value instead of flickering. yt-dlp merges video and audio via FFmpeg (`--merge-output-format mkv`); finished files live together in one folder, `%APPDATA%\VideoCompressor\youtube\downloads` (shown by the **Downloads folder** button), while `.meta` holds JSON manifests and `.work` temporary fragments for resuming.
- **Downloaded library:** the **Downloaded (N)** sub-tab lists every file from that folder with thumbnail, title, audio language, duration, size and resolution. Single click selects it (plan and bottom Compress/Edit become active for that file); **double-click** or the **Compress** button re-encodes it immediately; the **trash** button deletes the cached download and its manifest (originals and outbox results are never touched). Re-running a link already in the library selects the cached file and shows the green bar.
- **Reliability:** yt-dlp is called with retries, socket timeout and extraction fallbacks (default, `android/ios`, `tv/web_safari`, `web_embedded/web`); an optional cookies file is applied to every attempt. If Node.js or Bun is installed, it is enabled as a yt-dlp JavaScript runtime (`--js-runtimes node` / `bun`, alongside default Deno) so YouTube challenge-protected videos can still be extracted. Missing yt-dlp is reported in the tab with a download link, path hint and Check again button, without disabling local compression.

## How compression works

- **Source is read-only.** The original is never renamed, moved or modified. x264 temporary files and the encoded MP4 are created in the system `%TEMP%` (`VideoCompressor\results\session_*`), then the intermediate files are deleted. The result screen shows the file from that temporary folder and copies it to the clipboard, but `outbox` stays untouched until you press **Save** explicitly; the temporary result is removed when the app exits (old session folders are cleared on the next start). On Save the file is named `<original>_<limit>mb.mp4` (for 20 MB — `_20mb.mp4`; on collision — `_20mb_2.mp4`, etc.); for a file that already fit the limit, Save copies the original with its extension. This applies equally to local files and YouTube/Shorts sources.
- **Two x264 passes** (2-pass ABR): H.264 High, `yuv420p`, `+faststart`, AAC stereo 48 kHz; metadata and extra tracks are stripped. The MP4 container is Discord-compatible.
- **Budget and size guarantee.** The limit is converted to bytes as `floor(targetMB × 1,000,000)`: 20 MB = 20,000,000 bytes, 50 MB = 50,000,000 bytes (decimal megabytes, not MiB). Encoding gets 96.5% of the limit (headroom for the MP4 container and ABR fluctuations). Total bitrate = `budget × 8 / duration`; audio is subtracted from it and the rest goes to video. After the second pass the actual file size is checked in bytes: if it is larger than the limit, a retry runs with the bitrate reduced proportionally to the overshoot (up to 3 attempts total). If it still does not fit, an error is shown and the file is not delivered. Therefore the finished file is **always ≤ the limit**: for 20 MB that is at most 20,000,000 bytes (not 20.1 MB); typically about 19.3 MB due to the 3.5% headroom.
- **Resolution and fps:**
  - height tiers: 4K (2160) → 1440p → 1080p → 720p → 540p → 480p → 360p, but never above `maxHeight` or the source height; width always follows the source aspect ratio for any ratio (16:9, 4:3, 3:2, 1:1, 9:16, 21:9, 32:9…). Previously ultrawide video was squeezed into the 16:9 tier width (21:9 at a 720p ceiling got 1280×540) — now the ceiling genuinely caps height: 21:9 2560×1080 at 720p gives 1706×720, 32:9 3840×1080 → 2560×720;
  - fps: source fps, capped at 60; if the source is > 30 fps, a 30 fps candidate is also considered — chosen **only if** it buys a higher resolution tier (e.g. for a long 1440p60 clip 960×540@30 instead of 640×360@60);
  - each tier's bits per pixel is computed (threshold 0.030) and the highest tier that passes is chosen.
- **Audio:** AAC ~96 kbps (64/48 kbps on tight budgets). Long videos may drop to a lower resolution — expected with a fixed limit (20 MB by default).
- **Errors and cancellation:** cancelling kills the FFmpeg process, deletes temporary files and never touches the original. FFmpeg error text goes to `videocompressor.log` and the UI.

## Audio quality

The settings bar has an **Audio** dropdown:

- **Same as source** (default) — `min(source audio bitrate, 320 kbps)` (the source bitrate comes from ffprobe; 192 kbps is used when it is unknown). For a 128 kbps source this is 128 kbps.
- **Auto** — the previous adaptive balance: on long or tight clips the audio bitrate is reduced automatically (to 64, then to 48 kbps).
- **64 / 96 / 128 / 160 / 192 / 256 kbps** — fixed bitrate: audio gets the chosen share of the budget and the rest goes to video. If no room is left for video under the selected limit, a clear error suggests raising the limit or lowering the audio bitrate.

**Source cap:** choosing a bitrate above the source does not waste budget or try to produce audio better than the original. For example, with a 128 kbps source:
- dropdown entries above the source are marked `128 kbps (source 128 kbps)`;
- the settings control shows `256 → 128 kbps`, and the plan and budget bar use **128 kbps** (exactly the same as selecting 128);
- a note under the plan explains: "Source audio is 128 kbps — no higher than the source: requested 256, using 128 kbps in the plan."
This also applies to **Auto**: with a 64 kbps source, Auto never raises audio above 64. If the source bitrate is unknown (ffprobe did not report it), the fixed choice is used as is.

Under the plan line a **bitrate split bar** is shown (blue = video share, amber = audio share) with percentages and a kbps tooltip. When audio takes 33% or more of the budget, a warning icon appears: video quality may drop noticeably. The source audio bitrate is always visible in the **AUDIO** block, e.g. "48 of 128 kbps (source)". The plan summary is split into separate labelled blocks (size, duration, resolution, video, audio) that wrap to the next row when width is tight. The choice is saved in `config.json` (`audioMode`, `audioKbps`).

Measurement on `THE_STARS_ARE_FALLING….mp4` (10:08, 1280×464@24, 76.6 MB source: video ~876 kbps, AAC audio 128 kbps; 2-pass `medium`, 992×360; VMAF against the source scaled to 992×360; SI-SDR against the source track resampled to 48 kHz):

| Setting | Audio | Audio, MB | Video | Time | VMAF mean / min / harm | Audio SI-SDR |
|---|---:|---:|---:|---:|---|---:|
| Auto, 20 MB | 48 kbps | 3.6 | ~205 kbps | — | 84.96 / 45.09 / 84.46 | 12.14 dB |
| 96 kbps, 20 MB | 96 kbps | 7.2 | ~157 kbps | ~33 s | 79.33 / 32.16 / 78.36 | 16.38 dB |
| Same as source (128), 20 MB | 128 kbps | 9.6 | ~125 kbps | ~33 s | 73.43 / 21.28 / 71.80 | 21.54 dB |
| Same as source (128), 25 MB | 128 kbps | 9.6 | ~189 kbps | ~33 s | 83.38 / 42.22 / 82.77 | 21.54 dB |

The Auto row is an already existing output, so its encode time was not measured; the other variants encoded in ~33 s on this machine. Returning audio to 128 kbps at 20 MB takes ~6 MB out of the ~19.3 MB budget: video drops from ~205 to ~125 kbps, mean VMAF 85→73, minimum 45→21 — noticeable in complex scenes. The compromise is 96 kbps (SI-SDR 12→16 dB, VMAF 85→79) or a 25 MB limit with 128 kbps audio (VMAF 83, audio 21.5 dB). At 50 MB with 128 kbps audio, video keeps the native 1280×464 resolution.

## Waiting for the render

If the selected file is still being written:

- an amber status "still writing — I will wait" appears in the list and the details line;
- you can press **Compress** (Enter) right away — VideoCompressor switches to the "Waiting for the render to finish…" state and shows the file size, how long it has been waiting and whether the file is still held open for writing;
- as soon as the file is ready, compression starts automatically.

How readiness is detected:
- **Windows:** the file is checked via `CreateFileW` with read access and read-only share mode — if the renderer holds the file open for writing, the check fails. Size and mtime must also stay unchanged for ~2.25 s. For older files with no writer there is a fast path (~0.25 s).
- **Linux/macOS:** no native lock detection — size/mtime stability is used (3 polls of 750 ms) plus file "age". If the renderer pauses for >2.25 s while having closed the file, compression could theoretically start early; in practice this is rare for exports.

## Discord

- After compression the file is **automatically placed on the system clipboard as a file** (Windows `CF_HDROP` + `Preferred DropEffect=copy`, macOS `NSPasteboard` file URL, Linux URI-list via GTK clipboard). In Discord just press `Ctrl+V` in the message box.
- The blue **Copy file** button (`Enter` on the result screen) simply puts the file on the clipboard again without opening Discord. The separate **Save** button copies the result from the temporary session folder into the configured `outbox` and re-points the clipboard to the saved path; until then `outbox` is not cluttered.
- If pasting into Discord does not work (happens on Linux / some builds), click **Show in folder** and drag the file manually (this opens the temporary session folder before Save and `outbox` after Save).
- VideoCompressor **never sends anything to Discord by itself** — it only prepares the file on the clipboard.

## Real-file test

> The historical run was done with the old 8 MB limit; the bitrate formula, auto-retries and actual-size check have not changed since — only the defaults (20 MB) and the UI changed.

The test was run on `E:\Capture\Renders\ngLevelGd1.mp4` (14.12 s, 1920×1080, 60 fps, H.264 ~10.1 Mbps + AAC ~317 kbps, 18,469,368 bytes).
The original was not modified: SHA-256 before/after matched (`E10DF0BE…B2EFB`), `LastWriteTime` and the file count in `E:\Capture\Renders` did not change.

### VideoCompressor, 1080p ceiling (historical test)

- result: `ngLevelGd1_8mb.mp4`, **7,631,650 bytes** (7.63 MB), H.264 High@4.2, **1920×1080, 60 fps**, 847 frames (all source frames), video ~4.21 Mbps, AAC stereo 48 kHz ~104 kbps;
- quality vs the original (60 fps): **VMAF 79.80** (min 51.3, harmonic 78.8), **SSIM All 0.9449** (Y 0.9330), **PSNR avg 31.01 dB** (Y 29.48);
- two-pass `medium` time: ~8.5 s.

### VideoCompressor with a 720p ceiling

- result: **7,738,812 bytes**, **1280×720, 60 fps**, video ~4.27 Mbps;
- verified that the "Ceiling: 720p" selector changes the plan and the actual output (`scale=1280:720`), fps is preserved;
- **finished files are in `C:\Users\Ivan\Videos\VideoCompressor\outbox`:** `ngLevelGd1_8mb.mp4` (1080p60) and `ngLevelGd1_720p_8mb.mp4` (720p60).

### Comparison with `ngLevelGd1C.mp4` (third-party service)

| | Source | Service `ngLevelGd1C.mp4` | VideoCompressor `ngLevelGd1_8mb.mp4` |
|---|---|---|---|
| Size | 18,469,368 B | 7,794,537 B | 7,631,650 B |
| Resolution | 1920×1080 | 1920×1080 | 1920×1080 |
| **FPS** | **60** | **30** | **60** |
| Frames | 847 | 424 | 847 |
| Video | H.264 Main ~10.1 Mbps | H.264 High@4.0 ~4.19 Mbps | H.264 High@4.2 ~4.21 Mbps |
| Audio | AAC ~317 kbps | AAC ~212 kbps | AAC ~104 kbps |
| VMAF vs original | — | **96.71** (min 82.0, harm 96.5) at 30 fps | **79.80** (min 51.3, harm 78.8) at 60 fps |
| SSIM All / Y | — | 0.9650 / 0.9601 | 0.9449 / 0.9330 |
| PSNR avg / Y | — | 33.20 / 31.75 dB | 31.01 / 29.48 dB |

Methodology: VMAF/SSIM/PSNR were computed with FFmpeg/libvmaf against the original with frame-rate alignment (for the service — the source decimated to 30 fps; for VideoCompressor — 60 fps). Bytes per frame: service ~17.5 KB/frame, VideoCompressor ~8.8 KB/frame.

**Conclusion:** the service treats the limit as "frame quality first": it cuts 60 → 30 fps and keeps ~212 kbps audio. With half as many frames, each frame gets twice as many bits — individual frames are noticeably cleaner (VMAF 96.7 vs 79.8; fewer artefacts on fine particles and edges in crops). By default VideoCompressor keeps all 60 fps and motion smoothness, but each frame is compressed harder and audio is more modest; subjectively the picture is also close to the original, but in fast motion and fine detail it is behind the service in per-frame clarity. If per-frame quality matters more than 60 fps for a particular clip, it is more effective not to use "Ceiling 720p" but to drop fps to 30 (currently automatic only for long clips where 30 fps buys a higher resolution; there is no manual fps setting in the UI yet — planned).

## Cross-platform

- One Flutter codebase for Windows, Linux, macOS and Android (Android-friendly structure). Platform dependencies: `window_manager` (window/tray), `tray_manager` (tray icon), `hotkey_manager` (global hotkey), `file_selector` (dialogs), `pasteboard` (file clipboard), `url_launcher` (Discord/browser), `ffi` (Win32 file lock check), `media_kit` / `media_kit_video` / `media_kit_libs_video` (libmpv streaming playback with audio and hardware decoding in the editor), `desktop_drop` (local fork forwarding dragged files and text/URLs), and yt-dlp for YouTube/Shorts metadata and downloads.
- **Windows build is built and tested** on this machine (see above).
- **Linux/macOS:** sources and native runners exist (`linux/`, `macos/`), and a manual CI workflow `.github/workflows/build.yml` (`workflow_dispatch` only, not triggered by pushes) builds artifacts for Windows, Linux, macOS and Android. They have not been run on this machine.
  - Linux dependencies:
    - Ubuntu/Debian build: `clang cmake ninja-build pkg-config curl libgtk-3-dev libepoxy-dev libmpv-dev mpv libayatana-appindicator3-dev libkeybinder-3.0-dev liblzma-dev`;
    - Fedora build: `clang cmake ninja-build pkgconf-pkg-config curl gtk3-devel xz-devel libepoxy-devel mpv-devel libayatana-appindicator-gtk3-devel keybinder3-devel`
    (libmpv/epoxy for `media_kit_video` playback, keybinder for `hotkey_manager`, appindicator for the tray).
    Runtime: FFmpeg/ffprobe and system libmpv (`libmpv2`/`mpv` on Ubuntu/Debian, `mpv-libs` on Fedora), plus AppIndicator and keybinder (`libayatana-appindicator3`/`libkeybinder-3.0` on Ubuntu/Debian, `libayatana-appindicator-gtk3`/`keybinder3` on Fedora). On Fedora install the full `ffmpeg` from RPM Fusion: `ffmpeg-free` lacks some codecs such as libx264/AAC.
  - Android build: mobile layout with a Files / YouTube / Settings bottom
  navigation bar (or NavigationRail plus a quick-settings/actions sidebar on
  wide/landscape screens), compact settings chips, favorite folders (default
  Camera and Downloads, Add via in-app folder picker, Edit or long-press to
  manage with removal confirmation), details/actions panel, progress/result
  screens and the editor. State and behavior are described in the Android
  section below.
  - macOS: `flutter build macos --release`; in `Runner/*.entitlements` **App Sandbox is disabled**, otherwise the prototype could not launch the user's FFmpeg or read arbitrary folders. Distribution will require signing/notarization.
  - On Linux/macOS render waiting relies only on size/mtime stability (see above).
- Local plugin forks live in `packages/` (wired via `path` in `pubspec.yaml` to avoid incompatible pub.dev versions):
  - `packages/hotkey_manager_windows` — fixes global hotkeys: the original 0.2.0 passed a USB HID usage to `RegisterHotKey` instead of a virtual key code and did not check the registration error. Now the HID usage is translated to a VK (letters, digits, Numpad, F1–F12, navigation), and errors are returned to Dart.
  - `packages/pasteboard` — fixes Windows `writeFiles`: the original did not call `EmptyClipboard()` before `SetClipboardData(CF_HDROP)` (the file was not copied when the clipboard was non-empty) and did not check errors; `Preferred DropEffect = copy` was added. The macOS/Linux implementation is taken from 0.5.0.
  - `packages/desktop_drop` — local fork of `desktop_drop 0.8.4`: the Windows OLE drop target now also reads `CF_UNICODETEXT` and sends it to Dart (`performOperation_windows`), so dragging a link/URL (not only files) into the window works; the Dart channel exposes it through the existing `DropDoneDetails.rawText`.
- **yt-dlp:** `tools/fetch_ytdlp.ps1` downloads the official `yt-dlp.exe` (version `2026.12.12`) only from the official `github.com/yt-dlp/yt-dlp` release, verifies its SHA-256 against the release's `SHA2-256SUMS`, caches it in `tools/bin/` (gitignored) and `tools/build_windows.ps1` copies it next to `VideoCompressor.exe`. The portable zip is ~55 MB with yt-dlp and libmpv included; the app also accepts any `yt-dlp` from PATH or `ytDlpPath` in config.

## Versioning

- Current version: **1.9.13** - stored in `VERSION`, `pubspec.yaml` (`1.9.13+43`) and `lib/version.dart`, and shown in the window footer.
- Change history: `CHANGELOG.md` (Keep a Changelog format, SemVer `MAJOR.MINOR.PATCH`: small improvements/fixes bump PATCH, new features bump MINOR, `1.0.4 → 1.1.0`, `1.1.0 → 1.2.0`).
- Bump the version with `pwsh -File tools\bump_version.ps1 -NewVersion 1.5.1` — it updates `VERSION`, `pubspec.yaml`, `lib/version.dart` and the first line of `tools\SHARE_README.txt`; then update `CHANGELOG.md`, rebuild, commit and tag `v1.5.1`.
- `tools\build_windows.ps1` checks that `VERSION` matches `pubspec.yaml` (and aborts if they drifted apart) and prints the release version. The repository has tags `v1.0.1` … `v1.0.4`, `v1.1.0`, `v1.2.0`, `v1.3.0`, `v1.3.1`, `v1.4.0`, `v1.5.0`, `v1.5.1`, `v1.5.2`, `v1.5.3`, `v1.5.4`, `v1.6.0`, `v1.7.0`, `v1.7.1`, `v1.7.2`, `v1.7.3`, `v1.8.0`, `v1.8.1`, `v1.8.2`, `v1.8.3`, `v1.8.4`, `v1.8.5`, `v1.8.6`, `v1.8.7`, `v1.9.0`, `v1.9.1`, `v1.9.2`, `v1.9.3`, `v1.9.4`, `v1.9.5`, `v1.9.6`, `v1.9.7`, `v1.9.8`, `v1.9.9`, `v1.9.10`, `v1.9.11`, `v1.9.12` and `v1.9.13`.

## Building and development

```powershell
flutter pub get
flutter analyze
flutter test                 # 63 unit tests: planner/edits, scanner, config/migration, formatting, localization, hotkeys, YouTube
pwsh -File tools\fetch_ytdlp.ps1  # optional manual fetch; build_windows.ps1 runs it automatically (official GitHub release + SHA-256)
flutter run -d windows       # debugging
```

**One-command Windows release:**

```powershell
pwsh -File tools\build_windows.ps1
```

The script builds `dist\windows\VideoCompressor\` and the archive `dist\VideoCompressor-windows-x64.zip`. The project currently lives in an ASCII path, so the build runs in place. If you move the project to a path with Cyrillic or other non-ASCII characters (Flutter/CMake/MSVC fails on such paths), the script automatically copies it to `C:\Users\Public\video_compressor_build_stage`, builds there and copies the finished build back to `dist`.

For Linux (on the respective OSes):

```bash
flutter pub get
flutter build linux --release      # build/linux/x64/release/bundle/
flutter build macos --release      # build/macos/Build/Products/Release/VideoCompressor.app
```

**One-command Linux release** (run on Linux; installs nothing itself):

```bash
# Ubuntu/Debian build dependencies
sudo apt-get install -y clang cmake ninja-build pkg-config curl \
  libgtk-3-dev liblzma-dev libepoxy-dev libmpv-dev mpv \
  libayatana-appindicator3-dev libkeybinder-3.0-dev

# Fedora build dependencies
sudo dnf install -y clang cmake ninja-build pkgconf-pkg-config curl \
  gtk3-devel xz-devel libepoxy-devel mpv-devel \
  libayatana-appindicator-gtk3-devel keybinder3-devel

./tools/build_linux.sh
```

The script checks the version/toolchain/pkg-config modules, runs
`flutter build linux --release`, fetches and SHA-256-verifies the official
Linux `yt-dlp` binary (`tools/fetch_ytdlp_linux.sh`, cached in `tools/bin/`),
copies everything to `dist/linux/VideoCompressor/`, adds
`README_USER.md` / `README_USER_RU.md`, and archives it as
`dist/VideoCompressor-linux-x64.tar.gz` (or `-arm64`). If executable bits were
lost when copying the repository, run it as `bash tools/build_linux.sh` (or
`chmod +x tools/*.sh`). When dependencies are missing, the script detects
Fedora/RHEL-family (`dnf`) and Ubuntu/Debian (`apt-get`) and prints the matching
install command (both commands if the distribution is unknown).

Runtime dependencies on the target machine: FFmpeg/ffprobe and system libmpv
(`libmpv2`/`mpv` on Ubuntu/Debian, `mpv-libs` on Fedora), plus AppIndicator and
keybinder for tray/hotkeys (`libayatana-appindicator3`/`libkeybinder-3.0` on
Ubuntu/Debian, `libayatana-appindicator-gtk3`/`keybinder3` on Fedora). On
Fedora use the full `ffmpeg` from RPM Fusion (`ffmpeg-free` lacks some codecs,
including libx264/AAC that VideoCompressor needs).

## Android

- Runner: `android/` (Kotlin `MainActivity` with a `videocompressor/native` method channel, `minSdk 24`, `compileSdk 36`, arm64-v8a + x86_64). Mobile UI is selected automatically on `Platform.isAndroid`; desktop behaviour is unchanged. Main navigation uses Material `NavigationBar` (Files / YouTube / Settings) on phones; at width ≥ 600 dp it becomes a `NavigationRail` with a compact right sidebar for quick settings and selected-file actions on Files/YouTube, while Settings stays a scrollable two-card page.
- Favorite folders on mobile: pinned chips show a star-folder icon, not a filter-style ×; `Edit` or long-press opens the favorite-folders sheet, and removal from favorites always asks for confirmation (also on desktop). Breadcrumbs compact to `… > current-folder` so the active folder stays visible in the toolbar.
- Compose quick settings card (limit, ceiling, audio, File) remains above content on portrait; Settings tab repeats them with explanatory labels plus save-location, YouTube-storage and app-version info.
- Bundled tools:
  - FFmpeg/ffprobe executables (FFmpeg 8.1.4 + libx264 + dav1d 1.5.1 software AV1 decoder, lean build) are packaged as `libvcffmpeg.so` / `libvcffprobe.so` in `android/app/src/main/jniLibs/<abi>/` and executed from `applicationInfo.nativeLibraryDir`. Rebuild them with `tools/build_android_ffmpeg.sh` (Linux/WSL/Docker; needs Android NDK r26+ Linux toolchain plus `ca-certificates make gcc nasm bzip2 xz-utils curl pkg-config meson ninja-build`):
    ```bash
    ANDROID_NDK_HOME=/path/to/android-ndk-r26d ./tools/build_android_ffmpeg.sh
    ```
    Defaults: `ABIS="x86_64 arm64-v8a"`, `FFMPEG_VERSION=8.1.4`, output `android/app/src/main/jniLibs`; all are configurable via env vars.
  - YouTube/Shorts uses `youtubedl-android` 0.18.1 (bundled Python + FFmpeg + QuickJS + yt-dlp; `ytdlpInit` initializes and tries to update yt-dlp once). `YtDlpLocator` returns an Android sentinel and `YtDlpService` executes through native callbacks/events, forwarding stdout/progress lines to Dart. Downloads are stored in the app support folder (`files/youtube/downloads`), not public storage.
- Storage permissions and behaviour:
  - Files tab keeps the normal browser frame. Without "All files access" (`MANAGE_EXTERNAL_STORAGE`, API 30+; runtime READ/WRITE on API 24-29) the frame shows a permission gate with "Allow access" and "Pick file". The system single-file picker (`ACTION_OPEN_DOCUMENT`, copied into app cache) works without any storage permission; picked files can be edited and compressed normally.
  - "Allow access" opens `ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION`; returning without granting keeps the gate. `hasAllFilesAccess` / `requestAllFilesAccess` bridge methods drive it; access is rechecked on resume.
  - Once granted, the existing scanner/browser works on `/storage/emulated/0` and `/storage` volumes. Default pinned folders are Camera (`DCIM/Camera`) and Downloads (`Download`), stored in `favoriteFolders`; add more with the Add chip (in-app folder picker: current path, Up, subfolder list, Pin — avoids Android SAF's refusal to select storage/Download roots) or remove with × / the places sheet. The default output folder is `/storage/emulated/0/Pictures/VideoCompressor`.
  - Result Save uses MediaStore (`Pictures/VideoCompressor`, `IS_PENDING`), so it works on Android 10+ without permission; Copy puts a FileProvider content URI on the clipboard via `ClipData.newUri` (Android 13+ clipboard preview); Share opens the system share sheet. FileProvider paths cover cache/files/external files/cache plus shared storage (`external-path`) and a root path for originals on SD cards/other volumes.
  - YouTube downloads need no storage permission (app-private folder); only the full file browser is gated.
- Editor/playback: the same `VideoEditor` with stacked mobile layout and compact timeline controls. On Android emulators media_kit's GPU surface fails with `EGL_BAD_ATTRIBUTE`, so `AndroidNative.isEmulator` switches the live preview to periodic FFmpeg frames (~180 ms requests, capped 720 px wide) while mpv still plays audio and drives the timeline; real devices use media_kit's default GPU path. Natural end keeps the last frame without the sync spinner; app lifecycle pause stops playback. Mobile editor defaults preview volume to 50%, uses larger touch targets (44 dp corners / 28 dp edges) for crop handles, supports two-finger pinch zoom/pan in both the crop preview and timeline, and has previous/next frame buttons in the timeline toolbar. AV1 sources (including YouTube downloads) decode in software via bundled dav1d, so edited AV1 files can be re-encoded on Android.
- Build (requires Android SDK platform 36, build-tools 36, Java 17/21):
  The **VideoCompressor-android-arm64-v8a** GitHub Actions artifact contains only the arm64-v8a APK (one file inside the zip); the x86_64 APK for the emulator is built locally with the command below.
  ```bash
  flutter pub get
  flutter build apk --debug            # or: flutter build apk --release --split-per-abi --target-platform android-arm64
  # for the x86_64 emulator: flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64
  ```
  Plugin warnings about NDK 27.0.12077973 are harmless with NDK 26.3.11579264 (or set `ndkVersion` if 27 is installed). Tested on the Android 16 x86_64 emulator; arm64-v8a/real devices have not been run live yet. APK size is large because of youtubedl-android (Python) + media_kit (libmpv) + FFmpeg; prefer `--split-per-abi` for release.

Structure:

```
lib/
  main.dart                 startup: single instance, window, tray, hotkey
  app.dart                  MaterialApp/theme
  app_controller.dart       state, scanning, render waiting, auto-copy
  ffmpeg.dart               FFmpeg/ffprobe lookup, bitrate/resolution planner, 2-pass encode
  file_activity.dart        Win32 CreateFileW (FFI) + drives/volumes: GetLogicalDrives / /proc/mounts / /Volumes
  file_scanner.dart         background video list for auto-selecting the newest export (read-only)
  thumbnails.dart           lazy FFmpeg video previews + disk cache
  config_store.dart         OS paths, config.json, defaults, legacy Clip8 config migration
  l10n.dart                 Russian and English strings, system language detection, plurals, dates and units
  version.dart              current app version (updated by tools/bump_version.ps1)
  media_frames.dart         FFmpeg frame extraction for editor preview/timeline (cache, queue)
  youtube.dart              YouTube URL parsing, yt-dlp metadata/download, audio tracks, downloads library
  models.dart / formatting.dart / cancellation.dart / logger.dart
  desktop/                  hotkey, clipboard, tray, autostart, system actions, single instance
  ui/file_browser.dart      built-in browser: navigation, list/tile views, previews, file selection
  ui/video_editor.dart      edit mode: timeline, preview, crop; streaming libmpv playback via media_kit (audio, HW decode)
  ui/youtube_panel.dart     YouTube / Shorts tab: link metadata, audio tracks, forecast, download bar, library
  ui/widgets.dart           palette and sharp flat components (buttons, progress, status pills)
  ui/clip8_page.dart        screen, action panel, custom size and hotkey dialogs (internal file name kept)
packages/                   local plugin forks
test/                       unit tests
tools/                      make_icons.py, build_windows.ps1, build_linux.sh, fetch_ytdlp_linux.sh, bump_version.ps1, SHARE_README.txt, README_USER.md, README_USER_RU.md
VERSION / CHANGELOG.md      release version and change history
windows/ linux/ macos/      native Flutter runners
dist/                       ready Windows build
```

## Known limitations of the prototype

- No manual fps setting in the UI (the automatic 30 fps rule applies only when it buys a higher resolution).
- No native OS notifications: if the window was minimized to the tray during compression, VideoCompressor shows the window with the result itself when done.
- Audio is always normalized to AAC stereo 48 kHz; audio quality at 96 kbps is lower than the service's 212 kbps.
- Linux/macOS builds have not been tested live; background autostart on macOS/Linux is implemented via LaunchAgent/XDG autostart (Wayland and X11) but has not been tested on those desktops.
- On Linux the tray needs AppIndicator/StatusNotifier support (GNOME Shell needs the AppIndicator extension); the internal global hotkey uses keybinder-3.0 and works in X11 sessions. In a Wayland session the hotkey is reported unavailable and the app suggests the tray, launching the app again, or a desktop-system shortcut that launches VideoCompressor.
- No HEVC/AV1 encoding, hardware encoders, multi-file queue or direct upload to Discord (clipboard only).
- Building Windows from paths with non-ASCII characters requires `tools/build_windows.ps1`.
- The built-in browser only handles navigation/viewing/selection: it has no context menu, renaming, deletion or copying of files (it never touches originals by design). Previews are generated by FFmpeg the first time a folder is shown, so for large directories the first frames in tile view may take a moment to appear.

## Roadmap

1. fps / "smoothness vs frame quality" setting in the UI (60 vs 30, possibly 24/48) and codec choice (H.264 / HEVC / AV1) considering Discord compatibility.
2. Quality presets: target VMAF or CRF with a size cap instead of pure 2-pass ABR.
3. UI for `preset`, `audioKbps`, `maxListedFiles` and custom presets.
4. Queue, compression history, native notifications, tray/taskbar progress, autostart with verification.
5. Full Linux/macOS support: native active-write detection, tests, macOS signing and notarization, `.deb`/`.dmg` packages/Windows installer.
6. Optional Discord integration (e.g. opening a specific channel), but never sending messages automatically without an explicit user action.
