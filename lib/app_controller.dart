import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'cancellation.dart';
import 'config_store.dart';
import 'desktop/clipboard_service.dart';
import 'desktop/hotkey_service.dart';
import 'desktop/system_actions.dart';
import 'ffmpeg.dart';
import 'file_activity.dart';
import 'file_scanner.dart';
import 'formatting.dart';
import 'l10n.dart';
import 'logger.dart';
import 'media_frames.dart';
import 'models.dart';
import 'platform/android_native.dart';
import 'thumbnails.dart';
import 'youtube.dart';

enum AppPhase { idle, waitingRender, encoding, result }

class _ProbeCacheEntry {
  _ProbeCacheEntry(this.stamp, this.media);
  final String stamp;
  final MediaInfo media;
}

/// All application state and the end-to-end pipeline:
/// pick newest export → optionally wait for the render to finish → FFmpeg
/// two-pass encode into a separate folder → put result on clipboard.
class AppController extends ChangeNotifier {
  AppController({required this.paths, required this.log});

  final AppPaths paths;
  final Clip8Log log;

  // Window integration hooks, injected from main.dart.
  Future<void> Function()? showWindow;
  Future<void> Function()? hideWindow;
  Future<bool> Function()? isWindowVisible;

  late AppConfig config;
  ConfigStore? _configStore;
  ClipboardService? _clipboardService;
  SystemActions? _systemActions;

  /// Lazy FFmpeg preview cache for the embedded file browser.
  late final ThumbnailService thumbnails;
  FrameService? _frameService;

  /// Session-only per-file edits (trim range + crop), keyed by normalized
  /// absolute path. Never persisted to config.json.
  final Map<String, VideoEdit> _edits = {};

  /// Incremented when the embedded file browser should jump back to the
  /// current start folder (last opened folder, or fallback) — startup, hotkey
  /// show, "Ещё файл", result dismissal.
  int browserNavigateToken = 0;

  // Incremented whenever the window is hidden to the tray. The editor listens
  // to this so live playback stops when the window disappears.
  int windowHiddenEpoch = 0;

  // ---- Hotkey / notices -------------------------------------------------
  bool hotkeyRegistered = false;
  bool hotkeyFallbackUsed = false;
  bool hotkeyRegistrationPending = false;
  HotkeyRegistrationStatus hotkeyRegistrationStatus = HotkeyRegistrationStatus.failed;
  String activeHotkeySpec = kDefaultHotkey;
  String? configWarning;
  String? configSaveError;

  // ---- FFmpeg availability (startup check + in-app setup help) -------------
  bool ffmpegAvailable = true;
  String? ffmpegError;

  // ---- Android storage access (full device browser only) -------------------
  bool storageAccessGranted = true;
  bool storageAccessRequesting = false;

  // ---- yt-dlp / YouTube sources -------------------------------------------
  bool ytDlpAvailable = false;
  String? ytDlpPathResolved;
  String? ytDlpError;
  YtDlpService? _ytDlpService;
  int youtubeNavigateToken = 0;
  String youtubeInput = '';
  YouTubeInfo? youtubeInfo;
  List<YouTubeLibraryItem> youtubeLibrary = const [];

  /// Session-only download range inputs (never persisted). Empty fields mean
  /// download the whole video; new metadata inspection clears them.
  String youtubeRangeStartText = '';
  String youtubeRangeEndText = '';
  String? youtubeRangeError;
  int youtubeRangeResetToken = 0;

  /// Remembers the edit that existed before an automatic trim was applied when
  /// a cached full/wider YouTube source is reused for a requested range, so
  /// clearing the range restores the user's own edit instead of keeping it.
  final Map<String, VideoEdit?> _youtubeRangeTrimOriginal = {};

  /// Local source-quality ceiling override from the YouTube panel. `null`
  /// follows the main Ceiling setting (and changing it here never changes the
  /// main setting).
  int? youtubeQualityOverride;
  int get youtubeEffectiveCeiling => youtubeQualityOverride ?? config.maxHeight;
  bool youtubeLoading = false;
  String? youtubeStatus;
  String? youtubeError;
  String? youtubeDownloadedPath;
  bool youtubeDownloading = false;
  double? youtubeDownloadFraction;
  int youtubeDownloadedBytes = 0;
  int youtubeDownloadTotalBytes = 0;
  bool youtubeDownloadEstimated = false;
  String youtubeDownloadSpeed = '';
  String youtubeDownloadEta = '';
  bool youtubeDownloadMerging = false;
  String? youtubeDownloadError;
  YouTubeDownloadTask? _youtubeDownloadTask;
  final Map<String, int> _youtubeAudioHints = {};
  int _youtubeInspectGeneration = 0;
  int _youtubeDownloadGeneration = 0;

  /// Injected from main.dart. The callback receives the key-down handler that
  /// main wires to the show/hide toggle.
  Future<HotkeyRegistrationStatus> Function(
    String spec,
    void Function() onPressed, {
    bool forcePrompt,
  })? hotkeyRegisterer;
  Future<void> Function()? hotkeyUnregisterer;
  Future<void> Function()? hotkeySuspender;

  // ---- Folder scan / selection -----------------------------------------
  List<VideoFile> files = [];
  int totalVideos = 0;
  String? filesError;
  bool filesFolderMissing = false;
  bool isScanning = false;
  String? newestFolderPath;
  String? selectedPath;
  VideoFile? selectedFile;

  int _scanGeneration = 0;
  int _detailsGeneration = 0;
  final Map<String, _ProbeCacheEntry> _probeCache = {};
  final Map<String, double?> _audioPeakCache = {};

  // ---- Details / plan for the selected file -----------------------------
  bool detailsLoading = false;
  MediaInfo? selectedMedia;
  CompressionPlan? selectedPlan;
  String? detailsError;

  // ---- Idle "is the file still being written?" monitor -------------------
  Timer? _idleMonitor;
  String? _monitorPath;
  int? _monitorSize;
  DateTime? _monitorModified;
  int _monitorStableTicks = 0;
  bool selectedIsWriting = false;

  // ---- Pipeline state ----------------------------------------------------
  AppPhase phase = AppPhase.idle;
  String? activeInputPath;
  WaitStatus? waitStatus;
  EncodeProgress? progress;
  CompressionResult? result;
  String? actionError;
  String? idleInfoMessage;
  bool cancelling = false;
  CancelToken? _cancelToken;

  // ---- Result / Discord state --------------------------------------------
  bool copyingResult = false;
  bool copyingSource = false;
  bool clipboardHasResult = false;
  String? clipboardError;
  bool openingDiscord = false;
  bool discordOpenFailed = false;
  String? revealError;
  bool resultSaved = false;
  bool savingResult = false;
  String? resultSaveError;
  String? resultSavedLocation;

  /// Per-session folder under the system temp directory for compressed
  /// results. Nothing is written to the user's outbox until they press Save.
  Directory? _tempResultDir;

  // ---- Init ---------------------------------------------------------------
  Future<void> init() async {
    _configStore = ConfigStore(paths);
    final loaded = _configStore!.loadOrCreate();
    config = loaded.config;
    configWarning = loaded.warning;
    if (loaded.warning != null) log.error('config', loaded.warning);
    if (Platform.isAndroid) {
      storageAccessGranted = await AndroidNative.hasAllFilesAccess();
      if (storageAccessGranted) {
        try {
          await Directory(config.outputFolder).create(recursive: true);
        } catch (_) {}
      }
    }
    _clipboardService = ClipboardService(log: log);
    _systemActions = SystemActions(log: log);
    _detectFfmpeg();
    _detectYtDlp();
    _ytDlpService = YtDlpService(log: log);
    refreshYouTubeLibrary();
    _frameService = FrameService(log: log);
    thumbnails = ThumbnailService(
      cacheDir: Directory(p.join(paths.configDir.path, 'thumbnails')),
      log: log,
    );
    _cleanupOldTempResults();
    if (Platform.isAndroid) {
      files = [];
      totalVideos = 0;
      isScanning = false;
      selectedPath = null;
      selectedFile = null;
    } else {
      await refreshFiles(selectNewest: true, folder: resolveInitialFolder(config));
    }
  }

  void _cleanupOldTempResults() {
    try {
      final root = Directory(p.join(AppRuntimePaths.tempPath, 'VideoCompressor', 'results'));
      if (root.existsSync()) root.deleteSync(recursive: true);
    } catch (error) {
      log.error('temp results cleanup failed', error);
    }
  }

  Directory? _ensureResultTempDir() {
    final existing = _tempResultDir;
    if (existing != null) {
      try {
        if (!existing.existsSync()) existing.createSync(recursive: true);
        return existing;
      } catch (_) {
        _tempResultDir = null;
      }
    }
    try {
      final root = Directory(p.join(AppRuntimePaths.tempPath, 'VideoCompressor', 'results'));
      final session = Directory(
        p.join(root.path, 'session_${DateTime.now().microsecondsSinceEpoch}'),
      )..createSync(recursive: true);
      _tempResultDir = session;
      return session;
    } catch (error) {
      log.error('temp results dir failed', error);
      return null;
    }
  }

  /// Asks for Android full-storage access (the system "All files access"
  /// screen). Single-file picking, YouTube downloads and saving results work
  /// without it; it only unlocks the built-in device file browser.
  Future<bool> requestStorageAccess() async {
    if (!Platform.isAndroid) return true;
    if (storageAccessGranted) return true;
    if (storageAccessRequesting) return false;
    storageAccessRequesting = true;
    notifyListeners();
    try {
      final granted = await AndroidNative.requestAllFilesAccess();
      storageAccessGranted = granted;
      if (granted) {
        try {
          await Directory(config.outputFolder).create(recursive: true);
        } catch (_) {}
      }
      log.info('storage access: ${granted ? 'granted' : 'not granted'}');
      return granted;
    } catch (error) {
      log.error('storage access request failed', error);
      return false;
    } finally {
      storageAccessRequesting = false;
      notifyListeners();
    }
  }

  /// Re-checks permission after returning to the app (e.g. user changed it
  /// in system settings manually).
  Future<void> refreshStorageAccess() async {
    if (!Platform.isAndroid) return;
    try {
      final granted = await AndroidNative.hasAllFilesAccess();
      if (granted == storageAccessGranted) return;
      storageAccessGranted = granted;
      if (granted) {
        try {
          await Directory(config.outputFolder).create(recursive: true);
        } catch (_) {}
      }
      notifyListeners();
    } catch (_) {}
  }

  void _detectFfmpeg() {
    try {
      FfmpegLocator.resolve(config);
      ffmpegAvailable = true;
      ffmpegError = null;
    } on Clip8Exception catch (error) {
      ffmpegAvailable = false;
      ffmpegError = error.message;
    } catch (error) {
      ffmpegAvailable = false;
      ffmpegError = S.unexpectedError(error);
    }
  }

  void _detectYtDlp() {
    if (Platform.isAndroid) {
      // In-process youtubedl-android backend (works without storage access).
      ytDlpAvailable = true;
      ytDlpPathResolved = kAndroidYtDlpSentinel;
      ytDlpError = null;
      return;
    }
    final found = YtDlpLocator.find(config);
    if (found != null) {
      ytDlpAvailable = true;
      ytDlpPathResolved = found;
      ytDlpError = null;
    } else {
      ytDlpAvailable = false;
      ytDlpPathResolved = null;
      ytDlpError = S.ytDlpNotFoundError;
    }
  }

  /// Re-checks yt-dlp (after the user installed it or edited config.json).
  Future<void> recheckYtDlp() async {
    if (isBusy) return;
    try {
      final loaded = _configStore!.loadOrCreate();
      config = loaded.config;
      configWarning = loaded.warning;
      if (loaded.warning != null) log.error('config', loaded.warning);
    } catch (error) {
      log.error('config reload failed', error);
    }
    _detectFfmpeg();
    _detectYtDlp();
    log.info('yt-dlp recheck: ${ytDlpAvailable ? ytDlpPathResolved : ytDlpError}');
    notifyListeners();
  }

  Future<void> openYtDlpDownload() async {
    try {
      await _systemActions!.openUrl('https://github.com/yt-dlp/yt-dlp/releases/latest');
    } catch (error) {
      log.error('open yt-dlp download page failed', error);
    }
  }

  Future<void> openYouTubePage() async {
    final url = youtubeInfo?.webpageUrl;
    if (url == null || url.isEmpty) return;
    try {
      await _systemActions!.openUrl(url);
    } catch (error) {
      log.error('open YouTube page failed', error);
    }
  }

  /// Re-reads the one downloads folder shown in the YouTube tab.
  void refreshYouTubeLibrary() {
    youtubeLibrary = _ytDlpService?.listLibrary(paths.configDir) ?? const <YouTubeLibraryItem>[];
  }

  /// Updates the session-only range fields and re-applies them to the current
  /// video metadata (prediction, cached-download lookup, download button).
  void setYouTubeRangeInputs(String startText, String endText) {
    if (youtubeLoading || youtubeDownloading) return;
    if (youtubeRangeStartText == startText && youtubeRangeEndText == endText) return;
    youtubeRangeStartText = startText;
    youtubeRangeEndText = endText;
    _applyYouTubeRange();
  }

  void _applyYouTubeRange() {
    final info = youtubeInfo;
    if (info == null) {
      youtubeRangeError = null;
      notifyListeners();
      return;
    }
    final resolved = resolveYouTubeRange(
      durationSeconds: info.durationSeconds,
      startText: youtubeRangeStartText,
      endText: youtubeRangeEndText,
    );
    if (!resolved.isValid) {
      youtubeRangeError = switch (resolved.error) {
        YouTubeRangeError.invalidTime => S.youtubeRangeInvalidTime,
        YouTubeRangeError.order => S.youtubeRangeEndBeforeStart,
        YouTubeRangeError.bounds => S.youtubeRangeOutOfBounds,
        YouTubeRangeError.none => null,
      };
      notifyListeners();
      return;
    }
    youtubeRangeError = null;
    final updated = info.withRange(resolved.range);
    if (updated.rangeStart != info.rangeStart || updated.rangeEnd != info.rangeEnd) {
      final previousDownloaded = youtubeDownloadedPath;
      youtubeInfo = updated;
      youtubeDownloadError = null;
      final item = _ytDlpService!.findCompatibleDownload(paths.configDir, updated);
      youtubeDownloadedPath = item?.filePath;
      if (item != null) {
        final kbps = item.audioKbps ?? updated.audioKbps;
        if (kbps != null && kbps > 0) {
          _youtubeAudioHints[p.normalize(item.filePath)] = kbps;
        }
        final selectedThis = selectedPath != null &&
            p.equals(p.normalize(selectedPath!), p.normalize(item.filePath));
        if (selectedThis) {
          if (updated.hasRange) {
            _applyYouTubeRangeTrim(updated, item);
          } else {
            _clearYouTubeRangeTrim(item.filePath);
          }
        }
      } else if (previousDownloaded != null &&
          selectedPath != null &&
          p.equals(p.normalize(selectedPath!), p.normalize(previousDownloaded))) {
        _clearYouTubeRangeTrim(selectedPath!);
        unawaited(_selectPathInternal(null));
      }
      refreshYouTubeLibrary();
      final range = updated.range;
      log.info(
        'youtube range: ${range == null ? 'full' : '${formatYouTubeRangeLabel(range)} (${range.duration.toStringAsFixed(3)}s)'} '
        'cached=${item?.filePath ?? 'none'}',
      );
    }
    notifyListeners();
  }

  /// Looks up a downloaded file compatible with [info] (same video id,
  /// containing the requested range, quality not worse) and records its audio
  /// bitrate hint. Returns the matching library item, if any.
  YouTubeLibraryItem? _findCompatibleYouTubeDownload(YouTubeInfo info) {
    final item = _ytDlpService!.findCompatibleDownload(paths.configDir, info);
    if (item != null) {
      final kbps = item.audioKbps ?? info.audioKbps;
      if (kbps != null && kbps > 0) {
        _youtubeAudioHints[p.normalize(item.filePath)] = kbps;
      }
    }
    return item;
  }

  Future<void> openYouTubeLibraryFolder() async {
    try {
      final dir = _ytDlpService!.libraryPath(paths.configDir);
      Directory(dir).createSync(recursive: true);
      await _systemActions!.openFolder(dir);
    } catch (error) {
      log.error('open YouTube downloads folder failed', error);
    }
  }

  /// Local YouTube source ceiling. `null` follows the top Ceiling setting on
  /// every use; an explicit value overrides it only for YouTube sources and
  /// never writes to `config.maxHeight`.
  Future<void> setYouTubeQualityCeiling(int? outputCeiling) async {
    if (isBusy || youtubeLoading || youtubeDownloading) return;
    final normalized = outputCeiling?.clamp(240, 2160).toInt();
    if (normalized == youtubeQualityOverride) return;
    youtubeQualityOverride = normalized;
    final info = youtubeInfo;
    if (info == null || info.formats.isEmpty) {
      notifyListeners();
      return;
    }
    final effective = youtubeEffectiveCeiling;
    final updated = info.withOutputCeiling(effective);
    if (updated.sourceSelector == info.sourceSelector) {
      notifyListeners();
      return;
    }
    final oldPath = youtubeDownloadedPath;
    final wasSelected = oldPath != null &&
        selectedPath != null &&
        p.equals(p.normalize(selectedPath!), p.normalize(oldPath));
    youtubeInfo = updated;
    youtubeError = null;
    youtubeDownloadError = null;
    final cachedItem = _findCompatibleYouTubeDownload(updated);
    final cached = cachedItem?.filePath;
    youtubeDownloadedPath = cached;
    if (cached != null) {
      refreshYouTubeLibrary();
      notifyListeners();
      await selectYouTubeDownload();
    } else {
      if (wasSelected) await _selectPathInternal(null);
      refreshYouTubeLibrary();
      notifyListeners();
    }
    log.info(
      'youtube source ceiling: local=${normalized ?? 'follow-main'} '
      'output=$effective sourceCap=${sourceHeightCap(effective)} '
      'format=${updated.sourceSelector} ${updated.sourceWidth}x${updated.sourceHeight}',
    );
  }

  /// When the local source ceiling follows the main one, keep the inspected
  /// YouTube metadata in sync with changes to the top Ceiling setting.
  void _syncYouTubeSourceWithMainCeiling() {
    if (youtubeQualityOverride != null) return;
    final info = youtubeInfo;
    if (info == null || info.formats.isEmpty || youtubeLoading || youtubeDownloading) return;
    if (youtubeDownloadedSelected) return;
    final updated = info.withOutputCeiling(config.maxHeight);
    if (updated.sourceSelector == info.sourceSelector) return;
    youtubeInfo = updated;
    youtubeError = null;
    youtubeDownloadError = null;
    final cached = _findCompatibleYouTubeDownload(updated)?.filePath;
    youtubeDownloadedPath = cached;
    refreshYouTubeLibrary();
    log.info(
      'youtube source follows main ceiling: ${config.maxHeight} -> '
      'sourceCap=${sourceHeightCap(config.maxHeight)} (${updated.sourceSelector} '
      '${updated.sourceWidth}x${updated.sourceHeight})',
    );
  }

  /// Switches the audio track/language of the current YouTube source without
  /// re-fetching metadata. Reuses an already downloaded file for that exact
  /// track if one exists.
  Future<void> selectYouTubeAudioTrack(YouTubeAudioTrack track) async {
    final info = youtubeInfo;
    if (info == null || isBusy || youtubeLoading || youtubeDownloading) return;
    final updated = info.withAudioTrack(track);
    if (updated.sourceSelector == info.sourceSelector) return;
    final oldPath = youtubeDownloadedPath;
    final wasSelected = oldPath != null &&
        selectedPath != null &&
        p.equals(p.normalize(selectedPath!), p.normalize(oldPath));
    youtubeInfo = updated;
    youtubeError = null;
    youtubeDownloadError = null;
    final cachedItem = _findCompatibleYouTubeDownload(updated);
    final cached = cachedItem?.filePath;
    youtubeDownloadedPath = cached;
    if (cached != null) {
      refreshYouTubeLibrary();
      notifyListeners();
      await selectYouTubeDownload();
    } else {
      if (wasSelected) {
        await _selectPathInternal(null);
      }
      refreshYouTubeLibrary();
      notifyListeners();
    }
    log.info(
      'youtube audio track selected: ${updated.id} "${updated.selectedAudioLabel}" '
      '(${updated.sourceSelector})',
    );
  }

  /// Selects a previously downloaded YouTube file for the normal plan/actions.
  Future<void> useYouTubeLibraryItem(YouTubeLibraryItem item) async {
    if (isBusy) return;
    if (!File(item.filePath).existsSync()) {
      refreshYouTubeLibrary();
      notifyListeners();
      return;
    }
    if (phase == AppPhase.result) _leaveResultStateForSelection();
    _clearYouTubeRangeTrim(item.filePath);
    youtubeRangeStartText = '';
    youtubeRangeEndText = '';
    youtubeRangeError = null;
    youtubeRangeResetToken++;
    youtubeInput = item.id.isNotEmpty ? canonicalYouTubeUrl(item.id) : item.filePath;
    youtubeLoading = false;
    youtubeStatus = null;
    youtubeError = null;
    youtubeDownloadError = null;
    youtubeDownloading = false;
    youtubeDownloadMerging = false;
    youtubeDownloadedPath = item.filePath;
    youtubeInfo = item.toInfo(heightCap: sourceHeightCap(youtubeEffectiveCeiling));
    if ((item.audioKbps ?? 0) > 0) {
      _youtubeAudioHints[p.normalize(item.filePath)] = item.audioKbps!;
    }
    notifyListeners();
    await selectFile(item.filePath, ready: true);
  }

  /// One-click "compress now" from a downloaded library entry.
  Future<void> compressYouTubeLibraryItem(YouTubeLibraryItem item) async {
    if (isBusy) return;
    await useYouTubeLibraryItem(item);
    if (isBusy || phase != AppPhase.idle) return;
    final selected = selectedPath;
    if (selected == null || !p.equals(p.normalize(selected), p.normalize(item.filePath))) return;
    await compressSelected();
  }

  /// Deletes a cached download and its manifest (never originals/outbox).
  Future<void> deleteYouTubeLibraryItem(YouTubeLibraryItem item) async {
    if (isBusy) return;
    final target = p.normalize(item.filePath);
    _youtubeRangeTrimOriginal.remove(_editKey(target));
    final wasSelected = selectedPath != null &&
        p.equals(p.normalize(selectedPath!), target);
    if (wasSelected) {
      await _selectPathInternal(null);
    }
    _ytDlpService!.deleteItem(paths.configDir, item);
    _youtubeAudioHints.remove(target);
    _probeCache.remove(target);
    if (youtubeDownloadedPath != null &&
        p.equals(p.normalize(youtubeDownloadedPath!), target)) {
      youtubeDownloadedPath = null;
    }
    refreshYouTubeLibrary();
    log.info('youtube library item deleted: $target');
    notifyListeners();
  }

  CompressionPlan? get youtubePredictedPlan {
    final info = youtubeInfo;
    if (info == null || info.effectiveDurationSeconds <= 0.05 || !info.hasVideo) return null;
    try {
      return CompressionPlanner.create(
        info.toPredictedMedia(),
        config.targetMB,
        preferredAudioKbps: config.audioKbps,
        audioMode: config.audioMode,
        maxHeight: config.maxHeight,
      );
    } catch (_) {
      return null;
    }
  }

  bool get youtubeDownloadedSelected =>
      youtubeDownloadedPath != null &&
      selectedPath != null &&
      p.equals(p.normalize(selectedPath!), p.normalize(youtubeDownloadedPath!));

  /// Handles a pasted/dropped link from anywhere in the window. Returns false
  /// when the text does not look like a YouTube link.
  Future<bool> openYouTubeLink(String rawText) async {
    final text = rawText.trim();
    if (text.isEmpty) return false;
    final id = extractYouTubeVideoId(text);
    if (id == null && !looksLikeYouTubeText(text)) return false;
    if (isBusy) return false;
    if (phase == AppPhase.result) {
      _leaveResultStateForSelection();
    }
    youtubeNavigateToken++;
    youtubeInput = id == null ? text : canonicalYouTubeUrl(id);
    notifyListeners();
    unawaited(inspectYouTube(youtubeInput));
    return true;
  }

  /// Fetches metadata for a YouTube/Shorts link and selects a cached download
  /// when it already exists.
  Future<void> inspectYouTube(String rawInput) async {
    if (isBusy) return;
    final gen = ++_youtubeInspectGeneration;
    final text = rawInput.trim();
    final videoId = extractYouTubeVideoId(text);
    // A new inspection supersedes an in-flight download.
    if (youtubeDownloading) {
      _youtubeDownloadTask?.cancel();
      _youtubeDownloadTask = null;
      _youtubeDownloadGeneration++;
      youtubeDownloading = false;
      youtubeDownloadMerging = false;
    }
    // A new inspection always starts as the full video with empty time fields
    // (range inputs are session-only and never remembered across links).
    youtubeRangeStartText = '';
    youtubeRangeEndText = '';
    youtubeRangeError = null;
    youtubeRangeResetToken++;
    youtubeInput = videoId == null ? text : canonicalYouTubeUrl(videoId);
    youtubeInfo = null;
    youtubeDownloadedPath = null;
    youtubeDownloadError = null;
    youtubeError = null;
    youtubeStatus = null;
    youtubeDownloadFraction = null;
    youtubeDownloadedBytes = 0;
    youtubeDownloadTotalBytes = 0;
    youtubeDownloadSpeed = '';
    youtubeDownloadEta = '';
    if (videoId == null) {
      if (looksLikeYouTubeText(text)) {
        youtubeError = S.youtubeInvalidLink;
      } else {
        youtubeError = S.youtubeInvalidLink;
      }
      youtubeLoading = false;
      notifyListeners();
      return;
    }
    youtubeLoading = true;
    youtubeStatus = S.youtubeLoadingInfo;
    notifyListeners();
    try {
      final info = await _ytDlpService!.fetchInfo(
        config: config,
        urlOrText: youtubeInput,
        outputMaxHeight: youtubeEffectiveCeiling,
        onStatus: (status) {
          if (gen == _youtubeInspectGeneration) {
            youtubeStatus = status;
            notifyListeners();
          }
        },
      );
      if (gen != _youtubeInspectGeneration || isBusy) return;
      youtubeInfo = info;
      youtubeError = null;
      youtubeStatus = null;
      youtubeLoading = false;
      // A YouTube source replaces the local selection until a downloaded file
      // is chosen automatically below (or selected from the YouTube tab).
      if (selectedPath != null || selectedFile != null) {
        await _selectPathInternal(null);
      }
      if (gen != _youtubeInspectGeneration) return;
      final cachedItem = _ytDlpService!.findCompatibleDownload(paths.configDir, info);
      final cached = cachedItem?.filePath;
      youtubeDownloadedPath = cached;
      if (cached != null) {
        final kbps = cachedItem!.audioKbps ?? info.audioKbps;
        if (kbps != null && kbps > 0) {
          _youtubeAudioHints[p.normalize(cached)] = kbps;
        }
      }
      refreshYouTubeLibrary();
      notifyListeners();
      if (cached != null) {
        await selectYouTubeDownload();
      }
    } on Clip8Exception catch (error) {
      if (gen != _youtubeInspectGeneration) return;
      youtubeError = error.message;
      youtubeLoading = false;
      youtubeStatus = null;
      notifyListeners();
    } catch (error) {
      if (gen != _youtubeInspectGeneration) return;
      log.error('youtube metadata failed', error);
      youtubeError = S.youtubeFetchFailed('$error');
      youtubeLoading = false;
      youtubeStatus = null;
      notifyListeners();
    }
  }

  Future<void> selectYouTubeDownload() async {
    final path = youtubeDownloadedPath;
    if (path == null || !File(path).existsSync()) {
      youtubeDownloadedPath = null;
      notifyListeners();
      return;
    }
    if (isBusy) return;
    if (phase == AppPhase.result) {
      _leaveResultStateForSelection();
    }
    final info = youtubeInfo;
    final matchingItem = info == null
        ? null
        : _ytDlpService?.findCompatibleDownload(paths.configDir, info);
    // Make sure an existing download is treated as ready even if the user
    // selects it from the YouTube tab instead of the file browser.
    await selectFile(path, ready: true);
    if (info != null && matchingItem != null && info.hasRange) {
      _applyYouTubeRangeTrim(info, matchingItem);
    } else {
      _clearYouTubeRangeTrim(path);
    }
  }

  void _clearYouTubeRangeTrim(String path) {
    final key = _editKey(path);
    if (!_youtubeRangeTrimOriginal.containsKey(key)) return;
    final original = _youtubeRangeTrimOriginal.remove(key);
    if (_edits.containsKey(key) || (original != null && !original.isDefault)) {
      setEdit(path, original ?? VideoEdit.empty);
    }
  }

  /// When a cached file containing the requested range is reused (for example
  /// a whole-video download or a wider segment), trim the selected source to
  /// the requested part so compression covers exactly that range.
  void _applyYouTubeRangeTrim(YouTubeInfo info, YouTubeLibraryItem item) {
    if (!info.hasRange) return;
    final path = selectedPath;
    final media = selectedMedia;
    if (path == null || media == null || media.durationSeconds <= 0.05) return;
    final candidateStart = item.rangeStart ?? 0.0;
    final fileDuration = media.durationSeconds;
    final relStart = (info.rangeStart! - candidateStart).clamp(0.0, fileDuration).toDouble();
    final relEnd = (info.rangeEnd! - candidateStart).clamp(0.0, fileDuration).toDouble();
    final needsTrim = relEnd - relStart >= 0.05 && (relStart > 0.05 || (fileDuration - relEnd) > 0.05);
    if (!needsTrim) {
      _clearYouTubeRangeTrim(path);
      return;
    }
    final key = _editKey(path);
    final original = _youtubeRangeTrimOriginal.putIfAbsent(key, () => editFor(path));
    final existing = original ?? VideoEdit.empty;
    setEdit(
      path,
      existing.copyWith(
        trimStart: relStart <= 0.005 ? 0 : relStart,
        trimEnd: relEnd >= fileDuration - 0.05 ? null : relEnd,
      ),
    );
    log.info(
      'youtube cached source trimmed to requested range: '
      '${formatYouTubeRangeLabel(YouTubeRange(start: info.rangeStart!, end: info.rangeEnd!))} '
      '-> file ${relStart.toStringAsFixed(3)}-${relEnd.toStringAsFixed(3)}s',
    );
  }

  Future<void> downloadYouTube() async {
    final info = youtubeInfo;
    if (info == null || youtubeLoading || youtubeDownloading || isBusy) return;
    if (youtubeRangeError != null) return;
    if (!ytDlpAvailable) {
      youtubeError = S.ytDlpNotFoundError;
      notifyListeners();
      return;
    }
    if (!ffmpegAvailable) {
      youtubeError = S.youtubeFfmpegRequired;
      notifyListeners();
      return;
    }
    // Same video id + compatible quality/audio covering the requested range
    // is never fetched twice: reuse the existing download and just select it.
    final existingItem = _findCompatibleYouTubeDownload(info);
    final existing = existingItem?.filePath;
    if (existing != null) {
      youtubeDownloadedPath = existing;
      youtubeDownloadError = null;
      refreshYouTubeLibrary();
      notifyListeners();
      await selectYouTubeDownload();
      return;
    }
    final gen = ++_youtubeDownloadGeneration;
    if (phase == AppPhase.result) _leaveResultStateForSelection();
    youtubeDownloadError = null;
    youtubeError = null;
    youtubeDownloading = true;
    youtubeDownloadMerging = false;
    youtubeDownloadFraction = 0;
    youtubeDownloadedBytes = 0;
    youtubeDownloadTotalBytes = info.effectiveEstimatedBytes ?? 0;
    youtubeDownloadEstimated = true;
    youtubeDownloadSpeed = '';
    youtubeDownloadEta = '';
    final task = YouTubeDownloadTask();
    _youtubeDownloadTask = task;
    notifyListeners();
    try {
      final path = await _ytDlpService!.download(
        config: config,
        info: info,
        configDir: paths.configDir,
        task: task,
        onProgress: (progress) {
          if (gen != _youtubeDownloadGeneration) return;
          youtubeDownloadFraction = progress.fraction;
          youtubeDownloadedBytes = progress.downloadedBytes;
          youtubeDownloadTotalBytes = progress.totalBytes;
          youtubeDownloadEstimated = progress.estimatedTotal;
          youtubeDownloadSpeed = progress.speedText;
          youtubeDownloadEta = progress.etaText;
          youtubeDownloadMerging = progress.stage == 'merging';
          notifyListeners();
        },
      );
      if (gen != _youtubeDownloadGeneration) return;
      _youtubeDownloadTask = null;
      youtubeDownloading = false;
      youtubeDownloadMerging = false;
      youtubeDownloadFraction = 1;
      youtubeDownloadedPath = path;
      youtubeDownloadError = null;
      _probeCache.remove(p.normalize(path));
      if ((info.audioKbps ?? 0) > 0) {
        _youtubeAudioHints[p.normalize(path)] = info.audioKbps!;
      }
      refreshYouTubeLibrary();
      notifyListeners();
      await selectFile(path, ready: true);
    } on Clip8Exception catch (error) {
      if (gen != _youtubeDownloadGeneration) return;
      _youtubeDownloadTask = null;
      youtubeDownloading = false;
      youtubeDownloadMerging = false;
      youtubeDownloadError = error.message;
      log.error('youtube download failed: ${error.message}');
      notifyListeners();
    } catch (error) {
      if (gen != _youtubeDownloadGeneration) return;
      _ytDlpDownloadTaskCleanup();
      youtubeDownloadError = S.youtubeDownloadFailed('$error');
      log.error('youtube download failed', error);
      notifyListeners();
    }
  }

  void _ytDlpDownloadTaskCleanup() {
    _youtubeDownloadTask = null;
    youtubeDownloading = false;
    youtubeDownloadMerging = false;
  }

  void clearYouTubeDownloadError() {
    if (youtubeDownloadError == null) return;
    youtubeDownloadError = null;
    notifyListeners();
  }

  void cancelYouTubeDownload() {
    if (!youtubeDownloading) return;
    _youtubeDownloadTask?.cancel();
  }

  /// Invalidates in-flight YouTube work (used on dispose and new inspections).
  void _cancelYouTubeWork() {
    _youtubeInspectGeneration++;
    _youtubeDownloadGeneration++;
    _youtubeDownloadTask?.cancel();
    _youtubeDownloadTask = null;
    youtubeDownloading = false;
    youtubeDownloadMerging = false;
  }

  /// Re-checks FFmpeg after the user edited PATH or config.json. Reloads
  /// ffmpegPath/ffprobePath from disk first so manual config edits apply
  /// without restarting the app.
  Future<void> recheckFfmpeg() async {
    if (phase != AppPhase.idle) return;
    try {
      final loaded = _configStore!.loadOrCreate();
      config = loaded.config;
      configWarning = loaded.warning;
      if (loaded.warning != null) log.error('config', loaded.warning);
    } catch (error) {
      log.error('config reload failed', error);
    }
    _detectFfmpeg();
    log.info('ffmpeg recheck: ${ffmpegAvailable ? 'found' : ffmpegError}');
    actionError = null;
    idleInfoMessage = null;
    _recomputePlan();
    notifyListeners();
    if (ffmpegAvailable) {
      await _loadDetails();
      notifyListeners();
    }
  }

  Future<void> showConfigFile() async {
    try {
      await _systemActions!.revealFile(paths.configFile.path);
    } catch (error) {
      log.error('reveal config failed', error);
      reportExternalError('${S.revealFailedPrefix}: $error');
    }
  }

  Future<void> openFfmpegDownload() async {
    try {
      await _systemActions!.openUrl('https://ffmpeg.org/download.html');
    } catch (error) {
      log.error('open ffmpeg download page failed', error);
    }
  }

  /// Folder the browser should open now: last successfully opened folder,
  /// then Videos → home → root/first drive.
  String get startFolder => resolveInitialFolder(config);

  Future<HotkeyRegistrationStatus> _registerHotkeySpec(
    String spec, {
    bool forcePrompt = false,
  }) async {
    final registerer = hotkeyRegisterer;
    if (registerer == null) return HotkeyRegistrationStatus.unavailable;
    try {
      return await registerer(spec, () {
        unawaited(handleShowRequest());
      }, forcePrompt: forcePrompt);
    } catch (error) {
      log.error('hotkey register failed ($spec)', error);
      return HotkeyRegistrationStatus.failed;
    }
  }

  /// Registers the currently configured hotkey (or Alt+Numpad7 if config has
  /// an invalid value). Also used by main.dart during startup.
  Future<void> resumeCurrentHotkey() async {
    final configured = config.hotkey;
    final valid = isValidHotkeySpec(configured);
    final effective = valid ? configured : kDefaultHotkey;
    hotkeyRegistrationPending = true;
    notifyListeners();
    final outcome = await _registerHotkeySpec(effective);
    activeHotkeySpec = effective;
    hotkeyRegistered = outcome == HotkeyRegistrationStatus.ok;
    hotkeyRegistrationStatus = outcome;
    hotkeyFallbackUsed = !valid;
    hotkeyRegistrationPending = false;
    log.info('hotkey: configured="$configured" effective="$effective" status=${outcome.name}');
    notifyListeners();
  }

  /// Temporarily releases the global hotkey while the recorder dialog is open,
  /// so pressing the current combination does not trigger show/hide.
  Future<void> suspendHotkey() async {
    final suspender = hotkeySuspender;
    if (suspender != null) {
      await suspender();
    } else {
      await hotkeyUnregisterer?.call();
    }
    hotkeyRegistered = false;
    log.info('hotkey: temporarily suspended for editing');
    notifyListeners();
  }

  /// Saves and registers a new global hotkey. Returns null on success or a
  /// user-facing error message if the combination could not be registered
  /// (the previous working hotkey is restored in that case).
  Future<String?> applyNewHotkey(String spec) async {
    final normalized = spec.trim();
    if (!isValidHotkeySpec(normalized)) {
      await resumeCurrentHotkey();
      return S.hotkeyUnsupportedShort;
    }

    final previousConfigured = config.hotkey;
    hotkeyRegistrationPending = true;
    notifyListeners();
    final outcome = await _registerHotkeySpec(normalized, forcePrompt: true);
    if (outcome == HotkeyRegistrationStatus.ok) {
      config.hotkey = normalized;
      await _saveConfig();
      activeHotkeySpec = normalized;
      hotkeyRegistered = true;
      hotkeyRegistrationStatus = outcome;
      hotkeyRegistrationPending = false;
      hotkeyFallbackUsed = false;
      log.info('hotkey: changed to "$normalized"');
      notifyListeners();
      return null;
    }

    final previousValid = isValidHotkeySpec(previousConfigured);
    final rollbackSpec = previousValid ? previousConfigured : kDefaultHotkey;
    final rollbackOutcome = await _registerHotkeySpec(rollbackSpec);
    activeHotkeySpec = rollbackSpec;
    hotkeyRegistered = rollbackOutcome == HotkeyRegistrationStatus.ok;
    hotkeyRegistrationStatus = rollbackOutcome;
    hotkeyRegistrationPending = false;
    hotkeyFallbackUsed = !previousValid;
    log.error('hotkey: could not register "$normalized" (${outcome.name}); '
        'rollback="$rollbackSpec" status=${rollbackOutcome.name}');
    notifyListeners();
    if (outcome == HotkeyRegistrationStatus.cancelled) {
      return S.hotkeyAssignCancelled(formatHotkey(normalized), formatHotkey(rollbackSpec));
    }
    return S.hotkeyAssignFailed(formatHotkey(normalized), formatHotkey(rollbackSpec));
  }

  String get hotkeyDisplay => formatHotkey(activeHotkeySpec);

  String? get systemNotice {
    final parts = <String>[];
    if (!Platform.isAndroid && !hotkeyRegistrationPending) {
      if (!hotkeyRegistered) {
        if (isWaylandSession && hotkeyRegistrationStatus == HotkeyRegistrationStatus.cancelled) {
          parts.add(S.hotkeyPermissionDenied(formatHotkey(activeHotkeySpec)));
        } else if (isWaylandSession) {
          parts.add(S.hotkeyWaylandUnavailable(formatHotkey(activeHotkeySpec)));
        } else {
          parts.add(S.hotkeyNotRegistered(formatHotkey(activeHotkeySpec)));
        }
      } else if (hotkeyFallbackUsed) {
        parts.add(S.hotkeyConfigNotRecognized(formatHotkey(activeHotkeySpec)));
      }
    }
    if (configWarning != null) parts.add(configWarning!);
    if (configSaveError != null) parts.add(S.settingsNotSaved(configSaveError!));
    return parts.isEmpty ? null : parts.join(' ');
  }

  // ---- Convenience getters for UI ----------------------------------------
  double get targetMB => config.targetMB;
  int get limitBytes => CompressionPlanner.limitBytes(config.targetMB);
  bool get isBusy => phase == AppPhase.waitingRender || phase == AppPhase.encoding;
  bool get canEdit => phase == AppPhase.idle;

  List<double> get targetOptions {
    final options = <double>[...kTargetPresetsMB];
    if (!options.any((v) => (v - config.targetMB).abs() < 0.001)) {
      options.add(config.targetMB);
      options.sort();
    }
    return options;
  }

  bool get selectedFitsLimit {
    final file = selectedFile;
    return file != null && file.sizeBytes <= limitBytes && !selectedHasEdit;
  }

  // ---- Per-file edits (session only) --------------------------------------

  String _editKey(String path) => p.normalize(p.absolute(path));

  /// Edit for [path] or null when there are no edits. [VideoEdit.empty] is
  /// returned by [selectedEdit] for convenience.
  VideoEdit? editFor(String? path) {
    if (path == null) return null;
    return _edits[_editKey(path)];
  }

  VideoEdit get selectedEdit => editFor(selectedPath) ?? VideoEdit.empty;

  bool hasEditFor(String? path) {
    final edit = editFor(path);
    return edit != null && !edit.isDefault;
  }

  bool get selectedHasEdit => hasEditFor(selectedPath);

  int get editCount => _edits.length;

  /// Stores [edit] for [path] (removing the entry when it is the default) and
  /// recalculates the compression plan for the selected file.
  void setEdit(String path, VideoEdit edit) {
    final key = _editKey(path);
    if (edit.isDefault) {
      if (_edits.remove(key) == null) return;
    } else {
      _edits[key] = edit;
    }
    actionError = null;
    idleInfoMessage = null;
    _recomputePlan();
    notifyListeners();
  }

  void resetEditFor(String path) {
    if (_edits.remove(_editKey(path)) == null) return;
    _recomputePlan();
    notifyListeners();
  }

  void resetAllEdits() {
    if (_edits.isEmpty) return;
    _edits.clear();
    _recomputePlan();
    notifyListeners();
  }

  /// Requests one JPEG frame from the source video (edit preview / timeline).
  /// Synchronous lookup in the frame cache (no FFmpeg process, no queue).
  /// Used by the timeline to show already-loaded thumbnails instantly.
  Uint8List? peekFrame(
    String path,
    double seconds, {
    int maxWidth = 192,
  }) =>
      _frameService?.peek(path: path, seconds: seconds, maxWidth: maxWidth);

  /// Nearest cached timeline thumbnail (same path/width), if any.
  Uint8List? peekNearestFrame(
    String path,
    double seconds, {
    int maxWidth = 192,
  }) =>
      _frameService?.peekNearest(path: path, seconds: seconds, maxWidth: maxWidth);

  Future<Uint8List?> frameAt(
    String path,
    double seconds, {
    int maxWidth = 960,
    bool priority = false,
  }) async {
    try {
      final tools = FfmpegLocator.resolve(config);
      return await _frameService!.frame(
        ffmpeg: tools.ffmpeg,
        path: path,
        seconds: seconds,
        maxWidth: maxWidth,
        priority: priority,
      );
    } catch (error) {
      log.error('frame request failed', error);
      return null;
    }
  }

  /// Peak level (dBFS) of an audio track over the first 45 seconds, used for
  /// the peak meter in the editor's audio tab. Cached per file/track.
  Future<double?> audioPeakDb(String path, int audioIndex) async {
    final key = '${p.normalize(path)}|$audioIndex';
    if (_audioPeakCache.containsKey(key)) return _audioPeakCache[key];
    try {
      final tools = FfmpegLocator.resolve(config);
      final result = await Process.run(tools.ffmpeg, [
        '-hide_banner',
        '-nostdin',
        '-v',
        'info',
        '-i',
        path,
        '-map',
        '0:a:$audioIndex',
        '-vn',
        '-sn',
        '-dn',
        '-t',
        '45',
        '-af',
        'volumedetect',
        '-f',
        'null',
        '-',
      ]);
      double? peak;
      if (result.exitCode == 0) {
        final text = '${result.stderr ?? ''}';
        final match =
            RegExp(r'max_volume:\s*(-?\d+(?:\.\d+)?)\s*dB').firstMatch(text);
        if (match != null) peak = double.tryParse(match.group(1)!);
      }
      _audioPeakCache[key] = peak;
      return peak;
    } catch (error) {
      log.error('audio peak analysis failed: $path [$audioIndex]', error);
      _audioPeakCache[key] = null;
      return null;
    }
  }

  bool isSelected(VideoFile file) => selectedPath != null && p.equals(file.path, selectedPath!);
  bool isLatestFolderFile(VideoFile file) => newestFolderPath != null && p.equals(file.path, newestFolderPath!);

  String? get activeInputName {
    final active = activeInputPath ?? selectedPath;
    return active == null ? null : p.basename(active);
  }

  // ---- Saving config -------------------------------------------------------
  Future<void> _saveConfig() async {
    try {
      _configStore?.save(config);
      configSaveError = null;
    } catch (error) {
      configSaveError = '$error';
      log.error('config save failed', error);
    }
  }

  // ---- Folder scanning & selection ----------------------------------------
  Future<void> refreshFiles({bool selectNewest = true, String? folder}) async {
    if (phase != AppPhase.idle) return;
    final gen = ++_scanGeneration;
    isScanning = true;
    notifyListeners();

    final targetFolder = folder ?? resolveInitialFolder(config);
    final scan = await VideoScanner.scan(targetFolder, maxCount: config.maxListedFiles);
    if (gen != _scanGeneration || phase != AppPhase.idle) return;

    isScanning = false;
    files = List<VideoFile>.of(scan.files);
    totalVideos = scan.totalVideos;
    filesError = scan.error;
    filesFolderMissing = scan.folderMissing;
    newestFolderPath = files.isNotEmpty ? files.first.path : null;
    if (filesError != null) log.error('scan: $filesError');

    String? targetPath;
    if (files.isNotEmpty) {
      if (selectNewest) {
        targetPath = files.first.path;
      } else if (selectedPath != null && _findFile(selectedPath!) != null) {
        targetPath = _findFile(selectedPath!)!.path;
      } else {
        targetPath = files.first.path;
      }
    }
    await _selectPathInternal(targetPath);
    notifyListeners();
  }

  VideoFile? _findFile(String path) {
    for (final file in files) {
      if (p.equals(file.path, path)) return file;
    }
    return null;
  }

  Future<void> _selectPathInternal(String? path, {bool addIfMissing = false, bool ready = false}) async {
    if (phase != AppPhase.idle) return;

    if (path == null) {
      selectedPath = null;
      selectedFile = null;
      selectedMedia = null;
      selectedPlan = null;
      detailsError = null;
      detailsLoading = false;
      actionError = null;
      idleInfoMessage = null;
      _cancelDetails();
      _resetIdleMonitor();
      notifyListeners();
      return;
    }

    var file = _findFile(path);
    if (file == null && addIfMissing) {
      try {
        final abs = p.normalize(p.absolute(path));
        final fs = File(abs);
        final stat = await fs.stat();
        if (stat.type != FileSystemEntityType.file) return;
        file = VideoFile(
          path: abs,
          name: p.basename(abs),
          sizeBytes: stat.size,
          modified: stat.modified,
        );
        // Put externally picked files at the top, but keep `newestFolderPath`
        // pointing at the real newest file in the scanned folder.
        files = [file, ...files];
      } catch (error) {
        actionError = '${S.openFileFailedPrefix}: $error';
        notifyListeners();
        return;
      }
    }
    if (file == null) {
      selectedPath = null;
      selectedFile = null;
      notifyListeners();
      return;
    }

    final changed = selectedPath == null || !p.equals(selectedPath!, file.path);
    selectedPath = file.path;
    selectedFile = file;
    actionError = null;
    idleInfoMessage = null;
    if (changed) {
      selectedMedia = null;
      selectedPlan = null;
      detailsError = null;
      detailsLoading = true;
    }
    if (ready) {
      try {
        _primeMonitorReady(file.path, File(file.path).statSync());
      } catch (_) {
        _restartIdleMonitor();
      }
    } else {
      _restartIdleMonitor();
    }
    notifyListeners();
    await _loadDetails();
  }

  Future<void> selectFile(String path, {bool ready = false}) async {
    if (phase != AppPhase.idle) return;
    // Files not present in the scanned list are treated as externally picked.
    final known = _findFile(path);
    if (known != null) {
      await _selectPathInternal(known.path, ready: ready);
    } else {
      await _selectPathInternal(p.normalize(p.absolute(path)), addIfMissing: true, ready: ready);
    }
  }

  /// Drops out of the result screen without touching the browser or starting
  /// a new scan. Used when a file is dragged onto the window while the result
  /// of the previous compression is still on screen.
  void _leaveResultStateForSelection() {
    if (phase != AppPhase.result) return;
    phase = AppPhase.idle;
    activeInputPath = null;
    result = null;
    progress = null;
    waitStatus = null;
    cancelling = false;
    actionError = null;
    idleInfoMessage = null;
    clipboardHasResult = false;
    clipboardError = null;
    copyingResult = false;
    copyingSource = false;
    openingDiscord = false;
    discordOpenFailed = false;
    revealError = null;
    resultSaved = false;
    savingResult = false;
    resultSaveError = null;
    resultSavedLocation = null;
    detailsError = null;
    detailsLoading = false;
    _detailsGeneration++;
    _resetIdleMonitor();
  }

  /// Selects a video dropped from anywhere (Explorer, Finder, another folder)
  /// without navigating the embedded browser to its directory.
  Future<bool> selectDroppedFile(String path) async {
    if (isBusy) return false;
    _leaveResultStateForSelection();
    final abs = p.normalize(p.absolute(path));
    try {
      final stat = await File(abs).stat();
      if (stat.type != FileSystemEntityType.file) return false;
    } catch (_) {
      return false;
    }
    await _selectPathInternal(abs, addIfMissing: true);
    return selectedPath != null && p.equals(selectedPath!, abs);
  }

  /// Clears the current file selection (used by the file browser when the
  /// selected file disappears after a reload).
  Future<void> clearSelection() async {
    if (phase != AppPhase.idle) return;
    await _selectPathInternal(null);
  }

  String _normalizeFolder(String folder) {
    final trimmed = folder.trim();
    if (trimmed.isEmpty) return '';
    try {
      var normalized = p.normalize(p.absolute(trimmed));
      final isDriveRoot = RegExp(r'^[A-Za-z]:\\$').hasMatch(normalized);
      if (normalized.length > 1 && normalized.endsWith(p.separator) && !isDriveRoot) {
        normalized = normalized.substring(0, normalized.length - 1);
      }
      return normalized;
    } catch (_) {
      return trimmed;
    }
  }

  bool _sameFolderPath(String a, String b) {
    final na = _normalizeFolder(a);
    final nb = _normalizeFolder(b);
    if (na.isEmpty || nb.isEmpty) return false;
    try {
      return p.equals(na, nb);
    } catch (_) {
      return na == nb;
    }
  }

  bool isFavoriteFolder(String folder) =>
      config.favoriteFolders.any((favorite) => _sameFolderPath(favorite, folder));

  /// Remembers the last successfully opened browser folder (persisted in
  /// config.json). Called by the file browser after every successful load.
  void rememberOpenedFolder(String folder) {
    final normalized = _normalizeFolder(folder);
    if (normalized.isEmpty) return;
    if (config.lastOpenedFolder.isNotEmpty &&
        _sameFolderPath(config.lastOpenedFolder, normalized)) {
      return;
    }
    config.lastOpenedFolder = normalized;
    unawaited(_saveConfig());
  }

  Future<void> addFavoriteFolder(String folder) async {
    if (phase != AppPhase.idle) return;
    final normalized = _normalizeFolder(folder);
    if (normalized.isEmpty || isFavoriteFolder(normalized)) return;
    config.favoriteFolders = [...config.favoriteFolders, normalized];
    await _saveConfig();
    log.info('favorite folder added: $normalized');
    notifyListeners();
  }

  /// Persists the browser sort choice for one directory (session-independent).
  Future<void> setFolderSort(String? folder, FolderSort sort) async {
    final key = folderSortKey(folder);
    final encoded = sort.encoded;
    if (config.folderSorts[key] == encoded) return;
    config.folderSorts[key] = encoded;
    await _saveConfig();
  }

  Future<void> removeFavoriteFolder(String folder) async {
    if (phase != AppPhase.idle) return;
    final before = config.favoriteFolders.length;
    config.favoriteFolders = config.favoriteFolders
        .where((favorite) => !_sameFolderPath(favorite, folder))
        .toList();
    if (config.favoriteFolders.length == before) return;
    await _saveConfig();
    log.info('favorite folder removed: $folder');
    notifyListeners();
  }

  Future<void> setOutputFolder(String folder) async {
    if (phase != AppPhase.idle) return;
    final normalized = _normalizeFolder(folder);
    if (normalized.isEmpty) return;
    if (config.outputFolder.isNotEmpty && _sameFolderPath(config.outputFolder, normalized)) {
      return;
    }
    config.outputFolder = normalized;
    try {
      Directory(normalized).createSync(recursive: true);
    } catch (_) {}
    await _saveConfig();
    log.info('output folder changed: $normalized');
    notifyListeners();
  }

  Future<void> setMaxHeight(int value) async {
    if (phase != AppPhase.idle) return;
    final normalized = value.clamp(240, 4320);
    if (normalized == config.maxHeight) return;
    config.maxHeight = normalized;
    actionError = null;
    idleInfoMessage = null;
    await _saveConfig();
    _syncYouTubeSourceWithMainCeiling();
    _recomputePlan();
    notifyListeners();
  }

  /// Bitrates offered in the audio quality dropdown (includes a custom value
  /// from config.json if it is not a standard preset).
  List<int> get audioBitrateOptions {
    final options = <int>[...kAudioBitratePresets];
    if (!options.contains(config.audioKbps)) {
      options.add(config.audioKbps);
      options.sort();
    }
    return options;
  }

  /// Handles the audio dropdown: [kAudioOptionAuto], [kAudioOptionSource] or
  /// a fixed bitrate in kbps. Persists the choice and recalculates the plan.
  Future<void> setAudioOption(int value) async {
    if (phase != AppPhase.idle) return;
    final beforeMode = config.audioMode;
    final beforeKbps = config.audioKbps;
    if (value == kAudioOptionAuto) {
      config.audioMode = AudioQualityMode.auto;
      // Auto starts from the standard adaptive preference; the last fixed
      // bitrate should not silently change how Auto behaves.
      config.audioKbps = kDefaultAudioKbps;
    } else if (value == kAudioOptionSource) {
      config.audioMode = AudioQualityMode.source;
    } else {
      config.audioMode = AudioQualityMode.bitrate;
      config.audioKbps = value.clamp(32, 320);
    }
    if (beforeMode == config.audioMode && beforeKbps == config.audioKbps) return;
    actionError = null;
    idleInfoMessage = null;
    await _saveConfig();
    _recomputePlan();
    notifyListeners();
  }

  List<int> get maxHeightOptions {
    final options = <int>[...kMaxHeightPresets];
    if (!options.contains(config.maxHeight)) {
      options.add(config.maxHeight);
      options.sort((a, b) => b.compareTo(a));
    }
    return options;
  }

  /// Editor preview volume (0.0–1.0). Persisted in config.json; called when
  /// the volume slider is released/committed.
  Future<void> setPreviewVolume(double value) async {
    final normalized = double.parse(value.clamp(0.0, 1.0).toStringAsFixed(2));
    if ((normalized - config.previewVolume).abs() < 0.0001) return;
    config.previewVolume = normalized;
    await _saveConfig();
  }

  Future<void> setTargetMB(double value) async {
    if (phase != AppPhase.idle) return;
    final normalized = double.parse(value.clamp(0.5, 2000.0).toStringAsFixed(1));
    if ((normalized - config.targetMB).abs() < 0.0001) return;
    config.targetMB = normalized;
    actionError = null;
    idleInfoMessage = null;
    await _saveConfig();
    _recomputePlan();
    notifyListeners();
  }

  // ---- Media probing / details --------------------------------------------
  Future<MediaInfo> _probeCached(String path, VideoFile file) async {
    final stamp = '${file.sizeBytes}|${file.modified.millisecondsSinceEpoch}';
    final cached = _probeCache[path];
    if (cached != null && cached.stamp == stamp) return cached.media;
    final tools = FfmpegLocator.resolve(config);
    final media = await MediaProbe.probe(tools.ffprobe, path);
    _probeCache[path] = _ProbeCacheEntry(stamp, media);
    return media;
  }

  void _cancelDetails() {
    _detailsGeneration++;
  }

  Future<void> _loadDetails() async {
    final path = selectedPath;
    final gen = ++_detailsGeneration;
    if (path == null) {
      detailsLoading = false;
      return;
    }
    final file = selectedFile ?? _findFile(path);
    if (file == null) return;

    detailsLoading = true;
    try {
      var media = await _probeCached(file.path, file);
      media = applySourceAudioKbpsHint(media, _youtubeAudioHints[p.normalize(file.path)]);
      if (gen != _detailsGeneration || (phase != AppPhase.idle && phase != AppPhase.result)) return;
      selectedMedia = media;
      try {
        selectedPlan = CompressionPlanner.create(
          media,
          config.targetMB,
          preferredAudioKbps: config.audioKbps,
          audioMode: config.audioMode,
          maxHeight: config.maxHeight,
          edit: editFor(file.path),
        );
        detailsError = null;
      } on Clip8Exception catch (error) {
        selectedPlan = null;
        detailsError = error.message;
      }
    } on Clip8Exception catch (error) {
      if (gen != _detailsGeneration) return;
      selectedMedia = null;
      selectedPlan = null;
      detailsError = error.message;
    } catch (error) {
      if (gen != _detailsGeneration) return;
      selectedMedia = null;
      selectedPlan = null;
      detailsError = '${S.readDetailsFailedPrefix}: $error';
    } finally {
      if (gen == _detailsGeneration) {
        detailsLoading = false;
        notifyListeners();
      }
    }
  }

  void _recomputePlan() {
    final media = selectedMedia;
    if (media == null) return;
    try {
      selectedPlan = CompressionPlanner.create(
        media,
        config.targetMB,
        preferredAudioKbps: config.audioKbps,
        audioMode: config.audioMode,
        maxHeight: config.maxHeight,
        edit: editFor(selectedPath),
      );
      detailsError = null;
    } on Clip8Exception catch (error) {
      selectedPlan = null;
      detailsError = error.message;
    }
  }

  // ---- Idle activity monitor ----------------------------------------------
  void _resetIdleMonitor() {
    _idleMonitor?.cancel();
    _idleMonitor = null;
    _monitorPath = null;
    _monitorSize = null;
    _monitorModified = null;
    _monitorStableTicks = 0;
    selectedIsWriting = false;
  }

  void _restartIdleMonitor() {
    _resetIdleMonitor();
    final path = selectedPath;
    if (path == null || phase != AppPhase.idle) return;
    if (Platform.isAndroid) {
      // Picked/browsed files are already complete; no renderer wait needed.
      try {
        final stat = File(path).statSync();
        if (stat.type == FileSystemEntityType.file) _primeMonitorReady(path, stat);
      } catch (_) {}
      return;
    }

    _monitorPath = path;
    try {
      final stat = File(path).statSync();
      if (stat.type == FileSystemEntityType.file) {
        final activity = FileActivity.lockedForWriting(path);
        final ageMs = DateTime.now().difference(stat.modified).inMilliseconds;
        final readyBaseline = activity == FileActivityState.free && ageMs > 2500 && stat.size > 0;
        _monitorSize = stat.size;
        _monitorModified = stat.modified;
        _monitorStableTicks = readyBaseline ? 3 : 0;
        selectedIsWriting = !readyBaseline;
      }
    } catch (_) {
      selectedIsWriting = false;
    }

    _idleMonitor = Timer.periodic(const Duration(milliseconds: 900), (_) => _tickIdleMonitor());
  }

  void _primeMonitorReady(String path, FileStat stat) {
    _monitorPath = path;
    _monitorSize = stat.size;
    _monitorModified = stat.modified;
    _monitorStableTicks = 3;
    selectedIsWriting = false;
  }

  void _updateFileMeta(String path, FileStat stat) {
    var updated = false;
    final next = <VideoFile>[];
    for (final file in files) {
      if (p.equals(file.path, path)) {
        final replacement = VideoFile(
          path: file.path,
          name: file.name,
          sizeBytes: stat.size,
          modified: stat.modified,
        );
        next.add(replacement);
        if (selectedPath != null && p.equals(selectedPath!, file.path)) {
          selectedFile = replacement;
        }
        updated = true;
      } else {
        next.add(file);
      }
    }
    if (updated) files = next;
  }

  void _tickIdleMonitor() {
    if (phase != AppPhase.idle) return;
    final path = selectedPath;
    if (path == null || _monitorPath == null || !p.equals(_monitorPath!, path)) {
      _restartIdleMonitor();
      return;
    }

    final activity = FileActivity.lockedForWriting(path);
    if (activity == FileActivityState.missing) {
      if (selectedIsWriting) {
        selectedIsWriting = false;
        notifyListeners();
      }
      return;
    }

    FileStat stat;
    try {
      stat = File(path).statSync();
    } catch (_) {
      return;
    }
    if (stat.type != FileSystemEntityType.file) return;

    final changed = _monitorSize != stat.size || _monitorModified != stat.modified;
    if (changed) {
      _monitorSize = stat.size;
      _monitorModified = stat.modified;
      _monitorStableTicks = 0;
      _updateFileMeta(path, stat);
    } else {
      _monitorStableTicks = math.min(_monitorStableTicks + 1, 1000000);
    }

    final locked = activity == FileActivityState.busy || activity == FileActivityState.unknown;
    final ageMs = DateTime.now().difference(stat.modified).inMilliseconds;
    final writing = locked || _monitorStableTicks < 3 || ageMs < 2000;
    final wasWriting = selectedIsWriting;

    if (writing != wasWriting) {
      selectedIsWriting = writing;
      if (wasWriting && !writing) {
        // The render just finished while VideoCompressor was sitting idle.
        _updateFileMeta(path, stat);
        unawaited(_loadDetails());
      }
      notifyListeners();
    } else if (changed) {
      notifyListeners();
    }
  }

  // ---- Waiting for a render to finish --------------------------------------
  /// Returns only when the file looks complete: readable, unchanged for
  /// ~2.25 s and (on Windows) not held open for writing by another process.
  Future<void> _waitUntilReady(String path, CancelToken token) async {
    final waitWatch = Stopwatch()..start();

    // Fast path for files that are clearly finished: older than 3.5 s, no
    // writer handle, readable, and unchanged during a short observation.
    try {
      final stat = File(path).statSync();
      final ageMs = DateTime.now().difference(stat.modified).inMilliseconds;
      final activity = FileActivity.lockedForWriting(path);
      if (stat.type == FileSystemEntityType.file &&
          stat.size > 0 &&
          activity == FileActivityState.free &&
          ageMs > 3500 &&
          FileActivity.looksReadable(path)) {
        await Future<void>.delayed(const Duration(milliseconds: 220));
        token.throwIfCancelled();
        final stat2 = File(path).statSync();
        final activity2 = FileActivity.lockedForWriting(path);
        if (activity2 == FileActivityState.free &&
            stat2.size == stat.size &&
            stat2.modified == stat.modified) {
          log.info('file ready (fast path): ${p.basename(path)}');
          _primeMonitorReady(path, stat2);
          return;
        }
      }
    } catch (_) {
      // Fall through to the waiting loop, which reports errors properly.
    }

    phase = AppPhase.waitingRender;
    waitStatus = WaitStatus(sizeBytes: 0, locked: false, stableSeconds: 0, waited: Duration.zero);
    progress = null;
    notifyListeners();
    log.info('waiting for render to finish: ${p.basename(path)}');

    int? lastSize;
    DateTime? lastModified;
    var stableTicks = 0;
    var sawFile = false;

    while (true) {
      token.throwIfCancelled();
      FileStat? stat;
      try {
        if (FileSystemEntity.typeSync(path) == FileSystemEntityType.file) {
          stat = File(path).statSync();
        }
      } catch (_) {}

      if (stat == null) {
        if (sawFile || waitWatch.elapsedMilliseconds > 4000) {
          throw Clip8Exception(S.fileDisappeared(p.basename(path)));
        }
      } else {
        sawFile = true;
        final activity = FileActivity.lockedForWriting(path);
        final locked = activity == FileActivityState.busy || activity == FileActivityState.unknown;
        final changed = lastSize != stat.size || lastModified != stat.modified;
        if (changed) {
          lastSize = stat.size;
          lastModified = stat.modified;
          stableTicks = 0;
          _updateFileMeta(path, stat);
        } else {
          stableTicks++;
        }
        final readable = stat.size > 0 && !locked && FileActivity.looksReadable(path);
        final ready = readable && stableTicks >= 3;
        waitStatus = WaitStatus(
          sizeBytes: stat.size,
          locked: locked,
          stableSeconds: stableTicks * 0.75,
          waited: waitWatch.elapsed,
        );
        notifyListeners();
        if (ready) {
          log.info('render finished: ${p.basename(path)} (${stat.size} B, waited ${waitWatch.elapsedMilliseconds} ms)');
          _primeMonitorReady(path, stat);
          return;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 750));
    }
  }

  // ---- Main compress pipeline ---------------------------------------------
  Future<void> compressSelected() async {
    if (phase != AppPhase.idle) return;
    final path = selectedPath;
    if (path == null || selectedFile == null) return;

    actionError = null;
    idleInfoMessage = null;
    result = null;
    progress = null;
    waitStatus = null;
    clipboardHasResult = false;
    clipboardError = null;
    copyingResult = false;
    copyingSource = false;
    openingDiscord = false;
    discordOpenFailed = false;
    revealError = null;
    resultSaved = false;
    savingResult = false;
    resultSaveError = null;
    resultSavedLocation = null;
    cancelling = false;
    activeInputPath = path;

    final token = CancelToken();
    _cancelToken = token;
    _idleMonitor?.cancel();
    _idleMonitor = null;
    _detailsGeneration++; // stop stale detail probes from writing state
    detailsLoading = false;
    detailsError = null;
    log.info('compress requested: $path (target ${formatTarget(config.targetMB)} MB, preset ${config.preset})');

    try {
      if (!await File(path).exists()) {
        throw Clip8Exception(S.fileNoLongerExists(p.basename(path)));
      }

      // Android picks an already completed file via the system picker; the
      // desktop "renderer still writing" wait is not needed there.
      if (!Platform.isAndroid) {
        await _waitUntilReady(path, token);
        token.throwIfCancelled();
      }

      phase = AppPhase.encoding;
      waitStatus = null;
      progress = const EncodeProgress(
        attempt: 1,
        pass: 1,
        passCount: 2,
        passFraction: 0,
        overallFraction: 0,
        speed: 0,
        elapsed: Duration.zero,
      );
      notifyListeners();

      final service = CompressionService(log: log);
      final workDir = _ensureResultTempDir()?.path ?? config.outputFolder;
      final compression = await service.compress(
        config: config,
        inputPath: path,
        outputDir: workDir,
        targetMB: config.targetMB,
        token: token,
        edit: editFor(path),
        sourceAudioKbpsHint: _youtubeAudioHints[p.normalize(path)],
        onProgress: (update) {
          if (phase != AppPhase.encoding) return;
          progress = update;
          notifyListeners();
        },
      );
      token.throwIfCancelled();
      _cancelToken = null;

      result = compression;
      resultSaved = false;
      savingResult = false;
      resultSaveError = null;
      progress = null;
      waitStatus = null;
      phase = AppPhase.result;
      log.info(
        'result: ${compression.outputPath} (${compression.outputBytes} B, '
        '${compression.skipped ? 'already fits' : 'saved ${(compression.savedFraction * 100).toStringAsFixed(1)}%'})',
      );
      // Re-probe the now-complete source for the details strip (the selected
      // file may have been a partially written render when it was first read).
      unawaited(_loadDetails());
      notifyListeners();

      if (Platform.isAndroid) {
        // Android clipboard file copies are not pasteable as videos in
        // keyboards/Discord (only images/text work there). The mobile result
        // screen uses the system Share sheet and Pictures export instead.
        copyingResult = false;
        clipboardHasResult = false;
        clipboardError = null;
      } else {
        // Auto-copy so the user can go straight to Discord and press Ctrl+V.
        copyingResult = true;
        notifyListeners();
        final copied = await _putResultOnClipboard('auto-copy');
        copyingResult = false;
        clipboardHasResult = copied;
        clipboardError = copied ? null : S.clipboardWriteFailed;
        notifyListeners();
        log.info('auto clipboard copy: ${copied ? 'ok' : 'failed'}');
      }

      // No native toast in the prototype: if the window was hidden while the
      // encode finished, bring it up with the result panel instead.
      if (isWindowVisible != null && !(await isWindowVisible!())) {
        await showWindow?.call();
      }
    } on CancelledException {
      log.info('compression cancelled by user');
      _returnToIdle(idleMessage: S.compressionCancelled);
    } catch (error) {
      log.error('compression failed', error);
      final message = error is Clip8Exception ? error.message : S.unexpectedError(error);
      _returnToIdle(error: message);
    } finally {
      token.clearListeners();
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  Future<bool> _putResultOnClipboard(String reason) async {
    if (Platform.isAndroid) return false;
    final current = result;
    if (current == null) return false;
    return _clipboardService!.copyFile(current.outputPath, debugLabel: reason);
  }

  void _returnToIdle({String? error, String? idleMessage}) {
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) token.cancel();
    phase = AppPhase.idle;
    activeInputPath = null;
    result = null;
    progress = null;
    waitStatus = null;
    cancelling = false;
    copyingResult = false;
    copyingSource = false;
    clipboardHasResult = false;
    clipboardError = null;
    openingDiscord = false;
    discordOpenFailed = false;
    revealError = null;
    resultSaved = false;
    savingResult = false;
    resultSaveError = null;
    resultSavedLocation = null;
    actionError = error;
    idleInfoMessage = idleMessage;
    _restartIdleMonitor();
    if (selectedPath != null) {
      // Refresh metadata and details; the file may have grown while waiting.
      final file = selectedFile;
      if (file != null) {
        try {
          final stat = File(file.path).statSync();
          if (stat.type == FileSystemEntityType.file) _updateFileMeta(file.path, stat);
        } catch (_) {}
      }
      unawaited(_loadDetails());
    }
    notifyListeners();
  }

  void cancelCurrent() {
    if (!isBusy || cancelling) return;
    cancelling = true;
    notifyListeners();
    log.info('cancel requested');
    _cancelToken?.cancel();
  }

  // ---- Result actions -------------------------------------------------------
  Future<void> copyResultAgain() async {
    if (Platform.isAndroid) return;
    final current = result;
    if (current == null || copyingResult || savingResult) return;
    copyingResult = true;
    discordOpenFailed = false;
    revealError = null;
    resultSaveError = null;
    notifyListeners();
    final copied = await _putResultOnClipboard('copy-again');
    copyingResult = false;
    clipboardHasResult = copied;
    clipboardError = copied ? null : S.clipboardWriteFailed;
    notifyListeners();
  }

  /// Copies the currently selected source file (not the compressed result) to
  /// the clipboard. Useful when the user wants the original file in Discord
  /// while keeping compression available as the primary action.
  Future<void> copySelectedFile() async {
    if (Platform.isAndroid) return;
    if (phase != AppPhase.idle || copyingSource) return;
    final path = selectedPath;
    if (path == null ||
        selectedFile == null ||
        !canEdit ||
        isScanning ||
        selectedIsWriting) {
      return;
    }
    copyingSource = true;
    actionError = null;
    idleInfoMessage = null;
    notifyListeners();
    final copied = await _clipboardService!.copyFile(path, debugLabel: 'source');
    copyingSource = false;
    if (copied) {
      idleInfoMessage = S.sourceClipboardCopied;
      actionError = null;
    } else {
      actionError = S.sourceClipboardFailed;
      idleInfoMessage = null;
    }
    log.info('source clipboard copy: ${copied ? 'ok' : 'failed'}');
    notifyListeners();
  }

  Future<void> copyAndOpenDiscord() async {
    if (Platform.isAndroid) return;
    final current = result;
    if (current == null || openingDiscord || copyingResult) return;
    openingDiscord = true;
    discordOpenFailed = false;
    revealError = null;
    notifyListeners();

    final copied = await _putResultOnClipboard('discord');
    clipboardHasResult = copied;
    clipboardError = copied ? null : S.clipboardWriteFailed;
    if (copied) {
      final opened = await _systemActions!.openDiscord();
      discordOpenFailed = !opened;
      if (!opened) log.error('failed to open Discord via discord://');
    }
    openingDiscord = false;
    notifyListeners();
  }

  /// Copies the finished result into the configured output folder. Until this
  /// is called, results stay in the session temp folder (outbox is untouched).
  Future<void> saveResult() async {
    final current = result;
    if (current == null || savingResult || resultSaved || isBusy || copyingResult) return;
    if (Platform.isAndroid) {
      await _saveResultToPictures(current);
      return;
    }
    savingResult = true;
    resultSaveError = null;
    notifyListeners();
    try {
      final outputDir = config.outputFolder;
      await Directory(outputDir).create(recursive: true);
      final sourcePath = current.skipped ? current.inputPath : current.outputPath;
      final source = File(sourcePath);
      if (!await source.exists()) {
        throw Clip8Exception(S.resultFileMissing);
      }
      final extension = current.skipped
          ? (p.extension(current.inputPath).isEmpty ? '.mp4' : p.extension(current.inputPath))
          : '.mp4';
      final destinationPath = await OutputNaming.build(
        current.inputPath,
        outputDir,
        current.limitMB,
        extension: extension,
      );
      final samePath = p.equals(p.normalize(sourcePath), p.normalize(destinationPath));
      if (!samePath) {
        try {
          await source.rename(destinationPath);
        } catch (_) {
          await source.copy(destinationPath);
          if (!current.skipped && !p.equals(p.normalize(sourcePath), p.normalize(current.inputPath))) {
            try {
              await source.delete();
            } catch (_) {}
          }
        }
      }
      result = CompressionResult(
        inputPath: current.inputPath,
        outputPath: destinationPath,
        inputBytes: current.inputBytes,
        outputBytes: current.outputBytes,
        limitMB: current.limitMB,
        limitBytes: current.limitBytes,
        elapsed: current.elapsed,
        skipped: current.skipped,
        media: current.media,
        plan: current.plan,
        attempts: current.attempts,
      );
      resultSaved = true;
      savingResult = false;
      resultSaveError = null;
      // Refresh the clipboard so it points at the saved path instead of the
      // temporary session copy.
      final copied = await _putResultOnClipboard('save-result');
      clipboardHasResult = copied;
      clipboardError = copied ? null : S.clipboardWriteFailed;
      log.info('result saved: $destinationPath (${current.outputBytes} B)');
      notifyListeners();
    } on Clip8Exception catch (error) {
      savingResult = false;
      resultSaveError = S.resultSaveFailed(error.message);
      log.error('save result failed: ${error.message}');
      notifyListeners();
    } catch (error) {
      savingResult = false;
      resultSaveError = S.resultSaveFailed('$error');
      log.error('save result failed', error);
      notifyListeners();
    }
  }

  Future<void> _saveResultToPictures(CompressionResult current) async {
    savingResult = true;
    resultSaveError = null;
    notifyListeners();
    try {
      final sourcePath = current.skipped ? current.inputPath : current.outputPath;
      final source = File(sourcePath);
      if (!await source.exists()) {
        throw Clip8Exception(S.resultFileMissing);
      }
      final extension = current.skipped
          ? (p.extension(current.inputPath).isEmpty ? '.mp4' : p.extension(current.inputPath))
          : '.mp4';
      final outputDir = config.outputFolder;
      try {
        await Directory(outputDir).create(recursive: true);
      } catch (_) {}
      final candidate = await OutputNaming.build(
        current.inputPath,
        outputDir,
        current.limitMB,
        extension: extension,
      );
      final displayName = p.basename(candidate);
      final location = await AndroidNative.saveVideoToPictures(sourcePath, displayName);
      resultSaved = true;
      savingResult = false;
      resultSaveError = null;
      resultSavedLocation = location;
      log.info('result saved to Pictures: $location (${current.outputBytes} B)');
      notifyListeners();
    } catch (error) {
      savingResult = false;
      resultSaveError = S.resultSaveFailed('$error');
      log.error('save result to Pictures failed', error);
      notifyListeners();
    }
  }

  /// Opens the Android share sheet for the finished result.
  Future<void> shareResult() async {
    final current = result;
    if (current == null) return;
    final sourcePath = current.skipped ? current.inputPath : current.outputPath;
    final ok = await AndroidNative.shareFile(sourcePath);
    if (!ok) {
      reportExternalError(S.shareFailedPrefix);
    }
  }

  Future<void> revealResult() async {
    final current = result;
    if (current == null) return;
    revealError = null;
    try {
      await _systemActions!.revealFile(current.outputPath);
    } catch (error) {
      log.error('reveal failed', error);
      revealError = '${S.revealFailedPrefix}: $error';
      notifyListeners();
    }
  }

  Future<void> openLastFolder() async {
    try {
      await _systemActions!.openFolder(resolveInitialFolder(config));
    } catch (error) {
      log.error('open last folder failed', error);
    }
  }

  Future<void> openOutputFolder() async {
    try {
      await _systemActions!.openFolder(config.outputFolder);
    } catch (error) {
      log.error('open output folder failed', error);
    }
  }

  /// Opens [folder] in the OS file manager (Explorer / Finder / default
  /// Linux file manager) without changing the app's current browser folder.
  Future<void> openFolderExternally(String folder) async {
    try {
      await _systemActions!.openFolder(folder);
      log.info('open folder in file manager: $folder');
    } catch (error) {
      log.error('open folder in file manager failed', error);
      reportExternalError('${S.openFolderFailedPrefix}: $error');
    }
  }

  /// Opens a video in the system-default media player (used when clicking a
  /// preview thumbnail in the file browser). The original is only read.
  Future<void> openInSystemPlayer(String path) async {
    try {
      if (!await File(path).exists()) {
        reportExternalError(S.fileNoLongerExists(p.basename(path)));
        return;
      }
      await _systemActions!.openFile(path);
      log.info('open in system player: $path');
    } catch (error) {
      log.error('open in player failed', error);
      reportExternalError('${S.openPlayerFailedPrefix}: $error');
    }
  }

  // ---- Navigation / window integration ------------------------------------
  /// Returns from the result screen to the file picker while keeping the
  /// selected file, the current folder and the browser scroll position.
  /// Used by "Ещё файл", clicking the details strip and clicking anywhere in
  /// the browser/settings area while the result is on.
  void resetToIdleAndRefresh() {
    if (isBusy) return;
    final fromResult = phase == AppPhase.result;
    if (fromResult) log.info('result dismissed → back to file picker (selection kept)');
    phase = AppPhase.idle;
    _cancelToken = null;
    activeInputPath = null;
    result = null;
    progress = null;
    waitStatus = null;
    cancelling = false;
    actionError = null;
    idleInfoMessage = null;
    clipboardHasResult = false;
    clipboardError = null;
    copyingResult = false;
    copyingSource = false;
    openingDiscord = false;
    discordOpenFailed = false;
    revealError = null;
    resultSaved = false;
    savingResult = false;
    resultSaveError = null;
    resultSavedLocation = null;
    _restartIdleMonitor();
    notifyListeners();
  }

  /// Brings the window to the front without touching the current screen or
  /// rescanning the folder (used by the global hotkey toggle).
  Future<void> revealWindow() async {
    await showWindow?.call();
  }

  /// Global hotkey / tray icon / second launch: bring the window up and, when
  /// idle, jump to the newest export in the folder.
  Future<void> handleShowRequest() async {
    log.info('show requested (phase=${phase.name})');
    await showWindow?.call();
    if (phase == AppPhase.waitingRender || phase == AppPhase.encoding) {
      return; // don't disturb a running pipeline
    }
    if (phase == AppPhase.result) {
      result = null;
      clipboardHasResult = false;
      clipboardError = null;
      copyingResult = false;
      copyingSource = false;
      openingDiscord = false;
      discordOpenFailed = false;
      revealError = null;
      resultSaved = false;
      savingResult = false;
      resultSaveError = null;
      resultSavedLocation = null;
      progress = null;
      waitStatus = null;
      actionError = null;
      idleInfoMessage = null;
      selectedMedia = null;
      selectedPlan = null;
      detailsError = null;
      phase = AppPhase.idle;
      notifyListeners();
    }
    browserNavigateToken++;
    await refreshFiles(selectNewest: true);
  }

  /// Used by tray actions that fail outside the compression pipeline.
  void reportExternalError(String message) {
    log.error(message);
    if (phase == AppPhase.idle) {
      actionError = message;
      idleInfoMessage = null;
      notifyListeners();
    }
  }

  /// Called by main.dart after the window has been hidden to the tray.
  void notifyWindowHidden() {
    windowHiddenEpoch++;
    notifyListeners();
  }

  Future<void> hideToTray() async {
    if (isBusy) {
      // Window is allowed to hide while encoding; the pipeline keeps running
      // and shows the window again with the result when it finishes.
    }
    await hideWindow?.call();
  }

  @override
  void dispose() {
    _cancelYouTubeWork();
    _idleMonitor?.cancel();
    _cancelToken?.cancel();
    try {
      final tempDir = _tempResultDir;
      if (tempDir != null && tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
    super.dispose();
  }
}
