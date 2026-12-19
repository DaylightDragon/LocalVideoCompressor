import 'l10n.dart';

/// Small formatting helpers following the active UI language (comma decimals
/// in Russian, dot decimals in English; localized units and dates).
String formatBytes(int bytes) {
  final b = bytes < 0 ? 0 : bytes;
  if (b >= 1000000000) return '${S.decimal(b / 1000000000, 2)} ${S.unitGB}';
  if (b >= 1000000) {
    final value = b / 1000000;
    return '${S.decimal(value, 1)} ${S.unitMB}';
  }
  if (b >= 1000) return '${S.decimal(b / 1000, 0)} ${S.unitKB}';
  return '$b ${S.unitB}';
}

/// Exact decimal megabytes, e.g. 8000000 -> "8,0 МБ" / "8.0 MB".
String formatMegabytes(int bytes) => '${S.decimal(bytes / 1000000, 2)} ${S.unitMB}';

String formatTarget(double mb) => S.targetNumber(mb);

String formatTargetLabel(double mb) => '${formatTarget(mb)} ${S.unitMB}';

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
  if (total < 1000) return '$total ${S.unitMs}';
  final seconds = total / 1000;
  if (seconds < 60) return '${S.decimal(seconds, seconds < 10 ? 1 : 0)} ${S.unitSeconds}';
  return formatDuration(seconds);
}

String formatFps(double fps) {
  if (fps == fps.roundToDouble()) return fps.round().toString();
  return S.decimal(fps, 2);
}

String formatModified(DateTime modified, {DateTime? now}) {
  final local = modified.toLocal();
  final current = (now ?? DateTime.now()).toLocal();
  final today = DateTime(current.year, current.month, current.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = today.difference(day).inDays;
  final time = '${_two(local.hour)}:${_two(local.minute)}';
  if (diff == 0) return S.todayComma(time);
  if (diff == 1) return S.yesterdayComma(time);
  if (local.year == current.year) return S.dayMonthComma(local, time);
  return S.dayMonthYearComma(local, time);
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

String _two(int v) => v.toString().padLeft(2, '0');
