import 'package:clip8/formatting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formatBytes uses decimal megabytes and Russian decimal comma', () {
    expect(formatBytes(283200000), '283,2 МБ');
    expect(formatBytes(8000000), '8,0 МБ');
    expect(formatBytes(7400000), '7,4 МБ');
    expect(formatBytes(512000), '512 КБ');
    expect(formatBytes(900), '900 Б');
  });

  test('formatTarget trims trailing zero', () {
    expect(formatTarget(8), '8');
    expect(formatTarget(8.5), '8,5');
    expect(formatTargetLabel(8), '8 МБ');
    expect(formatTargetLabel(8.5), '8,5 МБ');
    expect(formatResolutionCeiling(2160), '4K');
    expect(formatResolutionCeiling(1440), '1440p');
    expect(formatResolutionCeiling(1080), '1080p');
    expect(formatResolutionCeiling(720), '720p');
  });

  test('formatDuration renders m:ss and h:mm:ss', () {
    expect(formatDuration(0), '0:00');
    expect(formatDuration(47.4), '0:47');
    expect(formatDuration(62), '1:02');
    expect(formatDuration(3725), '1:02:05');
  });

  test('formatHotkey humanizes default Alt+Numpad7', () {
    expect(formatHotkey('Alt+Numpad7'), 'Alt + Numpad 7');
    expect(formatHotkey('Ctrl+Shift+V'), 'Ctrl + Shift + V');
  });

  test('formatModified distinguishes today and yesterday', () {
    final now = DateTime(2026, 12, 19, 15, 0);
    expect(formatModified(DateTime(2026, 12, 19, 14, 2), now: now), 'сегодня, 14:02');
    expect(formatModified(DateTime(2026, 12, 18, 9, 5), now: now), 'вчера, 09:05');
    expect(formatModified(DateTime(2026, 12, 1, 9, 5), now: now), '01.12, 09:05');
    expect(formatModified(DateTime(2025, 12, 1, 9, 5), now: now), '01.12.2025, 09:05');
  });
}
