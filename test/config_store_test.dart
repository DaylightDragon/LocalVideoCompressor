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

  test('round-trips config JSON and applies defaults', () {
    final cfg = AppConfig.fromJson(
      {
        'sourceFolder': r'E:\Capture\Renders',
        'outputFolder': r'C:\Users\Ivan\Videos\Clip8\outbox',
        'targetMB': 8.0,
        'hotkey': 'Alt+Numpad7',
        'preset': 'medium',
        'audioKbps': 96,
      },
      defaultSource: 'inbox',
      defaultOutput: 'outbox',
    );
    expect(cfg.sourceFolder, r'E:\Capture\Renders');
    expect(cfg.outputFolder, r'C:\Users\Ivan\Videos\Clip8\outbox');
    expect(cfg.targetMB, 8);
    expect(cfg.hotkey, kDefaultHotkey);
    expect(cfg.preset, 'medium');
    expect(cfg.maxListedFiles, 40);
    expect(cfg.maxHeight, 1080);

    final encoded = jsonEncode(cfg.toJson());
    final decoded = AppConfig.fromJson(
      jsonDecode(encoded) as Map<String, dynamic>,
      defaultSource: 'inbox',
      defaultOutput: 'outbox',
    );
    expect(decoded.toJson(), cfg.toJson());
  });

  test('normalize fixes invalid numeric and enum values', () {
    final cfg = AppConfig(
      sourceFolder: 'in',
      outputFolder: 'out',
      targetMB: -5,
      preset: 'not-a-preset',
      audioKbps: 1,
      maxListedFiles: 1,
      maxHeight: 50,
      hotkey: '  ',
    )..normalize();
    expect(cfg.targetMB, 0.5);
    expect(cfg.preset, kDefaultPreset);
    expect(cfg.audioKbps, 32);
    expect(cfg.maxListedFiles, 5);
    expect(cfg.maxHeight, 240);
    expect(cfg.hotkey, kDefaultHotkey);
  });

  test('ConfigStore creates, saves, reloads and backs up broken JSON', () {
    final dir = Directory(p.join(temp.path, 'cfg'))..createSync();
    final paths = AppPaths.inDir(dir);
    final store = ConfigStore(paths);
    final outbox = p.join(temp.path, 'outbox');
    Directory(outbox).createSync();

    // No file yet: defaults are created (20 MB, 1080p, Alt+Numpad7).
    final first = store.loadOrCreate();
    expect(first.created, isTrue);
    expect(File(paths.configFile.path).existsSync(), isTrue);
    expect(first.config.hotkey, kDefaultHotkey);
    expect(first.config.targetMB, 20);
    expect(first.config.maxHeight, 1080);
    expect(first.config.targetMB, kDefaultTargetMB);

    first.config.targetMB = 10;
    first.config.maxHeight = 720;
    first.config.sourceFolder = p.join(temp.path, 'inbox');
    first.config.outputFolder = outbox;
    first.config.hotkey = 'Alt+Numpad7';
    store.save(first.config);

    final second = store.loadOrCreate();
    expect(second.created, isFalse);
    expect(second.warning, isNull);
    expect(second.config.targetMB, 10);
    expect(second.config.maxHeight, 720);
    expect(second.config.sourceFolder, p.join(temp.path, 'inbox'));
    expect(second.config.outputFolder, outbox);

    // A custom size (not in the preset list) survives a save/load cycle too.
    second.config.targetMB = 49.5;
    store.save(second.config);
    expect(store.loadOrCreate().config.targetMB, 49.5);

    File(paths.configFile.path).writeAsStringSync('{ broken json');
    final third = store.loadOrCreate();
    expect(third.warning, isNotNull);
    expect(third.config.targetMB, 20);
    final backups =
        dir.listSync().whereType<File>().where((f) => f.path.contains('.broken-')).toList();
    expect(backups, hasLength(1));
  });

  test('fresh default config is neutral: 20 MB, inbox under VideoCompressor, no E:\\ hardcode', () {
    expect(kDefaultTargetMB, 20);
    expect(kTargetPresetsMB, containsAll(<double>[8, 10, 12, 20, 25, 50, 100]));
    expect(defaultSourceFolder(), isNot(contains(r'E:\Capture')));
    expect(defaultSourceFolder(), contains('VideoCompressor'));
    expect(defaultSourceFolder(), endsWith('inbox'));
    expect(defaultOutputFolder(), contains('VideoCompressor'));
    expect(defaultOutputFolder(), endsWith('outbox'));
  });

  test('legacy Clip8 config migration maps old 8/50 MB defaults to 20 MB and keeps ceiling', () {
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
    expect(migrated['sourceFolder'], r'E:\Capture\Renders');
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

  test('default outbox is separate from the configured source folder', () {
    final inbox = p.join(temp.path, 'Source');
    final outbox = p.join(temp.path, 'Outbox');
    final cfg = AppConfig(sourceFolder: inbox, outputFolder: outbox);
    expect(p.equals(cfg.sourceFolder, cfg.outputFolder), isFalse);
  });
}
