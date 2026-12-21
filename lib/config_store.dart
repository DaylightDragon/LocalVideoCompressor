import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';
import 'file_activity.dart';
import 'l10n.dart';

/// Runtime directories supplied by platform bootstrap (Android uses
/// path_provider because environment variables are unavailable there).
class AppRuntimePaths {
  AppRuntimePaths._();

  static Directory? supportDir;
  static Directory? tempDir;
  static Directory? externalFilesDir;

  /// Shared internal storage root on Android (`/storage/emulated/0`).
  static String androidSharedRoot = '/storage/emulated/0';

  static String get tempPath => tempDir?.path ?? Directory.systemTemp.path;
}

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
    if (Platform.isAndroid) {
      final base = AppRuntimePaths.supportDir ??
          Directory(p.join(Directory.systemTemp.path, 'VideoCompressor'));
      dir = Directory(p.normalize(p.absolute(base.path)));
    } else if (override != null && override.isNotEmpty) {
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

    var migrated = oldConfig.readAsStringSync();
    try {
      final decoded = jsonDecode(migrated);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        var changed = false;

        // Old default limits 8 MB and the mistaken 50 MB become the real
        // unboosted Discord default (20 MB); deliberate values are kept.
        final target = map['targetMB'];
        final value = target is num ? target.toDouble() : double.tryParse('$target');
        if (value != null && ((value - 8.0).abs() < 0.001 || (value - 50.0).abs() < 0.001)) {
          map['targetMB'] = kDefaultTargetMB;
          changed = true;
        }

        // The single sourceFolder of the old version becomes the last opened
        // folder so the browser starts there; favourites start empty (the user
        // adds folders explicitly with "+").
        if (!map.containsKey('favoriteFolders')) {
          map['favoriteFolders'] = <String>[];
          changed = true;
        }
        if (!map.containsKey('lastOpenedFolder')) {
          final legacySource = map['sourceFolder'];
          map['lastOpenedFolder'] =
              legacySource is String ? legacySource.trim() : '';
          changed = true;
        }
        if (map.containsKey('sourceFolder')) {
          map.remove('sourceFolder');
          changed = true;
        }
        if (changed) {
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
    final defaultOutput = defaultOutputFolder();

    AppConfig defaults() => AppConfig(
          outputFolder: defaultOutput,
          favoriteFolders: defaultFavoriteFolders(),
          mobileDefaultVolumeMigrated: Platform.isAndroid,
        );

    try {
      if (!paths.configFile.existsSync()) {
        final cfg = defaults()..normalize();
        _ensureFolders(cfg);
        save(cfg);
        return ConfigLoadResult(cfg, true, null);
      }

      final raw = paths.configFile.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw FormatException(S.configRootMustBeObject);
      }
      final map = Map<String, dynamic>.from(decoded);
      final cfg = AppConfig.fromJson(map, defaultOutput: defaultOutput);
      _ensureFolders(cfg);
      // Persist the new schema immediately when an old config was upgraded in
      // place (legacy sourceFolder or missing favourites/lastOpenedFolder).
      var needsRewrite = map.containsKey('sourceFolder') ||
          !map.containsKey('favoriteFolders') ||
          !map.containsKey('lastOpenedFolder');
      // Android 1.9.x used the desktop 10% preview volume default. Upgrade
      // untouched configs once to the phone-friendly 50% default (custom
      // values are preserved).
      if (Platform.isAndroid && !cfg.mobileDefaultVolumeMigrated) {
        if ((cfg.previewVolume - kDefaultPreviewVolume).abs() < 0.001) {
          cfg.previewVolume = defaultPreviewVolume();
        }
        cfg.mobileDefaultVolumeMigrated = true;
        needsRewrite = true;
      }
      if (needsRewrite) {
        try {
          save(cfg);
        } catch (_) {}
      }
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
        _ensureFolders(cfg);
        save(cfg);
      } catch (_) {}
      final warning = S.configUnreadableWarning(
        backupPath == null ? null : p.basename(backupPath),
      );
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

  void _ensureFolders(AppConfig cfg) {
    if (cfg.outputFolder.trim().isEmpty) cfg.outputFolder = defaultOutputFolder();
    try {
      Directory(cfg.outputFolder).createSync(recursive: true);
    } catch (_) {
      // The controller reports output folder problems when compressing.
    }
    // No inbox is created and no folder is baked in: on first launch the
    // browser starts from the fallback chain (Videos → home → root/first
    // drive) and remembers the last successfully opened folder.
  }
}

/// Default pinned folders on Android (the file browser is gated behind
/// storage access, and these are the most common camera/download locations).
List<String> defaultFavoriteFolders() {
  if (!Platform.isAndroid) return const [];
  final root = AppRuntimePaths.androidSharedRoot;
  return [
    p.join(root, 'DCIM', 'Camera'),
    p.join(root, 'Download'),
  ];
}

/// Default results folder (never mixed with originals).
String defaultOutputFolder() {
  if (Platform.isAndroid) {
    return p.join(AppRuntimePaths.androidSharedRoot, 'Pictures', 'VideoCompressor');
  }
  return p.join(_defaultVideosDir(), 'VideoCompressor', 'outbox');
}

/// Platform "Videos" folder (XDG Videos on Linux, ~/Movies on macOS).
/// Also used as the first fallback if the last opened folder is unavailable.
String defaultVideosFolder() {
  if (Platform.isAndroid) return AppRuntimePaths.androidSharedRoot;
  return _defaultVideosDir();
}

/// User home folder, used as the next fallback after the Videos folder.
String homeFolder() => _homeDir();

/// Folder the browser should open on startup / hotkey reset:
/// last opened folder → Videos → home → root (Unix) or first existing drive
/// (Windows). Only directories that exist are chosen; the final fallback is
/// always returned even if it could not be probed.
String resolveInitialFolder(
  AppConfig config, {
  String? home,
  String? videosDir,
  List<String>? drives,
}) {
  bool usable(String? path) {
    if (path == null || path.trim().isEmpty) return false;
    try {
      return Directory(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  String normalized(String path) {
    try {
      return p.normalize(p.absolute(path));
    } catch (_) {
      return path;
    }
  }

  final last = config.lastOpenedFolder.trim();
  if (usable(last)) return normalized(last);

  final videos = videosDir ?? _defaultVideosDir();
  if (usable(videos)) return normalized(videos);

  final homeDir = home ?? _homeDir();
  if (usable(homeDir)) return normalized(homeDir);

  if (!Platform.isWindows) return '/';

  List<String> available;
  if (drives != null) {
    available = drives;
  } else {
    try {
      available = FileActivity.driveRoots();
    } catch (_) {
      available = const [];
    }
  }
  for (final drive in available) {
    if (usable(drive)) return normalized(drive);
  }
  return available.isNotEmpty ? normalized(available.first) : 'C:\\';
}

String _homeDir() {
  if (Platform.isAndroid) return AppRuntimePaths.androidSharedRoot;
  final env = Platform.environment;
  if (Platform.isWindows) {
    return env['USERPROFILE'] ?? env['HOME'] ?? Directory.current.path;
  }
  return env['HOME'] ?? env['USERPROFILE'] ?? Directory.current.path;
}

String _defaultVideosDir() {
  if (Platform.isAndroid) return AppRuntimePaths.androidSharedRoot;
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
