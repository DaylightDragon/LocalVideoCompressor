import 'dart:convert';
import 'dart:io';

import 'package:clip8/config_store.dart';
import 'package:clip8/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('clip8_config_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('round-trips config JSON with favourites, last folder and defaults', () {
    final cfg = AppConfig.fromJson(
      {
        'outputFolder': r'C:\Users\Ivan\Videos\Clip8\outbox',
        'favoriteFolders': [r'E:\Capture\Renders', r'D:\Projects'],
        'lastOpenedFolder': r'D:\Projects',
        'targetMB': 20.0,
        'hotkey': 'Alt+Numpad7',
        'preset': 'medium',
        'audioKbps': 96,
        'previewVolume': 0.35,
      },
      defaultOutput: 'outbox',
    );
    expect(cfg.outputFolder, r'C:\Users\Ivan\Videos\Clip8\outbox');
    expect(cfg.favoriteFolders, [r'E:\Capture\Renders', r'D:\Projects']);
    expect(cfg.lastOpenedFolder, r'D:\Projects');
    expect(cfg.targetMB, 20);
    expect(cfg.hotkey, kDefaultHotkey);
    expect(cfg.preset, 'medium');
    expect(cfg.maxListedFiles, 40);
    expect(cfg.maxHeight, 720);
    expect(cfg.audioMode, AudioQualityMode.source);
    expect(cfg.previewVolume, 0.35);
    expect(cfg.ytDlpPath, 'yt-dlp');
    expect(cfg.youtubeCookiesFile, '');

    final encoded = jsonEncode(cfg.toJson());
    final decoded = AppConfig.fromJson(
      jsonDecode(encoded) as Map<String, dynamic>,
      defaultOutput: 'outbox',
    );
    expect(decoded.toJson(), cfg.toJson());
  });

  test('normalize fixes invalid values and de-duplicates favourites', () {
    final a = p.join(temp.path, 'One');
    final b = p.join(temp.path, 'Two');
    final cfg = AppConfig(
      outputFolder: 'out',
      favoriteFolders: ['  $a  ', '$a${p.separator}', b, '   ', a],
      lastOpenedFolder: '  $b  ',
      targetMB: -5,
      preset: 'not-a-preset',
      audioKbps: 1,
      maxListedFiles: 1,
      maxHeight: 50,
      hotkey: '  ',
      previewVolume: 5,
      ytDlpPath: '   ',
      youtubeCookiesFile: '  cookies.txt  ',
    )..normalize();
    expect(cfg.targetMB, 0.5);
    expect(cfg.previewVolume, 1.0);
    expect(cfg.ytDlpPath, 'yt-dlp');
    expect(cfg.youtubeCookiesFile, 'cookies.txt');
    expect(cfg.preset, kDefaultPreset);
    expect(cfg.audioKbps, 32);
    expect(cfg.maxListedFiles, 5);
    expect(cfg.maxHeight, 240);
    expect(cfg.hotkey, kDefaultHotkey);
    expect(cfg.favoriteFolders, [a, b]);
    expect(cfg.lastOpenedFolder, b);
  });

  test('per-directory browser sort persists, defaults to modified descending and filters invalid entries', () {
    const defaults = FolderSort.defaults();
    expect(defaults.column, BrowserSortColumn.modified);
    expect(defaults.descending, isTrue);
    expect(defaults.toggled(BrowserSortColumn.modified).descending, isFalse);
    expect(defaults.toggled(BrowserSortColumn.name).column, BrowserSortColumn.name);
    expect(defaults.toggled(BrowserSortColumn.name).descending, isFalse);
    expect(defaults.toggled(BrowserSortColumn.size).descending, isTrue);
    expect(FolderSort.tryParse('name:asc')?.column, BrowserSortColumn.name);
    expect(FolderSort.tryParse('size:desc')?.encoded, 'size:desc');
    expect(FolderSort.tryParse('bogus:desc'), isNull);
    expect(FolderSort.tryParse('name:sideways'), isNull);

    final folder = p.join(temp.path, 'Renders');
    final key = folderSortKey(folder);
    final cfg = AppConfig(
      outputFolder: temp.path,
      folderSorts: {
        '$folder${p.separator}': 'name:asc',
        kComputerSortKey: 'size:desc',
        'broken': 'nope',
      },
    )..normalize();
    expect(cfg.folderSorts[key], 'name:asc');
    expect(cfg.folderSorts[kComputerSortKey], 'size:desc');
    expect(cfg.folderSorts.containsKey('broken'), isFalse);

    final decoded = AppConfig.fromJson(
      jsonDecode(jsonEncode(cfg.toJson())) as Map<String, dynamic>,
      defaultOutput: temp.path,
    );
    expect(decoded.folderSorts, cfg.folderSorts);
  });

  test('ConfigStore creates, saves, reloads and backs up broken JSON', () {
    final dir = Directory(p.join(temp.path, 'cfg'))..createSync();
    final paths = AppPaths.inDir(dir);
    final store = ConfigStore(paths);
    final outbox = p.join(temp.path, 'outbox');
    Directory(outbox).createSync();

    // No file yet: defaults are created (20 MB, 720p, same-as-source audio,
    // Alt+Numpad7, no favourite folders, no remembered folder).
    final first = store.loadOrCreate();
    expect(first.created, isTrue);
    expect(File(paths.configFile.path).existsSync(), isTrue);
    expect(first.config.hotkey, kDefaultHotkey);
    expect(first.config.targetMB, 20);
    expect(first.config.maxHeight, kDefaultMaxHeight);
    expect(first.config.maxHeight, 720);
    expect(first.config.audioMode, AudioQualityMode.source);
    expect(first.config.previewVolume, kDefaultPreviewVolume);
    expect(first.config.previewVolume, 0.1);
    expect(first.config.targetMB, kDefaultTargetMB);
    expect(first.config.favoriteFolders, isEmpty);
    expect(first.config.lastOpenedFolder, isEmpty);

    final favoriteA = p.join(temp.path, 'FavA');
    final favoriteB = p.join(temp.path, 'FavB');
    first.config.targetMB = 10;
    first.config.maxHeight = 480;
    first.config.audioMode = AudioQualityMode.auto;
    first.config.favoriteFolders = [favoriteA, favoriteB];
    first.config.lastOpenedFolder = favoriteB;
    first.config.outputFolder = outbox;
    first.config.hotkey = 'Alt+Numpad7';
    first.config.previewVolume = 0.25;
    store.save(first.config);

    final second = store.loadOrCreate();
    expect(second.created, isFalse);
    expect(second.warning, isNull);
    expect(second.config.targetMB, 10);
    expect(second.config.maxHeight, 480);
    expect(second.config.audioMode, AudioQualityMode.auto);
    expect(second.config.previewVolume, 0.25);
    expect(second.config.favoriteFolders, [favoriteA, favoriteB]);
    expect(second.config.lastOpenedFolder, favoriteB);
    expect(second.config.outputFolder, outbox);

    // A custom size (not in the preset list) survives a save/load cycle too.
    second.config.targetMB = 49.5;
    store.save(second.config);
    expect(store.loadOrCreate().config.targetMB, 49.5);

    File(paths.configFile.path).writeAsStringSync('{ broken json');
    final third = store.loadOrCreate();
    expect(third.warning, isNotNull);
    expect(third.config.targetMB, 20);
    expect(third.config.favoriteFolders, isEmpty);
    final backups =
        dir.listSync().whereType<File>().where((f) => f.path.contains('.broken-')).toList();
    expect(backups, hasLength(1));
  });

  test('fresh default config is neutral: 20 MB, 720p, source audio, no favourites, no E:\\ hardcode', () {
    expect(kDefaultTargetMB, 20);
    expect(kDefaultMaxHeight, 720);
    expect(kDefaultAudioMode, AudioQualityMode.source);
    expect(kDefaultPreviewVolume, 0.1);
    expect(kTargetPresetsMB, containsAll(<double>[8, 10, 12, 20, 25, 50, 100]));
    final cfg = AppConfig(outputFolder: defaultOutputFolder());
    expect(cfg.targetMB, 20);
    expect(cfg.maxHeight, 720);
    expect(cfg.audioMode, AudioQualityMode.source);
    expect(cfg.previewVolume, 0.1);
    expect(cfg.ytDlpPath, 'yt-dlp');
    expect(cfg.youtubeCookiesFile, '');
    expect(cfg.favoriteFolders, isEmpty);
    expect(cfg.folderSorts, isEmpty);
    expect(cfg.lastOpenedFolder, isEmpty);
    expect(defaultOutputFolder(), contains('VideoCompressor'));
    expect(defaultOutputFolder(), endsWith('outbox'));
    expect(defaultVideosFolder(), isNot(contains(r'E:\Capture')));
    expect(homeFolder(), isNot(contains(r'E:\Capture')));
  });

  test('legacy Clip8 config migration maps 8/50 MB to 20 MB and keeps sourceFolder as last opened', () {
    final legacy = Directory(p.join(temp.path, 'legacy'))..createSync();
    final current = Directory(p.join(temp.path, 'current'));
    File(p.join(legacy.path, 'config.json')).writeAsStringSync(jsonEncode({
      'sourceFolder': r'E:\Capture\Renders',
      'outputFolder': r'C:\Videos\Clip8\outbox',
      'targetMB': 50.0,
      'maxHeight': 720,
      'hotkey': 'Alt+Numpad7',
    }));

    migrateLegacyConfigFolder(current, legacy);
    final migrated =
        jsonDecode(File(p.join(current.path, 'config.json')).readAsStringSync()) as Map<String, dynamic>;
    expect(migrated['targetMB'], 20.0);
    expect(migrated['maxHeight'], 720);
    expect(migrated.containsKey('sourceFolder'), isFalse);
    expect(migrated['favoriteFolders'], isEmpty);
    expect(migrated['lastOpenedFolder'], r'E:\Capture\Renders');
    expect(migrated['outputFolder'], r'C:\Videos\Clip8\outbox');
    expect(File(p.join(legacy.path, 'config.json')).existsSync(), isTrue);

    // A deliberate non-default target (e.g. 12 MB) is preserved by migration.
    final legacy2 = Directory(p.join(temp.path, 'legacy2'))..createSync();
    final current2 = Directory(p.join(temp.path, 'current2'));
    File(p.join(legacy2.path, 'config.json')).writeAsStringSync(jsonEncode({
      'sourceFolder': r'E:\Capture\Renders',
      'outputFolder': r'C:\Videos\Clip8\outbox',
      'targetMB': 12.0,
      'maxHeight': 1080,
    }));
    migrateLegacyConfigFolder(current2, legacy2);
    final migrated2 =
        jsonDecode(File(p.join(current2.path, 'config.json')).readAsStringSync()) as Map<String, dynamic>;
    expect(migrated2['targetMB'], 12.0);
  });

  test('ConfigStore upgrades an old sourceFolder config in place', () {
    final dir = Directory(p.join(temp.path, 'upgrade'))..createSync();
    final paths = AppPaths.inDir(dir);
    final legacySource = p.join(temp.path, 'Renders');
    final outbox = p.join(temp.path, 'outbox');
    File(paths.configFile.path).writeAsStringSync(jsonEncode({
      'sourceFolder': legacySource,
      'outputFolder': outbox,
      'targetMB': 12.0,
      'maxHeight': 720,
    }));

    final loaded = ConfigStore(paths).loadOrCreate();
    expect(loaded.created, isFalse);
    expect(loaded.config.targetMB, 12.0);
    expect(loaded.config.maxHeight, 720);
    expect(loaded.config.favoriteFolders, isEmpty);
    expect(loaded.config.lastOpenedFolder, legacySource);

    final rewritten =
        jsonDecode(File(paths.configFile.path).readAsStringSync()) as Map<String, dynamic>;
    expect(rewritten.containsKey('sourceFolder'), isFalse);
    expect(rewritten['favoriteFolders'], isEmpty);
    expect(rewritten['lastOpenedFolder'], legacySource);
  });

  test('resolveInitialFolder prefers the last opened folder, then an existing fallback', () {
    final recent = Directory(p.join(temp.path, 'Recent'))..createSync();
    final cfg = AppConfig(
      outputFolder: p.join(temp.path, 'outbox'),
      lastOpenedFolder: recent.path,
    );
    expect(resolveInitialFolder(cfg), p.normalize(p.absolute(recent.path)));

    final stale = p.join(temp.path, 'DoesNotExist');
    cfg.lastOpenedFolder = stale;
    final fallback = resolveInitialFolder(cfg);
    expect(fallback, isNot(p.normalize(p.absolute(stale))));
    expect(Directory(fallback).existsSync(), isTrue);
  });

  test('resolveInitialFolder follows Videos -> home -> root/first drive', () {
    final videos = Directory(p.join(temp.path, 'Videos'))..createSync();
    final home = Directory(p.join(temp.path, 'Home'))..createSync();
    final drive = p.join(temp.path, 'Drive');
    final missing = p.join(temp.path, 'Missing');
    final cfg = AppConfig(
      outputFolder: p.join(temp.path, 'outbox'),
      lastOpenedFolder: missing,
    );
    expect(
      resolveInitialFolder(cfg, home: home.path, videosDir: videos.path, drives: [drive]),
      p.normalize(p.absolute(videos.path)),
    );
    expect(
      resolveInitialFolder(cfg, home: home.path, videosDir: missing, drives: [drive]),
      p.normalize(p.absolute(home.path)),
    );
    final noFallback = resolveInitialFolder(cfg, home: missing, videosDir: missing, drives: [drive]);
    if (Platform.isWindows) {
      expect(noFallback, p.normalize(p.absolute(drive)));
    } else {
      expect(noFallback, '/');
    }
  });

  test('audio mode round-trips in config and defaults to source', () {
    final legacy = AppConfig.fromJson({'outputFolder': 'out'}, defaultOutput: 'out');
    expect(legacy.audioMode, AudioQualityMode.source);
    expect(legacy.audioKbps, 96);

    final fixed = AppConfig(
      outputFolder: 'out',
      audioKbps: 128,
      audioMode: AudioQualityMode.bitrate,
    );
    final decodedFixed = AppConfig.fromJson(
      jsonDecode(jsonEncode(fixed.toJson())) as Map<String, dynamic>,
      defaultOutput: 'out',
    );
    expect(decodedFixed.audioMode, AudioQualityMode.bitrate);
    expect(decodedFixed.audioKbps, 128);
    expect(decodedFixed.toJson(), fixed.toJson());

    final source = AppConfig(outputFolder: 'out', audioMode: AudioQualityMode.source);
    final decodedSource = AppConfig.fromJson(
      jsonDecode(jsonEncode(source.toJson())) as Map<String, dynamic>,
      defaultOutput: 'out',
    );
    expect(decodedSource.audioMode, AudioQualityMode.source);

    final bogus = AppConfig.fromJson(
      {'outputFolder': 'out', 'audioMode': 'something-else'},
      defaultOutput: 'out',
    );
    expect(bogus.audioMode, AudioQualityMode.source);
  });

  test('default outbox is separate from a favourite folder', () {
    final inbox = p.join(temp.path, 'Source');
    final outbox = p.join(temp.path, 'Outbox');
    final cfg = AppConfig(outputFolder: outbox, favoriteFolders: [inbox]);
    expect(cfg.favoriteFolders.single, isNot(cfg.outputFolder));
  });
}
