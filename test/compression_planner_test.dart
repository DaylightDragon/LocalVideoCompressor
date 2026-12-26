import 'dart:io';

import 'package:clip8/ffmpeg.dart';
import 'package:clip8/formatting.dart';
import 'package:clip8/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

MediaInfo media({
  double duration = 60,
  int width = 1920,
  int height = 1080,
  double fps = 30,
  bool audio = true,
  int sourceAudioKbps = 0,
}) {
  return MediaInfo(
    path: 'x.mp4',
    fileSizeBytes: 100000000,
    durationSeconds: duration,
    width: width,
    height: height,
    fps: fps,
    videoCodec: 'h264',
    hasAudio: audio,
    audioChannels: audio ? 2 : 0,
    audioSampleRate: audio ? 48000 : 0,
    sourceAudioKbps: sourceAudioKbps,
  );
}

void main() {
  test('limit uses decimal megabytes', () {
    expect(CompressionPlanner.limitBytes(8), 8000000);
    expect(CompressionPlanner.limitBytes(8.5), 8500000);
    expect(CompressionPlanner.limitBytes(12), 12000000);
    expect(CompressionPlanner.limitBytes(49.5), 49500000);
    expect(CompressionPlanner.limitBytes(50), 50000000);
  });

  test('default 20 MB target always budgets below the exact byte limit', () {
    for (final duration in [10.0, 60.0, 180.0, 600.0]) {
      final plan = CompressionPlanner.create(media(duration: duration), kDefaultTargetMB);
      expect(plan.limitBytes, 20000000);
      expect(plan.budgetBytes, lessThan(plan.limitBytes));
      expect(plan.videoKbps + plan.audioKbps, greaterThan(0));
    }
  });

  test('60s 1080p30 targets 720p and stays inside the byte budget', () {
    final plan = CompressionPlanner.create(media(), 8);
    expect(plan.limitBytes, 8000000);
    expect(plan.budgetBytes, lessThan(plan.limitBytes));
    expect(plan.budgetBytes, lessThanOrEqualTo(7720000));
    expect(plan.outputWidth, 1280);
    expect(plan.outputHeight, 720);
    expect(plan.resize, isTrue);
    expect(plan.hasAudio, isTrue);
    expect(plan.audioKbps, 96);
    expect(plan.videoKbps, greaterThan(800));
    expect(plan.videoFilters, contains('scale=1280:720:flags=lanczos'));
    // Budget math: total bitrate fits the budgeted byte count.
    final projectedBytes = plan.totalKbps * 1000 * plan.durationSeconds / 8;
    expect(projectedBytes, lessThanOrEqualTo(plan.budgetBytes.toDouble() + 1));
  });

  test('short clip keeps 1080p, 120 fps is capped to 60', () {
    final plan = CompressionPlanner.create(media(duration: 15, fps: 120), 8);
    expect(plan.capFps, isTrue);
    expect(plan.outputFps, 60);
    expect(plan.outputWidth, 1920);
    expect(plan.outputHeight, 1080);
    expect(plan.resize, isFalse);
    expect(plan.videoFilters, ['fps=60']);
  });

  test('drops 60 → 30 fps when that buys a higher resolution tier', () {
    final plan = CompressionPlanner.create(
      media(width: 2560, height: 1440, fps: 60, duration: 83),
      8,
    );
    // 60 fps would only afford 640×360; 30 fps allows 960×540.
    expect(plan.outputFps, 30);
    expect(plan.outputWidth, 960);
    expect(plan.outputHeight, 540);
    expect(plan.capFps, isTrue);
    expect(plan.videoFilters, ['fps=30', 'scale=960:540:flags=lanczos']);
  });

  test('resolution ceiling 720p lowers a 1080p60 clip to 720p60', () {
    final plan = CompressionPlanner.create(
      media(width: 1920, height: 1080, fps: 60, duration: 14.11),
      8,
      maxHeight: 720,
    );
    expect(plan.outputWidth, 1280);
    expect(plan.outputHeight, 720);
    expect(plan.outputFps, 60);
    expect(plan.resize, isTrue);
    expect(plan.capFps, isFalse);
    expect(plan.videoFilters, ['scale=1280:720:flags=lanczos']);
  });

  test('ceiling above the source never upscales', () {
    final plan = CompressionPlanner.create(
      media(width: 1920, height: 1080, fps: 60, duration: 10),
      8,
      maxHeight: 2160,
    );
    expect(plan.outputWidth, 1920);
    expect(plan.outputHeight, 1080);
    expect(plan.resize, isFalse);
  });

  test('1440p ceiling keeps 1440p only when the bitrate allows it', () {
    final shortClip = CompressionPlanner.create(
      media(width: 2560, height: 1440, fps: 60, duration: 8),
      8,
      maxHeight: 1440,
    );
    expect(shortClip.outputWidth, 2560);
    expect(shortClip.outputHeight, 1440);
    expect(shortClip.resize, isFalse);

    final defaultCapped = CompressionPlanner.create(
      media(width: 2560, height: 1440, fps: 60, duration: 8),
      8,
    );
    expect(defaultCapped.outputHeight, lessThanOrEqualTo(1080));
    expect(defaultCapped.resize, isTrue);

    final longer = CompressionPlanner.create(
      media(width: 2560, height: 1440, fps: 60, duration: 30),
      8,
      maxHeight: 1440,
    );
    expect(longer.outputHeight, lessThan(1440));
  });

  test('non-standard ceiling inserts a matching tier (900p)', () {
    final plan = CompressionPlanner.create(
      media(width: 1920, height: 1080, fps: 30, duration: 12),
      8,
      maxHeight: 900,
    );
    expect(plan.outputWidth, 1600);
    expect(plan.outputHeight, 900);
    expect(plan.resize, isTrue);
  });

  test('very low ceiling 240p caps the result at 240p', () {
    final plan = CompressionPlanner.create(
      media(width: 1920, height: 1080, fps: 60, duration: 20),
      8,
      maxHeight: 240,
    );
    expect(plan.outputHeight, 240);
    expect(plan.outputWidth, lessThanOrEqualTo(426));
    expect(plan.outputWidth.isEven, isTrue);
  });

  test('portrait video is fitted into the tier and keeps even dimensions', () {
    final plan = CompressionPlanner.create(media(width: 1080, height: 1920, duration: 120), 8);
    expect(plan.outputWidth.isEven, isTrue);
    expect(plan.outputHeight.isEven, isTrue);
    expect(plan.outputWidth, lessThanOrEqualTo(1280));
    expect(plan.outputHeight, lessThanOrEqualTo(720));
    expect(plan.outputWidth, lessThan(plan.outputHeight));
  });

  test('ceiling is a height cap for any aspect ratio and keeps proportions', () {
    const sources = <String, (int, int)>{
      '16:9': (1920, 1080),
      '16:10': (1920, 1200),
      '3:2': (1620, 1080),
      '4:3': (1440, 1080),
      '1:1': (1080, 1080),
      '9:16': (1080, 1920),
      '2.39:1': (2560, 1072),
      '21:9': (2560, 1080),
      '32:9': (3840, 1080),
    };
    for (final entry in sources.entries) {
      final sw = entry.value.$1;
      final sh = entry.value.$2;
      for (final ceiling in [2160, 1440, 1080, 720, 480, 360]) {
        // Short clip with a generous limit: the planner picks the highest
        // allowed tier, so the height cap is directly observable.
        final plan = CompressionPlanner.create(
          media(width: sw, height: sh, duration: 6),
          50,
          maxHeight: ceiling,
        );
        final expectedHeight = sh >= ceiling ? ceiling : (sh.isOdd ? sh - 1 : sh);
        expect(plan.outputHeight, expectedHeight, reason: '${entry.key} @ $ceiling');
        expect(plan.outputHeight, lessThanOrEqualTo(ceiling));
        expect(plan.outputWidth.isEven, isTrue);
        expect(plan.outputHeight.isEven, isTrue);
        expect(plan.outputWidth, lessThanOrEqualTo(sw));
        final sourceRatio = sw / sh;
        final outputRatio = plan.outputWidth / plan.outputHeight;
        expect(
          (outputRatio - sourceRatio).abs() / sourceRatio,
          lessThan(0.01),
          reason: '${entry.key} @ $ceiling → ${plan.outputWidth}x${plan.outputHeight}',
        );
      }
    }
  });

  test('ultrawide video keeps the full ceiling height instead of shrinking to 16:9 width', () {
    final wide21 = CompressionPlanner.create(
      media(width: 2560, height: 1080, duration: 10),
      20,
      maxHeight: 720,
    );
    expect(wide21.outputHeight, 720);
    expect(wide21.outputWidth, 1706);

    final wide32 = CompressionPlanner.create(
      media(width: 3840, height: 1080, duration: 10),
      20,
      maxHeight: 720,
    );
    expect(wide32.outputHeight, 720);
    expect(wide32.outputWidth, 2560);

    final vertical = CompressionPlanner.create(
      media(width: 1080, height: 1920, duration: 10),
      20,
      maxHeight: 720,
    );
    expect(vertical.outputHeight, 720);
    expect(vertical.outputWidth, 404);

    final square = CompressionPlanner.create(
      media(width: 1080, height: 1080, duration: 10),
      20,
      maxHeight: 720,
    );
    expect(square.outputHeight, 720);
    expect(square.outputWidth, 720);

    final classic4x3 = CompressionPlanner.create(
      media(width: 1440, height: 1080, duration: 10),
      20,
      maxHeight: 720,
    );
    expect(classic4x3.outputHeight, 720);
    expect(classic4x3.outputWidth, 960);
  });

  test('non-standard ceiling also applies to non-16:9 aspect ratios', () {
    final plan = CompressionPlanner.create(
      media(width: 1440, height: 1080, duration: 10),
      20,
      maxHeight: 900,
    );
    expect(plan.outputHeight, 900);
    expect(plan.outputWidth, 1200);
    expect(plan.outputHeight, lessThanOrEqualTo(900));

    final oddCeiling = CompressionPlanner.create(
      media(width: 2560, height: 1080, duration: 10),
      20,
      maxHeight: 901,
    );
    expect(oddCeiling.outputHeight, 900);
    expect(oddCeiling.outputHeight.isEven, isTrue);
    expect(oddCeiling.outputWidth.isEven, isTrue);
  });

  test('non-16:9 source below the ceiling is never upscaled', () {
    for (final (w, h) in [(640, 480), (480, 640), (800, 800), (1000, 420), (360, 640)]) {
      final plan = CompressionPlanner.create(
        media(width: w, height: h, duration: 15),
        20,
        maxHeight: 1080,
      );
      expect(plan.outputWidth, w);
      expect(plan.outputHeight, h);
      expect(plan.resize, isFalse);
    }
  });

  test('small source is never upscaled', () {
    final plan = CompressionPlanner.create(media(width: 640, height: 360, duration: 30), 8);
    expect(plan.outputWidth, 640);
    expect(plan.outputHeight, 360);
    expect(plan.resize, isFalse);
  });

  test('silent video puts the whole budget into video', () {
    final plan = CompressionPlanner.create(media(audio: false), 8);
    expect(plan.hasAudio, isFalse);
    expect(plan.audioKbps, 0);
    expect(plan.totalKbps, plan.videoKbps);
  });

  test('lower bitrate scale shrinks bitrates for oversize retry', () {
    final full = CompressionPlanner.create(media(), 8);
    final retry = CompressionPlanner.create(media(), 8, bitrateScale: 0.9);
    expect(retry.videoKbps, lessThan(full.videoKbps));
    expect(retry.budgetBytes, lessThan(full.budgetBytes));
  });

  test('very long video is rejected with a helpful message', () {
    expect(
      () => CompressionPlanner.create(media(duration: 36000), 8),
      throwsA(
        isA<Clip8Exception>().having((e) => e.message, 'message', contains('слишком длинное')),
      ),
    );
  });

  test('fixed audio bitrate is reserved and the rest of the budget goes to video', () {
    final longClip = media(duration: 608.08, width: 1280, height: 464, fps: 24, sourceAudioKbps: 128);
    final auto = CompressionPlanner.create(longClip, 20);
    expect(auto.audioKbps, 48);
    expect(auto.outputHeight, 360);

    final fixed96 = CompressionPlanner.create(
      longClip,
      20,
      preferredAudioKbps: 96,
      audioMode: AudioQualityMode.bitrate,
    );
    expect(fixed96.audioKbps, 96);
    expect(fixed96.videoKbps, auto.videoKbps - 48);
    expect(fixed96.outputHeight, 360);

    final fixed128 = CompressionPlanner.create(
      longClip,
      20,
      preferredAudioKbps: 128,
      audioMode: AudioQualityMode.bitrate,
    );
    expect(fixed128.audioKbps, 128);
    expect(fixed128.videoKbps, lessThan(fixed96.videoKbps));
    expect(fixed128.totalKbps, lessThanOrEqualTo(auto.totalKbps));
  });

  test('same-as-source audio matches the source bitrate capped at 320 kbps', () {
    final source128 = media(duration: 608.08, width: 1280, height: 464, fps: 24, sourceAudioKbps: 128);
    final plan128 = CompressionPlanner.create(source128, 20, audioMode: AudioQualityMode.source);
    expect(plan128.audioKbps, 128);
    expect(plan128.videoKbps, CompressionPlanner.create(
      source128,
      20,
      preferredAudioKbps: 128,
      audioMode: AudioQualityMode.bitrate,
    ).videoKbps);

    final lossless = media(duration: 600, sourceAudioKbps: 1411);
    final capped = CompressionPlanner.create(lossless, 100, audioMode: AudioQualityMode.source);
    expect(capped.audioKbps, 320);

    final unknown = media(duration: 600, sourceAudioKbps: 0);
    final fallback = CompressionPlanner.create(unknown, 100, audioMode: AudioQualityMode.source);
    expect(fallback.audioKbps, 192);

    final silent = CompressionPlanner.create(media(audio: false), 20, audioMode: AudioQualityMode.source);
    expect(silent.audioKbps, 0);
  });

  test('audio above the source bitrate is capped to the source and flagged', () {
    final longClip = media(duration: 608.08, width: 1280, height: 464, fps: 24, sourceAudioKbps: 128);
    final capped = CompressionPlanner.create(
      longClip,
      20,
      preferredAudioKbps: 256,
      audioMode: AudioQualityMode.bitrate,
    );
    expect(capped.audioRequestedKbps, 256);
    expect(capped.audioKbps, 128);
    expect(capped.audioSourceKbps, 128);
    expect(capped.audioCappedBySource, isTrue);
    // The capped plan must not reserve more budget for audio than a direct
    // 128 kbps choice, and must not fail the way an uncapped 256 kbps would.
    final direct = CompressionPlanner.create(
      longClip,
      20,
      preferredAudioKbps: 128,
      audioMode: AudioQualityMode.bitrate,
    );
    expect(capped.videoKbps, direct.videoKbps);
    expect(capped.audioKbps, direct.audioKbps);
    expect(direct.audioCappedBySource, isFalse);

    final belowSource = CompressionPlanner.create(
      longClip,
      20,
      preferredAudioKbps: 96,
      audioMode: AudioQualityMode.bitrate,
    );
    expect(belowSource.audioKbps, 96);
    expect(belowSource.audioCappedBySource, isFalse);

    // Auto also does not exceed the source: a short clip would normally get
    // 96 kbps, but a 64 kbps source caps it to 64.
    final autoCapped = CompressionPlanner.create(
      media(duration: 60, sourceAudioKbps: 64),
      20,
      preferredAudioKbps: 96,
    );
    expect(autoCapped.audioRequestedKbps, 96);
    expect(autoCapped.audioKbps, 64);
    expect(autoCapped.audioCappedBySource, isTrue);

    // Same-as-source mode is capped at 320 by design and not flagged as an
    // unexpected reduction.
    final lossless = CompressionPlanner.create(
      media(duration: 600, sourceAudioKbps: 1411),
      100,
      audioMode: AudioQualityMode.source,
    );
    expect(lossless.audioKbps, 320);
    expect(lossless.audioRequestedKbps, 320);
    expect(lossless.audioCappedBySource, isFalse);
  });

  test('fixed audio that leaves no room for video is rejected with a clear error', () {
    final longClip = media(duration: 608.08, width: 1280, height: 464, fps: 24);
    expect(
      () => CompressionPlanner.create(
        longClip,
        20,
        preferredAudioKbps: 256,
        audioMode: AudioQualityMode.bitrate,
      ),
      throwsA(
        isA<Clip8Exception>().having((e) => e.message, 'message', contains('не помещается в лимит')),
      ),
    );
    // Auto mode still clamps the audio down and produces a valid plan.
    final auto = CompressionPlanner.create(longClip, 20, preferredAudioKbps: 256);
    expect(auto.audioKbps, 48);
  });

  test('trimmed segment uses its own duration for the bitrate budget', () {
    final source = media(duration: 60, width: 1920, height: 1080, fps: 30);
    final full = CompressionPlanner.create(source, 20, edit: const VideoEdit());
    final trimmed = CompressionPlanner.create(
      source,
      20,
      edit: const VideoEdit(trimStart: 10, trimEnd: 20),
    );
    expect(full.durationSeconds, 60);
    expect(full.trimmed, isFalse);
    expect(trimmed.durationSeconds, 10);
    expect(trimmed.trimmed, isTrue);
    expect(trimmed.trimStart, 10);
    expect(trimmed.limitBytes, full.limitBytes);
    expect(trimmed.budgetBytes, full.budgetBytes);
    // The same byte budget over a 6x shorter segment gives ~6x the bitrate.
    expect(trimmed.videoKbps, greaterThan(full.videoKbps * 5));
    final projectedBytes =
        trimmed.totalKbps * 1000 * trimmed.durationSeconds / 8;
    expect(projectedBytes, lessThanOrEqualTo(trimmed.budgetBytes + 1));
  });

  test('crop uses cropped source dimensions for tiers, aspect and filters', () {
    final source = media(duration: 10, width: 1920, height: 1080, fps: 30);
    const crop = VideoEdit(
      cropLeft: 0.25,
      cropTop: 0,
      cropRight: 0.75,
      cropBottom: 1,
      cropAspect: 'free',
    );
    final native = CompressionPlanner.create(source, 20, maxHeight: 1080, edit: crop);
    expect(native.sourceWidth, 960);
    expect(native.sourceHeight, 1080);
    expect(native.outputWidth, 960);
    expect(native.outputHeight, 1080);
    expect(native.resize, isFalse);
    expect(native.cropFilter, 'crop=960:1080:480:0');
    expect(native.videoFilters, ['crop=960:1080:480:0']);

    final capped = CompressionPlanner.create(source, 20, maxHeight: 720, edit: crop);
    expect(capped.sourceWidth, 960);
    expect(capped.sourceHeight, 1080);
    expect(capped.outputHeight, 720);
    expect(capped.outputWidth, 640);
    expect(capped.resize, isTrue);
    expect(
      capped.videoFilters,
      ['crop=960:1080:480:0', 'scale=640:720:flags=lanczos'],
    );
    expect(capped.cropFilter, 'crop=960:1080:480:0');
  });

  test('crop pixels are even and stay inside the source frame', () {
    const edit = VideoEdit(
      cropLeft: 0.1,
      cropTop: 0.1,
      cropRight: 0.9,
      cropBottom: 0.9,
      cropAspect: 'free',
    );
    final pixels = edit.cropPixels(1919, 1079);
    expect(pixels.width.isEven, isTrue);
    expect(pixels.height.isEven, isTrue);
    expect(pixels.x, greaterThanOrEqualTo(0));
    expect(pixels.y, greaterThanOrEqualTo(0));
    expect(pixels.x + pixels.width, lessThanOrEqualTo(1919));
    expect(pixels.y + pixels.height, lessThanOrEqualTo(1079));
    expect(const VideoEdit().isDefault, isTrue);
    expect(const VideoEdit(trimStart: 1).isDefault, isFalse);
    expect(const VideoEdit(cropLeft: 0.2).isDefault, isFalse);
  });

  test('canvas extension places the source inside a larger Shorts frame', () {
    final source = media(duration: 10, width: 1920, height: 1080, fps: 30);
    const containH = 256 / 81; // 16:9 source inside a 9:16 canvas
    const extend = VideoEdit(
      cropLeft: 0,
      cropTop: (1 - containH) / 2,
      cropRight: 1,
      cropBottom: (1 + containH) / 2,
      cropAspect: '9:16',
      extendCanvas: true,
      fillType: CanvasFillType.blur,
      blurSigma: 30,
      darken: 0.4,
      saturation: 1.2,
      backgroundZoom: 1.5,
    );
    expect(extend.isDefault, isFalse);
    final pixels = extend.cropPixels(1920, 1080);
    expect(pixels.x, 0);
    expect(pixels.y, lessThan(0));
    expect(pixels.width, 1920);
    expect(pixels.height, greaterThan(1080));
    expect(pixels.width.isEven, isTrue);
    expect(pixels.height.isEven, isTrue);

    final plan = CompressionPlanner.create(source, 20, maxHeight: 1080, edit: extend);
    expect(plan.sourceWidth, pixels.width);
    expect(plan.sourceHeight, pixels.height);
    expect(plan.outputWidth.isEven, isTrue);
    expect(plan.outputHeight, 1080);
    expect(plan.outputWidth, lessThan(plan.outputHeight));
    expect(plan.cropFilter, isNull);
    expect(plan.videoFilters, isEmpty);
    final canvas = plan.canvasComposition!;
    expect(canvas.canvasX, pixels.x);
    expect(canvas.canvasY, pixels.y);
    expect(canvas.canvasWidth, pixels.width);
    expect(canvas.canvasHeight, pixels.height);
    expect(canvas.fillType, CanvasFillType.blur);

    final graph = CompressionPlanner.buildCanvasFilterGraph(plan);
    expect(graph, contains('[0:v]split=2[fg0][bg0];'));
    expect(graph, contains('scale=404:720:force_original_aspect_ratio=increase:flags=bicubic'));
    expect(graph, contains('crop=270:480'));
    expect(graph, contains('gblur=sigma='));
    expect(graph, contains('eq=brightness=-0.400:saturation=1.200'));
    expect(graph, contains('scale=608:342:flags=lanczos[fg];'));
    expect(graph, contains('overlay=x=0:y=370:shortest=1[comp];'));
    expect(graph, endsWith('[comp]null[vout]'));

    final solid = CompressionPlanner.create(
      source,
      20,
      maxHeight: 1080,
      edit: extend.copyWith(
        fillType: CanvasFillType.solid,
        fillColor: 0xFF112233,
      ),
    );
    final solidGraph = CompressionPlanner.buildCanvasFilterGraph(solid);
    expect(solidGraph, contains('color=c=0x112233:s=608x1080:r=30[bg]'));
    expect(solidGraph, isNot(contains('split')));

    final gradient = CompressionPlanner.create(
      source,
      20,
      maxHeight: 1080,
      edit: extend.copyWith(
        fillType: CanvasFillType.gradient,
        fillColor: 0xFF112233,
        fillColor2: 0xFF445566,
        gradientDirection: 0,
      ),
    );
    expect(
      CompressionPlanner.buildCanvasFilterGraph(gradient),
      contains(
        'gradients=s=608x1080:c0=0x112233:c1=0x445566:'
        'x0=304:y0=0:x1=304:y1=1080:speed=0:type=linear:r=30[bg]',
      ),
    );

    final ambient = CompressionPlanner.create(
      source,
      20,
      maxHeight: 1080,
      edit: extend.copyWith(
        fillType: CanvasFillType.ambient,
        saturation: 1.0,
        darken: 0.3,
      ),
    );
    final ambientGraph = CompressionPlanner.buildCanvasFilterGraph(ambient);
    expect(ambientGraph, contains('scale=2:2:flags=area,scale=608:1080:flags=bilinear'));
    expect(ambientGraph, contains('eq=brightness=-0.300:saturation=1.000'));
  });

  test('audio track mute/solo/gain builds FFmpeg mix filter graph', () {
    const tracks = [
      AudioTrackInfo(
        audioIndex: 0,
        streamIndex: 1,
        codec: 'aac',
        channels: 2,
        sampleRate: 48000,
        bitrateKbps: 128,
      ),
      AudioTrackInfo(
        audioIndex: 1,
        streamIndex: 2,
        codec: 'aac',
        channels: 1,
        sampleRate: 44100,
        bitrateKbps: 96,
        language: 'eng',
        title: 'Mic',
      ),
    ];
    const source = MediaInfo(
      path: 'x.mp4',
      fileSizeBytes: 100000000,
      durationSeconds: 60,
      width: 1920,
      height: 1080,
      fps: 30,
      videoCodec: 'h264',
      hasAudio: true,
      audioChannels: 2,
      audioSampleRate: 48000,
      sourceAudioKbps: 128,
      audioTracks: tracks,
    );
    expect(source.allAudioTracks.length, 2);

    // Default: only the first track is exported, matching legacy behavior.
    final base = CompressionPlanner.create(source, 20, maxHeight: 1080);
    expect(base.hasAudio, isTrue);
    expect(base.audioTracks.length, 1);
    expect(base.audioTracks.first.audioIndex, 0);
    expect(CompressionPlanner.buildAudioFilterGraph(base), isNull);
    expect(const VideoEdit().isDefault, isTrue);
    expect(const VideoEdit().audioTrackState(0).muted, isFalse);
    expect(const VideoEdit().audioTrackState(1).muted, isTrue);

    // Unmute track 2 and boost it by +30 dB -> both tracks mixed.
    const both = VideoEdit(audioTracks: [
      AudioTrackEdit(audioIndex: 1, gainDb: 30),
    ]);
    final mixed = CompressionPlanner.create(
      source,
      20,
      maxHeight: 1080,
      edit: both,
    );
    expect(mixed.audioTracks.length, 2);
    final mixGraph = CompressionPlanner.buildAudioFilterGraph(mixed)!;
    expect(
      mixGraph,
      contains(
        '[0:a:0]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo[a0];',
      ),
    );
    expect(
      mixGraph,
      contains(
        '[0:a:1]aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,volume=30dB[a1];',
      ),
    );
    expect(
      mixGraph,
      contains(
        '[a0][a1]amix=inputs=2:duration=longest:dropout_transition=0:normalize=0[aout]',
      ),
    );

    // Solo makes track 2 the only audible track, with a single-track gain.
    const soloEdit = VideoEdit(audioTracks: [
      AudioTrackEdit(
        audioIndex: 1,
        muted: false,
        solo: true,
        gainDb: -6.5,
      ),
    ]);
    final solo = CompressionPlanner.create(
      source,
      20,
      maxHeight: 1080,
      edit: soloEdit,
    );
    expect(solo.audioTracks.length, 1);
    expect(solo.audioTracks.first.audioIndex, 1);
    expect(
      CompressionPlanner.buildAudioFilterGraph(solo),
      '[0:a:1]volume=-6.5dB[aout]',
    );

    // Muting the first track with the second still implicitly muted leaves no
    // audio; the video bitrate gets the unused audio budget.
    const mutedEdit = VideoEdit(audioTracks: [
      AudioTrackEdit(audioIndex: 0, muted: true),
    ]);
    final muted = CompressionPlanner.create(
      source,
      20,
      maxHeight: 1080,
      edit: mutedEdit,
    );
    expect(muted.hasAudio, isFalse);
    expect(muted.audioTracks, isEmpty);
    expect(muted.audioKbps, 0);
    expect(muted.videoKbps, greaterThan(base.videoKbps));

    // Editing gain on the default-muted second track stores the override and
    // keeps that track excluded until it is unmuted.
    final mutedSecond = const VideoEdit().withAudioTrack(
      const AudioTrackEdit(audioIndex: 1, muted: true, gainDb: 12),
    );
    expect(mutedSecond.audioTrackState(1).muted, isTrue);
    expect(mutedSecond.audioTrackState(1).gainDb, 12);
    expect(mutedSecond.isDefault, isFalse);
    final cleared = mutedSecond.withAudioTrack(
      const AudioTrackEdit(audioIndex: 1, muted: true),
    );
    expect(cleared.isDefault, isTrue);
  });

  test('canvas extension clamps inside source when disabled', () {
    const edit = VideoEdit(
      cropLeft: -0.2,
      cropTop: 0.1,
      cropRight: 0.8,
      cropBottom: 1.2,
      extendCanvas: false,
    );
    final pixels = edit.cropPixels(1920, 1080);
    expect(pixels.x, greaterThanOrEqualTo(0));
    expect(pixels.y, greaterThanOrEqualTo(0));
    expect(pixels.x + pixels.width, lessThanOrEqualTo(1920));
    expect(pixels.y + pixels.height, lessThanOrEqualTo(1080));
    final extended = edit.copyWith(extendCanvas: true).cropPixels(1920, 1080);
    expect(extended.x, lessThan(0));
    expect(extended.y + extended.height, greaterThan(1080));
  });

  test('OutputNaming preserves extension and avoids collisions', () async {
    final dir = await Directory.systemTemp.createTemp('vc_naming_');
    try {
      final first = await OutputNaming.build(
        p.join('in', 'clip.mkv'),
        dir.path,
        20,
        extension: 'mkv',
      );
      expect(p.basename(first), 'clip_20mb.mkv');
      File(first).writeAsStringSync('x');
      final second = await OutputNaming.build(
        p.join('in', 'clip.mkv'),
        dir.path,
        20,
        extension: '.mkv',
      );
      expect(p.basename(second), 'clip_20mb_2.mkv');
      final mp4 = await OutputNaming.build(p.join('in', 'clip.mkv'), dir.path, 20);
      expect(p.basename(mp4), 'clip_20mb.mp4');
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('Label helper formats target in Russian', () {
    expect(formatTarget(10), '10');
    expect(formatBytes(7720000), '7,7 МБ');
  });
}
