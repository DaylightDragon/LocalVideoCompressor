import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ffmpeg.dart';
import 'formatting.dart';
import 'l10n.dart';
import 'logger.dart';
import 'models.dart';
import 'platform/android_native.dart';

/// YouTube URL helpers. Supports watch, youtu.be, Shorts, live, embed, v,
/// m.youtube.com, music.youtube.com and youtube-nocookie.com links, including
/// links embedded in arbitrary pasted/dragged text.
final RegExp _youTubeUrlPattern = RegExp(
  r'''(?:https?://)?(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be|youtube-nocookie\.com)/[^\s<>"']+''',
  caseSensitive: false,
);

final RegExp _youTubeHostPattern = RegExp(
  r'(?:^|[/\s.])(?:youtube\.com|youtu\.be|youtube-nocookie\.com)(?:/|$)',
  caseSensitive: false,
);

final RegExp _youTubeIdPattern = RegExp(r'^[A-Za-z0-9_-]{11}$');

bool isYouTubeId(String value) => _youTubeIdPattern.hasMatch(value);

/// True when the text looks like it contains a YouTube link (even an
/// unsupported one such as a bare playlist), so paste/drop can route it to the
/// YouTube tab instead of ignoring it.
bool looksLikeYouTubeText(String text) => _youTubeHostPattern.hasMatch(text.trim());

String canonicalYouTubeUrl(String videoId) => 'https://www.youtube.com/watch?v=$videoId';

/// Extracts the 11-character video id from a YouTube URL or arbitrary text.
String? extractYouTubeVideoId(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final matches = _youTubeUrlPattern.allMatches(text).map((m) => m.group(0)!).toList();
  final candidates = matches.isNotEmpty
      ? matches
      : (text.startsWith('http') || looksLikeYouTubeText(text) ? [text] : const <String>[]);
  for (var candidate in candidates) {
    candidate = candidate.trim().replaceAll(RegExp(r'[)\]}>.,;]+$'), '');
    final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(candidate);
    final uri = Uri.tryParse(hasScheme ? candidate : 'https://$candidate');
    if (uri == null) continue;
    final host = uri.host.toLowerCase();
    if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.isNotEmpty && isYouTubeId(segments.first)) return segments.first;
      continue;
    }
    final isYouTubeHost = host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtube-nocookie.com' ||
        host.endsWith('.youtube-nocookie.com');
    if (!isYouTubeHost) continue;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty) {
      final first = segments.first.toLowerCase();
      if ((first == 'shorts' ||
              first == 'live' ||
              first == 'embed' ||
              first == 'v' ||
              first == 'e') &&
          segments.length >= 2 &&
          isYouTubeId(segments[1])) {
        return segments[1];
      }
    }
    final queryId = uri.queryParameters['v'];
    if (queryId != null && isYouTubeId(queryId)) return queryId;
  }
  if (isYouTubeId(text)) return text;
  return null;
}

String? extractYouTubeUrl(String input) {
  final id = extractYouTubeVideoId(input);
  return id == null ? null : canonicalYouTubeUrl(id);
}

/// Source height cap passed to yt-dlp. Output ceiling 720p keeps a ~1080p
/// source because YouTube labels ultrawide 1920x696 as "1080p" and the 720p
/// label can be only 1280x464.
int sourceHeightCap(int outputMaxHeight) {
  final wanted = (outputMaxHeight * 1.5).round();
  return wanted.clamp(720, 2160);
}

String youTubeFormatSelector(int outputMaxHeight) {
  final cap = sourceHeightCap(outputMaxHeight);
  return 'bestvideo[height<=$cap]+bestaudio/best[height<=$cap]/bestvideo+bestaudio/best';
}

/// Tolerance for comparing requested/cached segment bounds in seconds.
/// Keeps e.g. 1.1–5 equal to itself despite floating-point representation.
const double kYouTubeRangeEpsilon = 1e-6;

/// A requested or stored time range of the original video, in seconds.
class YouTubeRange {
  const YouTubeRange({required this.start, required this.end});

  final double start;
  final double end;

  double get duration => end - start;

  bool contains(YouTubeRange other, {double epsilon = kYouTubeRangeEpsilon}) =>
      start <= other.start + epsilon && end + epsilon >= other.end;

  /// Stable identity used in manifest keys/hashes.
  String get encoded => '${start.toStringAsFixed(3)}-${end.toStringAsFixed(3)}';

  /// Safe for Windows file names (no colons).
  String get fileTag {
    String trim(double value) {
      var text = value.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
      if (text.endsWith('.')) text = text.substring(0, text.length - 1);
      return text.isEmpty ? '0' : text;
    }

    return '[${trim(start)}-${trim(end)}s]';
  }

  @override
  bool operator ==(Object other) =>
      other is YouTubeRange &&
      (start - other.start).abs() <= kYouTubeRangeEpsilon &&
      (end - other.end).abs() <= kYouTubeRangeEpsilon;

  @override
  int get hashCode => Object.hash((start * 1000).round(), (end * 1000).round());
}

enum YouTubeRangeError { none, invalidTime, order, bounds }

class YouTubeRangeResolution {
  const YouTubeRangeResolution(this.range, this.error);
  final YouTubeRange? range;
  final YouTubeRangeError error;
  bool get isValid => error == YouTubeRangeError.none;
}

double _roundYouTubeTime(double seconds) => (seconds * 1000).round() / 1000.0;

/// Parses `HH:MM:SS(.fff)`, `MM:SS(.fff)` or seconds (`SS(.fff)`); returns
/// null for empty text and throws [FormatException] for malformed input.
double? parseYouTubeTime(String raw) {
  final text = raw.trim().replaceAll(',', '.');
  if (text.isEmpty) return null;
  if (!RegExp(r'^[0-9]+(\.[0-9]+)?$|^[0-9]+(:[0-9]+){1,2}(\.[0-9]+)?$').hasMatch(text)) {
    throw const FormatException('invalid time');
  }
  final parts = text.split(':');
  double total = 0;
  if (parts.length == 1) {
    total = double.parse(parts[0]);
  } else if (parts.length == 2) {
    final minutes = int.parse(parts[0]);
    final seconds = double.parse(parts[1]);
    if (minutes >= 60 || seconds >= 60) throw const FormatException('invalid time');
    total = minutes * 60 + seconds;
  } else if (parts.length == 3) {
    final hours = int.parse(parts[0]);
    final minutes = int.parse(parts[1]);
    final seconds = double.parse(parts[2]);
    if (minutes >= 60 || seconds >= 60) throw const FormatException('invalid time');
    total = hours * 3600 + minutes * 60 + seconds;
  } else {
    throw const FormatException('invalid time');
  }
  if (!total.isFinite || total < 0) throw const FormatException('invalid time');
  return total;
}

/// Resolves the two range fields against the video duration. Empty fields mean
/// the whole video; a full-video range is normalized to null.
YouTubeRangeResolution resolveYouTubeRange({
  required double durationSeconds,
  String startText = '',
  String endText = '',
}) {
  double? startParsed;
  double? endParsed;
  try {
    startParsed = parseYouTubeTime(startText);
    endParsed = parseYouTubeTime(endText);
  } on FormatException {
    return const YouTubeRangeResolution(null, YouTubeRangeError.invalidTime);
  }
  if (startParsed == null && endParsed == null) {
    return const YouTubeRangeResolution(null, YouTubeRangeError.none);
  }
  if (!durationSeconds.isFinite || durationSeconds <= 0) {
    return const YouTubeRangeResolution(null, YouTubeRangeError.bounds);
  }
  final start = _roundYouTubeTime(startParsed ?? 0.0);
  var end = endParsed == null ? durationSeconds : _roundYouTubeTime(endParsed);
  if (start < 0 ||
      end < 0 ||
      start >= durationSeconds - kYouTubeRangeEpsilon ||
      end > durationSeconds + kYouTubeRangeEpsilon) {
    return const YouTubeRangeResolution(null, YouTubeRangeError.bounds);
  }
  if (end > durationSeconds) end = durationSeconds;
  if (end <= start + kYouTubeRangeEpsilon) {
    return const YouTubeRangeResolution(null, YouTubeRangeError.order);
  }
  if (start <= kYouTubeRangeEpsilon && end >= durationSeconds - kYouTubeRangeEpsilon) {
    return const YouTubeRangeResolution(null, YouTubeRangeError.none);
  }
  return YouTubeRangeResolution(YouTubeRange(start: start, end: end), YouTubeRangeError.none);
}

/// Human-readable time for UI/library labels (fractional seconds trimmed).
String formatYouTubeTime(double seconds) {
  final totalMs = (seconds.clamp(0.0, double.infinity) * 1000).round();
  final hours = totalMs ~/ 3600000;
  final minutes = (totalMs ~/ 60000) % 60;
  final secs = (totalMs ~/ 1000) % 60;
  final millis = totalMs % 1000;
  final buffer = StringBuffer();
  if (hours > 0) {
    buffer.write('$hours:');
    buffer.write(minutes.toString().padLeft(2, '0'));
  } else {
    buffer.write(minutes);
  }
  buffer.write(':');
  buffer.write(secs.toString().padLeft(2, '0'));
  if (millis > 0) {
    var frac = millis.toString().padLeft(3, '0');
    frac = frac.replaceFirst(RegExp(r'0+$'), '');
    if (frac.isNotEmpty) buffer.write('.$frac');
  }
  return buffer.toString();
}

String formatYouTubeRangeLabel(YouTubeRange range) =>
    '${formatYouTubeTime(range.start)}–${formatYouTubeTime(range.end)}';

/// Timestamp format accepted by yt-dlp `--download-sections` time ranges.
String youTubeSectionTime(double seconds) {
  final totalMs = (seconds.clamp(0.0, double.infinity) * 1000).round();
  final hours = totalMs ~/ 3600000;
  final minutes = (totalMs ~/ 60000) % 60;
  final secs = (totalMs ~/ 1000) % 60;
  final millis = totalMs % 1000;
  return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}'
      '${millis > 0 ? '.${millis.toString().padLeft(3, '0')}' : ''}';
}

int youTubeCodecRank(String codec) {
  final c = codec.trim().toLowerCase();
  if (c.startsWith('av01') || c.startsWith('av1')) return 3;
  if (c.startsWith('vp09') || c.startsWith('vp9')) return 2;
  if (c.startsWith('avc1') || c.startsWith('h264')) return 1;
  return 0;
}

class YouTubeFormat {
  const YouTubeFormat({
    required this.formatId,
    required this.ext,
    required this.vcodec,
    required this.acodec,
    required this.protocol,
    this.formatNote = '',
    this.width,
    this.height,
    this.fps,
    this.tbr,
    this.abr,
    this.fileSize,
    this.approxBytes,
    this.language = '',
    this.dynamicRange = '',
  });

  final String formatId;
  final String ext;
  final String vcodec;
  final String acodec;
  final String protocol;
  final String formatNote;
  final int? width;
  final int? height;
  final double? fps;
  final double? tbr;
  final double? abr;
  final int? fileSize;
  final int? approxBytes;
  final String language;
  final String dynamicRange;

  bool get hasVideo => vcodec.isNotEmpty && vcodec != 'none';
  bool get hasAudio => acodec.isNotEmpty && acodec != 'none';
  bool get isStoryboard =>
      protocol == 'mhtml' || formatNote.toLowerCase().contains('storyboard');

  int? get sizeBytes {
    final value = approxBytes ?? fileSize;
    return value != null && value > 0 ? value : null;
  }

  factory YouTubeFormat.fromJson(Map<String, dynamic> json) {
    return YouTubeFormat(
      formatId: json['format_id']?.toString() ?? '',
      ext: json['ext']?.toString() ?? '',
      vcodec: json['vcodec']?.toString() ?? '',
      acodec: json['acodec']?.toString() ?? '',
      protocol: json['protocol']?.toString() ?? '',
      formatNote: json['format_note']?.toString() ?? '',
      width: _asInt(json['width']),
      height: _asInt(json['height']),
      fps: _asDouble(json['fps']),
      tbr: _asDouble(json['tbr']),
      abr: _asDouble(json['abr']),
      fileSize: _asInt(json['filesize']),
      approxBytes: _asInt(json['filesize_approx']),
      language: json['language']?.toString() ?? '',
      dynamicRange: json['dynamic_range']?.toString() ?? '',
    );
  }
}

/// One selectable audio track/language offered by YouTube (separate DASH
/// audio formats such as English original, Turkish or Spanish dubs).
class YouTubeAudioTrack {
  const YouTubeAudioTrack({
    required this.id,
    required this.languageCode,
    required this.label,
    required this.acodec,
    required this.abr,
    required this.approxBytes,
    required this.isDefault,
  });

  final String id;
  final String languageCode;
  final String label;
  final String acodec;
  final double? abr;
  final int? approxBytes;
  final bool isDefault;

  int? get kbps => abr?.round();

  Map<String, dynamic> toJson() => {
        'id': id,
        'language': languageCode,
        'label': label,
        'acodec': acodec,
        'abr': abr,
        'approxBytes': approxBytes,
        'isDefault': isDefault,
      };

  factory YouTubeAudioTrack.fromJson(Map<String, dynamic> json) {
    return YouTubeAudioTrack(
      id: json['id']?.toString() ?? '',
      languageCode: json['language']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      acodec: json['acodec']?.toString() ?? '',
      abr: _asDouble(json['abr']),
      approxBytes: _asInt(json['approxBytes']),
      isDefault: json['isDefault'] == true,
    );
  }
}

String youTubeAudioTrackLabel(YouTubeFormat format) {
  final note = format.formatNote.trim();
  if (note.isNotEmpty) {
    final head = note.split(',').first.trim();
    if (head.isNotEmpty) return head;
  }
  final language = format.language.trim();
  if (language.isNotEmpty) return language.toUpperCase();
  return S.youtubeUnknownAudioTrack;
}

List<YouTubeAudioTrack> buildYouTubeAudioTracks(
  List<YouTubeFormat> formats, {
  String? selectedId,
  bool selectedIsDefault = false,
}) {
  final groups = <String, YouTubeAudioTrack>{};
  int score(YouTubeAudioTrack track) {
    var value = ((track.abr ?? 0) * 10).round();
    if (track.isDefault) value += 100000;
    if (selectedId != null && track.id == selectedId) value += 1000000;
    return value;
  }

  for (final format in formats) {
    if (format.hasVideo || !format.hasAudio || format.formatId.isEmpty) continue;
    final label = youTubeAudioTrackLabel(format);
    final language = format.language.trim().toLowerCase();
    final key = language.isNotEmpty ? language : label.toLowerCase();
    final candidate = YouTubeAudioTrack(
      id: format.formatId,
      languageCode: format.language,
      label: label,
      acodec: format.acodec,
      abr: format.abr ?? format.tbr,
      approxBytes: format.sizeBytes,
      isDefault: format.formatNote.toLowerCase().contains('default') ||
          (selectedId != null && format.formatId == selectedId && selectedIsDefault),
    );
    final existing = groups[key];
    if (existing == null || score(candidate) > score(existing)) {
      groups[key] = candidate;
    }
  }
  final list = groups.values.toList();
  list.sort((a, b) {
    final aSelected = selectedId != null && a.id == selectedId;
    final bSelected = selectedId != null && b.id == selectedId;
    if (aSelected != bSelected) return aSelected ? -1 : 1;
    if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
    if (a.isDefault && b.isDefault) return a.label.compareTo(b.label);
    return a.label.compareTo(b.label);
  });
  return list;
}

/// Parsed yt-dlp metadata for one video and the chosen download source.
class YouTubeInfo {
  const YouTubeInfo({
    required this.id,
    required this.title,
    required this.uploader,
    required this.durationSeconds,
    required this.webpageUrl,
    required this.thumbnailUrl,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.sourceFps,
    required this.sourceFormatId,
    required this.sourceFormatLabel,
    required this.sourceVideoFormatId,
    required this.sourceAudioFormatId,
    required this.sourceSelector,
    required this.sourceExt,
    required this.sourceVcodec,
    required this.sourceAcodec,
    required this.sourceAudioLanguage,
    required this.selectedAudioLabel,
    required this.selectedAudioIsDefault,
    required this.estimatedBytes,
    required this.audioKbps,
    required this.heightCap,
    required this.isLive,
    required this.ageLimit,
    required this.formats,
    required this.audioTracks,
    required this.availableVideoQualities,
    required this.maxAudioKbps,
    this.rangeStart,
    this.rangeEnd,
  });

  final String id;
  final String title;
  final String uploader;
  final double durationSeconds;
  final String webpageUrl;
  final String thumbnailUrl;
  final int sourceWidth;
  final int sourceHeight;
  final double sourceFps;
  final String sourceFormatId;
  final String sourceFormatLabel;

  /// Exact yt-dlp format ids for the selected video and (separate) audio.
  final String sourceVideoFormatId;
  final String sourceAudioFormatId;
  final String sourceSelector;
  final String sourceExt;
  final String sourceVcodec;
  final String sourceAcodec;
  final String sourceAudioLanguage;
  final String selectedAudioLabel;
  final bool selectedAudioIsDefault;
  final int? estimatedBytes;
  final int? audioKbps;
  final int heightCap;
  final bool isLive;
  final int ageLimit;
  final List<YouTubeFormat> formats;
  final List<YouTubeAudioTrack> audioTracks;
  final List<String> availableVideoQualities;
  final int? maxAudioKbps;

  /// Requested download segment in original-video seconds; both null = whole
  /// video. Always within 0..[durationSeconds].
  final double? rangeStart;
  final double? rangeEnd;

  bool get hasRange => rangeStart != null && rangeEnd != null;

  YouTubeRange? get range =>
      hasRange ? YouTubeRange(start: rangeStart!, end: rangeEnd!) : null;

  /// Duration of the source that will actually be downloaded/compressed.
  double get effectiveDurationSeconds => hasRange ? (rangeEnd! - rangeStart!) : durationSeconds;

  /// Size estimate for the requested range (scaled from the whole-video
  /// estimate); falls back to the whole estimate when duration is unknown.
  int? get effectiveEstimatedBytes {
    final full = estimatedBytes;
    if (full == null || full <= 0) return full;
    if (!hasRange || durationSeconds <= 0) return full;
    final fraction = (effectiveDurationSeconds / durationSeconds).clamp(0.0, 1.0);
    return (full * fraction).round();
  }

  bool get hasVideo => sourceWidth > 0 && sourceHeight > 0;
  bool get hasAudio => sourceAcodec.isNotEmpty && sourceAcodec != 'none';
  bool get hasEstimatedSize => (estimatedBytes ?? 0) > 0;

  /// Cache identity for "same link + same parameters": exact format ids
  /// (video quality + audio language/bitrate) pick the same streams.
  String get signature => sourceSelector.isNotEmpty ? sourceSelector : sourceFormatId;

  YouTubeInfo withRange(YouTubeRange? next) {
    final nextStart = next?.start;
    final nextEnd = next?.end;
    if (nextStart == rangeStart && nextEnd == rangeEnd) return this;
    return _copyInfo(nextRangeStart: nextStart, nextRangeEnd: nextEnd, replaceRange: true);
  }

  YouTubeInfo withAudioTrack(YouTubeAudioTrack track) {
    final videoIdPart = sourceVideoFormatId.isNotEmpty
        ? sourceVideoFormatId
        : (sourceSelector.contains('+') ? sourceSelector.split('+').first : sourceSelector);
    final selector = track.id.isEmpty
        ? sourceSelector
        : (videoIdPart.isNotEmpty ? '$videoIdPart+${track.id}' : track.id);
    int? videoBytes;
    for (final format in formats) {
      if (format.formatId == sourceVideoFormatId && format.hasVideo) {
        videoBytes = format.sizeBytes;
        break;
      }
    }
    int? estimatedForTrack;
    if (videoBytes != null) {
      final audioBytes = track.approxBytes ??
          (track.abr != null && track.abr! > 0 && durationSeconds > 0
              ? (track.abr! * 1000.0 / 8.0 * durationSeconds).round()
              : null);
      if (audioBytes != null && audioBytes > 0) {
        estimatedForTrack = videoBytes + audioBytes;
      }
    }
    final estimate = estimatedForTrack ?? estimatedBytes;
    return YouTubeInfo(
      id: id,
      title: title,
      uploader: uploader,
      durationSeconds: durationSeconds,
      webpageUrl: webpageUrl,
      thumbnailUrl: thumbnailUrl,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      sourceFps: sourceFps,
      sourceFormatId: selector,
      sourceFormatLabel: sourceFormatLabel,
      sourceVideoFormatId: videoIdPart,
      sourceAudioFormatId: track.id,
      sourceSelector: selector,
      sourceExt: sourceExt,
      sourceVcodec: sourceVcodec,
      sourceAcodec: track.acodec,
      sourceAudioLanguage: track.label,
      selectedAudioLabel: track.label,
      selectedAudioIsDefault: track.isDefault,
      estimatedBytes: estimate,
      audioKbps: track.abr?.round() ?? audioKbps,
      heightCap: heightCap,
      isLive: isLive,
      ageLimit: ageLimit,
      formats: formats,
      audioTracks: audioTracks,
      availableVideoQualities: availableVideoQualities,
      maxAudioKbps: maxAudioKbps,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
    );
  }

  /// Re-selects the best video format for a different output ceiling (the
  /// local "Source ceiling" override) without refetching metadata. Audio track
  /// selection is preserved.
  YouTubeInfo withOutputCeiling(int outputCeiling) {
    final cap = sourceHeightCap(outputCeiling);
    if (formats.isEmpty) return this;
    final videoFormats = formats
        .where((f) =>
            f.hasVideo &&
            f.width != null &&
            f.height != null &&
            f.width! > 0 &&
            f.height! > 0)
        .toList();
    if (videoFormats.isEmpty) return this;
    final sourcePool = sourceAudioFormatId.isEmpty && hasAudio
        ? videoFormats.where((f) => f.hasAudio).toList()
        : videoFormats;
    final usable = sourcePool.isNotEmpty ? sourcePool : videoFormats;
    final underCap = usable.where((f) => f.height! <= cap).toList();
    final pool = underCap.isNotEmpty ? underCap : usable;
    int codecRank(YouTubeFormat f) {
      final c = f.vcodec.toLowerCase();
      if (c.startsWith('av01') || c.startsWith('av1')) return 3;
      if (c.startsWith('vp09') || c.startsWith('vp9')) return 2;
      if (c.startsWith('avc1') || c.startsWith('h264')) return 1;
      return 0;
    }

    pool.sort((a, b) {
      final areaA = a.width! * a.height!;
      final areaB = b.width! * b.height!;
      if (areaA != areaB) return areaB.compareTo(areaA);
      final fpsA = a.fps ?? sourceFps;
      final fpsB = b.fps ?? sourceFps;
      if ((fpsA - fpsB).abs() > 0.01) return fpsB.compareTo(fpsA);
      final codec = codecRank(b).compareTo(codecRank(a));
      if (codec != 0) return codec;
      final heightCompare = b.height!.compareTo(a.height!);
      if (heightCompare != 0) return heightCompare;
      return (b.tbr ?? 0).compareTo(a.tbr ?? 0);
    });
    final best = pool.first;
    if (best.formatId == sourceVideoFormatId) {
      if (heightCap == cap) return this;
      return _copyInfo(heightCap: cap);
    }
    final selector = sourceAudioFormatId.isNotEmpty
        ? '${best.formatId}+$sourceAudioFormatId'
        : best.formatId;
    final videoBytes = best.sizeBytes;
    int? estimate;
    if (videoBytes != null) {
      YouTubeAudioTrack? track;
      for (final candidate in audioTracks) {
        if (candidate.id == sourceAudioFormatId) {
          track = candidate;
          break;
        }
      }
      int? audioBytes;
      if (sourceAudioFormatId.isNotEmpty) {
        audioBytes = track?.approxBytes ??
            (track?.abr != null && track!.abr! > 0 && durationSeconds > 0
                ? (track.abr! * 1000.0 / 8.0 * durationSeconds).round()
                : null);
      }
      if (audioBytes == null && sourceAudioFormatId.isEmpty) audioBytes = 0;
      if (audioBytes != null) estimate = videoBytes + audioBytes;
    }
    return _copyInfo(
      heightCap: cap,
      sourceWidth: best.width ?? sourceWidth,
      sourceHeight: best.height ?? sourceHeight,
      sourceFps: (best.fps != null && best.fps! > 0) ? best.fps! : sourceFps,
      sourceFormatId: selector,
      sourceVideoFormatId: best.formatId,
      sourceSelector: selector,
      sourceExt: best.ext.isNotEmpty ? best.ext : sourceExt,
      sourceVcodec: best.vcodec,
      estimatedBytes: estimate ?? estimatedBytes,
    );
  }

  YouTubeInfo _copyInfo({
    int? heightCap,
    int? sourceWidth,
    int? sourceHeight,
    double? sourceFps,
    String? sourceFormatId,
    String? sourceVideoFormatId,
    String? sourceSelector,
    String? sourceExt,
    String? sourceVcodec,
    int? estimatedBytes,
    double? nextRangeStart,
    double? nextRangeEnd,
    bool replaceRange = false,
  }) {
    return YouTubeInfo(
      id: id,
      title: title,
      uploader: uploader,
      durationSeconds: durationSeconds,
      webpageUrl: webpageUrl,
      thumbnailUrl: thumbnailUrl,
      sourceWidth: sourceWidth ?? this.sourceWidth,
      sourceHeight: sourceHeight ?? this.sourceHeight,
      sourceFps: sourceFps ?? this.sourceFps,
      sourceFormatId: sourceFormatId ?? this.sourceFormatId,
      sourceFormatLabel: sourceFormatLabel,
      sourceVideoFormatId: sourceVideoFormatId ?? this.sourceVideoFormatId,
      sourceAudioFormatId: sourceAudioFormatId,
      sourceSelector: sourceSelector ?? this.sourceSelector,
      sourceExt: sourceExt ?? this.sourceExt,
      sourceVcodec: sourceVcodec ?? this.sourceVcodec,
      sourceAcodec: sourceAcodec,
      sourceAudioLanguage: sourceAudioLanguage,
      selectedAudioLabel: selectedAudioLabel,
      selectedAudioIsDefault: selectedAudioIsDefault,
      estimatedBytes: estimatedBytes ?? this.estimatedBytes,
      audioKbps: audioKbps,
      heightCap: heightCap ?? this.heightCap,
      isLive: isLive,
      ageLimit: ageLimit,
      formats: formats,
      audioTracks: audioTracks,
      availableVideoQualities: availableVideoQualities,
      maxAudioKbps: maxAudioKbps,
      rangeStart: replaceRange ? nextRangeStart : rangeStart,
      rangeEnd: replaceRange ? nextRangeEnd : rangeEnd,
    );
  }

  /// MediaInfo approximation used to preview the compression plan before the
  /// source is downloaded (respects the requested range).
  MediaInfo toPredictedMedia({int? fileSizeBytes}) {
    return MediaInfo(
      path: 'https://www.youtube.com/watch?v=$id',
      fileSizeBytes: fileSizeBytes ?? effectiveEstimatedBytes ?? 0,
      durationSeconds: effectiveDurationSeconds,
      width: sourceWidth,
      height: sourceHeight,
      fps: sourceFps,
      videoCodec: sourceVcodec,
      hasAudio: hasAudio,
      audioChannels: hasAudio ? 2 : 0,
      audioSampleRate: hasAudio ? 48000 : 0,
      sourceAudioKbps: audioKbps ?? 0,
    );
  }
}

YouTubeInfo parseYouTubeInfo(Map<String, dynamic> raw, {required int heightCap}) {
  var json = raw;
  final entries = json['entries'];
  if ((json['id'] == null || json['formats'] == null) && entries is List && entries.isNotEmpty) {
    final first = entries.first;
    if (first is Map) {
      json = Map<String, dynamic>.from(first);
    }
  }
  if (json['id'] == null && json['title'] == null) {
    throw Clip8Exception(S.youtubeInvalidMetadata);
  }

  final allFormats = <YouTubeFormat>[];
  final rawFormats = json['formats'];
  if (rawFormats is List) {
    for (final item in rawFormats) {
      if (item is Map) {
        final format = YouTubeFormat.fromJson(Map<String, dynamic>.from(item));
        if (!format.isStoryboard) allFormats.add(format);
      }
    }
  }

  final requested = <YouTubeFormat>[];
  final rawRequested = json['requested_formats'];
  if (rawRequested is List) {
    for (final item in rawRequested) {
      if (item is Map) {
        requested.add(YouTubeFormat.fromJson(Map<String, dynamic>.from(item)));
      }
    }
  }

  YouTubeFormat? selectedVideo;
  YouTubeFormat? selectedAudio;
  for (final format in requested) {
    if (format.hasVideo && selectedVideo == null) selectedVideo = format;
    if (format.hasAudio && selectedAudio == null) selectedAudio = format;
  }
  final formatId = json['format_id']?.toString() ?? '';
  if (requested.isEmpty) {
    final topId = formatId.split('+').first;
    for (final format in allFormats) {
      if (format.formatId == topId && format.hasVideo) {
        selectedVideo = format;
        break;
      }
    }
    if (selectedVideo != null && selectedVideo.hasAudio) selectedAudio = selectedVideo;
  }

  String sourceSelector = '';
  if (requested.length > 1) {
    sourceSelector = requested
        .map((f) => f.formatId)
        .where((id) => id.isNotEmpty)
        .join('+');
  } else if (requested.length == 1) {
    sourceSelector = requested.first.formatId;
  } else {
    sourceSelector = formatId;
  }
  if (sourceSelector.isEmpty) sourceSelector = youTubeFormatSelector(heightCap);

  final width = selectedVideo?.width ?? _asInt(json['width']) ?? 0;
  final height = selectedVideo?.height ?? _asInt(json['height']) ?? 0;
  var fps = selectedVideo?.fps ?? _asDouble(json['fps']) ?? 30.0;
  if (!fps.isFinite || fps <= 0) fps = 30.0;

  var vcodec = selectedVideo?.vcodec ?? json['vcodec']?.toString() ?? '';
  if (vcodec == 'none') vcodec = '';
  var acodec = selectedAudio?.acodec ??
      (selectedVideo != null && selectedVideo.hasAudio
          ? selectedVideo.acodec
          : json['acodec']?.toString() ?? '');
  if (acodec == 'none') acodec = '';

  int? estimatedBytes = _asInt(json['filesize_approx']) ?? _asInt(json['filesize']);
  if (estimatedBytes == null || estimatedBytes <= 0) {
    var sum = 0;
    var any = false;
    for (final format in requested) {
      final size = format.sizeBytes;
      if (size != null) {
        sum += size;
        any = true;
      }
    }
    if (any) estimatedBytes = sum;
  }

  final audioKbps = selectedAudio?.abr?.round() ?? _asDouble(json['abr'])?.round();
  final audioLanguage = selectedAudio?.formatNote.isNotEmpty == true
      ? selectedAudio!.formatNote
      : (selectedAudio?.language ?? '');
  final videoFormatId = selectedVideo?.formatId.isNotEmpty == true
      ? selectedVideo!.formatId
      : (formatId.contains('+') ? formatId.split('+').first : formatId);
  final audioOnlyId = selectedAudio != null && selectedAudio.hasAudio && !selectedAudio.hasVideo
      ? selectedAudio.formatId
      : '';
  final selectedAudioIsDefault = audioLanguage.toLowerCase().contains('default') ||
      (selectedAudio?.formatNote.toLowerCase().contains('default') ?? false);
  final selectedAudioLabel = selectedAudio != null && selectedAudio.hasAudio
      ? youTubeAudioTrackLabel(selectedAudio)
      : '';
  final audioTracks = buildYouTubeAudioTracks(
    allFormats,
    selectedId: audioOnlyId.isNotEmpty ? audioOnlyId : null,
    selectedIsDefault: selectedAudioIsDefault,
  );

  final thumbnail = json['thumbnail']?.toString() ??
      (json['thumbnails'] is List && (json['thumbnails'] as List).isNotEmpty
          ? ((json['thumbnails'] as List).last is Map
              ? ((json['thumbnails'] as List).last as Map)['url']?.toString() ?? ''
              : '')
          : '');

  final qualityByLabel = <String, int>{};
  final notedQualities = <String, int>{};
  for (final format in allFormats) {
    if (!format.hasVideo) continue;
    final heightValue = format.height ?? 0;
    final note = format.formatNote.trim();
    if (RegExp(r'p\d*$').hasMatch(note)) {
      final prev = notedQualities[note] ?? 0;
      if (heightValue > prev) notedQualities[note] = heightValue;
    }
  }
  if (notedQualities.isNotEmpty) {
    qualityByLabel.addAll(notedQualities);
  } else {
    for (final format in allFormats) {
      if (!format.hasVideo) continue;
      final heightValue = format.height ?? 0;
      if (heightValue <= 0) continue;
      final widthValue = format.width ?? 0;
      final label = widthValue > 0 ? '$widthValue×$heightValue' : '${heightValue}p';
      final prev = qualityByLabel[label] ?? 0;
      if (heightValue > prev) qualityByLabel[label] = heightValue;
    }
  }
  final qualities = qualityByLabel.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final availableQualities = qualities.take(10).map((e) => e.key).toList(growable: false);

  int? maxAudioKbps;
  for (final format in allFormats) {
    if (format.hasVideo || !format.hasAudio) continue;
    final abr = format.abr?.round();
    if (abr != null && abr > 0 && (maxAudioKbps == null || abr > maxAudioKbps)) {
      maxAudioKbps = abr;
    }
  }

  final liveStatus = json['live_status']?.toString() ?? '';
  final isLive = json['is_live'] == true ||
      liveStatus == 'is_live' ||
      liveStatus == 'is_upcoming' ||
      liveStatus == 'post_live';

  final duration = _asDouble(json['duration']) ?? 0.0;
  final id = json['id']?.toString() ?? '';
  final title = (json['title']?.toString() ?? '').trim();

  return YouTubeInfo(
    id: id,
    title: title.isEmpty ? id : title,
    uploader: (json['uploader']?.toString() ?? json['channel']?.toString() ?? '').trim(),
    durationSeconds: duration,
    webpageUrl: json['webpage_url']?.toString() ?? canonicalYouTubeUrl(id),
    thumbnailUrl: thumbnail,
    sourceWidth: width,
    sourceHeight: height,
    sourceFps: fps,
    sourceFormatId: formatId.isEmpty ? sourceSelector : formatId,
    sourceFormatLabel: json['format']?.toString() ?? '',
    sourceVideoFormatId: videoFormatId,
    sourceAudioFormatId: audioOnlyId,
    sourceSelector: sourceSelector,
    sourceExt: requested.isNotEmpty
        ? requested.first.ext
        : (json['ext']?.toString() ?? ''),
    sourceVcodec: vcodec,
    sourceAcodec: acodec,
    sourceAudioLanguage: audioLanguage,
    selectedAudioLabel: selectedAudioLabel,
    selectedAudioIsDefault: selectedAudioIsDefault,
    estimatedBytes: estimatedBytes,
    audioKbps: audioKbps,
    heightCap: heightCap,
    isLive: isLive,
    ageLimit: _asInt(json['age_limit']) ?? 0,
    formats: allFormats,
    audioTracks: audioTracks,
    availableVideoQualities: availableQualities,
    maxAudioKbps: maxAudioKbps,
  );
}

/// One downloaded YouTube/Shorts source in the persistent downloads folder,
/// shown in the YouTube tab library. The compression pass can be launched
/// directly from it; deleting it removes only the cached download.
class YouTubeLibraryItem {
  const YouTubeLibraryItem({
    required this.id,
    required this.title,
    required this.uploader,
    required this.filePath,
    required this.sizeBytes,
    required this.modified,
    required this.durationSeconds,
    required this.width,
    required this.height,
    required this.fps,
    required this.thumbnailUrl,
    required this.webpageUrl,
    required this.sourceFormatId,
    required this.sourceFormatLabel,
    required this.sourceVideoFormatId,
    required this.sourceAudioFormatId,
    required this.sourceSelector,
    required this.sourceVcodec,
    required this.sourceAcodec,
    required this.audioKbps,
    required this.audioLabel,
    required this.audioIsDefault,
    required this.estimatedBytes,
    required this.audioTracks,
    required this.availableVideoQualities,
    required this.manifestPath,
    this.rangeStart,
    this.rangeEnd,
    this.sourceDurationSeconds,
  });

  final String id;
  final String title;
  final String uploader;
  final String filePath;
  final int sizeBytes;
  final DateTime modified;
  final double durationSeconds;
  final int width;
  final int height;
  final double fps;
  final String thumbnailUrl;
  final String webpageUrl;
  final String sourceFormatId;
  final String sourceFormatLabel;
  final String sourceVideoFormatId;
  final String sourceAudioFormatId;
  final String sourceSelector;
  final String sourceVcodec;
  final String sourceAcodec;
  final int? audioKbps;
  final String audioLabel;
  final bool audioIsDefault;
  final int? estimatedBytes;
  final List<YouTubeAudioTrack> audioTracks;
  final List<String> availableVideoQualities;

  /// Manifest file that backs this entry (empty for loose files).
  final String manifestPath;

  /// Downloaded clip range in original-video seconds; null for a full-video
  /// download (old or new). [sourceDurationSeconds] is the full original
  /// video duration when known.
  final double? rangeStart;
  final double? rangeEnd;
  final double? sourceDurationSeconds;

  bool get hasRange =>
      rangeStart != null &&
      rangeEnd != null &&
      (rangeStart! > kYouTubeRangeEpsilon || rangeEnd! < (sourceDurationSeconds ?? durationSeconds) - kYouTubeRangeEpsilon);

  YouTubeRange? get range => hasRange ? YouTubeRange(start: rangeStart!, end: rangeEnd!) : null;

  String get signature => sourceSelector.isNotEmpty
      ? sourceSelector
      : (sourceFormatId.isNotEmpty ? sourceFormatId : id);

  Map<String, dynamic> toManifestJson({required String downloadedAt}) => {
        'id': id,
        'title': title,
        'uploader': uploader,
        'durationSeconds': durationSeconds,
        'width': width,
        'height': height,
        'fps': fps,
        'thumbnailUrl': thumbnailUrl,
        'webpageUrl': webpageUrl,
        'sourceFormatId': sourceFormatId,
        'sourceFormatLabel': sourceFormatLabel,
        'sourceVideoFormatId': sourceVideoFormatId,
        'sourceAudioFormatId': sourceAudioFormatId,
        'sourceSelector': sourceSelector,
        'signature': signature,
        'sourceVcodec': sourceVcodec,
        'sourceAcodec': sourceAcodec,
        'audioKbps': audioKbps,
        'audioLabel': audioLabel,
        'audioIsDefault': audioIsDefault,
        'estimatedBytes': estimatedBytes,
        'audioTracks': audioTracks.map((t) => t.toJson()).toList(),
        'availableVideoQualities': availableVideoQualities,
        'filePath': filePath,
        'downloadedAt': downloadedAt,
        if (rangeStart != null && rangeEnd != null) ...{
          'rangeStart': rangeStart,
          'rangeEnd': rangeEnd,
          'sourceDurationSeconds': sourceDurationSeconds ?? durationSeconds,
        },
      };

  static YouTubeLibraryItem? fromManifestMap(
    Map<String, dynamic> json, {
    required String manifestPath,
  }) {
    final filePathRaw = json['filePath']?.toString() ?? '';
    if (filePathRaw.isEmpty) return null;
    final filePath = p.normalize(p.absolute(filePathRaw));
    final file = File(filePath);
    if (!file.existsSync()) return null;
    FileStat stat;
    try {
      stat = file.statSync();
      if (stat.type != FileSystemEntityType.file || stat.size <= 0) return null;
    } catch (_) {
      return null;
    }
    final id = json['id']?.toString() ?? '';
    final title = json['title']?.toString().trim();
    final formatId = json['formatId']?.toString() ?? '';
    final selector = json['sourceSelector']?.toString() ??
        json['signature']?.toString() ??
        (formatId.isNotEmpty ? formatId : '');
    final audioTracksRaw = json['audioTracks'];
    final audioTracks = <YouTubeAudioTrack>[];
    if (audioTracksRaw is List) {
      for (final rawTrack in audioTracksRaw) {
        if (rawTrack is Map) {
          audioTracks.add(YouTubeAudioTrack.fromJson(Map<String, dynamic>.from(rawTrack)));
        }
      }
    }
    final qualitiesRaw = json['availableVideoQualities'];
    final qualities = <String>[];
    if (qualitiesRaw is List) {
      for (final raw in qualitiesRaw) {
        if (raw is String && raw.isNotEmpty) qualities.add(raw);
      }
    }
    final videoFormatId = json['sourceVideoFormatId']?.toString() ??
        (selector.contains('+') ? selector.split('+').first : (formatId.contains('+') ? formatId.split('+').first : ''));
    final audioFormatId = json['sourceAudioFormatId']?.toString() ??
        (selector.contains('+') ? selector.split('+').skip(1).join('+') : '');
    final durationRaw = _asDouble(json['durationSeconds']) ?? 0;
    final width = _asInt(json['width']) ?? 0;
    final height = _asInt(json['height']) ?? 0;
    final fps = _asDouble(json['fps']) ?? 0;
    final rawRangeStart = _asDouble(json['rangeStart']);
    final rawRangeEnd = _asDouble(json['rangeEnd']);
    final hasStoredRange = rawRangeStart != null &&
        rawRangeEnd != null &&
        rawRangeEnd > rawRangeStart + kYouTubeRangeEpsilon;
    final sourceDurationRaw = _asDouble(json['sourceDurationSeconds']);
    return YouTubeLibraryItem(
      id: id,
      title: (title == null || title.isEmpty) ? (id.isEmpty ? p.basenameWithoutExtension(filePath) : id) : title,
      uploader: json['uploader']?.toString() ?? '',
      filePath: filePath,
      sizeBytes: stat.size,
      modified: stat.modified,
      durationSeconds: durationRaw,
      width: width,
      height: height,
      fps: fps,
      thumbnailUrl: json['thumbnailUrl']?.toString() ?? '',
      webpageUrl: json['webpageUrl']?.toString() ??
          (id.isNotEmpty ? canonicalYouTubeUrl(id) : ''),
      sourceFormatId: json['sourceFormatId']?.toString() ?? (selector.isEmpty ? formatId : selector),
      sourceFormatLabel: json['sourceFormatLabel']?.toString() ?? '',
      sourceVideoFormatId: videoFormatId,
      sourceAudioFormatId: audioFormatId,
      sourceSelector: selector,
      sourceVcodec: json['sourceVcodec']?.toString() ?? '',
      sourceAcodec: json['sourceAcodec']?.toString() ?? '',
      audioKbps: _asInt(json['audioKbps']),
      audioLabel: json['audioLabel']?.toString() ?? json['sourceAudioLanguage']?.toString() ?? '',
      audioIsDefault: json['audioIsDefault'] == true || json['audioIsDefault'] == null,
      estimatedBytes: _asInt(json['estimatedBytes']),
      audioTracks: audioTracks,
      availableVideoQualities: qualities,
      manifestPath: manifestPath,
      rangeStart: hasStoredRange ? rawRangeStart : null,
      rangeEnd: hasStoredRange ? rawRangeEnd : null,
      sourceDurationSeconds: hasStoredRange ? (sourceDurationRaw ?? durationRaw) : null,
    );
  }

  factory YouTubeLibraryItem.fromInfo({
    required YouTubeInfo info,
    required String filePath,
    required int sizeBytes,
    required DateTime modified,
    required String manifestPath,
  }) {
    return YouTubeLibraryItem(
      id: info.id,
      title: info.title,
      uploader: info.uploader,
      filePath: p.normalize(p.absolute(filePath)),
      sizeBytes: sizeBytes,
      modified: modified,
      durationSeconds: info.effectiveDurationSeconds,
      width: info.sourceWidth,
      height: info.sourceHeight,
      fps: info.sourceFps,
      thumbnailUrl: info.thumbnailUrl,
      webpageUrl: info.webpageUrl,
      sourceFormatId: info.sourceFormatId,
      sourceFormatLabel: info.sourceFormatLabel,
      sourceVideoFormatId: info.sourceVideoFormatId,
      sourceAudioFormatId: info.sourceAudioFormatId,
      sourceSelector: info.sourceSelector,
      sourceVcodec: info.sourceVcodec,
      sourceAcodec: info.sourceAcodec,
      audioKbps: info.audioKbps,
      audioLabel: info.selectedAudioLabel.isNotEmpty
          ? info.selectedAudioLabel
          : info.sourceAudioLanguage,
      audioIsDefault: info.selectedAudioIsDefault,
      estimatedBytes: info.effectiveEstimatedBytes,
      audioTracks: info.audioTracks,
      availableVideoQualities: info.availableVideoQualities,
      manifestPath: manifestPath,
      rangeStart: info.hasRange ? info.rangeStart : null,
      rangeEnd: info.hasRange ? info.rangeEnd : null,
      sourceDurationSeconds: info.hasRange ? info.durationSeconds : null,
    );
  }

  YouTubeInfo toInfo({required int heightCap}) {
    final selector = sourceSelector.isNotEmpty
        ? sourceSelector
        : (sourceFormatId.isNotEmpty ? sourceFormatId : youTubeFormatSelector(heightCap));
    return YouTubeInfo(
      id: id,
      title: title,
      uploader: uploader,
      durationSeconds: durationSeconds,
      webpageUrl: webpageUrl.isNotEmpty ? webpageUrl : canonicalYouTubeUrl(id),
      thumbnailUrl: thumbnailUrl,
      sourceWidth: width,
      sourceHeight: height,
      sourceFps: fps > 0 ? fps : 30,
      sourceFormatId: sourceFormatId.isNotEmpty ? sourceFormatId : selector,
      sourceFormatLabel: sourceFormatLabel,
      sourceVideoFormatId: sourceVideoFormatId,
      sourceAudioFormatId: sourceAudioFormatId,
      sourceSelector: selector,
      sourceExt: p.extension(filePath).replaceFirst('.', ''),
      sourceVcodec: sourceVcodec,
      sourceAcodec: sourceAcodec,
      sourceAudioLanguage: audioLabel,
      selectedAudioLabel: audioLabel,
      selectedAudioIsDefault: audioIsDefault,
      estimatedBytes: estimatedBytes ?? sizeBytes,
      audioKbps: audioKbps,
      heightCap: heightCap,
      isLive: false,
      ageLimit: 0,
      formats: const [],
      audioTracks: audioTracks,
      availableVideoQualities: availableVideoQualities,
      maxAudioKbps: audioKbps,
    );
  }
}

/// Whether [item]'s stored clip covers the whole requested range. Missing
/// range fields mean a whole-video download (legacy manifests included).
bool youTubeItemCoversRange(YouTubeLibraryItem item, YouTubeInfo requested) {
  const eps = kYouTubeRangeEpsilon;
  final reqStart = requested.rangeStart ?? 0.0;
  final reqEnd = requested.rangeEnd ?? requested.durationSeconds;
  if (item.rangeStart == null || item.rangeEnd == null) {
    if (!requested.hasRange) return true;
    final srcDuration = item.sourceDurationSeconds ?? item.durationSeconds;
    if (srcDuration > 0 && reqEnd > srcDuration + eps) return false;
    return reqStart >= -eps;
  }
  final candidateStart = item.rangeStart!;
  final candidateEnd = item.rangeEnd!;
  if (candidateEnd <= candidateStart + eps) return false;
  return candidateStart <= reqStart + eps && candidateEnd + eps >= reqEnd;
}

/// Whether [item]'s video/audio quality is at least as good as [requested].
bool youTubeItemQualityAtLeast(YouTubeLibraryItem item, YouTubeInfo requested) {
  // Exact same yt-dlp selector (video + audio streams) is identical quality.
  if (item.sourceSelector.isNotEmpty && item.sourceSelector == requested.signature) {
    return true;
  }
  if (requested.hasVideo) {
    if (item.width <= 0 || item.height <= 0) return false;
    if (item.width < requested.sourceWidth || item.height < requested.sourceHeight) return false;
    final reqFps = requested.sourceFps > 0 ? requested.sourceFps : 0.0;
    final itemFps = item.fps > 0 ? item.fps : 0.0;
    if (reqFps > 0 && itemFps > 0 && itemFps + 0.01 < reqFps) return false;
    final sameDimensions = item.width == requested.sourceWidth &&
        item.height == requested.sourceHeight &&
        (reqFps <= 0 || itemFps <= 0 || (itemFps - reqFps).abs() <= 0.01);
    if (sameDimensions) {
      final itemRank = youTubeCodecRank(item.sourceVcodec);
      final reqRank = youTubeCodecRank(requested.sourceVcodec);
      if (reqRank > 0 && itemRank > 0 && itemRank < reqRank) return false;
    }
  }
  final reqAudioId = requested.sourceAudioFormatId;
  final sameAudioId = reqAudioId.isNotEmpty && item.sourceAudioFormatId == reqAudioId;
  if (!sameAudioId) {
    final reqLabel = (requested.selectedAudioLabel.isNotEmpty
            ? requested.selectedAudioLabel
            : requested.sourceAudioLanguage)
        .trim()
        .toLowerCase();
    final itemLabel = item.audioLabel.trim().toLowerCase();
    if (reqLabel.isNotEmpty && itemLabel.isNotEmpty && reqLabel != itemLabel) return false;
    if (reqLabel.isEmpty != itemLabel.isEmpty) return false;
  }
  final reqKbps = requested.audioKbps;
  final itemKbps = item.audioKbps;
  if (!sameAudioId &&
      reqKbps != null &&
      reqKbps > 0 &&
      itemKbps != null &&
      itemKbps < reqKbps) {
    return false;
  }
  return true;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? double.tryParse(value)?.round();
  return null;
}

double? _asDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

/// Locates yt-dlp: configured path/PATH first, then the executable shipped
/// next to VideoCompressor.exe (and a few development/build fallbacks).
/// On Android the in-process youtubedl library backs the same code paths.
const String kAndroidYtDlpSentinel = 'android:youtubedl';

class YtDlpLocator {
  static String? find(AppConfig config) {
    if (Platform.isAndroid) return kAndroidYtDlpSentinel;
    final configured = config.ytDlpPath.trim().isEmpty ? 'yt-dlp' : config.ytDlpPath.trim();
    final direct = FfmpegLocator.findExecutable(configured);
    if (direct != null) return direct;

    final exeDir = p.dirname(Platform.resolvedExecutable);
    final names = Platform.isWindows ? const ['yt-dlp.exe'] : const ['yt-dlp'];
    final dirs = <String>[
      exeDir,
      p.join(exeDir, 'tools'),
      p.join(exeDir, 'bin'),
      p.join(Directory.current.path, 'tools', 'bin'),
    ];
    for (final dir in dirs) {
      for (final name in names) {
        try {
          final file = File(p.join(dir, name));
          if (file.existsSync()) return p.normalize(file.absolute.path);
        } catch (_) {}
      }
    }
    return FfmpegLocator.findExecutable('yt-dlp');
  }

  static String resolve(AppConfig config) {
    final found = find(config);
    if (found == null) throw Clip8Exception(S.ytDlpNotFoundError);
    return found;
  }
}

class YouTubeExtractorStrategy {
  const YouTubeExtractorStrategy(this.label, this.args);
  final String label;
  final List<String> args;
}

List<YouTubeExtractorStrategy> youTubeExtractorStrategies() {
  return const [
    YouTubeExtractorStrategy('default', []),
    YouTubeExtractorStrategy(
      'android/ios',
      ['--extractor-args', 'youtube:player_client=android,ios'],
    ),
    YouTubeExtractorStrategy(
      'tv/web_safari',
      ['--extractor-args', 'youtube:player_client=tv,web_safari'],
    ),
    YouTubeExtractorStrategy(
      'web_embedded/web',
      ['--extractor-args', 'youtube:player_client=web_embedded,web'],
    ),
  ];
}

List<String> _commonArgs(AppConfig config) {
  final args = <String>[
    '--no-playlist',
    '--no-warnings',
    '--socket-timeout',
    '15',
    '--retries',
    '3',
    '--extractor-retries',
    '2',
  ];
  // yt-dlp 2026.x needs a JavaScript runtime to solve YouTube challenges;
  // without one some videos expose only image/broken formats ("Requested
  // format is not available" / 403 / DRM fallback errors). Enable every
  // supported runtime found in PATH (Deno is already enabled by default).
  for (final runtime in const ['node', 'bun']) {
    if (FfmpegLocator.findExecutable(runtime) == null) continue;
    args.addAll(['--js-runtimes', runtime]);
  }
  final cookies = config.youtubeCookiesFile.trim();
  if (cookies.isNotEmpty) {
    try {
      if (File(cookies).existsSync()) {
        args.addAll(['--cookies', cookies]);
      }
    } catch (_) {}
  }
  return args;
}

String cleanYtDlpError(String raw) {
  final lines = raw
      .split(RegExp(r'[\r\n]+'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .where((line) => !line.startsWith('VC_PROGRESS') && !line.startsWith('VC_FILE'))
      .toList();
  if (lines.isEmpty) return '';
  var line = lines.last;
  if (line.startsWith('ERROR:')) line = line.substring(6).trim();
  if (line.length > 360) line = '${line.substring(0, 360)}…';
  return line;
}

String summarizeYtDlpErrors(List<String> errors) {
  final unique = <String>[];
  for (final error in errors.reversed) {
    final cleaned = error.trim();
    if (cleaned.isEmpty || unique.contains(cleaned)) continue;
    unique.add(cleaned);
    if (unique.length >= 2) break;
  }
  if (unique.isEmpty) return S.youtubeUnknownError;
  return unique.join(' · ');
}

class _CapturedProcess {
  _CapturedProcess(this.exitCode, this.stdout, this.stderr, {this.timedOut = false});
  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
}

class YouTubeDownloadProgress {
  const YouTubeDownloadProgress({
    required this.fraction,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.speedText,
    required this.etaText,
    required this.stage,
    this.estimatedTotal = false,
  });

  final double fraction;
  final int downloadedBytes;
  final int totalBytes;
  final String speedText;
  final String etaText;

  /// `downloading` or `merging`.
  final String stage;

  /// True when [totalBytes] (and therefore percent/ETA) is only an estimate,
  /// e.g. ranged downloads where no real total size is known.
  final bool estimatedTotal;
}

class YouTubeDownloadTask {
  Process? _process;
  String? _androidTaskId;
  bool _cancelled = false;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    try {
      _process?.kill();
    } catch (_) {}
    final androidTaskId = _androidTaskId;
    if (androidTaskId != null) {
      unawaited(AndroidNative.ytDlpCancel(androidTaskId));
    }
  }

  void _bind(Process process) {
    _process = process;
    if (_cancelled) {
      try {
        process.kill();
      } catch (_) {}
    }
  }

  void _bindAndroid(String taskId) {
    _androidTaskId = taskId;
    if (_cancelled) unawaited(AndroidNative.ytDlpCancel(taskId));
  }
}

class YtDlpService {
  YtDlpService({Clip8Log? log}) : _log = log;

  final Clip8Log? _log;

  Future<YouTubeInfo> fetchInfo({
    required AppConfig config,
    required String urlOrText,
    required int outputMaxHeight,
    void Function(String status)? onStatus,
  }) async {
    final videoId = extractYouTubeVideoId(urlOrText);
    if (videoId == null) {
      throw Clip8Exception(S.youtubeInvalidLink);
    }
    final canonical = canonicalYouTubeUrl(videoId);
    final executable = YtDlpLocator.resolve(config);
    final cap = sourceHeightCap(outputMaxHeight);
    final selector = youTubeFormatSelector(outputMaxHeight);
    final strategies = youTubeExtractorStrategies();
    final errors = <String>[];

    for (var i = 0; i < strategies.length; i++) {
      final strategy = strategies[i];
      onStatus?.call(S.youtubeAttemptStatus(i + 1, strategies.length, strategy.label));
      final args = <String>[
        ..._commonArgs(config),
        '--dump-single-json',
        '--skip-download',
        '-f',
        selector,
        ...strategy.args,
        canonical,
      ];
      _log?.info('yt-dlp metadata attempt ${i + 1}/${strategies.length} (${strategy.label}): $canonical');
      final result = await _capture(executable, args, timeout: const Duration(seconds: 55));
      if (strategy == strategies.last && result.timedOut) {
        errors.add(S.youtubeRequestTimedOut);
      }
      if (!result.timedOut && result.exitCode == 0 && result.stdout.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(result.stdout);
          if (decoded is Map) {
            final info = parseYouTubeInfo(
              Map<String, dynamic>.from(decoded),
              heightCap: cap,
            );
            if (info.isLive) {
              throw Clip8Exception(S.youtubeLiveUnsupported);
            }
            if (!info.hasVideo || info.durationSeconds <= 0.05) {
              throw Clip8Exception(S.youtubeNoVideoInfo);
            }
            _log?.info(
              'yt-dlp metadata ok: ${info.id} "${info.title}" '
              '${info.sourceWidth}x${info.sourceHeight}@${info.sourceFps.toStringAsFixed(2)} '
              'source=${info.sourceSelector} est=${info.estimatedBytes} B '
              'qualities=${info.availableVideoQualities.join(",")}',
            );
            return info;
          }
        } catch (error) {
          if (error is Clip8Exception) rethrow;
          _log?.error('yt-dlp metadata parse failed', error);
          errors.add('${S.youtubeBadMetadata}: $error');
        }
      } else {
        final cleaned = cleanYtDlpError(result.stderr.isNotEmpty ? result.stderr : result.stdout);
        if (cleaned.isNotEmpty) errors.add(cleaned);
        _log?.error('yt-dlp metadata attempt ${i + 1} failed (exit ${result.exitCode}): $cleaned');
      }
    }
    throw Clip8Exception(S.youtubeFetchFailed(summarizeYtDlpErrors(errors)));
  }

  String cacheRoot(Directory configDir) => p.join(configDir.path, 'youtube');

  /// All finished downloads live as regular video files in this one folder,
  /// so the library in the YouTube tab mirrors a single on-disk directory.
  String libraryPath(Directory configDir) => p.join(cacheRoot(configDir), 'downloads');

  Directory libraryDir(Directory configDir) => Directory(libraryPath(configDir));

  Directory _metaDir(Directory configDir) => Directory(p.join(cacheRoot(configDir), '.meta'));

  Directory workDirFor(Directory configDir, String videoId) =>
      Directory(p.join(cacheRoot(configDir), '.work', _sanitizeSegment(videoId)));

  String _manifestKey(String id, String signature, {YouTubeRange? range}) {
    final base = range == null ? signature : '$signature@${range.encoded}';
    return '${_sanitizeSegment(id, maxLength: 40)}__${_sanitizeSegment(base, maxLength: 60)}_${_shortHash(base)}';
  }

  File _manifestFileFor(
    Directory configDir,
    String id,
    String signature, {
    YouTubeRange? range,
  }) =>
      File(p.join(_metaDir(configDir).path, '${_manifestKey(id, signature, range: range)}.json'));

  YouTubeLibraryItem? _readManifest(File file) {
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return null;
      return YouTubeLibraryItem.fromManifestMap(
        Map<String, dynamic>.from(decoded),
        manifestPath: file.path,
      );
    } catch (_) {
      return null;
    }
  }

  /// Durably records the metadata of a finished download next to its manifest
  /// so the library survives restarts without re-querying YouTube.
  void rememberInfo(Directory configDir, YouTubeInfo info, String filePath) {
    try {
      final abs = p.normalize(p.absolute(filePath));
      final file = File(abs);
      if (!file.existsSync()) return;
      final stat = file.statSync();
      if (stat.type != FileSystemEntityType.file || stat.size <= 0) return;
      _metaDir(configDir).createSync(recursive: true);
      final manifest = _manifestFileFor(
        configDir,
        info.id,
        info.signature,
        range: info.range,
      );
      final item = YouTubeLibraryItem.fromInfo(
        info: info,
        filePath: abs,
        sizeBytes: stat.size,
        modified: stat.modified,
        manifestPath: manifest.path,
      );
      manifest.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          item.toManifestJson(downloadedAt: DateTime.now().toIso8601String()),
        ),
        flush: true,
      );
    } catch (error) {
      _log?.error('youtube manifest write failed', error);
    }
  }

  /// Returns a previously downloaded file for [videoId] matching [signature]
  /// (exact stream/audio-language parameters), if one exists. Prevents
  /// downloading the same link with the same parameters twice.
  String? findDownloadedFile(Directory configDir, String videoId, {String? signature}) {
    final meta = _metaDir(configDir);
    if (meta.existsSync()) {
      try {
        for (final entity in meta.listSync().whereType<File>()) {
          if (!entity.path.toLowerCase().endsWith('.json')) continue;
          final item = _readManifest(entity);
          if (item == null || item.id != videoId) continue;
          if (signature == null || item.signature == signature) {
            return item.filePath;
          }
        }
      } catch (_) {}
    }

    // Legacy layout from the first development build: youtube/<id>/download.json.
    final legacyDir = Directory(p.join(cacheRoot(configDir), videoId));
    final legacyManifest = File(p.join(legacyDir.path, 'download.json'));
    if (legacyManifest.existsSync()) {
      try {
        final decoded = jsonDecode(legacyManifest.readAsStringSync());
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          final rawPath = map['filePath']?.toString() ?? '';
          if (rawPath.isNotEmpty) {
            final path = p.normalize(rawPath);
            final file = File(path);
            if (file.existsSync() && file.lengthSync() > 0) {
              final legacySignature = map['signature']?.toString() ??
                  map['sourceSelector']?.toString() ??
                  map['formatId']?.toString() ??
                  '';
              if (signature == null || legacySignature == signature) return path;
            }
          }
        }
      } catch (_) {}
    }
    if (signature == null && legacyDir.existsSync()) {
      try {
        final candidates = legacyDir
            .listSync()
            .whereType<File>()
            .where((file) {
              final name = p.basename(file.path).toLowerCase();
              if (name.endsWith('.part') ||
                  name.endsWith('.ytdl') ||
                  name.endsWith('.json') ||
                  name.endsWith('.temp') ||
                  name.endsWith('.tmp')) {
                return false;
              }
              return kVideoExtensions.contains(p.extension(name).replaceFirst('.', ''));
            })
            .toList()
          ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
        if (candidates.isNotEmpty) return p.normalize(candidates.first.absolute.path);
      } catch (_) {}
    }
    return null;
  }

  YouTubeLibraryItem? _readLegacyManifest(File manifest, String videoId) {
    if (!manifest.existsSync()) return null;
    try {
      final decoded = jsonDecode(manifest.readAsStringSync());
      if (decoded is! Map) return null;
      final item = YouTubeLibraryItem.fromManifestMap(
        Map<String, dynamic>.from(decoded),
        manifestPath: manifest.path,
      );
      if (item == null || item.id != videoId) return null;
      return item;
    } catch (_) {
      return null;
    }
  }

  /// Finds an already downloaded file of [info.id] whose stored quality is no
  /// worse than requested and whose range fully contains the requested range
  /// (a full-video download covers any segment; old manifests without range
  /// fields are treated as full video). This works across different URL forms
  /// of the same video because only the extracted 11-character id is used.
  YouTubeLibraryItem? findCompatibleDownload(Directory configDir, YouTubeInfo info) {
    final matches = <YouTubeLibraryItem>[];
    final seenPaths = <String>{};

    void consider(YouTubeLibraryItem? item) {
      if (item == null || item.id != info.id) return;
      final key = p.normalize(item.filePath).toLowerCase();
      if (!seenPaths.add(key)) return;
      if (!youTubeItemCoversRange(item, info)) return;
      if (!youTubeItemQualityAtLeast(item, info)) return;
      matches.add(item);
    }

    final meta = _metaDir(configDir);
    if (meta.existsSync()) {
      try {
        for (final entity in meta.listSync().whereType<File>()) {
          if (!entity.path.toLowerCase().endsWith('.json')) continue;
          consider(_readManifest(entity));
        }
      } catch (_) {}
    }

    consider(_readLegacyManifest(
      File(p.join(cacheRoot(configDir), info.id, 'download.json')),
      info.id,
    ));

    if (matches.isEmpty) return null;
    // Prefer the smallest suitable file (e.g. a previously cut segment over
    // the whole movie), then the newest download.
    matches.sort((a, b) {
      final bySize = a.sizeBytes.compareTo(b.sizeBytes);
      if (bySize != 0) return bySize;
      return b.modified.compareTo(a.modified);
    });
    return matches.first;
  }

  /// Lists every downloaded video (new flat library folder, enriched
  /// manifests, legacy nested files and any manually placed videos).
  List<YouTubeLibraryItem> listLibrary(Directory configDir) {
    final items = <YouTubeLibraryItem>[];
    final seenPaths = <String>{};

    void add(YouTubeLibraryItem? item) {
      if (item == null) return;
      final key = p.normalize(item.filePath).toLowerCase();
      if (seenPaths.add(key)) items.add(item);
    }

    final meta = _metaDir(configDir);
    if (meta.existsSync()) {
      try {
        for (final entity in meta.listSync().whereType<File>()) {
          if (!entity.path.toLowerCase().endsWith('.json')) continue;
          add(_readManifest(entity));
        }
      } catch (_) {}
    }

    final root = Directory(cacheRoot(configDir));
    if (root.existsSync()) {
      try {
        for (final entity in root.listSync().whereType<Directory>()) {
          final name = p.basename(entity.path);
          if (name == '.meta' || name == '.work' || name == 'downloads') continue;
          final manifestFile = File(p.join(entity.path, 'download.json'));
          if (!manifestFile.existsSync()) continue;
          try {
            final decoded = jsonDecode(manifestFile.readAsStringSync());
            if (decoded is Map) {
              add(YouTubeLibraryItem.fromManifestMap(
                Map<String, dynamic>.from(decoded),
                manifestPath: manifestFile.path,
              ));
            }
          } catch (_) {}
        }
      } catch (_) {}
    }

    final lib = libraryDir(configDir);
    if (lib.existsSync()) {
      try {
        for (final entity in lib.listSync().whereType<File>()) {
          final name = p.basename(entity.path);
          final lower = name.toLowerCase();
          if (lower.endsWith('.part') ||
              lower.endsWith('.ytdl') ||
              lower.endsWith('.json') ||
              lower.endsWith('.tmp') ||
              lower.endsWith('.temp')) {
            continue;
          }
          final ext = p.extension(lower).replaceFirst('.', '');
          if (!kVideoExtensions.contains(ext)) continue;
          final abs = p.normalize(entity.absolute.path);
          if (seenPaths.contains(abs.toLowerCase())) continue;
          try {
            final stat = entity.statSync();
            if (stat.type != FileSystemEntityType.file || stat.size <= 0) continue;
            final matches = RegExp(r'\[([A-Za-z0-9_-]{11})\]').allMatches(name).toList();
            final id = matches.isEmpty ? '' : (matches.last.group(1) ?? '');
            add(YouTubeLibraryItem(
              id: id,
              title: p.basenameWithoutExtension(name),
              uploader: '',
              filePath: abs,
              sizeBytes: stat.size,
              modified: stat.modified,
              durationSeconds: 0,
              width: 0,
              height: 0,
              fps: 0,
              thumbnailUrl: '',
              webpageUrl: id.isNotEmpty ? canonicalYouTubeUrl(id) : '',
              sourceFormatId: '',
              sourceFormatLabel: '',
              sourceVideoFormatId: '',
              sourceAudioFormatId: '',
              sourceSelector: '',
              sourceVcodec: '',
              sourceAcodec: '',
              audioKbps: null,
              audioLabel: '',
              audioIsDefault: true,
              estimatedBytes: stat.size,
              audioTracks: const [],
              availableVideoQualities: const [],
              manifestPath: '',
            ));
          } catch (_) {}
        }
      } catch (_) {}
    }

    items.sort((a, b) => b.modified.compareTo(a.modified));
    return items;
  }

  /// Deletes one downloaded video and its manifests. Originals and outbox
  /// results are never touched.
  void deleteItem(Directory configDir, YouTubeLibraryItem item) {
    final target = p.normalize(item.filePath);
    try {
      final file = File(target);
      if (file.existsSync()) file.deleteSync();
    } catch (error) {
      _log?.error('youtube delete file failed: $target', error);
    }

    final manifests = <File>[];
    if (item.manifestPath.isNotEmpty) manifests.add(File(item.manifestPath));
    final meta = _metaDir(configDir);
    if (meta.existsSync()) {
      try {
        for (final entity in meta.listSync().whereType<File>()) {
          if (!entity.path.toLowerCase().endsWith('.json')) continue;
          try {
            final decoded = jsonDecode(entity.readAsStringSync());
            if (decoded is Map) {
              final path = decoded['filePath']?.toString() ?? '';
              if (path.isNotEmpty && p.equals(p.normalize(path), target)) {
                manifests.add(entity);
              }
            }
          } catch (_) {}
        }
      } catch (_) {}
    }
    for (final manifest in manifests) {
      try {
        if (manifest.existsSync()) manifest.deleteSync();
      } catch (_) {}
    }

    // Clean legacy per-id manifest/directory if it referenced this file.
    if (item.id.isNotEmpty) {
      final legacyDir = Directory(p.join(cacheRoot(configDir), item.id));
      final legacyManifest = File(p.join(legacyDir.path, 'download.json'));
      if (legacyManifest.existsSync()) {
        var sameTarget = false;
        var rawPath = '';
        try {
          final decoded = jsonDecode(legacyManifest.readAsStringSync());
          if (decoded is Map) {
            rawPath = decoded['filePath']?.toString() ?? '';
            sameTarget = rawPath.isNotEmpty && p.equals(p.normalize(rawPath), target);
          }
        } catch (_) {}
        if (sameTarget || !File(rawPath).existsSync()) {
          try {
            legacyManifest.deleteSync();
          } catch (_) {}
          try {
            if (legacyDir.existsSync() && legacyDir.listSync().isEmpty) {
              legacyDir.deleteSync(recursive: true);
            }
          } catch (_) {}
        }
      }
    }
  }

  Future<String> download({
    required AppConfig config,
    required YouTubeInfo info,
    required Directory configDir,
    required YouTubeDownloadTask task,
    required void Function(YouTubeDownloadProgress) onProgress,
  }) async {
    // Same link (normalized to its video id) + compatible quality containing
    // the requested range already downloaded: reuse, never fetch twice.
    final existing = findCompatibleDownload(configDir, info);
    if (existing != null) {
      _log?.info(
        'yt-dlp download skipped (compatible cached file for ${info.signature}'
        '${info.hasRange ? ' range=${info.rangeStart!.toStringAsFixed(3)}-${info.rangeEnd!.toStringAsFixed(3)}' : ''}): '
        '${existing.filePath}',
      );
      return existing.filePath;
    }

    final executable = YtDlpLocator.resolve(config);
    final tools = FfmpegLocator.resolve(config);
    final workDir = workDirFor(configDir, info.id);
    workDir.createSync(recursive: true);
    final strategies = youTubeExtractorStrategies();
    final errors = <String>[];
    final formatArg = info.sourceSelector.isNotEmpty
        ? info.sourceSelector
        : youTubeFormatSelector(config.maxHeight);
    final ffmpegDir = p.dirname(tools.ffmpeg);

    for (var i = 0; i < strategies.length; i++) {
      if (task.cancelled) throw Clip8Exception(S.youtubeDownloadCancelled);
      final strategy = strategies[i];
      final rangeLabel = info.hasRange
          ? ' range=${youTubeSectionTime(info.rangeStart!)}-${youTubeSectionTime(info.rangeEnd!)}'
          : '';
      _log?.info(
        'yt-dlp download attempt ${i + 1}/${strategies.length} (${strategy.label}): '
        '${info.id} format=$formatArg signature=${info.signature}$rangeLabel',
      );
      final args = <String>[
        ..._commonArgs(config),
        '--newline',
        '--continue',
        if (info.hasRange) ...[
          // yt-dlp uses FFmpegFD for section downloads. Do NOT add
          // --force-keyframes-at-cuts: it disables ffmpeg's `-c copy` and
          // re-encodes the whole section (slow CPU-heavy pass, bloated file
          // in another codec); stream-copy cutting at keyframes is fast and
          // keeps the original source streams.
          '--download-sections',
          '*${youTubeSectionTime(info.rangeStart!)}-${youTubeSectionTime(info.rangeEnd!)}',
        ],
        '--progress',
        '--progress-template',
        'download:VC_PROGRESS|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|'
            '%(progress.total_bytes_estimate)s|%(progress._percent_str)s|'
            '%(progress._speed_str)s|%(progress._eta_str)s|%(info.format_id)s',
        '--print',
        'after_move:VC_FILE|%(filepath)s',
        '-f',
        formatArg,
        '--merge-output-format',
        'mkv',
        '--ffmpeg-location',
        ffmpegDir,
        '-o',
        p.join(workDir.path, 'source.%(ext)s'),
        ...strategy.args,
        canonicalYouTubeUrl(info.id),
      ];
      final outcome = await _runDownload(
        executable: executable,
        args: args,
        task: task,
        estimatedBytes: info.effectiveEstimatedBytes,
        onProgress: onProgress,
        watchDir: info.hasRange ? workDir : null,
        multiPiece: info.sourceSelector.contains('+'),
      );
      if (task.cancelled) {
        throw Clip8Exception(S.youtubeDownloadCancelled);
      }
      if (outcome.exitCode == 0) {
        String? downloaded = outcome.finalPath;
        if (downloaded == null || downloaded.isEmpty || !File(downloaded).existsSync()) {
          downloaded = _findSourceFile(workDir);
        }
        if (downloaded == null) {
          errors.add(S.youtubeDownloadNoFile);
          continue;
        }
        final normalized = p.normalize(downloaded);
        final ext = p.extension(normalized).isEmpty ? '.mkv' : p.extension(normalized);
        final safeTitle = sanitizeFileName(info.title, fallback: info.id);
        final audioSuffix = (info.audioTracks.length > 1 || !info.selectedAudioIsDefault) &&
                info.selectedAudioLabel.isNotEmpty
            ? ' (${sanitizeFileName(info.selectedAudioLabel, fallback: 'audio', maxLength: 28)})'
            : '';
        final rangeSuffix = info.hasRange
            ? ' ${YouTubeRange(start: info.rangeStart!, end: info.rangeEnd!).fileTag}'
            : '';
        final lib = libraryDir(configDir)..createSync(recursive: true);
        var finalPath = p.normalize(
          p.join(lib.path, '$safeTitle [${info.id}]$audioSuffix$rangeSuffix$ext'),
        );
        if (p.normalize(finalPath) != normalized && File(finalPath).existsSync()) {
          // A different quality/signature already owns that name; keep both.
          final base =
              '$safeTitle [${info.id}]$audioSuffix$rangeSuffix [${info.sourceWidth}x${info.sourceHeight}]';
          finalPath = p.normalize(p.join(lib.path, '$base$ext'));
          var n = 2;
          while (File(finalPath).existsSync()) {
            finalPath = p.normalize(p.join(lib.path, '${base}_$n$ext'));
            n++;
          }
        }
        if (p.normalize(finalPath) != normalized) {
          try {
            File(normalized).renameSync(finalPath);
          } catch (_) {
            File(normalized).copySync(finalPath);
            try {
              File(normalized).deleteSync();
            } catch (_) {}
          }
        }
        try {
          if (workDir.existsSync()) workDir.deleteSync(recursive: true);
        } catch (_) {}
        rememberInfo(configDir, info, finalPath);
        _log?.info('yt-dlp download complete: $finalPath (${File(finalPath).lengthSync()} B)');
        return finalPath;
      }
      final cleaned = cleanYtDlpError(outcome.errorText);
      if (cleaned.isNotEmpty) errors.add(cleaned);
      _log?.error('yt-dlp download attempt ${i + 1} failed (exit ${outcome.exitCode}): $cleaned');
    }
    throw Clip8Exception(S.youtubeDownloadFailed(summarizeYtDlpErrors(errors)));
  }

  String? _findSourceFile(Directory dir) {
    try {
      final files = dir
          .listSync()
          .whereType<File>()
          .where((file) {
            final name = p.basename(file.path).toLowerCase();
            return name.startsWith('source.') &&
                !name.endsWith('.part') &&
                !name.endsWith('.ytdl') &&
                file.lengthSync() > 0;
          })
          .toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      return files.isEmpty ? null : p.normalize(files.first.absolute.path);
    } catch (_) {
      return null;
    }
  }

  Future<_DownloadOutcome> _runDownload({
    required String executable,
    required List<String> args,
    required YouTubeDownloadTask task,
    required int? estimatedBytes,
    required void Function(YouTubeDownloadProgress) onProgress,
    Directory? watchDir,
    bool multiPiece = false,
  }) async {
    Process? process;
    Future<AndroidYtDlpResult>? androidRun;
    Future<void>? stdoutDone;
    Future<void>? stderrDone;
    final errorBuffer = StringBuffer();
    String? finalPath;
    final lineController = StreamController<String>();

    if (Platform.isAndroid) {
      try {
        await AndroidNative.initYtDlp();
      } catch (error) {
        return _DownloadOutcome(-1, null, '$error');
      }
      final taskId = 'dl_${DateTime.now().microsecondsSinceEpoch}';
      task._bindAndroid(taskId);
      androidRun = AndroidNative.ytDlpExecute(args, taskId: taskId, onLine: (line) {
        if (!lineController.isClosed) lineController.add(line);
      });
    } else {
      try {
        process = await Process.start(executable, args, runInShell: false);
      } catch (error) {
        return _DownloadOutcome(-1, null, '$error');
      }
      task._bind(process);
      stdoutDone = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(lineController.add)
          .asFuture<void>();
      stderrDone = process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((line) {
        if (line.contains('VC_PROGRESS|') || line.contains('VC_FILE|')) {
          lineController.add(line);
        } else if (line.trim().isNotEmpty) {
          errorBuffer.writeln(line);
        }
      }).asFuture<void>();
    }

    var baseBytes = 0.0;
    var baseExact = true;
    String? activePiece;
    double activePieceTotal = 0;
    bool activePieceExact = false;
    double lastPieceDownloaded = 0;
    final totalEstimate = (estimatedBytes != null && estimatedBytes > 0)
        ? estimatedBytes.toDouble()
        : 0.0;
    var announcedMerging = false;
    var lastSpeedText = '';
    var lastEtaText = '';
    double? lastProgressDone;
    DateTime? lastProgressTime;
    double observedSpeed = 0;
    final rangeTotalEstimate = (estimatedBytes != null && estimatedBytes > 0)
        ? estimatedBytes.toDouble()
        : 0.0;
    var watchLastBytes = 0;
    var watchSpeed = 0.0;
    final watchStartedAt = DateTime.now();
    var watchLastTime = watchStartedAt;
    final watchTimer = watchDir == null
        ? null
        : Timer.periodic(const Duration(milliseconds: 350), (_) {
            // yt-dlp uses FFmpegFD for --download-sections and emits no
            // incremental progress lines; poll the growing output file so
            // ranged downloads don't sit at 0% until completion.
            var bytes = 0;
            try {
              for (final entity in watchDir.listSync(recursive: true).whereType<File>()) {
                final lower = p.basename(entity.path).toLowerCase();
                if (lower.endsWith('.ytdl') ||
                    lower.endsWith('.json') ||
                    lower.endsWith('.temp') ||
                    lower.endsWith('.tmp')) {
                  continue;
                }
                try {
                  bytes += entity.lengthSync();
                } catch (_) {}
              }
            } catch (_) {}
            final now = DateTime.now();
            final seconds = now.difference(watchLastTime).inMilliseconds / 1000.0;
            if (seconds >= 0.15) {
              final delta = bytes - watchLastBytes;
              if (delta > 0) {
                final instant = delta / seconds;
                watchSpeed = watchSpeed <= 0 ? instant : watchSpeed * 0.55 + instant * 0.45;
              }
              watchLastBytes = bytes;
              watchLastTime = now;
            }
            // Total for ranged FFmpegFD downloads is only an estimate from
            // the source bitrate; never grow it with downloaded bytes.
            final total = rangeTotalEstimate > 0 ? rangeTotalEstimate : 0.0;
            final fraction = total <= 0
                ? 0.0
                : (bytes / total).clamp(0.0, 0.99).toDouble();
            final speedText = watchSpeed > 0 ? '${formatBytes(watchSpeed.round())}/s' : '';
            var etaText = '';
            if (watchSpeed > 0 && total > bytes) {
              etaText = formatDuration((total - bytes) / watchSpeed);
            }
            onProgress(YouTubeDownloadProgress(
              fraction: fraction,
              downloadedBytes: bytes,
              totalBytes: total > 0 ? total.round() : bytes,
              speedText: speedText,
              etaText: etaText,
              stage: 'downloading',
              estimatedTotal: true,
            ));
          });

    String validYtDlpText(String value) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return '';
      final upper = trimmed.toUpperCase();
      if (upper == 'NA' || upper == 'N/A' || upper.startsWith('UNKNOWN')) return '';
      return trimmed;
    }

    lineController.stream.listen((line) {
      final progressIndex = line.indexOf('VC_PROGRESS|');
      if (progressIndex >= 0) {
        final parts = line.substring(progressIndex).split('|');
        if (parts.length >= 8) {
          final downloaded = double.tryParse(parts[1].trim()) ?? 0;
          final total = double.tryParse(parts[2].trim()) ?? 0;
          final totalEst = double.tryParse(parts[3].trim()) ?? 0;
          final ytSpeed = validYtDlpText(parts[5]);
          final ytEta = validYtDlpText(parts[6]);
          final pieceId = parts[7].trim();
          final pieceKey = pieceId.isEmpty ? 'default' : pieceId;
          if (activePiece != null && activePiece != pieceKey) {
            baseBytes += activePieceTotal > 0 ? activePieceTotal : lastPieceDownloaded;
            baseExact = baseExact && activePieceExact;
            activePieceTotal = 0;
            activePieceExact = false;
          }
          activePiece = pieceKey;
          final pieceTotal = total > 0 ? total : totalEst;
          if (pieceTotal > 0) {
            activePieceTotal = pieceTotal;
            activePieceExact = total > 0;
          }
          lastPieceDownloaded = downloaded;
          final doneBytes = baseBytes + downloaded;
          double overallTotal;
          bool estimatedTotal;
          if (multiPiece) {
            if (baseBytes > 0 && pieceTotal > 0) {
              overallTotal = baseBytes + pieceTotal;
              estimatedTotal = !(baseExact && activePieceExact);
            } else if (totalEstimate > 0) {
              overallTotal = totalEstimate;
              estimatedTotal = true;
            } else {
              overallTotal = pieceTotal > 0 ? pieceTotal : doneBytes;
              estimatedTotal = true;
            }
          } else if (pieceTotal > 0) {
            overallTotal = pieceTotal;
            estimatedTotal = !(total > 0);
          } else {
            overallTotal = totalEstimate > 0 ? totalEstimate : doneBytes;
            estimatedTotal = true;
          }
          if (overallTotal <= 0) overallTotal = doneBytes;
          var fraction = overallTotal <= 0
              ? 0.0
              : (doneBytes / overallTotal).clamp(0.0, 1.0).toDouble();
          final merging = !estimatedTotal && doneBytes >= overallTotal * 0.999 && overallTotal > 0;
          if (merging && !announcedMerging) announcedMerging = true;

          final now = DateTime.now();
          if (ytSpeed.isNotEmpty) {
            lastSpeedText = ytSpeed;
          } else if (lastProgressTime != null && lastProgressDone != null) {
            final dt = now.difference(lastProgressTime!).inMilliseconds / 1000.0;
            final delta = doneBytes - lastProgressDone!;
            if (dt >= 0.15 && delta > 0) {
              final instant = delta / dt;
              observedSpeed = observedSpeed <= 0 ? instant : observedSpeed * 0.55 + instant * 0.45;
              lastSpeedText = '${formatBytes(observedSpeed.round())}/s';
            }
          }
          lastProgressTime = now;
          lastProgressDone = doneBytes;
          if (ytEta.isNotEmpty) {
            lastEtaText = ytEta;
          } else if (observedSpeed > 0 && overallTotal > doneBytes) {
            lastEtaText = formatDuration((overallTotal - doneBytes) / observedSpeed);
          }
          if (estimatedTotal && fraction >= 0.99) fraction = 0.99;
          if (merging) fraction = 1.0;
          onProgress(YouTubeDownloadProgress(
            fraction: fraction,
            downloadedBytes: doneBytes.round(),
            totalBytes: overallTotal.round(),
            speedText: lastSpeedText,
            etaText: lastEtaText,
            stage: merging ? 'merging' : 'downloading',
            estimatedTotal: estimatedTotal,
          ));
        }
        return;
      }
      final fileIndex = line.indexOf('VC_FILE|');
      if (fileIndex >= 0) {
        final value = line.substring(fileIndex + 'VC_FILE|'.length).trim();
        if (value.isNotEmpty) finalPath = value;
      }
    });

    int exitCode;
    try {
      if (Platform.isAndroid) {
        final result = await androidRun!;
        exitCode = result.exitCode;
        if (result.stderr.trim().isNotEmpty) errorBuffer.writeln(result.stderr);
        if (result.exitCode != 0 && result.stderr.trim().isEmpty) {
          errorBuffer.writeln(result.stdout);
        }
        // Let queued line callbacks reach lineController before closing it.
        await Future<void>.delayed(const Duration(milliseconds: 40));
      } else {
        exitCode = await process!.exitCode;
        await Future.wait([stdoutDone!, stderrDone!]);
      }
    } catch (_) {
      exitCode = -1;
    } finally {
      watchTimer?.cancel();
      await lineController.close();
    }
    return _DownloadOutcome(exitCode, finalPath, errorBuffer.toString());
  }

  Future<_CapturedProcess> _capture(
    String executable,
    List<String> args, {
    required Duration timeout,
  }) async {
    if (Platform.isAndroid) {
      final taskId = 'info_${DateTime.now().microsecondsSinceEpoch}';
      var timedOut = false;
      try {
        await AndroidNative.initYtDlp();
        final result = await AndroidNative.ytDlpExecute(args, taskId: taskId)
            .timeout(timeout, onTimeout: () async {
          timedOut = true;
          await AndroidNative.ytDlpCancel(taskId);
          return const AndroidYtDlpResult(-1, '', 'timeout');
        });
        return _CapturedProcess(
          result.exitCode,
          result.stdout,
          result.stderr,
          timedOut: timedOut,
        );
      } catch (error) {
        return _CapturedProcess(-1, '', '$error', timedOut: timedOut);
      }
    }
    Process process;
    try {
      process = await Process.start(executable, args, runInShell: false);
    } catch (error) {
      return _CapturedProcess(-1, '', '$error');
    }
    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      try {
        process.kill();
      } catch (_) {}
    });
    try {
      final outFuture = process.stdout.transform(utf8.decoder).join();
      final errFuture = process.stderr.transform(utf8.decoder).join();
      final exitCode = await process.exitCode.timeout(timeout + const Duration(seconds: 5), onTimeout: () {
        timedOut = true;
        try {
          process.kill();
        } catch (_) {}
        return -1;
      });
      final stdout = await outFuture;
      final stderr = await errFuture;
      return _CapturedProcess(exitCode, stdout, stderr, timedOut: timedOut);
    } catch (error) {
      return _CapturedProcess(-1, '', '$error', timedOut: timedOut);
    } finally {
      timer.cancel();
    }
  }
}

class _DownloadOutcome {
  const _DownloadOutcome(this.exitCode, this.finalPath, this.errorText);
  final int exitCode;
  final String? finalPath;
  final String errorText;
}

String _sanitizeSegment(String value, {int maxLength = 80}) {
  var normalized = value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (normalized.isEmpty) normalized = 'item';
  if (normalized.length > maxLength) normalized = normalized.substring(0, maxLength);
  return normalized;
}

String _shortHash(String value) {
  var hash = 2166136261;
  for (final unit in value.codeUnits) {
    hash ^= unit;
    hash = (hash * 16777619) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

/// Makes a Windows-safe, length-limited file name from a video title.
String sanitizeFileName(String title, {String fallback = 'video', int maxLength = 110}) {
  var value = title
      .replaceAll(RegExp(r'[\x00-\x1F<>:"/\\|?*]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  value = value.replaceAll(RegExp(r'[. ]+$'), '');
  if (value.isEmpty) value = fallback;
  if (value.length > maxLength) {
    value = value.substring(0, maxLength).trim();
  }
  const reserved = {
    'CON',
    'PRN',
    'AUX',
    'NUL',
    'COM1',
    'COM2',
    'COM3',
    'COM4',
    'COM5',
    'COM6',
    'COM7',
    'COM8',
    'COM9',
    'LPT1',
    'LPT2',
    'LPT3',
    'LPT4',
    'LPT5',
    'LPT6',
    'LPT7',
    'LPT8',
    'LPT9',
  };
  if (reserved.contains(value.toUpperCase())) value = '${value}_';
  return value;
}
