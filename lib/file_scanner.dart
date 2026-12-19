import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';

/// Lists video files directly inside [folder], newest first.
///
/// Only file metadata is read. Nothing is opened for writing and nothing is
/// created in the folder, so renderer output folders stay untouched.
class VideoScanner {
  static Future<FileScanResult> scan(String folder, {int maxCount = 40}) async {
    final trimmed = folder.trim();
    if (trimmed.isEmpty) {
      return const FileScanResult(
        files: [],
        totalVideos: 0,
        error: 'Папка с видео не выбрана.',
        folderMissing: true,
      );
    }

    final dir = Directory(trimmed);
    bool exists;
    try {
      exists = await dir.exists();
    } catch (_) {
      exists = false;
    }
    if (!exists) {
      return FileScanResult(
        files: const [],
        totalVideos: 0,
        error: 'Папка не найдена: $trimmed',
        folderMissing: true,
      );
    }

    final all = <VideoFile>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
        if (!kVideoExtensions.contains(ext)) continue;
        final stat = await entity.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        all.add(VideoFile(
          path: entity.path,
          name: name,
          sizeBytes: stat.size,
          modified: stat.modified,
        ));
      }
    } on FileSystemException catch (error) {
      return FileScanResult(
        files: const [],
        totalVideos: 0,
        error: 'Не удалось прочитать папку: ${error.message}',
      );
    } catch (error) {
      return FileScanResult(
        files: const [],
        totalVideos: 0,
        error: 'Не удалось прочитать папку: $error',
      );
    }

    all.sort((a, b) {
      final byTime = b.modified.compareTo(a.modified);
      if (byTime != 0) return byTime;
      return b.name.compareTo(a.name);
    });

    final total = all.length;
    final limited = all.length > maxCount ? all.sublist(0, maxCount) : all;
    return FileScanResult(files: limited, totalVideos: total);
  }
}
