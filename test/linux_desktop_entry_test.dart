import 'package:clip8/desktop/linux_desktop_entry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux desktop entry uses friendly name and matches the app id', () {
    final entry = buildLinuxDesktopEntry(
      executable: '/opt/Video Compressor/videocompressor',
      iconPath: '/opt/Video Compressor/icon.png',
    );
    expect(entry, contains('Name=Video Compressor\n'));
    expect(entry, contains('Exec="/opt/Video Compressor/videocompressor"\n'));
    expect(entry, contains('Icon=/opt/Video Compressor/icon.png\n'));
    expect(entry, contains('StartupWMClass=dev.videocompressor.app\n'));
    expect(entry, contains('Terminal=false'));
  });

  test('legacy desktop id is preserved when explicitly requested', () {
    final entry = buildLinuxDesktopEntry(
      executable: '/app/videocompressor',
      iconPath: 'videocompressor',
      desktopId: kLegacyLinuxDesktopId,
    );
    expect(entry, contains('StartupWMClass=VideoCompressor\n'));
    expect(entry, contains('Name=Video Compressor\n'));
  });
}
