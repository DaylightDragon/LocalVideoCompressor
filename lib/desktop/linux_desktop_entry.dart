import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';

const String kLinuxDisplayName = 'Video Compressor';
const String kLinuxDesktopId = 'dev.videocompressor.app';
const String kLegacyLinuxDesktopId = 'VideoCompressor';

/// Quotes an executable path for the `Exec=` key of a freedesktop .desktop
/// file (double quotes; escape backslash, quote, backtick and dollar).
String desktopExecQuote(String executable) {
  final escaped = executable
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('`', r'\`')
      .replaceAll(r'$', r'\$');
  return '"$escaped"';
}

/// Desktop entry installed in ~/.local/share/applications so desktop
/// environments, the GlobalShortcuts portal and notification settings show
/// the friendly name "Video Compressor" instead of the D-Bus application id.
String buildLinuxDesktopEntry({
  required String executable,
  String? iconPath,
  String name = kLinuxDisplayName,
  String desktopId = kLinuxDesktopId,
}) {
  final buffer = StringBuffer()
    ..writeln('[Desktop Entry]')
    ..writeln('Type=Application')
    ..writeln('Name=$name')
    ..writeln('Comment=Quick local video compression for Discord')
    ..writeln('Exec=${desktopExecQuote(executable)}');
  if (iconPath != null && iconPath.isNotEmpty) {
    buffer.writeln('Icon=$iconPath');
  }
  buffer
    ..writeln('Terminal=false')
    ..writeln('StartupNotify=false')
    ..writeln('StartupWMClass=$desktopId')
    ..writeln('Categories=Utility;AudioVideo;');
  return buffer.toString();
}

bool _isOurDesktopEntry(String text) {
  final lower = text.toLowerCase();
  return lower.contains('videocompressor') || lower.contains('video compressor');
}

/// Ensures the app's .desktop file exists and carries the friendly display
/// name. KDE looks up notifications/Wayland app ids by the desktop file name,
/// so the file must be `dev.videocompressor.app.desktop` to match the Gtk
/// application id. A legacy `VideoCompressor.desktop` pointing at our
/// executable is migrated (removed) so it cannot shadow the new entry.
void ensureLinuxDesktopEntry({Clip8Log? log}) {
  if (!Platform.isLinux || Platform.isAndroid) return;
  try {
    final env = Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    final dataHome = env['XDG_DATA_HOME']?.trim();
    final base = (dataHome != null && dataHome.isNotEmpty)
        ? dataHome
        : p.join(home, '.local', 'share');
    final dir = Directory(p.join(base, 'applications'));
    final executable = Platform.resolvedExecutable;
    final icon = p.join(p.dirname(executable), 'data', 'flutter_assets', 'assets', 'icons', 'app_icon.png');
    final iconPath = File(icon).existsSync() ? icon : 'videocompressor';

    final legacy = File(p.join(dir.path, '$kLegacyLinuxDesktopId.desktop'));
    if (legacy.existsSync() && _isOurDesktopEntry(legacy.readAsStringSync())) {
      try {
        legacy.deleteSync();
        log?.info('removed legacy desktop entry: ${legacy.path}');
      } catch (_) {}
    }

    final target = File(p.join(dir.path, '$kLinuxDesktopId.desktop'));
    final content = buildLinuxDesktopEntry(
      executable: executable,
      iconPath: iconPath,
    );
    final existing = target.existsSync() ? target.readAsStringSync() : null;
    if (existing == content) return;
    dir.createSync(recursive: true);
    target.writeAsStringSync(content, flush: true);
    log?.info('desktop entry updated: ${target.path}');
  } catch (error) {
    log?.error('desktop entry update failed', error);
  }
}
