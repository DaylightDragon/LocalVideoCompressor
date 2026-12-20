import 'package:clip8/desktop/hotkey_service.dart';
import 'package:clip8/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default Alt+Numpad7 parses to physical numpad 7 + alt', () {
    final binding = HotkeyBinding.tryParse(kDefaultHotkey);
    expect(binding, isNotNull);
    expect(binding!.spec, 'Alt+Numpad7');
    expect(binding.key, PhysicalKeyboardKey.numpad7);
    expect(binding.modifiers.length, 1);
  });

  test('accepts common combinations and is case-insensitive', () {
    final binding = HotkeyBinding.tryParse('ctrl + shift + v');
    expect(binding, isNotNull);
    expect(binding!.key, PhysicalKeyboardKey.keyV);
    expect(binding.modifiers.length, 2);
    expect(isValidHotkeySpec('Win+Alt+F8'), isTrue);
    expect(isValidHotkeySpec('Ctrl+Alt+Space'), isTrue);
  });

  test('rejects modifier-only, unknown and empty specs', () {
    expect(isValidHotkeySpec('Alt'), isFalse);
    expect(isValidHotkeySpec('Alt+'), isFalse);
    expect(isValidHotkeySpec('Alt+NotAKey'), isFalse);
    expect(isValidHotkeySpec('Numpad7'), isFalse);
    expect(isValidHotkeySpec(''), isFalse);
  });

  test('maps bindings to portal trigger and GNOME accelerator syntax', () {
    final numpad = HotkeyBinding.tryParse('Alt+Numpad7')!;
    expect(portalTriggerFromBinding(numpad), 'ALT+NUM+KP_7');
    expect(gnomeAcceleratorFromBinding(numpad), '<Alt>KP_7');
    final combo = HotkeyBinding.tryParse('Ctrl+Shift+V')!;
    expect(portalTriggerFromBinding(combo), 'CTRL+SHIFT+v');
    expect(gnomeAcceleratorFromBinding(combo), '<Control><Shift>v');
    final superAlt = HotkeyBinding.tryParse('Win+Alt+Space')!;
    expect(portalTriggerFromBinding(superAlt), 'ALT+LOGO+space');
    expect(gnomeAcceleratorFromBinding(superAlt), '<Alt><Super>space');
  });

  test('detects Wayland vs X11 sessions', () {
    expect(detectWaylandSession(const {'XDG_SESSION_TYPE': 'wayland'}), isTrue);
    expect(detectWaylandSession(const {'XDG_SESSION_TYPE': 'WAYLAND'}), isTrue);
    expect(detectWaylandSession(const {'XDG_SESSION_TYPE': 'x11'}), isFalse);
    expect(detectWaylandSession(const {'WAYLAND_DISPLAY': 'wayland-0'}), isTrue);
    expect(detectWaylandSession(const {'WAYLAND_DISPLAY': ''}), isFalse);
    expect(detectWaylandSession(const {}), isFalse);
    // XDG_SESSION_TYPE is authoritative even if XWayland sets WAYLAND_DISPLAY.
    expect(
      detectWaylandSession(const {'XDG_SESSION_TYPE': 'x11', 'WAYLAND_DISPLAY': 'wayland-0'}),
      isFalse,
    );
  });
}
