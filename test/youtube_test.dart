import 'dart:io';

import 'package:clip8/ffmpeg.dart';
import 'package:clip8/models.dart';
import 'package:clip8/youtube.dart';
import 'package:flutter_test/flutter_test.dart';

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

  test('sanitizes Windows-unsafe output names', () {
    expect(sanitizeFileName('A/B:C*D?"E<F>G|H'), 'A B C D E F G H');
    expect(sanitizeFileName('  ...  '), 'video');
    expect(sanitizeFileName('CON'), 'CON_');
    expect(sanitizeFileName('x' * 200, maxLength: 110).length, 110);
  });
}
