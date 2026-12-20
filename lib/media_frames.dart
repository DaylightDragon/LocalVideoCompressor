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
  final LinkedHashMap<String, Uint8List> _previewCache = LinkedHashMap();
  final LinkedHashMap<String, Uint8List> _thumbCache = LinkedHashMap();
  final List<_FrameTask> _queue = [];

  int _active = 0;
  static const int _maxConcurrent = 3;
  static const int _maxCacheEntries = 180;
  static const int _maxThumbCacheEntries = 600;

  LinkedHashMap<String, Uint8List> _cacheFor(int maxWidth) =>
      maxWidth <= 320 ? _thumbCache : _previewCache;

  int _cacheLimitFor(int maxWidth) =>
      maxWidth <= 320 ? _maxThumbCacheEntries : _maxCacheEntries;

  String _keyFor(String path, double seconds, int maxWidth) {
    final safeTime = seconds < 0 ? 0.0 : seconds;
    return '$path|${safeTime.toStringAsFixed(3)}|$maxWidth';
  }

  /// Already extracted frame, if it is still cached. Lets timeline tiles show
  /// a frame immediately when the zoom grid changes, without a placeholder
  /// flicker or a fresh FFmpeg process.
  Uint8List? peek({
    required String path,
    required double seconds,
    required int maxWidth,
  }) {
    final key = _keyFor(path, seconds, maxWidth);
    final cache = _cacheFor(maxWidth);
    final cached = cache.remove(key);
    if (cached == null) return null;
    cache[key] = cached;
    return cached;
  }

  /// A cached thumbnail for [path] closest in time to [seconds], used as a
  /// temporary stand-in while the exact tile frame is being extracted during
  /// zoom/pan. Keeps the filmstrip visually continuous instead of flashing
  /// empty placeholders on every grid change.
  Uint8List? peekNearest({
    required String path,
    required double seconds,
    required int maxWidth,
  }) {
    final cache = _cacheFor(maxWidth);
    Uint8List? best;
    var bestDelta = double.infinity;
    for (final entry in cache.entries) {
      final key = entry.key;
      final widthSep = key.lastIndexOf('|');
      if (widthSep <= 0 || key.substring(widthSep + 1) != '$maxWidth') continue;
      final timeSep = key.lastIndexOf('|', widthSep - 1);
      if (timeSep <= 0 || key.substring(0, timeSep) != path) continue;
      final time = double.tryParse(key.substring(timeSep + 1, widthSep));
      if (time == null) continue;
      final delta = (time - seconds).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = entry.value;
      }
    }
    return best;
  }

  Future<Uint8List?> frame({
    required String ffmpeg,
    required String path,
    required double seconds,
    required int maxWidth,
    bool priority = false,
  }) {
    final safeTime = seconds < 0 ? 0.0 : seconds;
    final key = _keyFor(path, safeTime, maxWidth);
    final cache = _cacheFor(maxWidth);
    final cached = cache.remove(key);
    if (cached != null) {
      cache[key] = cached;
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
          final cache = _cacheFor(task.maxWidth);
          cache[task.cacheKey] = bytes;
          final limit = _cacheLimitFor(task.maxWidth);
          while (cache.length > limit) {
            cache.remove(cache.keys.first);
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
