import 'package:flutter/services.dart';

/// Minimal desktop file-clipboard API.
///
/// Forked from pasteboard 0.5.0 because its Windows implementation forgot to
/// call EmptyClipboard() before SetClipboardData(CF_HDROP, ...), so copying a
/// file silently failed whenever the clipboard was not empty.
class Pasteboard {
  static const MethodChannel _channel = MethodChannel('pasteboard');

  /// Put file paths on the system clipboard as a file list (CF_HDROP on
  /// Windows, file URLs on macOS, URI list on Linux).
  static Future<bool> writeFiles(List<String> files) async {
    if (files.isEmpty) {
      return false;
    }
    final result = await _channel.invokeMethod<bool>('writeFiles', files);
    return result ?? true;
  }

  /// Read file paths currently present on the system clipboard.
  static Future<List<String>> files() async {
    final result = await _channel.invokeMethod<List<Object?>>('files');
    return result?.whereType<String>().toList(growable: false) ?? const [];
  }
}
