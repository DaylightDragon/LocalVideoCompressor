import 'dart:convert';
import 'dart:io';

import 'package:clip8/ffmpeg.dart';
import 'package:clip8/models.dart';
import 'package:clip8/youtube.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

YouTubeInfo _videoInfo({
  String id = 'nULDCRuoCx0',
  double durationSeconds = 100,
  int width = 2560,
  int height = 928,
  double fps = 24,
  String sourceSelector = '400+251-2',
  String videoFormatId = '400',
  String audioFormatId = '251-2',
  String audioLabel = 'English original (default)',
  int audioKbps = 131,
}) {
  return YouTubeInfo(
    id: id,
    title: 'Title',
    uploader: 'Uploader',
    durationSeconds: durationSeconds,
    webpageUrl: 'https://www.youtube.com/watch?v=$id',
    thumbnailUrl: '',
    sourceWidth: width,
    sourceHeight: height,
    sourceFps: fps,
    sourceFormatId: sourceSelector,
    sourceFormatLabel: '',
    sourceVideoFormatId: videoFormatId,
    sourceAudioFormatId: audioFormatId,
    sourceSelector: sourceSelector,
    sourceExt: 'mkv',
    sourceVcodec: 'av01',
    sourceAcodec: 'opus',
    sourceAudioLanguage: audioLabel,
    selectedAudioLabel: audioLabel,
    selectedAudioIsDefault: audioLabel.toLowerCase().contains('default'),
    estimatedBytes: 1000000,
    audioKbps: audioKbps,
    heightCap: 1080,
    isLive: false,
    ageLimit: 0,
    formats: const [],
    audioTracks: const [
      YouTubeAudioTrack(
        id: '251-2',
        languageCode: 'en',
        label: 'English original (default)',
        acodec: 'opus',
        abr: 130.7,
        approxBytes: 7989601,
        isDefault: true,
      ),
      YouTubeAudioTrack(
        id: '251-1',
        languageCode: 'tr',
        label: 'Turkish',
        acodec: 'opus',
        abr: 130.7,
        approxBytes: 7985934,
        isDefault: false,
      ),
    ],
    availableVideoQualities: const ['1440p', '1080p'],
    maxAudioKbps: 131,
  );
}

void main() {
  const id = 'nULDCRuoCx0';

  test('extracts YouTube video id from watch, Shorts, youtu.be, live, embed and text', () {
    final links = <String>[
      'https://www.youtube.com/watch?v=$id',
      'https://youtube.com/watch?si=abc&v=$id&list=PL123',
      'https://m.youtube.com/watch?v=$id',
      'https://music.youtube.com/watch?v=$id',
      'https://youtu.be/$id?t=42',
      'https://www.youtube.com/shorts/$id?feature=share',
      'https://youtube.com/shorts/$id',
      'https://www.youtube.com/live/$id?si=xyz',
      'https://www.youtube.com/embed/$id',
      'https://www.youtube-nocookie.com/embed/$id',
      'посмотри это: https://youtu.be/$id.',
      'link https://www.youtube.com/shorts/$id) and more',
      'youtube.com/watch?v=$id',
      id,
    ];
    for (final link in links) {
      expect(extractYouTubeVideoId(link), id, reason: link);
    }
    expect(extractYouTubeUrl('https://youtu.be/$id?t=3'), canonicalYouTubeUrl(id));
    expect(extractYouTubeVideoId('https://www.youtube.com/'), isNull);
    expect(extractYouTubeVideoId('https://example.com/watch?v=$id'), isNull);
    expect(extractYouTubeVideoId('just some text'), isNull);
    expect(extractYouTubeVideoId('https://www.youtube.com/watch?v=short'), isNull);
    expect(looksLikeYouTubeText('https://www.youtube.com/playlist?list=PL1'), isTrue);
    expect(looksLikeYouTubeText('hello world'), isFalse);
  });

  test('source cap and yt-dlp selector scale with output ceiling', () {
    expect(sourceHeightCap(720), 1080);
    expect(sourceHeightCap(1080), 1620);
    expect(sourceHeightCap(480), 720);
    expect(sourceHeightCap(2160), 2160);
    expect(
      youTubeFormatSelector(720),
      'bestvideo[height<=1080]+bestaudio/best[height<=1080]/bestvideo+bestaudio/best',
    );
    expect(youTubeFormatSelector(1080), contains('height<=1620'));
  });

  test('parses selected yt-dlp metadata and predicts MediaInfo', () {
    final json = <String, dynamic>{
      'id': id,
      'title': 'MAU MAKAN APA? - Deus Ex Machina Pilot | Animated Series [English Dub]',
      'uploader': 'Labirhin',
      'duration': 489,
      'width': 2560,
      'height': 928,
      'fps': 24,
      'format': '400 - 2560x928 (1440p)+251-2 - audio only',
      'format_id': '400+251-2',
      'filesize_approx': 52595712,
      'thumbnail': 'https://i.ytimg.com/vi/$id/maxresdefault.jpg',
      'webpage_url': 'https://www.youtube.com/watch?v=$id',
      'requested_formats': [
        {
          'format_id': '400',
          'ext': 'mp4',
          'vcodec': 'av01.0.12M.08',
          'acodec': 'none',
          'protocol': 'https',
          'width': 2560,
          'height': 928,
          'fps': 24,
          'tbr': 729.877,
          'filesize_approx': 44606067,
        },
        {
          'format_id': '251-2',
          'ext': 'webm',
          'vcodec': 'none',
          'acodec': 'opus',
          'protocol': 'https',
          'language': 'en',
          'format_note': 'English original (default), medium',
          'abr': 130.725,
          'filesize_approx': 7989601,
        },
      ],
      'formats': [
        {
          'format_id': 'sb2',
          'ext': 'mhtml',
          'vcodec': 'none',
          'acodec': 'none',
          'protocol': 'mhtml',
          'format_note': 'storyboard',
        },
        {
          'format_id': '401',
          'ext': 'mp4',
          'vcodec': 'av01.0.12M.08',
          'acodec': 'none',
          'protocol': 'https',
          'width': 3840,
          'height': 1392,
          'format_note': '2160p',
        },
        {
          'format_id': '400',
          'ext': 'mp4',
          'vcodec': 'av01.0.12M.08',
          'acodec': 'none',
          'protocol': 'https',
          'width': 2560,
          'height': 928,
          'format_note': '1440p',
          'filesize_approx': 44606067,
        },
        {
          'format_id': '399',
          'ext': 'mp4',
          'vcodec': 'av01.0.12M.08',
          'acodec': 'none',
          'protocol': 'https',
          'width': 1920,
          'height': 696,
          'format_note': '1080p',
        },
        {
          'format_id': '136',
          'ext': 'mp4',
          'vcodec': 'avc1.4D401F',
          'acodec': 'none',
          'protocol': 'https',
          'width': 1280,
          'height': 464,
          'format_note': '720p',
        },
        {
          'format_id': '251-2',
          'ext': 'webm',
          'vcodec': 'none',
          'acodec': 'opus',
          'protocol': 'https',
          'language': 'en',
          'abr': 130.725,
          'format_note': 'English original (default), medium',
        },
        {
          'format_id': '251-1',
          'ext': 'webm',
          'vcodec': 'none',
          'acodec': 'opus',
          'protocol': 'https',
          'language': 'tr',
          'abr': 130.665,
          'format_note': 'Turkish, medium',
          'filesize_approx': 7985934,
        },
        {
          'format_id': '251-0',
          'ext': 'webm',
          'vcodec': 'none',
          'acodec': 'opus',
          'protocol': 'https',
          'language': 'es',
          'abr': 129.15,
          'format_note': 'Spanish, medium',
        },
        {
          'format_id': '140-2',
          'ext': 'm4a',
          'vcodec': 'none',
          'acodec': 'mp4a.40.2',
          'protocol': 'https',
          'language': 'en',
          'format_note': 'English original (default), medium',
          'abr': 129.49,
        },
      ],
    };
    final info = parseYouTubeInfo(json, heightCap: 1080);
    expect(info.id, id);
    expect(info.title, startsWith('MAU MAKAN APA?'));
    expect(info.uploader, 'Labirhin');
    expect(info.durationSeconds, 489);
    expect(info.sourceWidth, 2560);
    expect(info.sourceHeight, 928);
    expect(info.sourceFps, 24);
    expect(info.sourceSelector, '400+251-2');
    expect(info.sourceVcodec, startsWith('av01'));
    expect(info.sourceAcodec, 'opus');
    expect(info.audioKbps, 131);
    expect(info.estimatedBytes, 52595712);
    expect(info.hasVideo, isTrue);
    expect(info.hasAudio, isTrue);
    expect(info.isLive, isFalse);
    expect(info.availableVideoQualities, ['2160p', '1440p', '1080p', '720p']);
    expect(info.maxAudioKbps, 131);
    expect(info.audioTracks.map((t) => t.label).toList(),
        ['English original (default)', 'Spanish', 'Turkish']);
    expect(info.sourceVideoFormatId, '400');
    expect(info.sourceAudioFormatId, '251-2');
    expect(info.signature, '400+251-2');
    expect(info.selectedAudioIsDefault, isTrue);

    final turkish = info.audioTracks.firstWhere((t) => t.label == 'Turkish');
    final trInfo = info.withAudioTrack(turkish);
    expect(trInfo.sourceSelector, '400+251-1');
    expect(trInfo.signature, '400+251-1');
    expect(trInfo.audioKbps, 131);
    expect(trInfo.selectedAudioLabel, 'Turkish');
    expect(trInfo.selectedAudioIsDefault, isFalse);
    expect(trInfo.estimatedBytes, 44606067 + 7985934);

    final lowCeiling = info.withOutputCeiling(480); // source cap 720
    expect(lowCeiling.sourceVideoFormatId, '399');
    expect(lowCeiling.sourceSelector, '399+251-2');
    expect(lowCeiling.sourceWidth, 1920);
    expect(lowCeiling.sourceHeight, 696);
    expect(lowCeiling.audioKbps, 131);

    final highCeiling = info.withOutputCeiling(1080); // source cap 1620
    expect(highCeiling.sourceVideoFormatId, '401');
    expect(highCeiling.sourceSelector, '401+251-2');
    expect(highCeiling.sourceWidth, 3840);
    expect(highCeiling.sourceHeight, 1392);

    final lowTurkish = trInfo.withOutputCeiling(480);
    expect(lowTurkish.sourceSelector, '399+251-1');
    expect(lowTurkish.selectedAudioLabel, 'Turkish');

    final media = info.toPredictedMedia();
    expect(media.durationSeconds, 489);
    expect(media.width, 2560);
    expect(media.height, 928);
    expect(media.fps, 24);
    expect(media.hasAudio, isTrue);
    expect(media.sourceAudioKbps, 131);
    expect(media.fileSizeBytes, 52595712);

    final plan = CompressionPlanner.create(
      media,
      20,
      preferredAudioKbps: 96,
      audioMode: AudioQualityMode.source,
      maxHeight: 720,
    );
    expect(plan.outputHeight, lessThanOrEqualTo(720));
    expect(plan.outputHeight, 360);
    expect(plan.outputWidth, 992);
    expect(plan.limitBytes, 20000000);
    expect(plan.budgetBytes, lessThan(plan.limitBytes));
    expect(plan.audioKbps, 131);
  });

  test('downloaded library persists audio language variants and deletes files', () async {
    final dir = await Directory.systemTemp.createTemp('vc_yt_lib_');
    try {
      const id = 'nULDCRuoCx0';
      final service = YtDlpService();
      final library = service.libraryDir(dir)..createSync(recursive: true);
      final englishFile = File('${library.path}${Platform.pathSeparator}Title [$id].mkv');
      englishFile.writeAsBytesSync(List<int>.filled(64, 1));
      final english = YouTubeInfo(
        id: id,
        title: 'Title',
        uploader: 'Uploader',
        durationSeconds: 489,
        webpageUrl: 'https://www.youtube.com/watch?v=$id',
        thumbnailUrl: '',
        sourceWidth: 2560,
        sourceHeight: 928,
        sourceFps: 24,
        sourceFormatId: '400+251-2',
        sourceFormatLabel: '',
        sourceVideoFormatId: '400',
        sourceAudioFormatId: '251-2',
        sourceSelector: '400+251-2',
        sourceExt: 'mkv',
        sourceVcodec: 'av01',
        sourceAcodec: 'opus',
        sourceAudioLanguage: 'English original (default)',
        selectedAudioLabel: 'English original (default)',
        selectedAudioIsDefault: true,
        estimatedBytes: 52595712,
        audioKbps: 131,
        heightCap: 1080,
        isLive: false,
        ageLimit: 0,
        formats: const [],
        audioTracks: const [
          YouTubeAudioTrack(
            id: '251-2',
            languageCode: 'en',
            label: 'English original (default)',
            acodec: 'opus',
            abr: 130.725,
            approxBytes: 7989601,
            isDefault: true,
          ),
          YouTubeAudioTrack(
            id: '251-1',
            languageCode: 'tr',
            label: 'Turkish',
            acodec: 'opus',
            abr: 130.665,
            approxBytes: 7985934,
            isDefault: false,
          ),
        ],
        availableVideoQualities: const ['1440p', '1080p'],
        maxAudioKbps: 131,
      );
      service.rememberInfo(dir, english, englishFile.path);
      expect(service.findDownloadedFile(dir, id, signature: '400+251-2'), englishFile.path);
      expect(service.findDownloadedFile(dir, id, signature: '400+251-1'), isNull);

      final items = service.listLibrary(dir);
      expect(items, hasLength(1));
      expect(items.first.audioLabel, 'English original (default)');
      expect(items.first.audioTracks, hasLength(2));
      expect(items.first.toInfo(heightCap: 1080).sourceSelector, '400+251-2');

      final turkish = english.withAudioTrack(english.audioTracks.last);
      final turkishFile = File('${library.path}${Platform.pathSeparator}Title [$id] (Turkish).mkv');
      turkishFile.writeAsBytesSync(List<int>.filled(48, 2));
      service.rememberInfo(dir, turkish, turkishFile.path);
      expect(service.findDownloadedFile(dir, id, signature: '400+251-1'), turkishFile.path);
      expect(service.listLibrary(dir), hasLength(2));

      final turkishItem = service
          .listLibrary(dir)
          .firstWhere((item) => item.signature == '400+251-1');
      service.deleteItem(dir, turkishItem);
      expect(turkishFile.existsSync(), isFalse);
      expect(englishFile.existsSync(), isTrue);
      expect(service.findDownloadedFile(dir, id, signature: '400+251-1'), isNull);
      expect(service.findDownloadedFile(dir, id, signature: '400+251-2'), englishFile.path);
      expect(service.listLibrary(dir), hasLength(1));
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('parses and resolves YouTube range fields with fractional seconds and float-safe bounds', () {
    expect(parseYouTubeTime(''), isNull);
    expect(parseYouTubeTime('5'), 5);
    expect(parseYouTubeTime('1.1'), closeTo(1.1, 1e-9));
    expect(parseYouTubeTime('1,5'), 1.5);
    expect(parseYouTubeTime('1:05'), 65);
    expect(parseYouTubeTime('1:02:03.5'), 3723.5);
    expect(() => parseYouTubeTime('abc'), throwsFormatException);
    expect(() => parseYouTubeTime('1:75'), throwsFormatException);
    expect(() => parseYouTubeTime('-1'), throwsFormatException);
    expect(() => parseYouTubeTime('1:2:3:4'), throwsFormatException);

    final empty = resolveYouTubeRange(durationSeconds: 100);
    expect(empty.isValid, isTrue);
    expect(empty.range, isNull);
    final full = resolveYouTubeRange(durationSeconds: 100);
    expect(full.range, isNull);

    final r = resolveYouTubeRange(durationSeconds: 100, startText: '1.1', endText: '5');
    expect(r.isValid, isTrue);
    expect(r.range!.start, 1.1);
    expect(r.range!.end, 5);
    expect(r.range!.duration, closeTo(3.9, 1e-9));

    const self = YouTubeRange(start: 1.1, end: 5);
    expect(self.contains(self), isTrue);
    expect(self.encoded, '1.100-5.000');
    expect(self.fileTag, '[1.1-5s]');
    expect(YouTubeRange(start: 1.1 - 1e-9, end: 5 + 1e-9).contains(self), isTrue);
    expect(const YouTubeRange(start: 1.0, end: 5.0).contains(self), isTrue);
    expect(const YouTubeRange(start: 1.2, end: 5.0).contains(self), isFalse);
    expect(const YouTubeRange(start: 1.0, end: 4.9).contains(self), isFalse);

    expect(resolveYouTubeRange(durationSeconds: 100, startText: '0', endText: '100').range, isNull);
    expect(resolveYouTubeRange(durationSeconds: 100, startText: '0', endText: '10').range!.start, 0);
    expect(resolveYouTubeRange(durationSeconds: 100, startText: '5', endText: '5').error,
        YouTubeRangeError.order);
    expect(resolveYouTubeRange(durationSeconds: 100, startText: '5', endText: '200').error,
        YouTubeRangeError.bounds);
    expect(resolveYouTubeRange(durationSeconds: 100, startText: 'nope').error,
        YouTubeRangeError.invalidTime);
    expect(youTubeSectionTime(3723.5), '1:02:03.500');
    expect(formatYouTubeTime(65.25), '1:05.25');
    expect(formatYouTubeRangeLabel(self), '0:01.1–0:05');
  });

  test('YouTubeInfo applies a range to duration, forecast and per-track selection', () {
    final base = _videoInfo();
    expect(base.hasRange, isFalse);
    final ranged = base.withRange(const YouTubeRange(start: 1.1, end: 5));
    expect(ranged.hasRange, isTrue);
    expect(ranged.effectiveDurationSeconds, closeTo(3.9, 1e-9));
    expect(ranged.effectiveEstimatedBytes, 39000);
    final predicted = ranged.toPredictedMedia();
    expect(predicted.durationSeconds, closeTo(3.9, 1e-9));
    expect(predicted.fileSizeBytes, 39000);

    final turkish = ranged.withAudioTrack(base.audioTracks.last);
    expect(turkish.rangeStart, 1.1);
    expect(turkish.rangeEnd, 5);
    expect(turkish.selectedAudioLabel, 'Turkish');

    final cleared = ranged.withRange(null);
    expect(cleared.hasRange, isFalse);
    expect(cleared.effectiveDurationSeconds, 100);
    expect(cleared.effectiveEstimatedBytes, 1000000);
  });

  test('ranged downloads persist range metadata and reuse containing compatible quality', () async {
    final dir = await Directory.systemTemp.createTemp('vc_yt_range_');
    try {
      final service = YtDlpService();
      final library = service.libraryDir(dir)..createSync(recursive: true);
      final base = _videoInfo();
      final ranged = base.withRange(const YouTubeRange(start: 1.1, end: 5));
      final rangedFile = File(p.join(library.path, 'Title [$id] [1.1-5s].mkv'))
        ..writeAsBytesSync(List<int>.filled(64, 1));
      service.rememberInfo(dir, ranged, rangedFile.path);

      final metaDir = Directory(p.join(service.cacheRoot(dir), '.meta'));
      final manifests = metaDir.listSync().whereType<File>().toList();
      expect(manifests, hasLength(1));
      final manifestJson = jsonDecode(manifests.first.readAsStringSync()) as Map<String, dynamic>;
      expect(manifestJson['rangeStart'], 1.1);
      expect(manifestJson['rangeEnd'], 5);
      expect(manifestJson['sourceDurationSeconds'], 100);

      final items = service.listLibrary(dir);
      expect(items, hasLength(1));
      expect(items.first.hasRange, isTrue);
      expect(items.first.rangeStart, 1.1);
      expect(items.first.rangeEnd, 5);
      expect(items.first.durationSeconds, closeTo(3.9, 1e-9));
      expect(items.first.sourceDurationSeconds, 100);
      expect(items.first.range!.fileTag, '[1.1-5s]');

      // Same range, sub-range (including float-near equal bounds), same id.
      expect(service.findCompatibleDownload(dir, ranged)?.filePath, rangedFile.path);
      expect(
        service.findCompatibleDownload(
          dir,
          base.withRange(const YouTubeRange(start: 2, end: 4)),
        )?.filePath,
        rangedFile.path,
      );
      expect(
        service.findCompatibleDownload(
          dir,
          base.withRange(const YouTubeRange(start: 1.1 - 1e-9, end: 5 + 1e-9)),
        )?.filePath,
        rangedFile.path,
      );

      // A range not contained in the cached clip needs a new download.
      expect(
        service.findCompatibleDownload(dir, base.withRange(const YouTubeRange(start: 2, end: 6))),
        isNull,
      );
      expect(service.findCompatibleDownload(dir, base), isNull);

      // Lower/equal requested quality with the same audio language reuses it.
      final lower = _videoInfo(
        width: 1920,
        height: 696,
        sourceSelector: '399+251-3',
        videoFormatId: '399',
        audioFormatId: '251-3',
        audioKbps: 96,
      ).withRange(const YouTubeRange(start: 2, end: 4));
      expect(service.findCompatibleDownload(dir, lower)?.filePath, rangedFile.path);

      // Higher video or another audio language does not reuse it.
      final higher = _videoInfo(
        width: 3840,
        height: 1392,
        sourceSelector: '401+251-2',
        videoFormatId: '401',
      ).withRange(const YouTubeRange(start: 2, end: 4));
      expect(service.findCompatibleDownload(dir, higher), isNull);
      final otherAudio = _videoInfo(
        sourceSelector: '400+251-1',
        audioFormatId: '251-1',
        audioLabel: 'Turkish',
      ).withRange(const YouTubeRange(start: 2, end: 4));
      expect(service.findCompatibleDownload(dir, otherAudio), isNull);

      // A second range of the same video/quality gets its own manifest and file.
      final second = base.withRange(const YouTubeRange(start: 6, end: 8));
      final secondFile = File(p.join(library.path, 'Title [$id] [6-8s].mkv'))
        ..writeAsBytesSync(List<int>.filled(48, 2));
      service.rememberInfo(dir, second, secondFile.path);
      expect(metaDir.listSync().whereType<File>(), hasLength(2));
      expect(service.listLibrary(dir), hasLength(2));
      expect(
        service.findCompatibleDownload(dir, base.withRange(const YouTubeRange(start: 7, end: 8)))?.filePath,
        secondFile.path,
      );

      // Full-video download: no range fields in the manifest, covers segments.
      final dir2 = await Directory.systemTemp.createTemp('vc_yt_full_');
      try {
        final lib2 = service.libraryDir(dir2)..createSync(recursive: true);
        final fullFile = File(p.join(lib2.path, 'Title [$id].mkv'))
          ..writeAsBytesSync(List<int>.filled(500, 3));
        service.rememberInfo(dir2, base, fullFile.path);
        final fullManifest = Directory(p.join(service.cacheRoot(dir2), '.meta'))
            .listSync()
            .whereType<File>()
            .single;
        final fullJson = jsonDecode(fullManifest.readAsStringSync()) as Map<String, dynamic>;
        expect(fullJson.containsKey('rangeStart'), isFalse);
        expect(fullJson.containsKey('rangeEnd'), isFalse);
        final fullItem = service.listLibrary(dir2).single;
        expect(fullItem.hasRange, isFalse);
        expect(
          service.findCompatibleDownload(dir2, base.withRange(const YouTubeRange(start: 3, end: 4)))?.filePath,
          fullFile.path,
        );
        expect(service.findCompatibleDownload(dir2, base)?.filePath, fullFile.path);
      } finally {
        if (await dir2.exists()) await dir2.delete(recursive: true);
      }
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  test('sanitizes Windows-unsafe output names', () {
    expect(sanitizeFileName('A/B:C*D?"E<F>G|H'), 'A B C D E F G H');
    expect(sanitizeFileName('  ...  '), 'video');
    expect(sanitizeFileName('CON'), 'CON_');
    expect(sanitizeFileName('x' * 200, maxLength: 110).length, 110);
  });
}
