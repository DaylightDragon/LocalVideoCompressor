import 'dart:async';
import 'dart:io';

import 'package:pasteboard/pasteboard.dart';

import '../logger.dart';
import '../platform/android_native.dart';

/// Puts a file on the OS clipboard as a file list so Discord (and Explorer,
/// Finder, Nautilus, ...) treats Ctrl+V as attaching that file.
class ClipboardService {
  ClipboardService({Clip8Log? log}) : _log = log;

  final Clip8Log? _log;

  Future<bool> copyFile(String path, {String? debugLabel}) async {
    if (Platform.isAndroid) {
      final ok = await AndroidNative.copyFileToClipboard(path, name: _basename(path));
      if (ok) {
        _log?.info('clipboard: copied ${debugLabel ?? 'file'} (${_basename(path)})');
      } else {
        _log?.error('clipboard: failed to copy ${_basename(path)} on Android');
      }
      return ok;
    }
    Object? lastError;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final ok = await Pasteboard.writeFiles([path]);
        if (ok) {
          _log?.info('clipboard: copied ${debugLabel ?? 'file'} (${_basename(path)})');
          return true;
        }
        lastError = 'clipboard plugin returned false';
      } catch (error) {
        lastError = error;
      }
      await Future<void>.delayed(const Duration(milliseconds: 90));
    }
    _log?.error('clipboard: failed to copy ${_basename(path)}', lastError);
    return false;
  }
}

String _basename(String path) {
  final normalized = path.replaceAll('\\', '/');
  final index = normalized.lastIndexOf('/');
  return index < 0 ? normalized : normalized.substring(index + 1);
}
