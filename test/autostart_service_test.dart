import 'package:clip8/desktop/autostart_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('background launch flags are recognized', () {
    expect(isBackgroundLaunchArgs(const []), isFalse);
    expect(isBackgroundLaunchArgs(const ['--show']), isFalse);
    expect(isBackgroundLaunchArgs(const [kAutostartArg]), isTrue);
    expect(isBackgroundLaunchArgs(const [kHiddenArg]), isTrue);
    expect(isBackgroundLaunchArgs(const [kMinimizedArg]), isTrue);
  });

  test('Linux XDG autostart entry passes --autostart and works without terminal', () {
    final entry = buildLinuxAutostartEntry('/opt/Video Compressor/videocompressor');
    expect(entry, contains('[Desktop Entry]'));
    expect(entry, contains('Type=Application'));
    expect(entry, contains('Name=Video Compressor'));
    expect(entry, contains('Exec="/opt/Video Compressor/videocompressor" --autostart'));
    expect(entry, contains('Terminal=false'));
    expect(entry, contains('StartupNotify=false'));
    expect(entry, contains('X-GNOME-Autostart-enabled=true'));
  });

  test('Linux autostart entry escapes Exec quotes/specials', () {
    final entry = buildLinuxAutostartEntry(r'/tmp/a"b$c`d\e');
    expect(entry, contains(r'Exec="/tmp/a\"b\$c\`d\\e" --autostart'));
  });

  test('macOS LaunchAgent passes --autostart', () {
    final plist = buildMacAutostartPlist('/Applications/VideoCompressor.app/Contents/MacOS/VideoCompressor');
    expect(plist, contains('<key>RunAtLoad</key><true/>'));
    expect(plist, contains('<string>--autostart</string>'));
    expect(plist, contains('/Applications/VideoCompressor.app/Contents/MacOS/VideoCompressor'));
  });
}


