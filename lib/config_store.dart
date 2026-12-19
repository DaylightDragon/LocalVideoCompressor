import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';

class AppPaths {
  AppPaths._(this.configDir, this.configFile, this.logFile);

  final Directory configDir;
  final File configFile;
  final File logFile;

  /// Explicit directory, useful for tests and for a portable config location.
  factory AppPaths.inDir(Directory dir) => AppPaths._(
        dir,
        File(p.join(dir.path, 'config.json')),
        File(p.join(dir.path, 'videocompressor.log')),
      );

  factory AppPaths.resolve() {
    final env = Platform.environment;
    String? override = env['VIDEOCOMPRESSOR_CONFIG_DIR']?.trim();
    if (override == null || override.isEmpty) {
      override = env['CLIP8_CONFIG_DIR']?.trim();
    }

    final Directory dir;
    Directory? legacyDir;
    if (override != null && override.isNotEmpty) {
      dir = Directory(p.normalize(p.absolute(override)));
    } else if (Platform.isWindows) {
      final appData = env['APPDATA'];
      final base = appData ?? p.join(_homeDir(), 'AppData', 'Roaming');
      dir = Directory(p.join(base, 'VideoCompressor'));
      legacyDir = Directory(p.join(base, 'Clip8'));
    } else if (Platform.isMacOS) {
      final support = p.join(_homeDir(), 'Library', 'Application Support');
      dir = Directory(p.join(support, 'VideoCompressor'));
      legacyDir = Directory(p.join(support, 'Clip8'));
    } else {
      final xdgConfig = env['XDG_CONFIG_HOME'];
      final base = (xdgConfig != null && xdgConfig.trim().isNotEmpty)
          ? xdgConfig
          : p.join(_homeDir(), '.config');
      dir = Directory(p.join(base, 'videocompressor'));
      legacyDir = Directory(p.join(base, 'clip8'));
    }

    if (legacyDir != null) {
      migrateLegacyConfigFolder(dir, legacyDir);
    }

    return AppPaths._(
      dir,
      File(p.join(dir.path, 'config.json')),
      File(p.join(dir.path, 'videocompressor.log')),
    );
  }
}

/// One-time, non-destructive migration from the old app-data folder (Clip8 →
/// VideoCompressor). Copies config.json and cached thumbnails when the new
/// folder has no config yet; the old folder is left untouched as a backup.
void migrateLegacyConfigFolder(Directory current, Directory legacy) {
  try {
    final newConfig = File(p.join(current.path, 'config.json'));
    final oldConfig = File(p.join(legacy.path, 'config.json'));
    if (newConfig.existsSync() || !oldConfig.existsSync()) return;
    current.createSync(recursive: true);

    // One-time adjustment while moving from Clip8 to VideoCompressor:
    // the old default was 8 MB, and the mistaken Discord cap used during the
    // prototype was 50 MB; both become the real unboosted default (20 MB).
    // Deliberate values (10, 12, 25, 100, custom...) are kept, as is maxHeight.
    var migrated = oldConfig.readAsStringSync();
    try {
      final decoded = jsonDecode(migrated);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        final target = map['targetMB'];
        final value = target is num ? target.toDouble() : double.tryParse('$target');
        if (value != null && ((value - 8.0).abs() < 0.001 || (value - 50.0).abs() < 0.001)) {
          map['targetMB'] = kDefaultTargetMB;
          migrated = '${const JsonEncoder.withIndent('  ').convert(map)}\n';
        }
      }
    } catch (_) {
      // Keep the raw config; ConfigStore will validate it.
    }
    newConfig.writeAsStringSync(migrated, flush: true);

    final oldThumbs = Directory(p.join(legacy.path, 'thumbnails'));
    if (oldThumbs.existsSync()) {
      final newThumbs = Directory(p.join(current.path, 'thumbnails'));
      newThumbs.createSync(recursive: true);
      for (final entity in oldThumbs.listSync(recursive: false)) {
        if (entity is File) {
          try {
            entity.copySync(p.join(newThumbs.path, p.basename(entity.path)));
          } catch (_) {}
        }
      }
    }
  } catch (_) {
    // If migration fails, ConfigStore simply creates fresh defaults.
  }
}

class ConfigLoadResult {
  const ConfigLoadResult(this.config, this.created, this.warning);
  final AppConfig config;
  final bool created;
  final String? warning;
}

class ConfigStore {
  ConfigStore(this.paths);

  final AppPaths paths;

  ConfigLoadResult loadOrCreate() {
    final defaultSource = defaultSourceFolder();
    final defaultOutput = defaultOutputFolder();

    AppConfig defaults() => AppConfig(sourceFolder: defaultSource, outputFolder: defaultOutput);

    try {
      if (!paths.configFile.existsSync()) {
        final cfg = defaults()..normalize();
        _ensureFolders(cfg, defaultSource: defaultSource);
        save(cfg);
        return ConfigLoadResult(cfg, true, null);
      }

      final raw = paths.configFile.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('Корень config.json должен быть объектом');
      }
      final cfg = AppConfig.fromJson(
        Map<String, dynamic>.from(decoded),
        defaultSource: defaultSource,
        defaultOutput: defaultOutput,
      );
      _ensureFolders(cfg, defaultSource: defaultSource);
      return ConfigLoadResult(cfg, false, null);
    } catch (error) {
      // Keep the broken file around instead of silently losing user settings.
      String? backupPath;
      try {
        if (paths.configFile.existsSync()) {
          backupPath = '${paths.configFile.path}.broken-${DateTime.now().millisecondsSinceEpoch}';
          paths.configFile.renameSync(backupPath);
        }
      } catch (_) {}
      final cfg = defaults()..normalize();
      try {
        _ensureFolders(cfg, defaultSource: defaultSource);
        save(cfg);
      } catch (_) {}
      final warning = 'config.json не прочитан — использую настройки по умолчанию.'
          '${backupPath != null ? ' Старый файл сохранён как ${p.basename(backupPath)}.' : ''}';
      return ConfigLoadResult(cfg, true, '$warning ($error)');
    }
  }

  void save(AppConfig config) {
    if (!paths.configDir.existsSync()) {
      paths.configDir.createSync(recursive: true);
    }
    final pretty = const JsonEncoder.withIndent('  ').convert(config.toJson());
    final tmp = File('${paths.configFile.path}.tmp');
    tmp.writeAsStringSync('$pretty\n', flush: true);
    if (paths.configFile.existsSync()) {
      paths.configFile.deleteSync();
    }
    tmp.renameSync(paths.configFile.path);
  }

  void _ensureFolders(AppConfig cfg, {required String defaultSource}) {
    if (cfg.outputFolder.trim().isEmpty) cfg.outputFolder = defaultOutputFolder();
    try {
      Directory(cfg.outputFolder).createSync(recursive: true);
    } catch (_) {
      // The controller reports output folder problems when compressing.
    }
    // Auto-create only our own default inbox; never create paths the user
    // explicitly configured (for example a disconnected external drive).
    if (cfg.sourceFolder == defaultSource &&
        defaultSource.contains('${p.separator}VideoCompressor${p.separator}')) {
      try {
        Directory(cfg.sourceFolder).createSync(recursive: true);
      } catch (_) {}
    }
  }
}

/// Default source folder for a fresh installation: a dedicated, neutral inbox
/// inside the platform's video folder. No machine-specific paths are baked in;
/// the user can point the app at any folder later via «Папка» (the choice is
/// persisted in config.json).
String defaultSourceFolder() => p.join(_defaultVideosDir(), 'VideoCompressor', 'inbox');

/// Default output folder. It is always separate from the source folder so
/// originals can never be overwritten.
String defaultOutputFolder() => p.join(_defaultVideosDir(), 'VideoCompressor', 'outbox');

String _homeDir() {
  final env = Platform.environment;
  if (Platform.isWindows) {
    return env['USERPROFILE'] ?? env['HOME'] ?? Directory.current.path;
  }
  return env['HOME'] ?? env['USERPROFILE'] ?? Directory.current.path;
}

String _defaultVideosDir() {
  if (Platform.isMacOS) return p.join(_homeDir(), 'Movies');
  if (Platform.isLinux) {
    final xdg = _readXdgVideosDir();
    if (xdg != null) return xdg;
  }
  return p.join(_homeDir(), 'Videos');
}

String? _readXdgVideosDir() {
  try {
    final env = Platform.environment;
    final configHome = env['XDG_CONFIG_HOME']?.trim();
    final file = File(p.join(
      configHome != null && configHome.isNotEmpty ? configHome : p.join(_homeDir(), '.config'),
      'user-dirs.dirs',
    ));
    if (!file.existsSync()) return null;
    final re = RegExp(r'^XDG_VIDEOS_DIR="?(.+?)"?$');
    for (final line in file.readAsLinesSync()) {
      final match = re.firstMatch(line.trim());
      if (match == null) continue;
      final raw = match.group(1)!.replaceAll(r'$HOME', _homeDir()).replaceAll(r'\"', '"');
      if (p.isAbsolute(raw)) return p.normalize(raw);
    }
  } catch (_) {}
  return null;
}
