import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'logger.dart';

/// Extracts single JPEG frames from a local video with FFmpeg for the edit
/// preview and timeline thumbnails. Results are cached in memory (LRU) and
/// requests are queued (interactive preview requests can jump the queue).
class FrameService {
  FrameService({Clip8Log? log}) : _log = log;

  final Clip8Log? _log;
  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  final List<_FrameTask> _queue = [];

  int _active = 0;
  static const int _maxConcurrent = 3;
  static const int _maxCacheEntries = 180;

  Future<Uint8List?> frame({
    required String ffmpeg,
    required String path,
    required double seconds,
    required int maxWidth,
    bool priority = false,
  }) {
    final safeTime = seconds < 0 ? 0.0 : seconds;
    final key = '$path|${safeTime.toStringAsFixed(3)}|$maxWidth';
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return Future.value(cached);
    }
    final completer = Completer<Uint8List?>();
    final task = _FrameTask(
      ffmpeg: ffmpeg,
      path: path,
      seconds: safeTime,
      maxWidth: maxWidth,
      cacheKey: key,
      priority: priority,
      completer: completer,
    );
    if (priority && _queue.isNotEmpty) {
      _queue.insert(0, task);
    } else {
      _queue.add(task);
    }
    _pump();
    return completer.future;
  }

  void _pump() {
    while (_active < _maxConcurrent && _queue.isNotEmpty) {
      final task = _queue.removeAt(0);
      _active++;
      unawaited(_run(task));
    }
  }

  Future<void> _run(_FrameTask task) async {
    Uint8List? bytes;
    try {
      final result = await Process.run(
        task.ffmpeg,
        [
          '-hide_banner',
          '-loglevel',
          'error',
          '-nostdin',
          '-ss',
          task.seconds.toStringAsFixed(3),
          '-i',
          task.path,
          '-frames:v',
          '1',
          '-vf',
          'scale=${task.maxWidth}:-2:flags=lanczos',
          '-q:v',
          '4',
          '-f',
          'image2pipe',
          '-vcodec',
          'mjpeg',
          '-',
        ],
        stdoutEncoding: null,
        stderrEncoding: const SystemEncoding(),
      );
      if (result.exitCode == 0 && result.stdout is List<int>) {
        final data = result.stdout as List<int>;
        if (data.isNotEmpty) {
          bytes = Uint8List.fromList(data);
          _cache[task.cacheKey] = bytes;
          while (_cache.length > _maxCacheEntries) {
            _cache.remove(_cache.keys.first);
          }
        }
      }
    } catch (error) {
      _log?.error('frame extraction failed (${task.seconds.toStringAsFixed(2)}s)', error);
    } finally {
      _active--;
      if (!task.completer.isCompleted) task.completer.complete(bytes);
      _pump();
    }
  }
}

class _FrameTask {
  _FrameTask({
    required this.ffmpeg,
    required this.path,
    required this.seconds,
    required this.maxWidth,
    required this.cacheKey,
    required this.priority,
    required this.completer,
  });

  final String ffmpeg;
  final String path;
  final double seconds;
  final int maxWidth;
  final String cacheKey;
  final bool priority;
  final Completer<Uint8List?> completer;
}
