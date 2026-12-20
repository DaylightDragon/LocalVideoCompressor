import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../logger.dart';
import '../platform/android_native.dart';

/// OS integration that does not need a plugin: opening folders, revealing the
/// result, launching Discord via its URI scheme.
class SystemActions {
  SystemActions({Clip8Log? log}) : _log = log;

  final Clip8Log? _log;

  Future<void> openFolder(String folder) async {
    await Directory(folder).create(recursive: true);
    if (Platform.isAndroid) return;
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [folder.replaceAll('/', '\\')], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.run('open', [folder]);
    } else {
      await Process.run('xdg-open', [folder]);
    }
  }

  Future<void> revealFile(String filePath) async {
    if (!await File(filePath).exists()) {
      await openFolder(p.dirname(filePath));
      return;
    }
    if (Platform.isAndroid) {
      await AndroidNative.shareFile(filePath);
      return;
    }
    if (Platform.isWindows) {
      // Keep `/select,` and the path as two separate arguments. Passing them
      // as one `/select,<path>` argument makes Dart quote the whole token when
      // the path contains spaces, and Explorer then opens Documents instead
      // of the target folder.
      await Process.start(
        'explorer.exe',
        ['/select,', filePath.replaceAll('/', '\\')],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', filePath]);
    } else {
      await Process.run('xdg-open', [p.dirname(filePath)]);
    }
  }

  /// Opens any file with the OS-default application (for videos — the system
  /// media player). Never blocks the UI; the player runs as its own process.
  Future<void> openFile(String filePath) async {
    if (Platform.isAndroid) {
      await AndroidNative.openFile(filePath);
      return;
    }
    if (Platform.isWindows) {
      await Process.start(
        'explorer.exe',
        [filePath.replaceAll('/', '\\')],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isMacOS) {
      await Process.start('open', [filePath], mode: ProcessStartMode.detached);
    } else {
      await Process.start('xdg-open', [filePath], mode: ProcessStartMode.detached);
    }
  }

  /// Opens an http(s) URL in the system browser (FFmpeg download page etc.).
  Future<void> openUrl(String url) async {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (error) {
      _log?.error('launchUrl($url) failed', error);
    }
    if (Platform.isAndroid) return;
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [url], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      await Process.run('open', [url]);
    } else {
      await Process.run('xdg-open', [url]);
    }
  }

  /// Opens the Discord desktop app on the private messages page.
  Future<bool> openDiscord() async {
    const uri = 'discord://-/channels/@me';
    try {
      final ok = await launchUrl(Uri.parse(uri), mode: LaunchMode.externalApplication);
      if (ok) return true;
    } catch (error) {
      _log?.error('launchUrl(discord) failed', error);
    }
    if (Platform.isAndroid) return false;
    // Fallback for setups where url_launcher does not dispatch custom schemes.
    try {
      if (Platform.isWindows) {
        await Process.start('explorer.exe', [uri], mode: ProcessStartMode.detached);
        return true;
      }
      final result = await Process.run(Platform.isMacOS ? 'open' : 'xdg-open', [uri]);
      return result.exitCode == 0;
    } catch (error) {
      _log?.error('Discord fallback launch failed', error);
      return false;
    }
  }
}
