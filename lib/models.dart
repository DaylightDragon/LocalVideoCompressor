import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'l10n.dart';

/// Video extensions VideoCompressor treats as compressible input files.
const Set<String> kVideoExtensions = {
  'mp4',
  'mov',
  'mkv',
  'webm',
  'avi',
  'm4v',
  'wmv',
  'flv',
  'ts',
  'mts',
  'm2ts',
  'mpg',
  'mpeg',
  '3gp',
  'ogv',
};

const String kAppName = 'VideoCompressor';
const String kDefaultHotkey = 'Alt+Numpad7';
const String kDefaultPreset = 'medium';
/// Discord's upload cap for a regular (unboosted) server is 20 MB.
const double kDefaultTargetMB = 20;
/// Fresh installs cap the output height at 720p.
const int kDefaultMaxHeight = 720;
/// Fresh installs keep audio at the source bitrate (capped at 320 kbps).
const AudioQualityMode kDefaultAudioMode = AudioQualityMode.source;
/// Default preview volume in the editor on desktop (10%). Many apps play
/// previews much louder than the user's usual system/app mix, so a quiet
/// default is safer on desktop. Android phones default to 50% instead (see
/// [defaultPreviewVolume]).
const double kDefaultPreviewVolume = 0.1;

/// Platform-aware fresh-install editor preview volume.
double defaultPreviewVolume() => Platform.isAndroid ? 0.5 : kDefaultPreviewVolume;
const List<double> kTargetPresetsMB = [8, 10, 12, 20, 25, 50, 100];
const List<String> kX264Presets = [
  'ultrafast',
  'superfast',
  'veryfast',
  'faster',
  'fast',
  'medium',
  'slow',
  'slower',
  'veryslow',
];

/// Resolution ceilings offered in the UI / accepted by config.json.
const List<int> kMaxHeightPresets = [2160, 1440, 1080, 720, 480, 360];

/// Audio bitrates (kbps) offered as fixed presets in the UI.
const List<int> kAudioBitratePresets = [64, 96, 128, 160, 192, 256];

/// Sentinel option values for the audio quality dropdown.
const int kAudioOptionAuto = 0;
const int kAudioOptionSource = -1;
const int kDefaultAudioKbps = 96;

/// Upper cap when matching the source audio bitrate (kbps).
const int kMaxAudioSourceKbps = 320;

/// How the audio bitrate is chosen for a compression plan.
enum AudioQualityMode {
  /// Adaptive balance (previous behaviour): the preferred bitrate is reduced
  /// automatically on long or tight clips.
  auto,

  /// Reserve the fixed [AppConfig.audioKbps] for audio, giving the rest to
  /// video.
  bitrate,

  /// Match the source audio bitrate, capped at [kMaxAudioSourceKbps].
  source,
}

/// Sort columns of the embedded file browser list.
enum BrowserSortColumn { name, size, modified }

/// Persisted sort order for one directory. Default applies to every directory
/// (and to the Windows drives view) until the user clicks a column header:
/// modified date, newest first.
class FolderSort {
  const FolderSort(this.column, this.descending);

  const FolderSort.defaults()
      : column = BrowserSortColumn.modified,
        descending = true;

  final BrowserSortColumn column;
  final bool descending;

  String get encoded => '${column.name}:${descending ? 'desc' : 'asc'}';

  /// Clicking the active column flips the direction; clicking a new column
  /// starts with the natural default (A→Z for names, newest/largest first for
  /// dates and sizes).
  FolderSort toggled(BrowserSortColumn next) {
    if (next == column) return FolderSort(column, !descending);
    return FolderSort(next, next != BrowserSortColumn.name);
  }

  static FolderSort? tryParse(String? raw) {
    if (raw == null) return null;
    final parts = raw.split(':');
    if (parts.length != 2) return null;
    BrowserSortColumn? parsedColumn;
    for (final value in BrowserSortColumn.values) {
      if (value.name == parts[0]) {
        parsedColumn = value;
        break;
      }
    }
    if (parsedColumn == null) return null;
    if (parts[1] == 'desc') return FolderSort(parsedColumn, true);
    if (parts[1] == 'asc') return FolderSort(parsedColumn, false);
    return null;
  }
}

/// Canonical key for per-directory browser sort settings. `null`/empty path
/// is the Windows "Computer" (drives) view.
const String kComputerSortKey = '@computer';

String folderSortKey(String? folder) {
  if (folder == null || folder.trim().isEmpty || folder == kComputerSortKey) {
    return kComputerSortKey;
  }
  try {
    final normalized = p.normalize(p.absolute(folder));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  } catch (_) {
    return Platform.isWindows ? folder.toLowerCase() : folder;
  }
}

class AppConfig {
  AppConfig({
    required this.outputFolder,
    List<String>? favoriteFolders,
    Map<String, String>? folderSorts,
    this.lastOpenedFolder = '',
    this.targetMB = kDefaultTargetMB,
    this.hotkey = kDefaultHotkey,
    this.preset = kDefaultPreset,
    this.audioKbps = kDefaultAudioKbps,
    this.audioMode = kDefaultAudioMode,
    double? previewVolume,
    this.ffmpegPath = 'ffmpeg',
    this.ffprobePath = 'ffprobe',
    this.ytDlpPath = 'yt-dlp',
    this.youtubeCookiesFile = '',
    this.maxListedFiles = 40,
    this.maxHeight = kDefaultMaxHeight,
    this.mobileDefaultVolumeMigrated = false,
  })  : previewVolume = previewVolume ?? defaultPreviewVolume(),
        favoriteFolders = favoriteFolders ?? [],
        folderSorts = folderSorts ?? {};

  /// Folder where compressed copies are written. Originals are never touched.
  String outputFolder;

  /// User-curated list of favourite folders shown at the top of the browser
  /// sidebar. Empty on a fresh install; order is preserved.
  List<String> favoriteFolders;

  /// Per-directory browser sort settings persisted across launches. Keys are
  /// canonical paths from [folderSortKey]; values are [FolderSort.encoded].
  Map<String, String> folderSorts;

  /// Last folder successfully opened in the browser. Empty on first launch,
  /// in which case the fallback chain (Videos → home → root/first drive) is
  /// used to pick the starting folder.
  String lastOpenedFolder;

  /// Upload limit in megabytes (decimal, 1 MB = 1 000 000 bytes).
  double targetMB;

  /// Global hotkey spec, e.g. `Alt+Numpad7`. Default is [kDefaultHotkey].
  String hotkey;

  /// x264 preset: slower = smaller/better, faster = quicker.
  String preset;

  /// Preference used by [AudioQualityMode.auto] and the exact bitrate (kbps)
  /// reserved for audio in [AudioQualityMode.bitrate].
  int audioKbps;

  /// Audio allocation policy; see [AudioQualityMode].
  AudioQualityMode audioMode;

  /// Editor preview playback volume, 0.0-1.0 (0.1 = 10% on desktop, 0.5 on
  /// Android). Persisted in config.json so the chosen loudness survives restarts.
  double previewVolume;
  String ffmpegPath;
  String ffprobePath;

  /// One-time migration marker: Android used 10% as the default in 1.9.x and
  /// switches fresh installs to 50%; existing default entries are upgraded once.
  bool mobileDefaultVolumeMigrated;

  /// yt-dlp executable (name in PATH or a full path). The portable Windows
  /// build also ships yt-dlp.exe next to VideoCompressor.exe as a fallback.
  String ytDlpPath;

  /// Optional Netscape-format cookies.txt for age-restricted or blocked
  /// YouTube requests; empty means no cookies file.
  String youtubeCookiesFile;
  int maxListedFiles;

  /// Upper bound for the output resolution (height in pixels). The source is
  /// never upscaled; 1080 means "at most 1920×1080", 720 means "at most
  /// 1280×720", 2160 means 4K, etc. Default: 1080.
  int maxHeight;

  Map<String, dynamic> toJson() => {
        'outputFolder': outputFolder,
        'favoriteFolders': favoriteFolders,
        'folderSorts': Map<String, String>.from(folderSorts),
        'lastOpenedFolder': lastOpenedFolder,
        'targetMB': targetMB,
        'hotkey': hotkey,
        'preset': preset,
        'audioKbps': audioKbps,
        'audioMode': audioMode.name,
        'previewVolume': previewVolume,
        'mobileDefaultVolumeMigrated': mobileDefaultVolumeMigrated,
        'ffmpegPath': ffmpegPath,
        'ffprobePath': ffprobePath,
        'ytDlpPath': ytDlpPath,
        'youtubeCookiesFile': youtubeCookiesFile,
        'maxListedFiles': maxListedFiles,
        'maxHeight': maxHeight,
      };

  static AppConfig fromJson(
    Map<String, dynamic> json, {
    required String defaultOutput,
  }) {
    double asDouble(dynamic v, double fallback) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? fallback;
      return fallback;
    }

    int asInt(dynamic v, int fallback) {
      if (v is num) return v.round();
      if (v is String) return int.tryParse(v) ?? fallback;
      return fallback;
    }

    String asString(dynamic v, String fallback) {
      if (v is String && v.trim().isNotEmpty) return v.trim();
      return fallback;
    }

    final favorites = <String>[];
    final rawFavorites = json['favoriteFolders'];
    if (rawFavorites is List) {
      for (final item in rawFavorites) {
        if (item is String && item.trim().isNotEmpty) favorites.add(item.trim());
      }
    }

    final folderSorts = <String, String>{};
    final rawSorts = json['folderSorts'];
    if (rawSorts is Map) {
      rawSorts.forEach((key, value) {
        if (key is String && value is String) {
          final parsed = FolderSort.tryParse(value);
          if (parsed != null) folderSorts[folderSortKey(key)] = parsed.encoded;
        }
      });
    }

    var lastOpened = asString(json['lastOpenedFolder'], '');
    // Backward compatibility with the old single "sourceFolder" schema
    // (Clip8 / early VideoCompressor): it becomes the last opened folder so
    // the browser starts where the user left off. The favourites list stays
    // empty — it is curated explicitly by the user with the "+" button.
    final legacySource = asString(json['sourceFolder'], '');
    if (legacySource.isNotEmpty && lastOpened.isEmpty) {
      lastOpened = legacySource;
    }

    return AppConfig(
      outputFolder: asString(json['outputFolder'], defaultOutput),
      favoriteFolders: favorites,
      folderSorts: folderSorts,
      lastOpenedFolder: lastOpened,
      targetMB: asDouble(json['targetMB'], kDefaultTargetMB),
      hotkey: asString(json['hotkey'], kDefaultHotkey),
      preset: asString(json['preset'], kDefaultPreset),
      audioKbps: asInt(json['audioKbps'], kDefaultAudioKbps),
      audioMode: _parseAudioMode(json['audioMode']),
      previewVolume: asDouble(json['previewVolume'], defaultPreviewVolume()),
      mobileDefaultVolumeMigrated: json['mobileDefaultVolumeMigrated'] == true,
      ffmpegPath: asString(json['ffmpegPath'], 'ffmpeg'),
      ffprobePath: asString(json['ffprobePath'], 'ffprobe'),
      ytDlpPath: asString(json['ytDlpPath'], 'yt-dlp'),
      youtubeCookiesFile: asString(json['youtubeCookiesFile'], ''),
      maxListedFiles: asInt(json['maxListedFiles'], 40),
      maxHeight: asInt(json['maxHeight'], kDefaultMaxHeight),
    )..normalize();
  }

  void normalize() {
    if (targetMB.isNaN || targetMB.isInfinite) targetMB = kDefaultTargetMB;
    targetMB = double.parse(targetMB.clamp(0.5, 2000.0).toStringAsFixed(1));
    audioKbps = audioKbps.clamp(32, 320);
    if (previewVolume.isNaN || previewVolume.isInfinite) {
      previewVolume = defaultPreviewVolume();
    }
    previewVolume = double.parse(previewVolume.clamp(0.0, 1.0).toStringAsFixed(2));
    // audioMode is validated by _parseAudioMode when loading JSON; keep it
    // as-is for programmatic construction (enum guarantees a valid value).
    maxListedFiles = maxListedFiles.clamp(5, 500);
    maxHeight = maxHeight.clamp(240, 4320);
    final normalizedPreset = preset.toLowerCase().trim();
    preset = kX264Presets.contains(normalizedPreset) ? normalizedPreset : kDefaultPreset;
    hotkey = hotkey.trim().isEmpty ? kDefaultHotkey : hotkey.trim();
    ffmpegPath = ffmpegPath.trim().isEmpty ? 'ffmpeg' : ffmpegPath.trim();
    ffprobePath = ffprobePath.trim().isEmpty ? 'ffprobe' : ffprobePath.trim();
    ytDlpPath = ytDlpPath.trim().isEmpty ? 'yt-dlp' : ytDlpPath.trim();
    youtubeCookiesFile = youtubeCookiesFile.trim();
    outputFolder = outputFolder.trim();
    lastOpenedFolder = lastOpenedFolder.trim();

    final cleaned = <String>[];
    for (final raw in favoriteFolders) {
      final value = raw.trim();
      if (value.isEmpty) continue;
      var duplicate = false;
      for (final existing in cleaned) {
        try {
          if (p.equals(p.normalize(existing), p.normalize(value))) {
            duplicate = true;
            break;
          }
        } catch (_) {
          if (existing == value) {
            duplicate = true;
            break;
          }
        }
      }
      if (!duplicate) cleaned.add(value);
    }
    favoriteFolders = cleaned;

    final cleanedSorts = <String, String>{};
    folderSorts.forEach((key, value) {
      final parsed = FolderSort.tryParse(value);
      if (parsed == null) return;
      cleanedSorts[folderSortKey(key)] = parsed.encoded;
    });
    folderSorts = cleanedSorts;
  }
}

AudioQualityMode _parseAudioMode(dynamic value) {
  final raw = value is String ? value.trim().toLowerCase() : '';
  for (final mode in AudioQualityMode.values) {
    if (mode.name == raw) return mode;
  }
  return kDefaultAudioMode;
}

class VideoFile {
  const VideoFile({
    required this.path,
    required this.name,
    required this.sizeBytes,
    required this.modified,
  });

  final String path;
  final String name;
  final int sizeBytes;
  final DateTime modified;
}

class FileScanResult {
  const FileScanResult({
    required this.files,
    required this.totalVideos,
    this.error,
    this.folderMissing = false,
  });

  final List<VideoFile> files;
  final int totalVideos;
  final String? error;
  final bool folderMissing;
}

const Object _unsetEdit = Object();

/// Pixel crop rectangle in source coordinates (even width/height for yuv420p).
class CropPixels {
  const CropPixels(this.x, this.y, this.width, this.height);
  final int x;
  final int y;
  final int width;
  final int height;
}

/// Gain range offered per audio track (decibels). Wide enough for very quiet
/// recordings that need a large boost, while still allowing attenuation.
const double kMinAudioGainDb = -60.0;
const double kMaxAudioGainDb = 60.0;

/// Metadata for one audio stream reported by ffprobe.
class AudioTrackInfo {
  const AudioTrackInfo({
    required this.audioIndex,
    required this.streamIndex,
    required this.codec,
    required this.channels,
    required this.sampleRate,
    this.bitrateKbps = 0,
    this.language = '',
    this.title = '',
  });

  /// Zero-based index among audio streams (used for FFmpeg `0:a:N`).
  final int audioIndex;

  /// Absolute stream index in the container.
  final int streamIndex;
  final String codec;
  final int channels;
  final int sampleRate;
  final int bitrateKbps;
  final String language;
  final String title;

  String get displayLabel {
    final t = title.trim();
    if (t.isNotEmpty) return t;
    final l = language.trim();
    if (l.isNotEmpty) return l.toUpperCase();
    return '';
  }

  AudioTrackInfo copyWith({int? bitrateKbps}) => AudioTrackInfo(
        audioIndex: audioIndex,
        streamIndex: streamIndex,
        codec: codec,
        channels: channels,
        sampleRate: sampleRate,
        bitrateKbps: bitrateKbps ?? this.bitrateKbps,
        language: language,
        title: title,
      );
}

/// Per-track audio settings in [VideoEdit].
class AudioTrackEdit {
  const AudioTrackEdit({
    required this.audioIndex,
    this.muted = false,
    this.solo = false,
    this.gainDb = 0,
  });

  final int audioIndex;
  final bool muted;
  final bool solo;
  final double gainDb;

  bool get isDefault => !muted && !solo && gainDb.abs() < 0.0005;

  AudioTrackEdit copyWith({
    bool? muted,
    bool? solo,
    double? gainDb,
  }) =>
      AudioTrackEdit(
        audioIndex: audioIndex,
        muted: muted ?? this.muted,
        solo: solo ?? this.solo,
        gainDb: gainDb ?? this.gainDb,
      );
}

/// One active track in the FFmpeg audio mix.
class AudioMixTrack {
  const AudioMixTrack({
    required this.audioIndex,
    required this.gainDb,
  });

  final int audioIndex;
  final double gainDb;
}

/// How to fill the empty canvas area when the frame extends past the video.
enum CanvasFillType { solid, gradient, blur, ambient }

/// Maximum canvas extension beyond the source frame, in source-normalized
/// coordinates (6x the source dimension on either side).
const double kMaxCanvasExtension = 6.0;

/// Composition parameters handed to FFmpeg when a canvas extends past the
/// source video. Coordinates are in source-video pixels; [canvasX]/[canvasY]
/// may be negative and the source frame is placed at canvas offset
/// `(-canvasX, -canvasY)`.
class CanvasComposition {
  const CanvasComposition({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.canvasX,
    required this.canvasY,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.fillType,
    required this.fillColor,
    required this.fillColor2,
    required this.gradientDirection,
    required this.blurSigma,
    required this.darken,
    required this.saturation,
    required this.backgroundZoom,
  });

  final int sourceWidth;
  final int sourceHeight;
  final int canvasX;
  final int canvasY;
  final int canvasWidth;
  final int canvasHeight;
  final CanvasFillType fillType;

  /// ARGB color values (the alpha channel is ignored by the encoder).
  final int fillColor;
  final int fillColor2;

  /// 0 = vertical, 1 = horizontal, 2 = diagonal.
  final int gradientDirection;
  final double blurSigma;

  /// 0..1 additive darkening for blur/ambient backgrounds.
  final double darken;

  /// 0..2 saturation multiplier for blur/ambient backgrounds.
  final double saturation;

  /// Zoom (>= 1) applied to the blurred cover copy of the video.
  final double backgroundZoom;
}

/// Per-file, session-only edit state: export segment and frame crop/canvas.
class VideoEdit {
  const VideoEdit({
    this.trimStart = 0,
    this.trimEnd,
    this.cropLeft = 0,
    this.cropTop = 0,
    this.cropRight = 1,
    this.cropBottom = 1,
    this.cropAspect = 'original',
    this.extendCanvas = false,
    this.fillType = CanvasFillType.solid,
    this.fillColor = 0xFF12151D,
    this.fillColor2 = 0xFF2A3346,
    this.gradientDirection = 0,
    this.blurSigma = 32,
    this.darken = 0.35,
    this.saturation = 1.0,
    this.backgroundZoom = 1.0,
    this.audioTracks = const [],
  });

  static const VideoEdit empty = VideoEdit();

  /// Export segment start in seconds (0 = from the beginning).
  final double trimStart;

  /// Export segment end in seconds (`null` = until the end of the source).
  final double? trimEnd;

  /// Output canvas rectangle as fractions of the source frame. Values are
  /// normally inside 0..1; with [extendCanvas] enabled they may go outside the
  /// source bounds and the empty area is filled by the selected tactic.
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;

  /// Last selected aspect preset ('original', 'free', '16:9', ...). UI state
  /// used to constrain resizing; the actual crop/canvas is the normalized rect.
  final String cropAspect;

  /// Allows the output canvas to extend beyond the source video bounds.
  final bool extendCanvas;

  /// Empty-space fill settings (only visible when the canvas extends outside).
  final CanvasFillType fillType;
  final int fillColor;
  final int fillColor2;

  /// 0 = vertical, 1 = horizontal, 2 = diagonal.
  final int gradientDirection;
  final double blurSigma;
  final double darken;
  final double saturation;
  final double backgroundZoom;

  /// Per-track audio overrides (mute/solo/gain), keyed by audio index.
  final List<AudioTrackEdit> audioTracks;

  bool get hasTrim => trimStart > 0.0005 || trimEnd != null;

  bool get hasCrop =>
      cropLeft.abs() > 0.0005 ||
      cropTop.abs() > 0.0005 ||
      (cropRight - 1).abs() > 0.0005 ||
      (cropBottom - 1).abs() > 0.0005;

  bool get hasAudioEdit => audioTracks.any((t) => !t.isDefault);

  bool get isDefault => !hasTrim && !hasCrop && !extendCanvas && !hasAudioEdit;

  /// Effective state of an audio track. Missing overrides default to track 1
  /// enabled and further tracks muted, preserving the historical behavior of
  /// exporting only the first audio stream until the user changes something.
  AudioTrackEdit audioTrackState(int audioIndex) {
    for (final track in audioTracks) {
      if (track.audioIndex == audioIndex) return track;
    }
    return AudioTrackEdit(audioIndex: audioIndex, muted: audioIndex > 0);
  }

  bool get hasSoloAudioTrack => audioTracks.any((t) => t.solo);

  bool isAudioTrackAudible(int audioIndex) {
    final state = audioTrackState(audioIndex);
    if (hasSoloAudioTrack) return state.solo && !state.muted;
    return !state.muted;
  }

  /// Stores [entry] (or removes it when it matches the implicit default).
  VideoEdit withAudioTrack(AudioTrackEdit entry) {
    final next = audioTracks
        .where((t) => t.audioIndex != entry.audioIndex)
        .toList(growable: true);
    final isImplicitDefault = entry.muted == (entry.audioIndex > 0) &&
        !entry.solo &&
        entry.gainDb.abs() < 0.0005;
    if (!isImplicitDefault) next.add(entry);
    next.sort((a, b) => a.audioIndex.compareTo(b.audioIndex));
    return copyWith(audioTracks: next);
  }

  /// Resolves the export segment against the source duration.
  (double, double) trimRange(double sourceDuration) {
    final source = sourceDuration > 0 ? sourceDuration : 0.0;
    final start = trimStart.clamp(0.0, source).toDouble();
    var end = (trimEnd ?? source).clamp(0.0, source).toDouble();
    if (end < start) end = start;
    return (start, end);
  }

  /// Pixel crop/canvas rectangle for the given source dimensions.
  ///
  /// Without [extendCanvas] the rectangle is clamped to the source frame (the
  /// historical crop behavior). With it enabled the rectangle may be negative
  /// or larger than the source; width/height stay even for yuv420p.
  CropPixels cropPixels(int sourceWidth, int sourceHeight) {
    if (sourceWidth <= 0 || sourceHeight <= 0) {
      return CropPixels(0, 0, math.max(0, sourceWidth), math.max(0, sourceHeight));
    }
    if (!extendCanvas) {
      if (!hasCrop) return CropPixels(0, 0, sourceWidth, sourceHeight);
      final l = cropLeft.clamp(0.0, 1.0).toDouble();
      final t = cropTop.clamp(0.0, 1.0).toDouble();
      final r = cropRight.clamp(l, 1.0).toDouble();
      final b = cropBottom.clamp(t, 1.0).toDouble();
      var w = ((r - l) * sourceWidth).round().clamp(2, sourceWidth).toInt();
      var h = ((b - t) * sourceHeight).round().clamp(2, sourceHeight).toInt();
      w = w.isOdd ? w - 1 : w;
      h = h.isOdd ? h - 1 : h;
      if (w < 2) w = 2;
      if (h < 2) h = 2;
      var x = (l * sourceWidth).round();
      var y = (t * sourceHeight).round();
      x = x.isOdd ? x - 1 : x;
      y = y.isOdd ? y - 1 : y;
      if (x + w > sourceWidth) x = ((sourceWidth - w) ~/ 2) * 2;
      if (y + h > sourceHeight) y = ((sourceHeight - h) ~/ 2) * 2;
      x = x.clamp(0, sourceWidth - w).toInt();
      y = y.clamp(0, sourceHeight - h).toInt();
      return CropPixels(x, y, w, h);
    }

    final minEdge = -kMaxCanvasExtension;
    final maxEdge = 1.0 + kMaxCanvasExtension;
    if (!hasCrop) return CropPixels(0, 0, sourceWidth, sourceHeight);
    var l = cropLeft.clamp(minEdge, maxEdge).toDouble();
    var t = cropTop.clamp(minEdge, maxEdge).toDouble();
    var r = cropRight.clamp(minEdge, maxEdge).toDouble();
    var b = cropBottom.clamp(minEdge, maxEdge).toDouble();
    if (r - l < 0.02) r = l + 0.02;
    if (b - t < 0.02) b = t + 0.02;
    // Keep at least a sliver of the source inside the canvas.
    if (r < 0.01) {
      final shift = 0.01 - r;
      l += shift;
      r += shift;
    } else if (l > 0.99) {
      final shift = l - 0.99;
      l -= shift;
      r -= shift;
    }
    if (b < 0.01) {
      final shift = 0.01 - b;
      t += shift;
      b += shift;
    } else if (t > 0.99) {
      final shift = t - 0.99;
      t -= shift;
      b -= shift;
    }
    var w = ((r - l) * sourceWidth).round();
    var h = ((b - t) * sourceHeight).round();
    w = w.isOdd ? w - 1 : w;
    h = h.isOdd ? h - 1 : h;
    if (w < 2) w = 2;
    if (h < 2) h = 2;
    var x = (l * sourceWidth).round();
    var y = (t * sourceHeight).round();
    x = x.isOdd ? x - 1 : x;
    y = y.isOdd ? y - 1 : y;
    return CropPixels(x, y, w, h);
  }

  VideoEdit copyWith({
    double? trimStart,
    Object? trimEnd = _unsetEdit,
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    String? cropAspect,
    bool? extendCanvas,
    CanvasFillType? fillType,
    int? fillColor,
    int? fillColor2,
    int? gradientDirection,
    double? blurSigma,
    double? darken,
    double? saturation,
    double? backgroundZoom,
    List<AudioTrackEdit>? audioTracks,
  }) {
    return VideoEdit(
      trimStart: trimStart ?? this.trimStart,
      trimEnd: identical(trimEnd, _unsetEdit) ? this.trimEnd : trimEnd as double?,
      cropLeft: cropLeft ?? this.cropLeft,
      cropTop: cropTop ?? this.cropTop,
      cropRight: cropRight ?? this.cropRight,
      cropBottom: cropBottom ?? this.cropBottom,
      cropAspect: cropAspect ?? this.cropAspect,
      extendCanvas: extendCanvas ?? this.extendCanvas,
      fillType: fillType ?? this.fillType,
      fillColor: fillColor ?? this.fillColor,
      fillColor2: fillColor2 ?? this.fillColor2,
      gradientDirection: gradientDirection ?? this.gradientDirection,
      blurSigma: blurSigma ?? this.blurSigma,
      darken: darken ?? this.darken,
      saturation: saturation ?? this.saturation,
      backgroundZoom: backgroundZoom ?? this.backgroundZoom,
      audioTracks: audioTracks ?? this.audioTracks,
    );
  }
}

class MediaInfo {
  const MediaInfo({
    required this.path,
    required this.fileSizeBytes,
    required this.durationSeconds,
    required this.width,
    required this.height,
    required this.fps,
    required this.videoCodec,
    required this.hasAudio,
    required this.audioChannels,
    required this.audioSampleRate,
    this.sourceAudioKbps = 0,
    this.audioTracks = const [],
  });

  final String path;
  final int fileSizeBytes;
  final double durationSeconds;

  /// Display dimensions (rotation metadata already applied).
  final int width;
  final int height;
  final double fps;
  final String videoCodec;
  final bool hasAudio;
  final int audioChannels;
  final int audioSampleRate;

  /// Source audio bitrate in kbps (0 when ffprobe did not report it).
  final int sourceAudioKbps;

  /// All audio streams reported by ffprobe, in container order.
  final List<AudioTrackInfo> audioTracks;

  /// Audio tracks with a synthetic fallback for tests/predictions that only
  /// populate the legacy single-track fields.
  List<AudioTrackInfo> get allAudioTracks {
    if (audioTracks.isNotEmpty) return audioTracks;
    if (!hasAudio) return const [];
    return [
      AudioTrackInfo(
        audioIndex: 0,
        streamIndex: 0,
        codec: 'audio',
        channels: audioChannels,
        sampleRate: audioSampleRate,
        bitrateKbps: sourceAudioKbps,
      ),
    ];
  }
}

class CompressionPlan {
  const CompressionPlan({
    required this.limitBytes,
    required this.budgetBytes,
    required this.durationSeconds,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.sourceFps,
    required this.outputWidth,
    required this.outputHeight,
    required this.outputFps,
    required this.resize,
    required this.capFps,
    required this.videoKbps,
    required this.audioKbps,
    required this.audioRequestedKbps,
    required this.audioSourceKbps,
    required this.hasAudio,
    required this.bitsPerPixel,
    this.audioTracks = const [],
    this.cropFilter,
    this.canvasComposition,
    this.trimmed = false,
    this.trimStart = 0,
  });

  final int limitBytes;

  /// Target size for the encoded output, with container/bitrate headroom.
  final int budgetBytes;
  final double durationSeconds;
  final int sourceWidth;
  final int sourceHeight;
  final double sourceFps;
  final int outputWidth;
  final int outputHeight;
  final double outputFps;
  final bool resize;
  final bool capFps;
  final int videoKbps;

  /// Actual audio bitrate used in the plan (after all caps).
  final int audioKbps;

  /// Audio bitrate requested by the selected mode before it was capped to the
  /// source audio bitrate.
  final int audioRequestedKbps;

  /// Source audio bitrate in kbps (0 when unknown).
  final int audioSourceKbps;

  final bool hasAudio;
  final double bitsPerPixel;

  /// Audible tracks (with gain) mixed into the single output audio stream.
  /// Empty when there is no audio or every track is muted.
  final List<AudioMixTrack> audioTracks;

  /// Source crop filter (`crop=w:h:x:y`) when a simple in-frame crop is
  /// applied, else null.
  final String? cropFilter;

  /// Canvas composition when the output frame extends beyond the source video.
  final CanvasComposition? canvasComposition;

  /// Whether an export segment (trim) is applied.
  final bool trimmed;
  final double trimStart;

  /// True when the requested audio bitrate was higher than the source audio
  /// bitrate and was lowered to the source value for the calculation.
  bool get audioCappedBySource =>
      hasAudio && audioSourceKbps > 0 && audioKbps < audioRequestedKbps;

  int get totalKbps => videoKbps + audioKbps;

  List<String> get videoFilters => canvasComposition != null
      ? const []
      : [
          if (capFps) 'fps=${_formatNumber(outputFps)}',
          if (cropFilter != null) cropFilter!,
          if (resize) 'scale=$outputWidth:$outputHeight:flags=lanczos',
        ];
}

class EncodeProgress {
  const EncodeProgress({
    required this.attempt,
    required this.pass,
    required this.passCount,
    required this.passFraction,
    required this.overallFraction,
    required this.speed,
    required this.elapsed,
    this.eta,
  });

  final int attempt;
  final int pass;
  final int passCount;
  final double passFraction;
  final double overallFraction;

  /// Encoding speed multiplier reported by FFmpeg (1.0 = realtime).
  final double speed;
  final Duration elapsed;
  final Duration? eta;
}

class WaitStatus {
  const WaitStatus({
    required this.sizeBytes,
    required this.locked,
    required this.stableSeconds,
    required this.waited,
  });

  final int sizeBytes;
  final bool locked;

  /// How long the file has stayed unchanged (size + mtime) so far.
  final double stableSeconds;
  final Duration waited;
}

class CompressionResult {
  const CompressionResult({
    required this.inputPath,
    required this.outputPath,
    required this.inputBytes,
    required this.outputBytes,
    required this.limitMB,
    required this.limitBytes,
    required this.elapsed,
    this.skipped = false,
    this.media,
    this.plan,
    this.attempts = 0,
  });

  final String inputPath;
  final String outputPath;
  final int inputBytes;
  final int outputBytes;
  final double limitMB;
  final int limitBytes;
  final Duration elapsed;

  /// True when the source already fits the limit and was not re-encoded.
  final bool skipped;
  final MediaInfo? media;
  final CompressionPlan? plan;
  final int attempts;

  double get savedFraction => inputBytes <= 0 ? 0 : math.max(0, 1 - outputBytes / inputBytes);
}

class Clip8Exception implements Exception {
  Clip8Exception(this.message);
  final String message;

  @override
  String toString() => message;
}

class CancelledException implements Exception {
  const CancelledException();

  @override
  String toString() => S.cancelled;
}

String _formatNumber(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}
