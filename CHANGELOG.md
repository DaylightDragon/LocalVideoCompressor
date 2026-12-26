# Changelog

All notable changes to VideoCompressor are documented in this file.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the project uses [Semantic Versioning](https://semver.org/):
`MAJOR.MINOR.PATCH` (fixes and small improvements bump PATCH: `1.0.1 -> 1.0.2`).

## [1.9.13] - 2026-12-26

### Fixed
- Side panel (frame and audio tabs) now reserves a right gutter inside the
  scroll view, so the overlay scrollbar no longer covers track M/S buttons,
  gain fields or hint text.

## [1.9.12] - 2026-12-26

### Added
- Per-track **Peak** meter in the audio tab: FFmpeg `volumedetect` analyzes
  the first 45 seconds of each track and draws a colored peak bar (green →
  yellow → red) that moves with the track's Gain, shows the resulting peak in
  dBFS and flags clipping when boosted above 0 dBFS. Results are cached.
- Android bundled FFmpeg rebuilt with the `volumedetect` filter.

### Fixed
- Master preview volume slider no longer saturates at a fixed level when a
  large per-track gain is active: levels above 100% are compressed smoothly
  toward mpv's 500% limit, so moving the slider changes loudness across its
  range while still boosting quiet tracks.

## [1.9.11] - 2026-12-26

### Fixed
- Preview audio tracks now skip media_kit/libmpv pseudo-tracks (`auto`/`no`)
  when mapping source audio streams. Previously the second audio track mapped
  to `no` (silence), and forced track selection could make previews much
  quieter than before.
- Preview gain is now applied by scaling the actual player volume
  (`base volume × 10^(dB/20)`, capped at mpv's 500% limit) instead of an
  unsupported `af=volume` filter, so adjusting gain in the audio tab is
  audible in preview.
- Preview now plays the track currently being adjusted (M/S/gain) among the
  audible tracks, so boosting a quiet second track is heard immediately.
- With no audio edits mpv keeps its original automatic track selection,
  restoring the previous preview behavior.

## [1.9.10] - 2026-12-26

### Added
- Audio tracks editor tab in the side panel (second tab in the small icon
  rail on the right). It lists every audio stream without a timeline and lets
  each track be muted (**M**) or soloed (**S**, exclusive) and given a
  per-track **Gain** in dB (-60…+60, slider + numeric field).
- Preview plays the first audible/soloed track and applies its gain; the
  encoded file mixes all audible tracks (with `amix normalize=0`) into one
  stereo AAC stream. By default only the first audio track is exported, which
  preserves the previous behavior for multi-language files; further tracks
  can be unmuted, soloed or adjusted individually.
- If every track is muted the output is encoded without an audio stream and
  the unused audio bitrate goes to video.
- Android bundled FFmpeg filters now include `volume` and `amix` for the new
  audio mixing and gain controls.

## [1.9.9] - 2026-12-21

### Added
- Timeline **A-B** mode toggle button: playback stops automatically at the
  end of the selected segment and shows the exact last frame at that boundary,
  so you can preview the last frame and where the audio is cut.
- **Background zoom** slider (100–300%) for the blurred canvas fill, applied to
  both the preview and the FFmpeg canvas filter graph.
- A short hint in **Average color** canvas mode explaining that the background
  is filled with the average color of each current video frame.

### Changed
- Jumping to the segment start/end (**⏮ / ⏭**) during playback now performs a
  live seek instead of pausing playback first.
- On desktop, minimizing or unfocusing the window keeps preview playback
  running; only hiding the app to the tray pauses it. Android lifecycle
  behavior is unchanged.

## [1.9.8] - 2026-12-21

### Changed
- Canvas mode label is now **Canvas with background / Холст с фоном** (removed
  the "(Shorts)" suffix, since the canvas works for any aspect direction).
- Blurred/average-color background preview now uses the live video texture
  during playback (with static-frame fallback where the live video layer is
  unavailable), so the background updates as the video plays.
- Canvas controls gained a **Video scale in canvas** slider (zoom the video
  in/out independently of the frame handles), and the preview view zoom can
  now zoom out below 100% with dedicated −/+ buttons.
- **Fill frame** no longer turns off canvas background mode; it only fits the
  frame to the source crop and leaves the canvas toggle/settings intact.
- Smart alignment guides: one **Snap / Привязка** toggle button (enabled by
  default) snaps frame edges/centers to the video frame edges and center while
  moving or resizing, drawing cyan guide lines when a snap occurs.
- Free-canvas drag reliability: handles stay mounted and clamp to the preview
  edge while the pointer travels outside the frame/preview, with stable keys
  for all corner/edge handles, so dragging angles no longer aborts at canvas
  boundaries.

## [1.9.7] - 2026-12-21

### Added
- Optional Shorts-style extended canvas in the editor. A new **Canvas with
  background (Shorts)** switch (off by default, existing crop unchanged) lets
  the frame extend past the video bounds; the empty area is filled with the
  selected background.
  - Quick actions **Fit video** (contain the whole source in the selected
    aspect) and **Fill frame** (classic crop inside the source).
  - A 3×3 anchor grid moves the video inside the canvas (top/center/bottom,
    left/center/right); the frame can still be dragged/resized normally.
  - Preview renders the canvas background and source placement, while the
    transform is frozen during a drag so handles track the finger smoothly.
- Empty-space fill tactics with per-method parameters:
  - **Solid color** — palette + `#RRGGBB` hex field;
  - **Gradient** — two colors plus vertical/horizontal/diagonal direction;
  - **Blur** — blurred cover copy of the video with blur strength, darkening
    and saturation;
  - **Average color** — animated average color of the video with darkening and
    saturation.
- FFmpeg canvas composition via `filter_complex` (color/gradients/ambient or
  split + blurred cover + overlay), sharing the existing two-pass x264 budget
  with canvas dimensions used for resolution tiers/bitrate. Android bundled
  FFmpeg rebuilt with `split`, `overlay`, `gblur`, `eq`, `color` and
  `gradients` filters.
- Tests: canvas pixel geometry, aspect/contain placement, fill graph strings
  for all four tactics, manual local two-pass compression coverage; 74 tests
  passing.

## [1.9.6] - 2026-12-21

### Changed
- Android result screen is now a dismissible card over the main interface
  instead of a full-screen replacement:
  - the redundant "Other video" button was removed; it actually opened the
    system document picker instead of the app's own file list. Its slot now
    has an explicit **Back** button that returns to the main screen with the
    current folder/tab/selection preserved;
  - tapping the dimmed area outside the card, swiping the card/backdrop down,
    or pressing Android Back closes the result immediately;
  - `PopScope` now rebuilds with the controller phase, so system Back works on
    the first press instead of relying on stale state.
  - Android clipboard file copy was removed from the mobile result/idle
    screens and auto-copy is skipped there: keyboards and Discord only paste
    images/text from the Android clipboard, not video file URIs, so the old
    "Copied to clipboard" confirmation was misleading. The result card now
    says the file is ready and offers Share / Save to Pictures; files already
    under the limit use a "Continue" action instead of "Copy file".
- Timeline panning on Android: when zoomed in, a normal one-finger horizontal
  drag on the timeline body pans left/right. Grabbing a trim handle still drags
  the segment boundary, and dragging in the top ruler strip still moves the
  playhead. Two-finger pinch zoom/pan and the scrollbar keep working; the
  mobile timeline hint was updated.

### Tests
- Added regression coverage in `test/timeline_gestures_test.dart` for
  one-finger timeline panning after zoom; 72 tests passing.

## [1.9.5] - 2026-12-21

### Fixed
- Android timeline pinch zoom did not respond on phones: the raw pointer
  listener only covered the thin ruler/thumbnail strip, so a two-finger pinch
  usually missed it. Pointer tracking now covers the whole timeline card, and
  the mobile page forwards a second finger even when it lands outside the card
  (near the timeline or while the first finger is already on it).
- Android trim range handles could be dragged only a tiny distance: when
  `trimStart`/`trimEnd` changed, conditional dim `Positioned` widgets were
  inserted before the handles in the same unkeyed `Stack`, so Flutter replaced
  the handle elements mid-gesture and the active drag was dropped. Both dim
  layers are now always present with stable keys, all timeline stack layers are
  keyed, and the handles use horizontal drag recognizers with generous 46 dp
  hit strips and `DragStartBehavior.down`.
- Ruler/scrollbar pointer guards stay inactive until the second finger is down,
  and timeline handle/pinch tracking is covered by a widget regression test
  (`test/timeline_gestures_test.dart`).

### Changed
- Tests: 72 passing.

## [1.9.4] - 2026-12-21

### Fixed
- Android compression of edited AV1 videos (YouTube downloads in AV1) failed
  with FFmpeg exit code 69 and `dec:av1 ... Your platform doesn't support
  hardware accelerated AV1 decoding`. The lean Android FFmpeg build only had
  the native hardware-oriented `av1` decoder, so any re-encode (edits force
  re-encoding even under the size limit) failed. `tools/build_android_ffmpeg.sh`
  now builds static `dav1d 1.5.1` (software AV1 decoder) for both ABIs and
  enables `libdav1d` instead of the hardware-only decoder; bundled
  `libvcffmpeg.so`/`libvcffprobe.so` rebuilt (~6.4-7.7 MB per binary).
- Static preview no longer stays on "Syncing frame…" forever: the AV1 decoder
  fix makes frame extraction succeed for AV1, and if a frame still cannot be
  extracted the overlay is dismissed and the status badge shows an error
  tooltip instead of spinning indefinitely.

### Changed
- Android editor preview volume now defaults to **50%** (desktop keeps 10%).
  Existing Android configs still at the old untouched 10% default are migrated
  once to 50%; custom values are preserved.
- Mobile editor touch controls:
  - crop corner handles get 44×44 dp invisible hit targets with larger 18 dp
    visible squares; edge handles get 28 dp hit bands and 42 dp visual grips,
    with 28 dp clearance around corners so corners are easy to grab;
  - two-finger pinch zooms (and pans when zoomed) the crop preview around the
    fingers; single-finger crop drags are ignored during a pinch;
  - two-finger pinch zooms and horizontally pans the timeline around the pinch
    midpoint; ruler/trim/scrollbar drags are cancelled/suppressed during pinch;
  - added previous/next frame buttons (chevron icons with tooltips) to the
    mobile timeline toolbar; mobile crop/timeline hints mention pinch and
    frame-step buttons.
- `models.dart`/`config_store.dart`: platform-aware `defaultPreviewVolume()`
  (0.5 on Android, 0.1 desktop), `mobileDefaultVolumeMigrated` config marker.
- Tests: 71 passing (l10n coverage for new editor strings).

## [1.9.3] - 2026-12-21

### Changed
- Autostart now launches in the background (hidden to tray) instead of
  popping the window up at login on Windows, Linux and macOS. The startup
  shortcut (Windows), LaunchAgent plist (macOS) and XDG autostart `.desktop`
  entry (Linux) pass `--autostart`; `--hidden` / `--minimized` work too for
  manual testing. Existing autostart entries from older versions are upgraded
  once to add the flag.
- Background startup keeps the single-instance listener active: a second
  `--autostart` launch leaves the existing instance untouched, while a normal
  app launch still activates/shows the hidden window. This also acts as the
  Wayland fallback when the tray/global hotkey are unavailable.
- Wayland/X11 detection: Linux startup logs `XDG_SESSION_TYPE`. The internal
  global hotkey uses keybinder (X11 only), so in a Wayland session the app no
  longer falsely reports it as registered — it shows a notice with the tray /
  relaunch / system-shortcut fallback instead. X11 sessions keep the normal
  global hotkey; the XDG autostart entry itself is desktop-independent and
  works under Wayland and X11.
- Autostart entry builders (`buildLinuxAutostartEntry`, `buildMacAutostartPlist`,
  `isBackgroundLaunchArgs`) extracted and covered by tests; new localized
  `hotkeyWaylandUnavailable` string.

## [1.9.2] - 2026-12-21

### Added
- Subtle icon-only copy button (with tooltip) wherever the primary action is
  still "Compress": desktop idle action row and mobile bottom panel / landscape
  actions sidebar. It copies the original source file to the clipboard without
  compression, is visually lower priority than Compress and Edit, and reports
  success/failure inline. When the file already fits the limit, the primary
  button remains "Copy file" as before.
- Android FileProvider paths for shared storage / arbitrary readable roots so
  copying originals from `Download`, other shared folders or SD cards to the
  clipboard works (previously only app-private result files were covered).
- New localized strings (`copySourceTooltip`, `sourceClipboardCopied`,
  `sourceClipboardFailed`) with l10n test coverage.

### Changed
- Mobile top quick-settings row now stretches four equal-width buttons across
  the full card width with centered content (Limit / Ceiling / Audio / File)
  instead of an intrinsic-width wrap leaving empty space on the right; compact
  dropdown density adjusted so labels fit. Landscape right sidebar uses a 2x2
  equal-width grid; the mobile action row was tightened so "Compress to … MB"
  and Edit remain fully readable next to the copy button.
- `AppController.copySelectedFile()` added, with `copyingSource` state reset on
  selection/phase changes.

## [1.9.1] - 2026-12-21

### Added
- Mobile bottom navigation with three destinations: Files, YouTube and a new
  Settings tab (detailed compression settings with labels/hints plus storage,
  save location and app-version info). On wide screens (landscape/tablet,
  width ≥ 600 dp) navigation switches to a Material NavigationRail side rail,
  and the Files/YouTube views move quick settings and selected-file actions
  into a right-hand sidebar instead of stacking bars on the short screen.
- Favorite-folder management on mobile: pinned folder chips use the
  folder-with-star icon (no inline × that looked like temporary filters); an
  Edit chip and long-press open a "Favorite folders" bottom sheet with paths
  and delete buttons. Removing a favorite now always asks for confirmation
  ("Remove from favorites?"; the folder stays on the device) on mobile and
  desktop.
- Compact mobile breadcrumb that keeps the current folder visible
  (`… > Download`) and mobile-specific empty-folder hint text.
- Android in-app folder picker for the pinned-folder Add chip (current path,
  Up navigation, subfolder list, Pin); avoids the system `ACTION_OPEN_DOCUMENT_TREE`
  picker, which refuses to grant the storage or Download root on Android 11+
  ("Can't use this folder. To protect your privacy, choose another folder").
  Desktop keeps the native system folder dialog.
- Short labels for the mobile YouTube destination and settings rows; l10n
  coverage in `test/l10n_test.dart`.

## [1.9.0] - 2026-12-21

### Added
- Android application (`android/` Flutter runner, application id
  `dev.videocompressor.app`, minSdk 24, compileSdk 36, arm64-v8a + x86_64)
  with a dedicated touch/mobile layout that keeps the desktop feature set:
  settings chips (limit / ceiling / audio / file picker), Files and
  YouTube / Shorts tabs, details + actions panel, progress, result and the
  full editor (timeline, trim, crop, playback).
- Bundled Android FFmpeg/ffprobe executables with libx264 (`libvcffmpeg.so`,
  `libvcffprobe.so`, lean build ~24 MB for both ABIs) and
  `tools/build_android_ffmpeg.sh` (NDK r26d, FFmpeg 8.1.4 + x264) to
  reproduce them.
- In-process yt-dlp on Android via `youtubedl-android` (bundled Python +
  QuickJS + FFmpeg, auto-update on first use), reusing the existing
  metadata, fallback strategy, range, progress, manifest and library code.
  YouTube downloads live inside app storage and need no storage permission.
- Android file access gate: the built-in browser asks for "All files
  access" (`MANAGE_EXTERNAL_STORAGE`; legacy read/write on Android 7-10);
  visually the browser frame stays in place. Without the permission the
  single-file system picker still works and cached files can be compressed.
- Pinned folders on mobile: default Camera and Downloads, horizontal pinned
  chips bar with per-folder remove and an Add chip using the system folder
  picker; hamburger sheet with favorites/places/volumes.
- Android clipboard and result flow: FileProvider content URI placed in the
  system clipboard (Android 13+ preview overlay), system share sheet button,
  Save to `Pictures/VideoCompressor` through MediaStore (no permission on
  Android 10+), MediaStore/FileProvider FilePaths compatible with previews.
- Mobile editor: compact top bar and controls, stacked preview/timeline/crop
  layout, frame-based live preview fallback on Android emulators (mpv GPU
  surface fails there with `EGL_BAD_ATTRIBUTE`) while mpv still drives audio
  and timeline; real devices use the regular media_kit GPU path. Natural end
  of playback keeps the last frame without the sync overlay; app lifecycle
  pause stops playback.
- Launch logo/background, Android launcher icons from the app icon, README
  and user-guide Android notes.
- Release builds with per-ABI APK splitting (`--split-per-abi
  --target-platform android-arm64,android-x64`, ~70-74 MB each) and R8 keep
  rules for youtubedl-android (Python zip extraction via commons-compress and
  JNI/reflection code); debug is ~216 MB with both ABIs.

### Changed
- `PrimaryButton`/`SecondaryButton` accept an optional corner `radius`
  (default 3, desktop unchanged); mobile screens use 8px corners.
- `AppPaths`/`AppRuntimePaths` support path_provider directories and Android
  shared storage; config defaults on Android use `Pictures/VideoCompressor`
  as output folder and Camera/Downloads as pinned folders.
- `AppController`: Android skips renderer-write waiting and auto-refreshes
  storage access on resume; hotkey notices are hidden on Android.
- `FileBrowser`: Android hides the desktop sidebar in favor of pinned chips
  and a places sheet, removes the modified column, filters to videos by
  default, uses single-tap folder navigation, compact status bar and
  mobile toolbar.

### Known limitations
- Android builds tested on the x86_64 API 36 emulator; arm64-v8a and real
  devices were not available for live testing.
- YouTube downloads stay in app-private storage (not public Downloads);
  share/save from the result screen exports the compressed result.
- `media_kit` GPU video surface does not render on Android emulators;
  emulator playback uses FFmpeg frame refreshing (~5 fps preview).
- Full device file browser requires granting All files access; without it
  only the system single-file picker is available.

## [1.8.7] - 2026-12-20

### Added
- Fedora support in Linux build docs: `dnf` build-dependency lists in
  `README.md`, `README.ru.md` and the `tools/build_linux.sh` header, plus a
  distro-aware missing-dependency hint in `tools/build_linux.sh`
  (Fedora/RHEL-family prints the `dnf` command, Ubuntu/Debian prints
  `apt-get`, unknown distros print both).
- Fedora runtime package notes (`ffmpeg` from RPM Fusion, `mpv-libs`,
  `libayatana-appindicator-gtk3`, `keybinder3`, `nodejs` optional) in both
  main READMEs and the bundled user guides (`tools/README_USER.md`,
  `tools/README_USER_RU.md`), including the note that `ffmpeg-free` lacks
  libx264/AAC.

## [1.8.6] - 2026-12-20

### Added
- Linux build tooling: `tools/build_linux.sh` (checks Linux/Flutter/clang/
  cmake/ninja/pkg-config modules `gtk+-3.0`, `epoxy`, `mpv`,
  `keybinder-3.0`, `ayatana-appindicator3-0.1`/`appindicator3-0.1`; verifies
  `VERSION` vs `pubspec.yaml`; runs `flutter build linux --release`; fetches
  yt-dlp; copies the bundle to `dist/linux/VideoCompressor/` with
  `README_USER.md`/`README_USER_RU.md`; creates
  `dist/VideoCompressor-linux-<arch>.tar.gz`) and
  `tools/fetch_ytdlp_linux.sh` (downloads official `yt-dlp_linux` /
  `yt-dlp_linux_aarch64` for release `2026.12.12`, verifies SHA-256 against
  `SHA2-256SUMS`, caches as `tools/bin/yt-dlp`).
- CI Linux dependency list now includes `libmpv-dev mpv libepoxy-dev curl`.
- User READMEs gained Linux package notes (executable `videocompressor`,
  runtime packages, config/download paths, tray/hotkey/clipboard notes).

## [1.8.5] - 2026-12-20

### Fixed
- Editor playback end no longer requests a static preview at the exact end
  and no longer hangs on "Syncing frame…". Reaching the end freezes the last
  live frame, hides the sync overlay (tooltip "Playback finished") and keeps
  the playhead at the duration; a new play starts from the beginning, any
  seek steps clears the end state and resumes normal preview syncing.

## [1.8.4] - 2026-12-20

### Changed
- Portable Windows build (`dist\windows\VideoCompressor` and the zip) now
  bundles two separate **user-facing** guides, `README_USER.md` (English) and
  `README_USER_RU.md` (Russian), instead of `ПРОЧТИ_МЕНЯ.txt`. They live in
  `tools/` and cover usage, settings, editor, YouTube/Shorts ranges and file
  locations for end users. The repository's main `README.md` / `README.ru.md`
  developer documentation is untouched and not shipped.

## [1.8.3] - 2026-12-20

### Added
- A small **×** button in the selected-file details strip (`Clear selection`,
  same tooltip as the external-selection bar) to deselect the current source
  file directly, without relying on the "file selected outside the current
  folder" bar. Shown only while idle.

## [1.8.2] - 2026-12-20

### Fixed
- **Download progress accuracy:** ranged downloads no longer grow the total
  size with downloaded bytes or clamp at 99% with `X / X`; the estimated total
  now stays fixed, the percentage is marked `≈` (as is the estimated total)
  and reaches at most `≈99%` until completion. Full downloads now use the
  actual/estimated per-stream totals reported by yt-dlp (second stream extends
  the total to the real sum) instead of always showing the initial whole-file
  estimate, and cap at 99% while the total is only an estimate.
- **Speed/ETA flicker:** speed is computed from byte deltas (first poll uses
  elapsed time) and the last valid speed/ETA is kept when yt-dlp reports
  `NA`/empty, so the line no longer appears and disappears.
- **YouTube JS runtime:** if Node.js or Bun is found in PATH, yt-dlp is now
  invoked with `--js-runtimes node` / `bun` (Deno stays default). This fixes
  videos where yt-dlp without a JS runtime warned "Only images are
  available" / failed with "Requested format is not available", HTTP 403 or
  fell back to a DRM-protected client (e.g. `KLvyupt2WfE`).

## [1.8.1] - 2026-12-20

### Fixed
- YouTube ranged downloads no longer pass `--force-keyframes-at-cuts`.
  With that flag yt-dlp's FFmpegFD downloader dropped `-c copy` and
  re-encoded the whole section with ffmpeg defaults (CPU-heavy, slow, and a
  bloated H.264/Vorbis file instead of the original AV1/Opus streams). Section
  downloads now stream-copy at keyframes.
- Ranged download progress: yt-dlp's FFmpegFD emits no incremental
  `--progress-template` lines, so the UI sat at 0% until completion. The
  downloader now polls the growing output file every 350 ms and reports
  downloaded bytes, percent, speed and ETA from it. The `-ss`/`-t` seek is
  passed to ffmpeg before the input, so only the requested section is fetched.

## [1.8.0] - 2026-12-20

### Added
- **YouTube partial downloads:** the Link tab has simple session-only
  **Range** fields (`start` / `end`) accepting `H:MM:SS`, `MM:SS`, seconds and
  fractional seconds (`1:23.5`). Empty fields (the default on every new link
  check and on restart; nothing is written to config) download the whole
  video. A filled range uses yt-dlp `--download-sections "*start-end"` with
  `--force-keyframes-at-cuts`. The clip filename gets a `[1.1-5s]` suffix and
  its manifest stores `rangeStart`, `rangeEnd` and `sourceDurationSeconds`
  (full downloads keep no timecode fields). Duration, size estimate and the
  compression forecast use the clip length.
- **Range/quality-aware cache lookup:** `findCompatibleDownload` matches by
  extracted video ID (all URL forms normalize to the same id) and reuses any
  cached full video or wider segment whose stored range contains the requested
  range (float-safe epsilon 1e-6, so 1.1–5 contains itself) and whose video
  quality/audio language/audio bitrate are at least as good as requested.
  Other ranges of the same quality get separate manifests/files. When a
  cached file is larger than requested, an automatic trim (remembered as auto
  and restored/cleared when the range changes) restricts compression to the
  requested part.

## [1.7.3] - 2026-12-20

### Changed
- Removed the "ОРИГИНАЛЫ НЕ ИЗМЕНЯЮТСЯ · FFMPEG · ЛОКАЛЬНО" tagline from
  the bottom footer; only the version (`v1.7.3`) remains on the left next to
  the keyboard hints on the right.

## [1.7.2] - 2026-12-20

### Fixed
- Dismissing the result screen (clicking empty space in the browser, the
  settings bar or the details strip, or pressing "Next file") no longer
  clears the selection, re-scans the folder or jumps to its newest file in the
  last opened folder. The currently selected file, open folder and list/grid
  scroll position stay exactly as they were; `resetToIdleAndRefresh` now only
  clears result-screen state and restarts the idle monitor.

## [1.7.1] - 2026-12-20

### Fixed
- Favorites sidebar: the remove ("×") buttons and hover highlight no longer
  overlap the overlay scrollbar / sit cramped at the right edge. The sidebar
  is slightly wider (172 px), the list reserves a 12 px right gutter for the
  scrollbar, and each remove button is a 28×28 rounded target with a 4 px
  right margin and a slightly larger 14.5 px icon.

## [1.7.0] - 2026-12-20

### Added
- **File browser sorting:** click the "Name", "Size" or "Modified" column
  header to sort; clicking the active column flips ascending/descending and an
  arrow shows the active column/direction. The choice is stored per directory
  in `config.json` (`folderSorts`) and survives restarts. Default for every
  directory and the drives view is modified date, newest first. Folders now
  get their modification date from `Directory.stat()` and are sorted together
  with files (their date is shown in the list and tiles); sorting also applies
  in tiles view.

### Changed
- **Window frame:** removed the native dark outline (which left an 8 px dark
  border around the Flutter view because of `TitleBarStyle.hidden`) via
  `setAsFrameless()`; resizing now works from all edges/corners through
  `DragToResizeArea`. Caption buttons are flush with the top-right corner
  (44×30 hit areas, bigger icons, square red close hover) so the close button
  is easy to find and click up to the corner.
- **Editor labels:** timeline zoom-fit button renamed from "Вписать" to
  "Весь таймлайн" ("Full timeline"); reset-all-edits button now reads
  "Сбросить правки всех файлов (N)" ("Reset edits in all files (N)") to make
  clear it affects every file with edits.
- **YouTube tab:** the pink/red icon background was replaced with a neutral
  white tile with a hairline border; the "Link" / "Downloaded (N)" sub-tabs
  moved out of the header into a full-width row with icons and larger 36 px
  buttons.

## [1.6.0] - 2026-12-20

### Added
- Editor crop rectangle can now be resized by dragging its edges (with
  visible edge grips and resize cursors), not only corners. In "Free" aspect
  mode each edge moves independently. With a fixed aspect ratio ("Original",
  16:9, 9:16, 4:3, 1:1, 21:9) dragging an edge moves that edge, keeps the
  opposite edge anchored, and scales the two adjacent sides symmetrically
  around the crop center along the other axis (preserving the aspect ratio).
  Minimum crop size and frame bounds are enforced as for corner handles.

## [1.5.4] - 2026-12-20

### Fixed
- Editor: resuming playback after scrubbing while paused no longer flashes
  the old mpv frame (seen in a 60 fps capture as ~4 frames of the previous
  position before the new frame appears). Seeking while paused can emit a
  position event at the target before mpv has presented the new frame into
  its texture, and the editor accepted it and revealed the live layer too
  early. Start position is now accepted only after `player.play()` has
  completed, and the static preview stays visible for a 120 ms grace period
  after that before the live layer is shown. Pausing during that grace keeps
  the static frame instead of the stale texture.

## [1.5.3] - 2026-12-20

### Fixed
- Editor: resuming playback after scrubbing while paused no longer flashes
  the frame from the previous playback position. The live mpv layer stays
  hidden (showing the static preview at the new position) while the start
  seek is landing (`_playbackStarting`), and in-flight static preview
  requests are no longer cancelled when playback starts so the new position's
  frame can still appear during the seek.

## [1.5.2] - 2026-12-20

### Fixed
- Editor pause: the previous static preview frame no longer flashes when
  pausing. The held live mpv layer stays visible until the newly extracted
  static JPEG has been decoded and painted underneath it (`precacheImage` +
  one-frame delayed release). Previously `Image.memory` with
  `gaplessPlayback: true` kept showing the old static bitmap while the new
  frame was still decoding, and the live layer was hidden in the same frame.
  The hold also no longer depends on the delayed `stream.playing` event.

## [1.5.1] - 2026-12-20

### Fixed
- Editor: moving the playhead before the first playback no longer makes the
  first play start from the beginning / snap the playhead back to the start
  when synchronization ends. The editor now waits until mpv has actually
  loaded the media (duration known) before issuing the initial seek, ignores
  position events emitted before that seek, and invalidates stale playback
  start attempts.
- Editor: pausing (or reaching the end) keeps showing the last live streaming
  frame until the static preview frame for the paused position is ready,
  instead of flashing the previous static frame.
- Editor: scrubbing/clicking the timeline during playback now resumes playback
  from the new position when the mouse button is released (only if playback
  was running before the scrub).

## [1.5.0] - 2026-12-20

### Added
- Explicit **Save** button on the result screen (with a Saved state and a
  tooltip showing the output folder, plus an inline error if saving fails).
  It copies/moves the finished result into the configured `outbox` and
  re-points the clipboard to the saved path. Works for compressed files, files
  that already fit the limit (copies original with its extension) and
  YouTube/Shorts results.

### Changed
- Compressed results are no longer written to `outbox` automatically. They are
  created in a per-session folder under `%TEMP%\VideoCompressor\results\`
  (cleaned on app exit and on next startup), auto-copied to the clipboard from
  there, and removed automatically if the user never presses Save. `outbox` is
  only populated by explicit Save actions.
- `OutputNaming.build` accepts an extension, preserving the original extension
  when saving an already-fitting file.

## [1.4.0] - 2026-12-20

### Added
- **YouTube / Shorts sources:** a dedicated **YouTube** place in the browser
  sidebar with **Link** and **Downloaded (N)** sub-tabs.
- Link parser for watch, youtu.be, Shorts, live, embed, v, m.youtube.com,
  music.youtube.com and youtube-nocookie.com links, including URLs embedded in
  pasted or dragged text; playlists reduce to the linked video.
- Metadata via yt-dlp: title, channel, duration, resolution, fps, codecs,
  estimated size, available video qualities and audio bitrates, plus a
  compression forecast (output resolution/bitrates/limit) from the same
  `CompressionPlanner` as real encoding.
- Separate audio language/track selection (for example English original,
  Spanish, Turkish); switching tracks updates the exact format selector, size
  forecast and cached-file lookup without refetching metadata. Distinct
  downloads get a language suffix in their filename.
- Persistent downloads library inside the YouTube tab: finished files live in
  one folder (`%APPDATA%\VideoCompressor\youtube\downloads`), shown with
  thumbnail, title, audio language, duration, size and resolution. Click to
  select, double-click or **Compress** to encode immediately, trash button to
  delete the cached download and manifest, **Downloads folder** button to open
  the directory.
- Duplicate-download protection: files are reused by video id + exact format
  signature (video and audio formats), and a running download blocks a second
  one, so the same link with the same parameters is never fetched twice.
- Fixed bottom action bar in the YouTube tab: Download and prepare → live
  progress (percent, bytes, speed, ETA, Cancel) → prominent green “File
  downloaded and selected for compression” bar. Fixes the clipped green status
  and cramped layout of the first implementation.
- Global **Ctrl+V** paste of YouTube links anywhere in the window; the local
  `packages/desktop_drop` fork now also forwards dragged text/URLs on Windows
  through `CF_UNICODETEXT`.
- yt-dlp integration with retries, socket timeouts and extraction fallbacks
  (default, android/ios, tv/web_safari, web_embedded/web); optional
  `youtubeCookiesFile` is passed as `--cookies` on every attempt.
- Official `yt-dlp.exe` (2026.12.12) is fetched by `tools/fetch_ytdlp.ps1`
  only from github.com/yt-dlp/yt-dlp releases with SHA-256 verification against
  the release's `SHA2-256SUMS`, cached in gitignored `tools/bin/` and bundled
  next to `VideoCompressor.exe` by the Windows build script. New config fields:
  `ytDlpPath` (default `yt-dlp`) and `youtubeCookiesFile` (default empty).

### Changed
- `CompressionService` accepts the known source audio bitrate hint (used for
  Matroska/Opus downloads where ffprobe reports no per-stream bitrate), so the
  actual encode plan matches the forecast (e.g. 131 kbps audio instead of the
  192 kbps fallback).
- The YouTube source box has a local **Source ceiling** dropdown: by default
  "Same as top" follows the main Ceiling setting (and reacts to its changes);
  choosing another ceiling affects only YouTube source selection and never
  writes to the main setting.
- Result screen: the blue button is now simply **Copy file** (and Enter copies
  too); it no longer opens Discord, and the duplicate white copy button was
  removed. Trivial helper captions were trimmed from the YouTube tab.
- Portable Windows release grows to ~55 MB because yt-dlp is bundled.

## [1.3.1] - 2026-12-20

### Added
- Small **⏮ / ⏭** icon buttons next to the time in the editor toolbar jump the
  playhead to the start/end of the selected segment, styled separately from
  "Start here" / "End here" so setting bounds and navigating the segment are
  not confused.

### Fixed
- Timeline wheel zoom no longer jitters or desynchronizes the playhead and
  segment handles from the ruler/thumbnails: zoom + scroll offset are now
  committed atomically (two-phase post-frame scroll jump removed), the ruler
  paints only the visible time range, and when the cursor is near the playhead
  zoom anchors on the playhead (up to 1000 px/s / ~1 s window) so repeated
  wheel steps can zoom deeply around it without drifting away.
- Thumbnail filmstrip stays populated while zooming quickly: nested
  power-of-two tile grid reuses coarser tiles at finer zoom levels, exact tiles
  show immediately from a synchronous cache, new tile requests are debounced,
  and a nearest cached thumbnail is shown as a temporary stand-in instead of
  flashing dark placeholders.
- "Show in folder" on the result screen now selects the output file in
  Explorer even when the path contains spaces (it used to open Documents because
  Dart quoted the whole `/select,<path>` argument).
- Preview volume is awaited and applied before playback starts (both when
  opening the file and on Play), so playback cannot briefly start at the
  player's 100% default above the volume shown on the slider.

## [1.3.0] - 2026-12-20

### Added
- Preview volume slider in the edit timeline toolbar (0–100%, **10% by
  default** so previews are not painfully loud), persisted between launches
  as `previewVolume` in `config.json`; existing config values are preserved.
- Editor keyboard shortcuts: **Space** toggles playback, **Left/Right arrows**
  and **,** / **.** step one frame back/forward (works in the Russian layout;
  held punctuation keys repeat).
- Crop viewport zoom: mouse wheel over the preview frame zooms 1×–8× around
  the cursor (trackpad pinch works too); pan with middle/right mouse drag or
  left-drag outside the crop rectangle; zoom badge, percentage in the crop
  panel and "Reset view". Crop move/resize account for the zoom, playback
  shares the zoomed viewport, and paused preview frames are now extracted up
  to source resolution (capped at 1920 px wide) for sharper zoomed views.

### Fixed
- Live editor playback now pauses automatically when the window is hidden to
  the tray (close button, Escape outside the editor, or the global hotkey),
  including a guard against a late `play()` acknowledgement starting audio
  again in the background.

## [1.2.0] - 2026-12-20

### Added
- Mouse wheel zoom on the edit timeline, anchored under the cursor
  (trackpad pinch supported; Shift+wheel and horizontal wheel/scrollbar pan).
  A zoomed-in timeline auto-follows the playhead during playback.
- Real streaming playback with sound in edit mode via libmpv (`media_kit`):
  hardware-accelerated decoding, player-clock-driven playhead, pause/seek
  resume from the playhead, and scrubbing on the timeline pauses playback
  and restores the exact FFmpeg frame preview.
- Higher sync tolerance during live playback (0.45 s) vs paused frame sync
  (0.06 s), with distinct "Starting playback…", "Buffering…" and
  "Syncing playback…" messages instead of a permanent "Syncing frame…".
- Future Android/network-source groundwork: the playback engine is abstracted
  through `media_kit` (supports Android and remote URLs).

### Changed
- Silent frame-by-frame playback (one FFmpeg process per frame) was replaced
  by streaming playback; FFmpeg is now used only for paused preview frames
  and timeline thumbnails.
- Windows distribution now bundles `libmpv-2.dll` and ANGLE DLLs
  (release zip is ~32 MB).

## [1.1.0] - 2026-12-20

### Added
- Edit mode before compression (button **Edit** next to Compress): separate
  screen with "Back to compress", per-file session-only edits and reset
  current/all edits.
- Trim timeline with asynchronous FFmpeg thumbnails, zoom/pan, draggable
  selection handles, "Start here"/"End here", click/drag ruler playhead and
  silent frame playback.
- Preview at the playhead with explicit sync status (dimmed frame + spinner
  while the requested frame is loading, green check when it matches the
  playhead).
- Crop rectangle over the full source frame with drag/resize, aspect presets
  (Original, Free, 16:9, 9:16, 4:3, 1:1, 21:9) and reset.
- `VideoEdit` model, FFmpeg frame extraction service (`media_frames.dart`),
  `-ss`/`-t` + `crop` + `scale` filters in the encode pipeline, trimmed
  duration in the bitrate budget and cropped dimensions in resolution tiers.
- Edited files are always re-encoded even when the original already fits the
  size limit; plan summary shows segment duration and cropped resolution.

## [1.0.4] - 2026-12-20

### Added
- File browser toolbar button **"Open in system file manager"** (folder icon
  next to copy path): opens the current browser folder in Explorer / Finder /
  the OS file manager without changing the browser's current folder. Disabled
  in the Windows drives overview where no single directory is open.

## [1.0.3] - 2026-12-20

### Added
- Startup FFmpeg availability check: when FFmpeg or ffprobe is not found, a
  slim ribbon under the header says "FFmpeg not found — previews and
  compression are unavailable" with "How to set up" and "Check again" buttons.
- "How to set up" dialog with short steps, current `config.json` path, the
  exact missing-tool error, and buttons "Download FFmpeg", "Show config.json"
  and "Check again". Re-checking reloads `ffmpegPath`/`ffprobePath` from disk
  and restores previews and compression without restarting the app.

### Changed
- Fresh-install defaults: **20 MB** limit, **720p** resolution ceiling and
  **"Same as source"** audio quality (capped at 320 kbps). Existing values in
  `config.json` are preserved; configs without `audioMode` default to `source`.

## [1.0.2] - 2026-12-20

### Added
- Audio quality control: **Audio** dropdown in the settings bar with `Auto`,
  fixed `64 / 96 / 128 / 160 / 192 / 256 kbps` and `Same as source`
  (`min(source audio bitrate, 320 kbps)`). Persisted as `audioMode`
  (`auto` / `bitrate` / `source`) and `audioKbps` in `config.json`.
- Spacious plan summary: size, duration, resolution, video and audio are
  separate labelled blocks that wrap when needed; the **AUDIO** block always
  shows the source bitrate (e.g. `48 of 128 kbps (source)`) and the split bar
  tooltip repeats it.
- Source audio bitrate detection via ffprobe (`sourceAudioKbps`).
- Fixed audio presets and Auto are capped to the source audio bitrate in all
  calculations: dropdown entries above the source are marked `(source X kbps)`,
  the control shows `256 → 128 kbps`, and a note under the plan explains the
  effective bitrate; the capped effective bitrate is used in the budget.
- Video/audio bitrate split bar under the selected file's plan with a warning
  when audio takes 33% or more of the total bitrate budget.
- Clear error when a fixed audio bitrate leaves no room for video under the
  selected size limit.
- Project versioning: `VERSION`, `CHANGELOG.md`, `lib/version.dart`,
  `tools/bump_version.ps1`; the footer shows the current version; the Windows
  build script validates `VERSION` against `pubspec.yaml`.

### Changed
- Audio in the 10-minute animated short test (`THE_STARS_ARE_FALLING...`):
  measured trade-offs are documented in the README (Auto 48 kbps vs fixed
  96/128 kbps, and 25 MB limit with 128 kbps audio).

## [1.0.1] - 2026-12-20

Baseline before versioning: Russian/English UI with automatic system language
detection, favourites and last-opened folder history, frameless custom window
controls, height-based resolution ceiling for any aspect ratio, drag & drop,
copyable path, mouse/keyboard navigation buttons, preview thumbnails with
double-click opening the system player, full-width maximized layout, and a
two-pass passlog fix for FFmpeg builds that index the audio stream.
