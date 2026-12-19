import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'ffmpeg.dart';
import 'logger.dart';
import 'models.dart';

/// Lazily generates 320×180 JPEG previews for video files with FFmpeg and
/// keeps them in a persistent cache folder. Only visible browser items ask for
/// a preview; generation is limited to a few concurrent FFmpeg processes.
class ThumbnailService {
  ThumbnailService({
    required this.cacheDir,
    this.log,
    this.maxConcurrent = 3,
  });

  final Directory cacheDir;
  final Clip8Log? log;
  final int maxConcurrent;

  final Map<String, Future<File?>> _futures = {};
  final Queue<Completer<void>> _waiters = Queue();
  int _active = 0;

  Future<File?> getThumbnail({
    required String path,
    required int sizeBytes,
    required DateTime modified,
    required AppConfig config,
  }) {
    final key = _cacheKey(path, sizeBytes, modified);
    final existing = _futures[key];
    if (existing != null) return existing;

    final cacheFile = File(p.join(cacheDir.path, '$key.jpg'));
    final future = _runLimited(() async {
      try {
        if (await cacheFile.exists() && await cacheFile.length() > 0) {
          return cacheFile;
        }
        return await _generate(path, cacheFile, config);
      } catch (error) {
        log?.error('thumbnail failed: ${p.basename(path)}', error);
        return null;
      }
    });
    _futures[key] = future;
    return future;
  }

  Future<T> _runLimited<T>(Future<T> Function() task) async {
    while (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _active++;
    try {
      return await task();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) {
        _waiters.removeFirst().complete();
      }
    }
  }

  Future<File?> _generate(String sourcePath, File cacheFile, AppConfig config) async {
    await cacheDir.create(recursive: true);
    final String ffmpeg;
    try {
      ffmpeg = FfmpegLocator.resolve(config).ffmpeg;
    } catch (_) {
      return null;
    }

    final temp = File(
      p.join(cacheDir.path, '.tmp_${DateTime.now().microsecondsSinceEpoch}_${_shortHash(sourcePath)}.jpg'),
    );
    const filter =
        'scale=320:180:force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos,'
        'pad=320:180:(ow-iw)/2:(oh-ih)/2:color=0x12151D';

    Future<bool> attempt(String seek) async {
      try {
        final result = await Process.run(
          ffmpeg,
          [
            '-hide_banner',
            '-loglevel',
            'error',
            '-nostdin',
            '-y',
            '-ss',
            seek,
            '-i',
            sourcePath,
            '-frames:v',
            '1',
            '-vf',
            filter,
            '-q:v',
            '5',
            temp.path,
          ],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        return result.exitCode == 0 && await temp.exists() && await temp.length() > 100;
      } catch (_) {
        return false;
      }
    }

    Future<void> cleanTemp() async {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    }

    try {
      var ok = await attempt('1');
      if (!ok) {
        await cleanTemp();
        ok = await attempt('0');
      }
      if (!ok) {
        await cleanTemp();
        return null;
      }
      try {
        if (await cacheFile.exists()) await cacheFile.delete();
      } catch (_) {}
      return await temp.rename(cacheFile.path);
    } catch (_) {
      await cleanTemp();
      return null;
    }
  }

  String _cacheKey(String path, int sizeBytes, DateTime modified) {
    return 't_${_shortHash('$path|$sizeBytes|${modified.millisecondsSinceEpoch}')}';
  }
}

String _shortHash(String input) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(input)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
