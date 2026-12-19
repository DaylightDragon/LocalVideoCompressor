import 'dart:io';

class Clip8Log {
  Clip8Log(this.file) {
    try {
      if (file.existsSync() && file.lengthSync() > 1500000) {
        file.writeAsStringSync('', flush: true);
      }
    } catch (_) {}
  }

  final File file;

  void info(String message) => _write('INFO', message);

  void error(String message, [Object? error]) {
    _write('ERROR', '$message${error == null ? '' : ': $error'}');
  }

  void _write(String level, String message) {
    try {
      file.parent.createSync(recursive: true);
      final stamp = DateTime.now().toIso8601String();
      file.writeAsStringSync('$stamp [$level] $message\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // Logging must never break compression.
    }
  }
}
