# VideoCompressor — user guide

Portable Windows x64 build. VideoCompressor compresses a video into an MP4
(H.264 + AAC) that fits a chosen size limit (20 MB by default) — convenient
for Discord and other messengers. **Originals are never modified.**

## Android notes

The Android build uses the same app with a touch-friendly layout: Files,
YouTube / Shorts and Settings tabs in the bottom navigation (a side rail with
a quick-settings/actions sidebar on wide landscape screens), favorite folders
(Camera and Downloads by default, "Add" picks more), compact settings, editor,
progress and result screens.

- **Favorite folders:** chips use a star-folder icon. Tap "Add" to open the
  in-app folder picker (current path, Up, subfolder list, Pin) — it can pin any
  folder including the storage or Download root, which Android's system folder
  picker refuses to grant. Tap "Edit" or long-press a folder to open the
  favorite-folders sheet; removing a folder asks for confirmation ("Remove
  from favorites?"; the folder itself stays on the device).
- **Settings tab:** detailed compression controls (limit, ceiling, audio) with
  plain-language hints, plus where results are saved, where YouTube downloads
  live, and the app version.

- **Files tab permission:** browsing all device videos requires "All files
  access" (Android 11+ system settings screen; storage permission on older
  versions). Without it the browser frame stays in place and shows "Allow
  access" plus "Pick file" — the system picker still lets you choose a
  single video (it is copied into app storage) and compress/edit it normally.
- **YouTube / Shorts:** works without storage permission. Downloads are kept
  inside the app's private folder and listed under "Downloaded".
- **Result screen:** "Copy file" puts a file URI on the system clipboard
  (Android 13+ shows the clipboard preview); "Share" opens the system share
  sheet; "Save to Pictures" writes to `Pictures/VideoCompressor` via
  MediaStore (no permission needed on Android 10+).
- **Editor playback on emulators:** video preview falls back to refreshed
  FFmpeg frames while audio/timeline are driven by the player; real phones
  use hardware video output. On phones preview volume defaults to 50%; crop
  handles have large touch targets, two-finger pinch zooms the preview and
  timeline, and the timeline toolbar has previous/next frame buttons. AV1
  sources decode in software (bundled dav1d), so edited AV1 videos compress.
- **Bundled tools:** FFmpeg/ffprobe and yt-dlp (with Python) are included in
  the APK; no separate FFmpeg or yt-dlp installation is needed. An internet
  connection is required for YouTube metadata/download (yt-dlp may update
  itself on first use).

## Linux package notes

This Linux bundle is built with `tools/build_linux.sh` on a Linux host.

- Executable: `videocompressor` (run it from the bundle folder:
  `./videocompressor`). `yt-dlp` is bundled next to it as `yt-dlp`.
- Runtime packages needed on the target machine (package names vary by
  distribution):
  - Ubuntu/Debian: `ffmpeg` (includes `ffprobe`), `libmpv2`/`mpv`, GTK 3, and
    for tray/hotkeys `libayatana-appindicator3-1` and `libkeybinder-3.0-0`.
  - Fedora: full `ffmpeg` from RPM Fusion (includes `ffprobe`; `ffmpeg-free`
    lacks some codecs such as libx264/AAC), `mpv-libs`, GTK 3, and for
    tray/hotkeys `libayatana-appindicator-gtk3` and `keybinder3`.
  Without FFmpeg the app shows a setup banner and cannot read/compress videos.
- Config: `~/.config/videocompressor/config.json` (or
  `$XDG_CONFIG_HOME/videocompressor/config.json`); default output:
  `~/Videos/VideoCompressor/outbox`; YouTube downloads:
  `~/.config/videocompressor/youtube/downloads`.
- File clipboard uses GTK; if Discord does not accept `Ctrl+V`, use
  **Show in folder** and drag the file manually.
- YouTube/Shorts needs `yt-dlp` (bundled) and optionally Node.js/Deno/Bun for
  challenge-protected videos; FFmpeg is required for compression and for
  downloading streams.
- Autostart uses `~/.config/autostart/videocompressor.desktop` and starts the app
  hidden in the tray (`Exec="<app>" --autostart`). The XDG entry works in
  Wayland and X11 sessions. To show a hidden window use the tray icon, launch
  the app again, or the global hotkey in X11 sessions. The internal global
  hotkey uses keybinder (X11 only); in a Wayland session the app reports it as
  unavailable — bind a system shortcut that launches VideoCompressor instead
  (the single-instance activation shows the running window).

## Folder contents

- `VideoCompressor.exe` — the app.
- `yt-dlp.exe` — YouTube/Shorts downloader used only when you download from YouTube.
- `README_USER.md`, `README_USER_RU.md` — this guide in English and Russian.
- **FFmpeg and ffprobe are not bundled.** Install them and add them to `PATH`,
  or set `ffmpegPath` and `ffprobePath` in `config.json`. Without FFmpeg the
  app shows a setup banner with instructions and a re-check button.
- On first launch Windows SmartScreen may warn about an unknown publisher —
  use "More info" → "Run anyway".

## Where settings and files live

- Settings: `%APPDATA%\VideoCompressor\config.json` (created automatically).
- Default results folder: `%USERPROFILE%\Videos\VideoCompressor\outbox`.
- Temporary compressed results: `%TEMP%\VideoCompressor\results\session_*` —
  shown on the result screen and auto-copied to the clipboard, but **not**
  placed in `outbox` until you press **Save**. Temp results are deleted on
  exit (and old sessions on the next start).
- YouTube downloads: `%APPDATA%\VideoCompressor\youtube\downloads`.
- Interface language follows Windows; override with
  `VIDEOCOMPRESSOR_LANG=en` or `VIDEOCOMPRESSOR_LANG=ru`.

## Quick start

1. Open a folder with videos in the built-in browser (favorite folders are
   added with `+` in the sidebar; drag a file onto the window or press
   `Ctrl+O` to pick one anywhere).
2. Click a video, then press `Enter` or the blue **Compress** button. Use the
   top bar to set the size limit, output resolution ceiling, sound mode or
   choose another file. If compression is needed, a small icon-only button
   next to **Edit** copies the original file to the clipboard without
   compressing it (also on Android).
3. On the result screen the finished file is **already on the clipboard as a
   file** — open Discord and press `Ctrl+V`. The blue **Copy file** button
   (also `Enter`) copies it again without opening anything.
4. Press **Save** to move the result into the results folder (`outbox`) and
   re-point the clipboard to the saved file. **Show in folder** opens the
   temporary session folder (or the saved folder after Save). **Next file**
   returns to the browser keeping your selected file and scroll position.
5. The app never sends anything to Discord by itself.

## Global hotkey and tray

- Default hotkey: `Alt + Numpad 7` (NumLock on). Press it anywhere to show
  or hide VideoCompressor; when the window is focused it hides to the tray.
  You can change it from the hotkey chip in the header or via `hotkey` in
  `config.json`.
- Closing the window (`X` or `Esc`) hides it to the tray. Exit through the
  tray menu.

## Browser

- List and tile views; video filter; sorting by **Name / Size / Modified**
  (click a header, click again to reverse; default is newest modified first,
  including folders) — the choice is remembered per folder in `config.json`.
- `F5` refreshes, `Ctrl+O` picks a file, `Backspace` goes up, mouse
  Back/Forward buttons and browser keys work too.
- Selected file details and the compression plan appear below the list.

## How compression works

- The limit in megabytes is decimal: 20 MB = 20,000,000 bytes. The encoder
  targets ~96.5% of the limit, verifies the actual file size and retries with
  a lower bitrate if needed (up to 3 attempts). If it still cannot fit, you
  get an error instead of an oversized file.
- Output is always H.264 High + AAC stereo 48 kHz in MP4 with `+faststart`;
  it never upscales above the source resolution or the chosen ceiling.
- **Sound:** "same as original" matches the source audio bitrate (up to
  320 kbps), "auto" balances it automatically, or pick a fixed bitrate.

## Editor

- **Edit** opens the selected video: trim the segment on the timeline, crop
  the frame (drag corners or edges; in a fixed-aspect mode dragging an edge
  keeps the opposite edge and scales the adjacent two sides around the crop
  center), preview playback with audio, mouse-wheel zoom on the preview and
  on the timeline.
- `Space` — play/pause, `Left`/`Right` or `,`/`.` — step one frame.
- Preview volume slider (default 10%) is remembered between launches.
- Edits last until the app is closed and never change the original. Use
  "Reset file edits" or "Reset edits in all files".

## YouTube / Shorts

- Sidebar → **YouTube**, tabs **Link** and **Downloaded (N)**. Paste a link
  (or press `Ctrl+V` anywhere in the window, or drag a link in). Supported:
  `youtube.com/watch?v=…`, `youtu.be/…`, `/shorts/…`, `/live/…`,
  `/embed/…`, `/v/…`, `m.youtube.com`, `music.youtube.com`,
  `youtube-nocookie.com`.
- Metadata (title, channel, duration, resolution/fps, codecs, estimated size,
  available formats) comes from yt-dlp. **Source ceiling** follows the top
  Ceiling setting by default and can be overridden for YouTube only.
- **Audio track** chips switch dubs/languages without refetching metadata;
  different languages are saved as separate downloads.
- **Range** (`start` / `end`): optional clip limits in `H:MM:SS`, `MM:SS`,
  seconds or fractional seconds (e.g. `1:23.5`). Empty fields = whole video.
  They are reset on every new link check and after restart and are never saved
  to config. Only the requested part is downloaded (stream copy, original
  codecs preserved).
- Already downloaded files are reused if the same video already exists in the
  same or better quality and its saved segment contains the requested range;
  if the cached file is larger, the requested range is applied as a trim.
  The cache is matched by the video ID, so all URL forms of the same video
  share downloads.
- **Downloaded (N)** lists files from the downloads folder: click to select,
  double-click or **Compress** to encode immediately, trash to delete.
- Progress marks values with `≈` when the total size is only an estimate;
  speed/ETA keep the last valid value.
- If Node.js or Bun is installed, yt-dlp uses it as a JavaScript runtime to
  handle YouTube challenges. For age-restricted or blocked videos put a
  `cookies.txt` path into `youtubeCookiesFile` in `config.json`.
- yt-dlp is fetched during the release build only from the official
  `github.com/yt-dlp/yt-dlp` release and verified by SHA-256.
