import 'dart:io';

import 'package:clip8/file_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('clip8_scanner_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('lists only top-level video files, newest first, without touching them', () async {
    final old = File(p.join(temp.path, 'old.mp4'))..writeAsBytesSync(List.filled(1000, 1));
    old.setLastModifiedSync(DateTime(2026, 1, 1, 10));
    final fresh = File(p.join(temp.path, 'fresh.MOV'))..writeAsBytesSync(List.filled(2000, 2));
    fresh.setLastModifiedSync(DateTime(2026, 12, 19, 14));
    File(p.join(temp.path, 'notes.txt')).writeAsStringSync('not a video');
    File(p.join(temp.path, '.hidden.mp4')).writeAsBytesSync([1, 2, 3]);
    final nested = Directory(p.join(temp.path, 'sub'))..createSync();
    File(p.join(nested.path, 'nested.mp4')).writeAsBytesSync([1, 2, 3]);

    final before = old.lastModifiedSync();
    final hashBefore = old.readAsBytesSync();

    final result = await VideoScanner.scan(temp.path, maxCount: 40);

    expect(result.error, isNull);
    expect(result.totalVideos, 2);
    expect(result.files.map((f) => f.name).toList(), ['fresh.MOV', 'old.mp4']);
    expect(result.files.first.sizeBytes, 2000);
    expect(result.files.last.sizeBytes, 1000);

    // Scan is read-only.
    expect(old.lastModifiedSync(), before);
    expect(old.readAsBytesSync(), hashBefore);
  });

  test('honours maxCount while reporting totalVideos', () async {
    for (var i = 0; i < 5; i++) {
      final f = File(p.join(temp.path, 'clip_$i.mp4'))..writeAsBytesSync(List.filled(10 + i, 1));
      f.setLastModifiedSync(DateTime(2026, 1, 1, 10, i));
    }
    final result = await VideoScanner.scan(temp.path, maxCount: 3);
    expect(result.totalVideos, 5);
    expect(result.files.length, 3);
    expect(result.files.first.name, 'clip_4.mp4');
  });

  test('missing folder returns folderMissing error instead of throwing', () async {
    final missing = p.join(temp.path, 'does_not_exist');
    final result = await VideoScanner.scan(missing);
    expect(result.folderMissing, isTrue);
    expect(result.files, isEmpty);
    expect(result.error, contains('не найдена'));
  });
}
