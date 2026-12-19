/// Small formatting helpers with Russian UI conventions (comma decimals,
/// non-breaking spaces between number and unit).
String formatBytes(int bytes) {
  final b = bytes < 0 ? 0 : bytes;
  if (b >= 1000000000) return '${_decimal(b / 1000000000, 2)} ГБ';
  if (b >= 1000000) {
    final value = b / 1000000;
    return '${_decimal(value, value >= 100 ? 1 : 1)} МБ';
  }
  if (b >= 1000) return '${_decimal(b / 1000, 0)} КБ';
  return '$b Б';
}

/// Exact decimal megabytes, e.g. 8000000 -> "8,0 МБ".
String formatMegabytes(int bytes) => '${_decimal(bytes / 1000000, 2)} МБ';

String formatTarget(double mb) {
  final text = mb == mb.roundToDouble() ? mb.round().toString() : mb.toStringAsFixed(1);
  return text.replaceAll('.', ',');
}

String formatTargetLabel(double mb) => '${formatTarget(mb)} МБ';

/// "2160 -> 4K", "1080 -> 1080p", "900 -> 900p".
String formatResolutionCeiling(int height) {
  if (height >= 2160) return '4K';
  return '${height}p';
}

String formatDuration(num seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds.round() : 0;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  if (h > 0) return '$h:${two(m)}:${two(s)}';
  return '$m:${two(s)}';
}

String formatElapsedShort(Duration d) {
  final total = d.inMilliseconds < 0 ? 0 : d.inMilliseconds;
  if (total < 1000) return '$total мс';
  final seconds = total / 1000;
  if (seconds < 60) return '${_decimal(seconds, seconds < 10 ? 1 : 0)} с';
  return formatDuration(seconds);
}

String formatFps(double fps) {
  if (fps == fps.roundToDouble()) return fps.round().toString();
  return _decimal(fps, 2);
}

String formatModified(DateTime modified, {DateTime? now}) {
  final local = modified.toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  final today = DateTime(current.year, current.month, current.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = today.difference(day).inDays;
  final time = '${_two(local.hour)}:${_two(local.minute)}';
  if (diff == 0) return 'сегодня, $time';
  if (diff == 1) return 'вчера, $time';
  if (local.year == current.year) return '${_two(local.day)}.${_two(local.month)}, $time';
  return '${_two(local.day)}.${_two(local.month)}.${local.year}, $time';
}

String formatHotkey(String spec) {
  return spec
      .split('+')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .map((part) {
    switch (part.toLowerCase()) {
      case 'alt':
        return 'Alt';
      case 'ctrl':
      case 'control':
        return 'Ctrl';
      case 'shift':
        return 'Shift';
      case 'win':
      case 'meta':
      case 'cmd':
      case 'command':
        return 'Win';
      case 'numpad7':
        return 'Numpad 7';
      case 'numpadenter':
        return 'Numpad Enter';
      case 'space':
        return 'Space';
      case 'enter':
        return 'Enter';
      case 'escape':
      case 'esc':
        return 'Esc';
      default:
        return part.length == 1 ? part.toUpperCase() : part;
    }
  }).join(' + ');
}

String _decimal(num value, int digits) {
  final text = value.toStringAsFixed(digits).replaceAll('.', ',');
  return text;
}

String _two(int v) => v.toString().padLeft(2, '0');
