import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class AndroidYtDlpResult {
  const AndroidYtDlpResult(this.exitCode, this.stdout, this.stderr);
  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Thin bridge to MainActivity on Android: bundled FFmpeg paths, system file
/// picker, storage access, clipboard file URI, MediaStore export, share sheet
/// and the in-process yt-dlp engine.
class AndroidNative {
  AndroidNative._();

  static const MethodChannel _channel = MethodChannel('videocompressor/native');
  static String? _nativeLibraryDir;
  static bool isEmulator = false;
  static Future<void>? _ytDlpInitFuture;
  static final Map<String, void Function(String line)> _ytLineListeners = {};
  static final Map<String, void Function(double progress, int eta, String line)>
      _ytProgressListeners = {};
  static bool _handlerInstalled = false;

  static String? get nativeLibraryDir => _nativeLibraryDir;

  static Future<String?> init() async {
    if (!Platform.isAndroid) return null;
    if (!_handlerInstalled) {
      _handlerInstalled = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'ytdlpEvent') {
          final args = call.arguments;
          if (args is Map) {
            final taskId = '${args['taskId'] ?? ''}';
            final line = '${args['line'] ?? ''}';
            final progress = (args['progress'] as num?)?.toDouble() ?? -1;
            final eta = (args['eta'] as num?)?.toInt() ?? -1;
            _ytLineListeners[taskId]?.call(line);
            _ytProgressListeners[taskId]?.call(progress, eta, line);
          }
        }
        return null;
      });
    }
    try {
      final dir = await _channel.invokeMethod<String>('getNativeLibraryDir');
      _nativeLibraryDir = dir;
      try {
        isEmulator = await _channel.invokeMethod<bool>('isEmulator') ?? false;
      } catch (_) {
        isEmulator = false;
      }
      return dir;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> hasAllFilesAccess() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the system "All files access" screen (or the legacy runtime
  /// permission dialog) and resolves once the user returns.
  static Future<bool> requestAllFilesAccess() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('requestAllFilesAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> pickVideo() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('pickVideo');
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return null;
      rethrow;
    }
  }

  static Future<bool> copyFileToClipboard(String path, {String? name}) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('copyFileToClipboard', {
        'path': path,
        if (name != null) 'name': name,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> saveVideoToPictures(String path, String name) async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('saveVideoToPictures', {
        'path': path,
        'name': name,
      });
    } on PlatformException catch (error) {
      throw StateError(error.message ?? error.code);
    }
  }

  static Future<bool> shareFile(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('shareFile', {'path': path});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openFile(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openFile', {'path': path});
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Initializes youtubedl-android (Python + FFmpeg + yt-dlp update).
  static Future<void> initYtDlp() {
    if (!Platform.isAndroid) return Future.value();
    final existing = _ytDlpInitFuture;
    if (existing != null) return existing;
    final future = _doInitYtDlp();
    _ytDlpInitFuture = future;
    future.catchError((_) {
      if (identical(_ytDlpInitFuture, future)) _ytDlpInitFuture = null;
      return;
    });
    return future;
  }

  static Future<void> _doInitYtDlp() async {
    await _channel.invokeMethod<Map<Object?, Object?>>('ytdlpInit')
        .timeout(const Duration(seconds: 90));
  }

  static Future<AndroidYtDlpResult> ytDlpExecute(
    List<String> args, {
    String? taskId,
    void Function(String line)? onLine,
  }) async {
    if (!Platform.isAndroid) {
      return const AndroidYtDlpResult(-1, '', 'not Android');
    }
    if (taskId != null && onLine != null) _ytLineListeners[taskId] = onLine;
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>('ytdlpExecute', {
        'args': args,
        if (taskId != null) 'taskId': taskId,
      });
      final exitCode = (map?['exitCode'] as num?)?.toInt() ?? -1;
      return AndroidYtDlpResult(
        exitCode,
        '${map?['stdout'] ?? ''}',
        '${map?['stderr'] ?? ''}',
      );
    } on PlatformException catch (error) {
      return AndroidYtDlpResult(-1, '', error.message ?? error.code);
    } catch (error) {
      return AndroidYtDlpResult(-1, '', '$error');
    } finally {
      if (taskId != null) {
        _ytLineListeners.remove(taskId);
        _ytProgressListeners.remove(taskId);
      }
    }
  }

  static Future<bool> ytDlpCancel(String taskId) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('ytdlpCancel', {'taskId': taskId}) ?? false;
    } catch (_) {
      return false;
    }
  }
}
