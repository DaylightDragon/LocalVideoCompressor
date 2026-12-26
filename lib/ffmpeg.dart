import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'cancellation.dart';
import 'config_store.dart';
import 'formatting.dart';
import 'l10n.dart';
import 'logger.dart';
import 'models.dart';

class FfmpegTools {
  const FfmpegTools({required this.ffmpeg, required this.ffprobe});
  final String ffmpeg;
  final String ffprobe;
}

class FfmpegLocator {
  /// On Android the executables are bundled as native libraries and live in
  /// applicationInfo.nativeLibraryDir, where the OS allows executing them.
  static String? androidNativeLibraryDir;

  static void setAndroidNativeLibraryDir(String? dir) {
    androidNativeLibraryDir = (dir == null || dir.trim().isEmpty) ? null : dir.trim();
  }

  /// Finds an executable either by path or by scanning PATH.
  static String? findExecutable(String configured) {
    var candidate = configured.trim();
    if (candidate.length >= 2 && candidate.startsWith('"') && candidate.endsWith('"')) {
      candidate = candidate.substring(1, candidate.length - 1);
    }
    if (candidate.isEmpty) return null;

    final hasSeparator = candidate.contains('/') || candidate.contains(r'\');
    if (hasSeparator || p.isAbsolute(candidate)) {
      final full = p.normalize(p.absolute(candidate));
      if (File(full).existsSync()) return full;
      if (Platform.isWindows && !full.toLowerCase().endsWith('.exe')) {
        final withExe = '$full.exe';
        if (File(withExe).existsSync()) return withExe;
      }
      return null;
    }

    final names = <String>[];
    if (Platform.isWindows && !candidate.toLowerCase().endsWith('.exe')) {
      names.addAll(['$candidate.exe', candidate, '$candidate.cmd', '$candidate.bat']);
    } else {
      names.add(candidate);
    }

    final pathValue = Platform.environment['PATH'] ?? Platform.environment['Path'] ?? '';
    final separator = Platform.isWindows ? ';' : ':';
    for (final rawDir in pathValue.split(separator)) {
      var dir = rawDir.trim();
      if (dir.isEmpty) continue;
      if (dir.length >= 2 && dir.startsWith('"') && dir.endsWith('"')) {
        dir = dir.substring(1, dir.length - 1);
      }
      for (final name in names) {
        try {
          final full = p.join(dir, name);
          if (File(full).existsSync()) return p.normalize(p.absolute(full));
        } catch (_) {}
      }
    }
    return null;
  }

  static FfmpegTools resolve(AppConfig config) {
    if (Platform.isAndroid && androidNativeLibraryDir != null) {
      final dir = androidNativeLibraryDir!;
      final bundledFfmpeg = p.join(dir, 'libvcffmpeg.so');
      final bundledProbe = p.join(dir, 'libvcffprobe.so');
      if (File(bundledFfmpeg).existsSync() && File(bundledProbe).existsSync()) {
        return FfmpegTools(ffmpeg: bundledFfmpeg, ffprobe: bundledProbe);
      }
    }
    final ffmpeg = findExecutable(config.ffmpegPath);
    if (ffmpeg == null) {
      throw Clip8Exception(S.ffmpegNotFound(config.ffmpegPath));
    }

    String? ffprobe;
    final configuredProbe = config.ffprobePath.trim();
    if (configuredProbe.toLowerCase() != 'ffprobe') {
      ffprobe = findExecutable(configuredProbe);
    }
    ffprobe ??= findExecutable(p.join(p.dirname(ffmpeg), Platform.isWindows ? 'ffprobe.exe' : 'ffprobe'));
    ffprobe ??= findExecutable('ffprobe');
    if (ffprobe == null) {
      throw Clip8Exception(S.ffprobeNotFound);
    }
    return FfmpegTools(ffmpeg: ffmpeg, ffprobe: ffprobe);
  }
}

class MediaProbe {
  static Future<MediaInfo> probe(String ffprobe, String path) async {
    ProcessResult result;
    try {
      result = await Process.run(
        ffprobe,
        [
          '-v',
          'error',
          '-print_format',
          'json',
          '-show_format',
          '-show_streams',
          path,
        ],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
    } on ProcessException catch (error) {
      throw Clip8Exception(S.ffprobeStartFailed(error.message));
    }
    if (result.exitCode != 0) {
      final err = '${result.stderr ?? ''}'.trim();
      throw Clip8Exception(
        S.ffprobeReadFailed(result.exitCode, err.isEmpty ? '' : _tail(err)),
      );
    }

    dynamic rootRaw;
    try {
      rootRaw = jsonDecode('${result.stdout}');
    } catch (error) {
      throw Clip8Exception(S.ffprobeInvalidResponse(error));
    }
    if (rootRaw is! Map) throw Clip8Exception(S.ffprobeEmptyResponse);
    final root = Map<String, dynamic>.from(rootRaw);
    final format = root['format'] is Map ? Map<String, dynamic>.from(root['format'] as Map) : <String, dynamic>{};
    final streamsRaw = root['streams'];
    final streams = <Map<String, dynamic>>[];
    if (streamsRaw is List) {
      for (final item in streamsRaw) {
        if (item is Map) streams.add(Map<String, dynamic>.from(item));
      }
    }

    Map<String, dynamic>? video;
    for (final stream in streams) {
      if (stream['codec_type'] != 'video') continue;
      final disposition = stream['disposition'];
      if (disposition is Map && _toDouble(disposition['attached_pic']) == 1) continue;
      video = stream;
      break;
    }
    if (video == null) throw Clip8Exception(S.noVideoStream);

    var width = _toInt(video['width']) ?? 0;
    var height = _toInt(video['height']) ?? 0;
    if (width <= 0 || height <= 0) throw Clip8Exception(S.ffprobeNoResolution);

    var rotation = 0;
    final sideData = video['side_data_list'];
    if (sideData is List) {
      for (final item in sideData) {
        if (item is Map) {
          final value = _toDouble(item['rotation']);
          if (value != null) rotation = value.round();
        }
      }
    }
    if (rotation == 0) {
      final tags = video['tags'];
      if (tags is Map) rotation = int.tryParse('${tags['rotate']}') ?? 0;
    }
    if (rotation.abs() % 180 == 90) {
      final tmp = width;
      width = height;
      height = tmp;
    }

    double? duration = _toDouble(format['duration']);
    if (duration == null || duration <= 0) duration = _toDouble(video['duration']);
    if (duration == null || duration <= 0) {
      for (final stream in streams) {
        final d = _toDouble(stream['duration']);
        if (d != null && d > (duration ?? 0)) duration = d;
      }
    }
    if (duration == null || duration <= 0) throw Clip8Exception(S.durationUnknown);

    var fps = _parseFraction(video['avg_frame_rate']);
    if (fps <= 0) fps = _parseFraction(video['r_frame_rate']);
    if (fps <= 0 || !fps.isFinite) fps = 30;
    fps = fps.clamp(1.0, 240.0);

    final audioTracks = <AudioTrackInfo>[];
    for (final stream in streams) {
      if (stream['codec_type'] != 'audio') continue;
      final tagsRaw = stream['tags'];
      final tags = tagsRaw is Map
          ? Map<String, dynamic>.from(tagsRaw)
          : const <String, dynamic>{};
      String tagText(String key) => '${tags[key] ?? ''}'.trim();
      final bitrateRaw = _toInt(stream['bit_rate']) ??
          int.tryParse('${tags['BPS'] ?? ''}') ??
          0;
      audioTracks.add(AudioTrackInfo(
        audioIndex: audioTracks.length,
        streamIndex: _toInt(stream['index']) ?? audioTracks.length,
        codec: '${stream['codec_name'] ?? 'audio'}',
        channels: _toInt(stream['channels']) ?? 0,
        sampleRate: _toInt(stream['sample_rate']) ?? 0,
        bitrateKbps: (bitrateRaw / 1000).round(),
        language: tagText('language'),
        title: tagText('title'),
      ));
    }
    final audio = audioTracks.isEmpty ? null : audioTracks.first;

    final fileSize = _toInt(format['size']) ?? await File(path).length();
    return MediaInfo(
      path: path,
      fileSizeBytes: fileSize,
      durationSeconds: duration,
      width: width,
      height: height,
      fps: fps,
      videoCodec: '${video['codec_name'] ?? 'unknown'}',
      hasAudio: audioTracks.isNotEmpty,
      audioChannels: audio?.channels ?? 0,
      audioSampleRate: audio?.sampleRate ?? 0,
      sourceAudioKbps: audio?.bitrateKbps ?? 0,
      audioTracks: audioTracks,
    );
  }
}

class CompressionPlanner {
  static const double defaultMinBpp = 0.030;
  static const double _containerHeadroom = 0.965;

  /// Standard height tiers from largest to smallest. The ceiling is a height
  /// cap for any aspect ratio: width always follows the source aspect ratio,
  /// so 4:3, 9:16, 1:1 and ultrawide videos keep their proportions. A ceiling
  /// never upscales: a 1080p source stays 1080p even when the ceiling is 4K.
  static const List<int> _standardHeights = [2160, 1440, 1080, 720, 540, 480, 360];

  /// Returns the height tiers allowed by [maxHeight], largest first. For a
  /// non-standard ceiling (e.g. 900) that exact (even) height is inserted at
  /// the top.
  static List<int> _tiersForCeiling(int maxHeight) {
    final ceiling = maxHeight.clamp(240, 4320);
    final tiers = <int>[];
    final standardCeiling = ceiling.isOdd ? ceiling - 1 : ceiling;
    if (!_standardHeights.contains(standardCeiling)) {
      tiers.add(standardCeiling);
    }
    for (final height in _standardHeights) {
      if (height <= ceiling) tiers.add(height);
    }
    return tiers;
  }

  static int limitBytes(double targetMB) {
    if (targetMB.isNaN || targetMB.isInfinite || targetMB <= 0) {
      throw Clip8Exception(S.invalidSizeLimit(targetMB));
    }
    return math.max(100000, (targetMB * 1000000).floor());
  }

  static CompressionPlan create(
    MediaInfo media,
    double targetMB, {
    int preferredAudioKbps = 96,
    AudioQualityMode audioMode = AudioQualityMode.auto,
    double bitrateScale = 1.0,
    double minBpp = defaultMinBpp,
    int maxHeight = 1080,
    VideoEdit? edit,
  }) {
    if (media.durationSeconds <= 0.05) {
      throw Clip8Exception(S.videoTooShort);
    }
    final crop = edit?.cropPixels(media.width, media.height);
    final hasCrop = edit != null && edit.hasCrop && crop != null;
    final useCanvas = hasCrop &&
        edit.extendCanvas &&
        (crop.x < 0 ||
            crop.y < 0 ||
            crop.x + crop.width > media.width ||
            crop.y + crop.height > media.height);
    final sourceWidth = hasCrop ? crop.width : media.width;
    final sourceHeight = hasCrop ? crop.height : media.height;
    final trimmed = edit != null && edit.hasTrim;
    final trimRange = trimmed ? edit.trimRange(media.durationSeconds) : (0.0, media.durationSeconds);
    final trimStart = trimRange.$1;
    final durationSeconds = trimRange.$2 - trimRange.$1;
    if (durationSeconds <= 0.05) {
      throw Clip8Exception(S.videoTooShort);
    }
    final cropFilter =
        hasCrop && !useCanvas ? 'crop=${crop.width}:${crop.height}:${crop.x}:${crop.y}' : null;
    final canvasComposition = useCanvas
        ? CanvasComposition(
            sourceWidth: media.width,
            sourceHeight: media.height,
            canvasX: crop.x,
            canvasY: crop.y,
            canvasWidth: crop.width,
            canvasHeight: crop.height,
            fillType: edit.fillType,
            fillColor: edit.fillColor,
            fillColor2: edit.fillColor2,
            gradientDirection: edit.gradientDirection,
            blurSigma: edit.blurSigma.clamp(1.0, 200.0).toDouble(),
            darken: edit.darken.clamp(0.0, 1.0).toDouble(),
            saturation: edit.saturation.clamp(0.0, 2.0).toDouble(),
            backgroundZoom: edit.backgroundZoom.clamp(1.0, 3.0).toDouble(),
          )
        : null;

    final audioMix = <AudioMixTrack>[];
    if (media.hasAudio) {
      final audioEdit = edit ?? VideoEdit.empty;
      for (final track in media.allAudioTracks) {
        if (!audioEdit.isAudioTrackAudible(track.audioIndex)) continue;
        final rawGain = audioEdit.audioTrackState(track.audioIndex).gainDb;
        final gain = rawGain.clamp(kMinAudioGainDb, kMaxAudioGainDb).toDouble();
        audioMix.add(AudioMixTrack(
          audioIndex: track.audioIndex,
          gainDb: gain.abs() < 0.0005 ? 0.0 : gain,
        ));
      }
    }
    final hasAudio = audioMix.isNotEmpty;

    final limit = limitBytes(targetMB);
    final budget = (limit * _containerHeadroom * bitrateScale.clamp(0.05, 1.0)).floor();
    final totalKbps = budget * 8.0 / durationSeconds / 1000.0;

    var audioKbps = 0;
    var audioRequestedKbps = 0;
    if (hasAudio) {
      switch (audioMode) {
        case AudioQualityMode.auto:
          audioRequestedKbps = preferredAudioKbps.clamp(32, 320);
          if (totalKbps < 450) audioRequestedKbps = math.min(audioRequestedKbps, 64);
          if (totalKbps < 260) audioRequestedKbps = math.min(audioRequestedKbps, 48);
          if (totalKbps - audioRequestedKbps < 96) {
            audioRequestedKbps = math.max(24, math.min(audioRequestedKbps, (totalKbps * 0.22).floor()));
          }
        case AudioQualityMode.bitrate:
          audioRequestedKbps = preferredAudioKbps.clamp(32, 320);
        case AudioQualityMode.source:
          // "Same as source": preserve the source audio bitrate, capped at
          // the AAC ceiling; fall back to 192 kbps when ffprobe did not
          // report a bitrate.
          final source = media.sourceAudioKbps > 0 ? media.sourceAudioKbps : 192;
          audioRequestedKbps = source.clamp(24, kMaxAudioSourceKbps);
      }
      audioKbps = audioRequestedKbps;
      // Never target a higher bitrate than the source track itself. Targeting
      // more than the original wastes budget (and can even fail the size
      // check) without delivering better audio than the source. The plan keeps
      // both values so the UI can explain the cap.
      final sourceKbps = media.sourceAudioKbps;
      if (sourceKbps > 0) {
        final sourceCap = math.min(kMaxAudioSourceKbps, math.max(24, sourceKbps));
        if (audioKbps > sourceCap) audioKbps = sourceCap;
      }
      if (audioMode != AudioQualityMode.auto && totalKbps - audioKbps < 20) {
        throw Clip8Exception(
          S.audioTooHighForLimit(
            '$audioKbps ${S.kbpsUnit}',
            formatTargetLabel(targetMB),
          ),
        );
      }
    }
    final videoKbps = (totalKbps - audioKbps).floor();
    if (videoKbps < 20) {
      final maxSeconds = budget * 8.0 / 1000.0 / (20 + audioKbps);
      throw Clip8Exception(
        S.videoTooLongForLimit(
          formatTargetLabel(targetMB),
          formatDuration(maxSeconds),
          formatDuration(durationSeconds),
        ),
      );
    }

    // Prefer keeping the source frame rate (capped at 60), but if dropping to
    // 30 fps buys a higher resolution tier, that looks noticeably better at a
    // tight 8 MB budget (e.g. a 1:20 1440p60 clip → 540p30 instead of 360p60).
    final fpsCandidates = <double>[math.min(media.fps, 60.0)];
    if (media.fps > 30.5) fpsCandidates.add(30.0);

    final tiers = _tiersForCeiling(maxHeight);
    var bestTier = tiers.length;
    var bestFps = 0.0;
    var bestWidth = 0;
    var bestHeight = 0;
    for (final candidateFps in fpsCandidates) {
      var tierIndex = tiers.length - 1;
      for (var i = 0; i < tiers.length; i++) {
        final fit = _fit(sourceWidth, sourceHeight, tiers[i]);
        final bpp = videoKbps * 1000.0 / (fit.$1 * fit.$2 * candidateFps);
        if (bpp >= minBpp) {
          tierIndex = i;
          break;
        }
      }
      // Lower index = larger resolution tier; on a tie keep the higher fps.
      if (tierIndex < bestTier || (tierIndex == bestTier && candidateFps > bestFps)) {
        bestTier = tierIndex;
        bestFps = candidateFps;
        final fit = _fit(sourceWidth, sourceHeight, tiers[tierIndex]);
        bestWidth = fit.$1;
        bestHeight = fit.$2;
      }
    }

    final outputWidth = bestWidth;
    final outputHeight = bestHeight;
    final outputFps = bestFps;
    final capFps = outputFps < media.fps - 0.01;
    final resize = outputWidth != sourceWidth || outputHeight != sourceHeight;
    final actualBpp = videoKbps * 1000.0 / (outputWidth * outputHeight * outputFps);
    return CompressionPlan(
      limitBytes: limit,
      budgetBytes: budget,
      durationSeconds: durationSeconds,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      sourceFps: media.fps,
      outputWidth: outputWidth,
      outputHeight: outputHeight,
      outputFps: outputFps,
      resize: resize,
      capFps: capFps,
      videoKbps: videoKbps,
      audioKbps: audioKbps,
      audioRequestedKbps: audioRequestedKbps,
      audioSourceKbps: media.sourceAudioKbps,
      hasAudio: hasAudio,
      audioTracks: audioMix,
      bitsPerPixel: actualBpp,
      cropFilter: cropFilter,
      canvasComposition: canvasComposition,
      trimmed: trimmed,
      trimStart: trimStart,
    );
  }

  static String buildCanvasFilterGraph(CompressionPlan plan) {
    final c = plan.canvasComposition;
    if (c == null) return '';
    final outW = plan.outputWidth;
    final outH = plan.outputHeight;
    final sx = outW / c.canvasWidth;
    final sy = outH / c.canvasHeight;
    final fgW = math.max(2, (c.sourceWidth * sx).round());
    final fgH = math.max(2, (c.sourceHeight * sy).round());
    final offX = (-c.canvasX * sx).round();
    final offY = (-c.canvasY * sy).round();
    final fps = _ffNumber(plan.outputFps);
    final tail = plan.capFps ? '[comp]fps=$fps[vout]' : '[comp]null[vout]';

    String background;
    String foregroundInput;
    switch (c.fillType) {
      case CanvasFillType.solid:
        background = 'color=c=${_ffColor(c.fillColor)}:s=${outW}x$outH:r=$fps[bg]';
        foregroundInput = '[0:v]';
      case CanvasFillType.gradient:
        final int x0;
        final int y0;
        final int x1;
        final int y1;
        switch (c.gradientDirection) {
          case 1: // horizontal, left -> right
            x0 = 0;
            y0 = outH ~/ 2;
            x1 = outW;
            y1 = outH ~/ 2;
          case 2: // diagonal, top-left -> bottom-right
            x0 = 0;
            y0 = 0;
            x1 = outW;
            y1 = outH;
          default: // vertical, top -> bottom
            x0 = outW ~/ 2;
            y0 = 0;
            x1 = outW ~/ 2;
            y1 = outH;
        }
        background =
            'gradients=s=${outW}x$outH:c0=${_ffColor(c.fillColor)}:c1=${_ffColor(c.fillColor2)}:'
            'x0=$x0:y0=$y0:x1=$x1:y1=$y1:speed=0:type=linear:r=$fps[bg]';
        foregroundInput = '[0:v]';
      case CanvasFillType.blur:
      case CanvasFillType.ambient:
        foregroundInput = '[fg0]';
        final filters = <String>[];
        if (c.fillType == CanvasFillType.blur) {
          final bgScale = math.min(1.0, 480.0 / math.max(outW, outH));
          final bw = _evenMax2((outW * bgScale).round());
          final bh = _evenMax2((outH * bgScale).round());
          final zoom = c.backgroundZoom.clamp(1.0, 3.0).toDouble();
          final zoomW = _evenMax2((bw * zoom).round());
          final zoomH = _evenMax2((bh * zoom).round());
          final sigma = math.max(1.0, c.blurSigma * bgScale);
          filters.addAll([
            'scale=$zoomW:$zoomH:force_original_aspect_ratio=increase:flags=bicubic',
            'crop=$bw:$bh',
            'gblur=sigma=${sigma.toStringAsFixed(1)}',
            'scale=$outW:$outH:flags=bicubic',
          ]);
        } else {
          filters.addAll([
            'scale=2:2:flags=area',
            'scale=$outW:$outH:flags=bilinear',
          ]);
        }
        if (c.darken > 0.001 || (c.saturation - 1.0).abs() > 0.001) {
          filters.add(
            'eq=brightness=${(-c.darken).toStringAsFixed(3)}'
            ':saturation=${c.saturation.toStringAsFixed(3)}',
          );
        }
        background = '[bg0]${filters.join(',')}[bg]';
      }
    final split =
        foregroundInput == '[fg0]' ? '[0:v]split=2[fg0][bg0];' : '';
    return '$split$background;'
        '$foregroundInput'
        'scale=$fgW:$fgH:flags=lanczos[fg];'
        '[bg][fg]overlay=x=$offX:y=$offY:shortest=1[comp];'
        '$tail';
  }

  static String _audioGainFilter(double gainDb) =>
      'volume=${_ffNumber(gainDb.clamp(kMinAudioGainDb, kMaxAudioGainDb).toDouble())}dB';

  /// Audio filter graph for gain/mixdown, or null when the single audible
  /// track can be mapped directly without processing. Outputs `[aout]`.
  static String? buildAudioFilterGraph(CompressionPlan plan) {
    final tracks = plan.audioTracks;
    if (tracks.isEmpty) return null;
    final needsFilter =
        tracks.length > 1 || tracks.first.gainDb.abs() > 0.0005;
    if (!needsFilter) return null;
    if (tracks.length == 1) {
      final track = tracks.first;
      return '[0:a:${track.audioIndex}]'
          '${_audioGainFilter(track.gainDb)}[aout]';
    }
    final chains = <String>[];
    final labels = <String>[];
    for (var i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      final filters = <String>[
        'aresample=48000',
        'aformat=sample_fmts=fltp:channel_layouts=stereo',
        if (track.gainDb.abs() > 0.0005) _audioGainFilter(track.gainDb),
      ];
      chains.add('[0:a:${track.audioIndex}]${filters.join(',')}[a$i]');
      labels.add('[a$i]');
    }
    chains.add(
      '${labels.join()}amix=inputs=${tracks.length}:duration=longest:'
      'dropout_transition=0:normalize=0[aout]',
    );
    return chains.join(';');
  }

  /// Combined video (canvas/simple filters) + audio filter graph for an
  /// encode pass. Returns null when neither side needs filter_complex.
  static String? buildComplexFilterGraph(CompressionPlan plan) {
    final parts = <String>[];
    final audio = buildAudioFilterGraph(plan);
    if (plan.canvasComposition != null) {
      parts.add(buildCanvasFilterGraph(plan));
    } else if (audio != null && plan.videoFilters.isNotEmpty) {
      parts.add('[0:v]${plan.videoFilters.join(',')}[vout]');
    }
    if (audio != null) parts.add(audio);
    if (parts.isEmpty) return null;
    return parts.join(';');
  }

  /// Caps the height at [maxHeight] (never upscaling) and keeps the source
  /// aspect ratio with even width/height for yuv420p. Works for any aspect:
  /// the width is derived from the source ratio rather than a 16:9 box, so
  /// ultrawide video keeps the full allowed height instead of shrinking to
  /// fit a 16:9 width.
  static (int, int) _fit(int sw, int sh, int maxHeight) {
    final height = sh > maxHeight ? maxHeight : sh;
    final factor = height / sh;
    var w = math.max(2, (sw * factor).round());
    var h = math.max(2, height.round());
    if (w.isOdd) w -= 1;
    if (h.isOdd) h -= 1;
    return (math.max(2, w), math.max(2, h));
  }
}

int _evenMax2(int value) {
  var v = value < 2 ? 2 : value;
  if (v.isOdd) v -= 1;
  if (v < 2) v = 2;
  return v;
}

String _ffColor(int argb) {
  final rgb = argb & 0xFFFFFF;
  return '0x${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}

String _ffNumber(double value) {
  if ((value - value.roundToDouble()).abs() < 0.0005) return '${value.round()}';
  return value
      .toStringAsFixed(3)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}

class OutputNaming {
  static Future<String> build(
    String inputPath,
    String outputDir,
    double targetMB, {
    String extension = 'mp4',
  }) async {
    final base = p.basenameWithoutExtension(inputPath);
    final ext = extension.replaceFirst(RegExp(r'^\.+'), '').trim();
    final suffix = '_${_suffixNumber(targetMB)}mb';
    final effectiveExt = ext.isEmpty ? 'mp4' : ext;
    var candidate = p.join(outputDir, '$base$suffix.$effectiveExt');
    var index = 2;
    while (await File(candidate).exists()) {
      candidate = p.join(outputDir, '$base${suffix}_$index.$effectiveExt');
      index++;
    }
    return candidate;
  }

  static String _suffixNumber(double targetMB) {
    var text = targetMB.toStringAsFixed(2);
    text = text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return text.replaceAll('.', '_');
  }
}

/// Overrides the source audio bitrate when ffprobe could not read it from the
/// container (for example Opus in Matroska downloaded from YouTube).
MediaInfo applySourceAudioKbpsHint(MediaInfo media, int? hintKbps) {
  if (hintKbps == null || hintKbps <= 0 || !media.hasAudio || media.sourceAudioKbps > 0) {
    return media;
  }
  return MediaInfo(
    path: media.path,
    fileSizeBytes: media.fileSizeBytes,
    durationSeconds: media.durationSeconds,
    width: media.width,
    height: media.height,
    fps: media.fps,
    videoCodec: media.videoCodec,
    hasAudio: media.hasAudio,
    audioChannels: media.audioChannels,
    audioSampleRate: media.audioSampleRate,
    sourceAudioKbps: hintKbps,
    audioTracks: [
      for (final track in media.audioTracks)
        track.audioIndex == 0 && track.bitrateKbps <= 0
            ? track.copyWith(bitrateKbps: hintKbps)
            : track,
    ],
  );
}

class CompressionService {
  CompressionService({Clip8Log? log}) : _log = log;

  final Clip8Log? _log;

  static const int _maxAttempts = 3;

  Future<CompressionResult> compress({
    required AppConfig config,
    required String inputPath,
    required String outputDir,
    required double targetMB,
    required CancelToken token,
    VideoEdit? edit,
    int? sourceAudioKbpsHint,
    void Function(EncodeProgress progress)? onProgress,
  }) async {
    final input = p.normalize(p.absolute(inputPath));
    final inputFile = File(input);
    if (!await inputFile.exists()) {
      throw Clip8Exception(S.sourceFileNotFound(input));
    }
    final inputSize = await inputFile.length();
    if (inputSize <= 0) {
      throw Clip8Exception(S.sourceFileEmpty(p.basename(input)));
    }

    final limit = CompressionPlanner.limitBytes(targetMB);
    final hasEdit = edit != null && !edit.isDefault;
    if (inputSize <= limit && !hasEdit) {
      _log?.info('skip (already fits): $input ($inputSize <= $limit)');
      return CompressionResult(
        inputPath: input,
        outputPath: input,
        inputBytes: inputSize,
        outputBytes: inputSize,
        limitMB: targetMB,
        limitBytes: limit,
        elapsed: Duration.zero,
        skipped: true,
      );
    }

    final tools = FfmpegLocator.resolve(config);
    _log?.info('ffmpeg=${tools.ffmpeg} ffprobe=${tools.ffprobe}');
    final media = applySourceAudioKbpsHint(
      await MediaProbe.probe(tools.ffprobe, input),
      sourceAudioKbpsHint,
    );
    token.throwIfCancelled();

    await Directory(outputDir).create(recursive: true);
    await Directory(AppRuntimePaths.tempPath).create(recursive: true);
    final tempDir = await Directory(AppRuntimePaths.tempPath).createTemp('videocompressor_pass_');
    final nonce = '${DateTime.now().microsecondsSinceEpoch}_${math.Random().nextInt(0x7fffffff)}';
    final tempOut = p.join(outputDir, '.videocompressor_tmp_$nonce.mp4');

    final totalWatch = Stopwatch()..start();
    var scale = 1.0;

    try {
      for (var attempt = 1; attempt <= _maxAttempts; attempt++) {
        token.throwIfCancelled();
        final plan = CompressionPlanner.create(
          media,
          targetMB,
          preferredAudioKbps: config.audioKbps,
          audioMode: config.audioMode,
          bitrateScale: scale,
          maxHeight: config.maxHeight,
          edit: edit,
        );
        _log?.info(
          'attempt $attempt/$_maxAttempts: ${plan.outputWidth}x${plan.outputHeight}@${plan.outputFps.toStringAsFixed(2)}fps '
          'video=${plan.videoKbps}k audio=${plan.audioKbps}k budget=${plan.budgetBytes}B limit=$limit',
        );

        await _runTwoPass(
          ffmpeg: tools.ffmpeg,
          config: config,
          inputPath: input,
          tempOut: tempOut,
          workingDir: tempDir.path,
          plan: plan,
          attempt: attempt,
          maxAttempts: _maxAttempts,
          totalWatch: totalWatch,
          token: token,
          onProgress: onProgress ?? (_) {},
        );
        token.throwIfCancelled();

        final outFile = File(tempOut);
        if (!await outFile.exists()) {
          throw Clip8Exception(S.ffmpegNoOutput);
        }
        final actual = await outFile.length();
        _log?.info('attempt $attempt output=$actual bytes limit=$limit');
        if (actual <= limit) {
          final finalPath = await OutputNaming.build(input, outputDir, targetMB);
          await outFile.rename(finalPath);
          totalWatch.stop();
          return CompressionResult(
            inputPath: input,
            outputPath: finalPath,
            inputBytes: inputSize,
            outputBytes: actual,
            limitMB: targetMB,
            limitBytes: limit,
            elapsed: totalWatch.elapsed,
            media: media,
            plan: plan,
            attempts: attempt,
          );
        }

        // Extremely rare with 3.5% headroom: re-run with a lower bitrate.
        scale *= (limit / actual) * 0.97;
        _log?.info('oversize output, retrying with bitrateScale=$scale');
        await _tryDelete(outFile);
      }
      throw Clip8Exception(
        S.couldNotFitLimit(formatTargetLabel(targetMB), _maxAttempts),
      );
    } on CancelledException {
      _log?.info('compression cancelled');
      rethrow;
    } on Clip8Exception {
      rethrow;
    } catch (error) {
      _log?.error('compression failed', error);
      throw Clip8Exception(S.compressionFailed(error));
    } finally {
      await _tryDelete(File(tempOut));
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> _runTwoPass({
    required String ffmpeg,
    required AppConfig config,
    required String inputPath,
    required String tempOut,
    required String workingDir,
    required CompressionPlan plan,
    required int attempt,
    required int maxAttempts,
    required Stopwatch totalWatch,
    required CancelToken token,
    required void Function(EncodeProgress) onProgress,
  }) async {
    const passWeights = [0.40, 0.60];

    for (var pass = 1; pass <= 2; pass++) {
      token.throwIfCancelled();
      final args = _buildPassArgs(
        pass: pass,
        config: config,
        inputPath: inputPath,
        tempOut: tempOut,
        plan: plan,
      );
      await _runPass(
        ffmpeg: ffmpeg,
        args: args,
        workingDir: workingDir,
        plan: plan,
        attempt: attempt,
        pass: pass,
        weightBefore: pass == 1 ? 0.0 : passWeights[0],
        weight: passWeights[pass - 1],
        totalWatch: totalWatch,
        token: token,
        onProgress: onProgress,
      );
      token.throwIfCancelled();

      // Make sure the UI reaches the end of each pass even if FFmpeg did not
      // emit a final progress block for the null muxer.
      onProgress(EncodeProgress(
        attempt: attempt,
        pass: pass,
        passCount: 2,
        passFraction: 1,
        overallFraction: pass == 1 ? passWeights[0] : 1.0,
        speed: 0,
        elapsed: totalWatch.elapsed,
        eta: pass == 2 ? Duration.zero : null,
      ));
    }
  }

  List<String> _buildPassArgs({
    required int pass,
    required AppConfig config,
    required String inputPath,
    required String tempOut,
    required CompressionPlan plan,
  }) {
    final filters = plan.videoFilters;
    final canvasGraph = plan.canvasComposition == null
        ? null
        : CompressionPlanner.buildCanvasFilterGraph(plan);
    final audioGraph = CompressionPlanner.buildAudioFilterGraph(plan);
    final complexGraph = CompressionPlanner.buildComplexFilterGraph(plan);
    final videoInComplex =
        canvasGraph != null || (audioGraph != null && filters.isNotEmpty);
    final args = <String>[
      '-hide_banner',
      '-y',
      '-loglevel',
      'error',
      '-nostdin',
      '-progress',
      'pipe:1',
      '-nostats',
      if (plan.trimmed && plan.trimStart > 0.0005) ...['-ss', plan.trimStart.toStringAsFixed(3)],
      '-i',
      inputPath,
      if (complexGraph != null) ...['-filter_complex', complexGraph],
      if (videoInComplex) ...['-map', '[vout]'] else ...['-map', '0:v:0'],
      // Pass 1 maps audio too, so both passes have the same output stream
      // layout. FFmpeg can derive the passlog suffix from output stream count;
      // a video-only pass 1 wrote `x264pass-0.log` while a pass 2 with audio
      // looked for `x264pass-1.log` (newer FFmpeg builds) and failed with
      // "Error reading log file ... for pass-2 encoding".
      if (plan.hasAudio)
        ...[
          '-map',
          audioGraph != null
              ? '[aout]'
              : '0:a:${plan.audioTracks.isEmpty ? 0 : plan.audioTracks.first.audioIndex}?',
        ],
      '-sn',
      '-dn',
      '-map_metadata',
      '-1',
      '-map_chapters',
      '-1',
      '-c:v',
      'libx264',
      '-preset',
      config.preset,
      '-b:v',
      '${plan.videoKbps}k',
      '-pass',
      '$pass',
      '-passlogfile',
      'x264pass',
      '-pix_fmt',
      'yuv420p',
      '-profile:v',
      'high',
      if (!videoInComplex && filters.isNotEmpty) ...['-vf', filters.join(',')],
    ];

    if (plan.hasAudio) {
      args.addAll([
        '-c:a',
        'aac',
        '-b:a',
        '${plan.audioKbps}k',
        '-ac',
        '2',
        '-ar',
        '48000',
      ]);
    }

    if (pass == 1) {
      args.addAll([
        if (plan.trimmed) ...['-t', plan.durationSeconds.toStringAsFixed(3)],
        '-f',
        'null',
        '-',
      ]);
    } else {
      args.addAll([
        if (plan.trimmed) ...['-t', plan.durationSeconds.toStringAsFixed(3)],
        '-movflags',
        '+faststart',
        '-max_muxing_queue_size',
        '2048',
        tempOut,
      ]);
    }
    return args;
  }

  Future<void> _runPass({
    required String ffmpeg,
    required List<String> args,
    required String workingDir,
    required CompressionPlan plan,
    required int attempt,
    required int pass,
    required double weightBefore,
    required double weight,
    required Stopwatch totalWatch,
    required CancelToken token,
    required void Function(EncodeProgress) onProgress,
  }) async {
    _log?.info('pass $pass start (attempt $attempt): ${args.join(' ')}');
    final passWatch = Stopwatch()..start();
    Process process;
    try {
      process = await Process.start(
        ffmpeg,
        args,
        workingDirectory: workingDir,
        runInShell: false,
      );
    } on ProcessException catch (error) {
      throw Clip8Exception(S.ffmpegStartFailed(error.message));
    }

    token.onCancel(() {
      try {
        process.kill();
      } catch (_) {}
    });

    final stderrFuture = process.stderr.transform(utf8.decoder).join();
    double? latestOutUs;
    double? latestOutTimeSeconds;
    var speed = 0.0;

    try {
      await for (final line in process.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
        final eq = line.indexOf('=');
        if (eq <= 0) continue;
        final key = line.substring(0, eq).trim();
        final value = line.substring(eq + 1).trim();

        if (key == 'progress') {
          final seconds = latestOutUs != null ? latestOutUs / 1e6 : (latestOutTimeSeconds ?? 0.0);
          final passFraction = (seconds / plan.durationSeconds).clamp(0.0, 1.0);
          final overall = (weightBefore + weight * passFraction).clamp(0.0, 1.0);
          Duration? eta;
          if (passFraction > 0.02) {
            final remainingMs = passWatch.elapsedMilliseconds * ((1 - passFraction) / passFraction);
            if (remainingMs >= 0 && remainingMs < const Duration(hours: 24).inMilliseconds) {
              eta = Duration(milliseconds: remainingMs.round());
            }
          }
          onProgress(EncodeProgress(
            attempt: attempt,
            pass: pass,
            passCount: 2,
            passFraction: passFraction,
            overallFraction: overall,
            speed: speed,
            elapsed: totalWatch.elapsed,
            eta: eta,
          ));
        } else if (key == 'out_time_us') {
          final parsed = double.tryParse(value);
          if (parsed != null && parsed >= 0) latestOutUs = parsed;
        } else if (key == 'out_time_ms' && latestOutUs == null) {
          final parsed = double.tryParse(value);
          if (parsed != null && parsed >= 0) latestOutUs = parsed;
        } else if (key == 'out_time') {
          final parsed = _parseFfmpegTime(value);
          if (parsed != null) latestOutTimeSeconds = parsed;
        } else if (key == 'speed') {
          final parsed = double.tryParse(value.replaceAll(RegExp('[xX]'), ''));
          if (parsed != null) speed = parsed;
        }
      }
    } finally {
      // stdout closed: process should be exiting or already gone.
    }

    final exitCode = await process.exitCode;
    final stderrText = (await stderrFuture).trim();
    passWatch.stop();
    token.throwIfCancelled();

    if (exitCode != 0) {
      _log?.error('pass $pass failed (exit $exitCode): $stderrText');
      throw Clip8Exception(
        S.ffmpegExitedWithError(exitCode, stderrText.isEmpty ? '' : _tail(stderrText)),
      );
    }
    _log?.info('pass $pass done in ${passWatch.elapsedMilliseconds} ms');
  }

  static Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

double? _parseFfmpegTime(String value) {
  final parts = value.split(':');
  if (parts.length != 3) return null;
  final h = double.tryParse(parts[0]);
  final m = double.tryParse(parts[1]);
  final s = double.tryParse(parts[2]);
  if (h == null || m == null || s == null) return null;
  return h * 3600 + m * 60 + s;
}

double? _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

int? _toInt(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

double _parseFraction(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is! String || value.isEmpty) return 0;
  final parts = value.split('/');
  if (parts.length == 2) {
    final numerator = double.tryParse(parts[0]);
    final denominator = double.tryParse(parts[1]);
    if (numerator != null && denominator != null && denominator != 0) {
      return numerator / denominator;
    }
    return 0;
  }
  return double.tryParse(value) ?? 0;
}

String _tail(String text, [int max = 1200]) {
  final trimmed = text.trim();
  if (trimmed.length <= max) return trimmed;
  return '…${trimmed.substring(trimmed.length - max)}';
}
