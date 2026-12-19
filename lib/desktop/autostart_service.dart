import 'dart:io';

import 'package:path/path.dart' as p;

import '../logger.dart';

/// "Start with the OS" toggle implemented with each platform's native
/// autostart mechanism (Startup shortcut, LaunchAgent, XDG autostart).
class AutostartService {
  AutostartService({Clip8Log? log}) : _log = log;

  final Clip8Log? _log;

  Future<bool> isEnabled() async {
    try {
      await _migrateLegacyEntry();
      final path = await _entryPath();
      return path != null && File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  Future<bool> setEnabled(bool enabled) async {
    try {
      await _migrateLegacyEntry();
      if (Platform.isWindows) return _setWindows(enabled);
      if (Platform.isMacOS) return _setMac(enabled);
      return _setLinux(enabled);
    } catch (error) {
      _log?.error('autostart toggle failed', error);
      return false;
    }
  }

  Future<String?> _entryPath() async {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData == null) return null;
      return p.join(appData, 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup', 'VideoCompressor.lnk');
    }
    if (Platform.isMacOS) {
      return p.join(home, 'Library', 'LaunchAgents', 'dev.videocompressor.app.plist');
    }
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    final base = (xdg != null && xdg.trim().isNotEmpty) ? xdg : p.join(home, '.config');
    return p.join(base, 'autostart', 'videocompressor.desktop');
  }

  String? _legacyEntryPath() {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '';
    if (Platform.isWindows) {
      final appData = Platform.environment['APPDATA'];
      if (appData == null) return null;
      return p.join(appData, 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup', 'Clip8.lnk');
    }
    if (Platform.isMacOS) {
      return p.join(home, 'Library', 'LaunchAgents', 'dev.clip8.clip8.plist');
    }
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    final base = (xdg != null && xdg.trim().isNotEmpty) ? xdg : p.join(home, '.config');
    return p.join(base, 'autostart', 'clip8.desktop');
  }

  /// Moves an existing Clip8 autostart entry to VideoCompressor. On Windows a
  /// fresh shortcut is created because the old one pointed at Clip8.exe.
  Future<void> _migrateLegacyEntry() async {
    try {
      final entry = await _entryPath();
      final legacyPath = _legacyEntryPath();
      if (entry == null || legacyPath == null) return;
      final legacy = File(legacyPath);
      if (!legacy.existsSync()) return;
      final current = File(entry);
      if (Platform.isWindows) {
        if (!current.existsSync()) {
          await _setWindows(true);
        }
        try {
          legacy.deleteSync();
        } catch (_) {}
      } else if (!current.existsSync()) {
        current.parent.createSync(recursive: true);
        legacy.renameSync(entry);
      }
    } catch (_) {}
  }

  Future<bool> _setWindows(bool enabled) async {
    final entry = await _entryPath();
    if (entry == null) return false;
    final link = File(entry);
    if (!enabled) {
      if (link.existsSync()) link.deleteSync();
      return true;
    }
    link.parent.createSync(recursive: true);
    final exe = Platform.resolvedExecutable;
    const script = r'''
$ws = New-Object -ComObject WScript.Shell
$sc = $ws.CreateShortcut($env:VIDEOCOMPRESSOR_AUTOSTART_LNK)
$sc.TargetPath = $env:VIDEOCOMPRESSOR_AUTOSTART_TARGET
$sc.WorkingDirectory = $env:VIDEOCOMPRESSOR_AUTOSTART_WORKDIR
$sc.IconLocation = "$env:VIDEOCOMPRESSOR_AUTOSTART_TARGET,0"
$sc.Description = "VideoCompressor - quick local video compression for Discord"
$sc.Save()
''';
    final result = await Process.run(
      'powershell.exe',
      ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', script],
      environment: {
        'VIDEOCOMPRESSOR_AUTOSTART_LNK': entry,
        'VIDEOCOMPRESSOR_AUTOSTART_TARGET': exe,
        'VIDEOCOMPRESSOR_AUTOSTART_WORKDIR': p.dirname(exe),
      },
      runInShell: false,
    );
    if (result.exitCode != 0) {
      _log?.error('autostart powershell failed: ${result.stderr}');
      return false;
    }
    return link.existsSync();
  }

  Future<bool> _setLinux(bool enabled) async {
    final entry = await _entryPath();
    if (entry == null) return false;
    final file = File(entry);
    if (!enabled) {
      if (file.existsSync()) file.deleteSync();
      return true;
    }
    file.parent.createSync(recursive: true);
    final exe = Platform.resolvedExecutable.replaceAll('"', r'\"');
    file.writeAsStringSync(
      '[Desktop Entry]\n'
      'Type=Application\n'
      'Name=VideoCompressor\n'
      'Comment=Quick local video compression for Discord\n'
      'Exec="$exe"\n'
      'Terminal=false\n'
      'X-GNOME-Autostart-enabled=true\n',
      flush: true,
    );
    return file.existsSync();
  }

  Future<bool> _setMac(bool enabled) async {
    final entry = await _entryPath();
    if (entry == null) return false;
    final file = File(entry);
    final uidResult = await Process.run('id', ['-u']);
    final uid = '${uidResult.stdout}'.trim();
    if (!enabled) {
      if (file.existsSync()) {
        try {
          await Process.run('launchctl', ['bootout', 'gui/$uid', entry]);
        } catch (_) {}
        file.deleteSync();
      }
      return true;
    }
    file.parent.createSync(recursive: true);
    final exe = _xmlEscape(Platform.resolvedExecutable);
    file.writeAsStringSync(
      '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
      '<plist version="1.0">\n'
      '<dict>\n'
      '  <key>Label</key><string>dev.videocompressor.app</string>\n'
      '  <key>ProgramArguments</key>\n'
      '  <array><string>$exe</string></array>\n'
      '  <key>RunAtLoad</key><true/>\n'
      '</dict>\n'
      '</plist>\n',
      flush: true,
    );
    try {
      await Process.run('launchctl', ['bootstrap', 'gui/$uid', entry]);
    } catch (_) {
      // The agent still loads on next login even if bootstrap failed now.
    }
    return file.existsSync();
  }
}

String _xmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
