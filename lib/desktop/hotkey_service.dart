import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';

import '../models.dart';

/// Detects a Wayland session from environment variables. XDG_SESSION_TYPE is
/// authoritative when set; WAYLAND_DISPLAY is the fallback.
bool detectWaylandSession(Map<String, String> environment) {
  final type = environment['XDG_SESSION_TYPE']?.trim().toLowerCase();
  if (type == 'wayland') return true;
  if (type == 'x11') return false;
  return environment['WAYLAND_DISPLAY']?.trim().isNotEmpty ?? false;
}

/// Current Linux session runs on Wayland (keybinder global hotkeys are
/// X11-only, so the app reports hotkeys as unavailable instead of pretending
/// they work; tray/relaunch still show the window).
bool get isWaylandSession => Platform.isLinux && detectWaylandSession(Platform.environment);

/// Parsed global hotkey binding.
class HotkeyBinding {
  const HotkeyBinding({
    required this.spec,
    required this.key,
    required this.modifiers,
  });

  final String spec;
  final PhysicalKeyboardKey key;
  final List<HotKeyModifier> modifiers;

  static HotkeyBinding? tryParse(String spec) {
    final parts = spec.split('+').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (parts.length < 2) return null;
    final modifiers = <HotKeyModifier>[];
    String? keyName;
    for (var i = 0; i < parts.length; i++) {
      final lower = parts[i].toLowerCase();
      HotKeyModifier? modifier;
      switch (lower) {
        case 'alt':
        case 'option':
          modifier = HotKeyModifier.alt;
        case 'ctrl':
        case 'control':
          modifier = HotKeyModifier.control;
        case 'shift':
          modifier = HotKeyModifier.shift;
        case 'win':
        case 'meta':
        case 'cmd':
        case 'command':
        case 'super':
          modifier = HotKeyModifier.meta;
      }
      if (modifier != null) {
        if (i == parts.length - 1) return null; // modifier with no key
        if (!modifiers.contains(modifier)) modifiers.add(modifier);
      } else {
        if (i != parts.length - 1 || keyName != null) return null;
        keyName = lower;
      }
    }
    if (modifiers.isEmpty || keyName == null) return null;
    final key = _keys[keyName];
    if (key == null) return null;
    return HotkeyBinding(spec: spec.trim(), key: key, modifiers: modifiers);
  }
}

const Map<String, PhysicalKeyboardKey> _keys = {
  'a': PhysicalKeyboardKey.keyA,
  'b': PhysicalKeyboardKey.keyB,
  'c': PhysicalKeyboardKey.keyC,
  'd': PhysicalKeyboardKey.keyD,
  'e': PhysicalKeyboardKey.keyE,
  'f': PhysicalKeyboardKey.keyF,
  'g': PhysicalKeyboardKey.keyG,
  'h': PhysicalKeyboardKey.keyH,
  'i': PhysicalKeyboardKey.keyI,
  'j': PhysicalKeyboardKey.keyJ,
  'k': PhysicalKeyboardKey.keyK,
  'l': PhysicalKeyboardKey.keyL,
  'm': PhysicalKeyboardKey.keyM,
  'n': PhysicalKeyboardKey.keyN,
  'o': PhysicalKeyboardKey.keyO,
  'p': PhysicalKeyboardKey.keyP,
  'q': PhysicalKeyboardKey.keyQ,
  'r': PhysicalKeyboardKey.keyR,
  's': PhysicalKeyboardKey.keyS,
  't': PhysicalKeyboardKey.keyT,
  'u': PhysicalKeyboardKey.keyU,
  'v': PhysicalKeyboardKey.keyV,
  'w': PhysicalKeyboardKey.keyW,
  'x': PhysicalKeyboardKey.keyX,
  'y': PhysicalKeyboardKey.keyY,
  'z': PhysicalKeyboardKey.keyZ,
  '0': PhysicalKeyboardKey.digit0,
  '1': PhysicalKeyboardKey.digit1,
  '2': PhysicalKeyboardKey.digit2,
  '3': PhysicalKeyboardKey.digit3,
  '4': PhysicalKeyboardKey.digit4,
  '5': PhysicalKeyboardKey.digit5,
  '6': PhysicalKeyboardKey.digit6,
  '7': PhysicalKeyboardKey.digit7,
  '8': PhysicalKeyboardKey.digit8,
  '9': PhysicalKeyboardKey.digit9,
  'numpad0': PhysicalKeyboardKey.numpad0,
  'numpad1': PhysicalKeyboardKey.numpad1,
  'numpad2': PhysicalKeyboardKey.numpad2,
  'numpad3': PhysicalKeyboardKey.numpad3,
  'numpad4': PhysicalKeyboardKey.numpad4,
  'numpad5': PhysicalKeyboardKey.numpad5,
  'numpad6': PhysicalKeyboardKey.numpad6,
  'numpad7': PhysicalKeyboardKey.numpad7,
  'numpad8': PhysicalKeyboardKey.numpad8,
  'numpad9': PhysicalKeyboardKey.numpad9,
  'f1': PhysicalKeyboardKey.f1,
  'f2': PhysicalKeyboardKey.f2,
  'f3': PhysicalKeyboardKey.f3,
  'f4': PhysicalKeyboardKey.f4,
  'f5': PhysicalKeyboardKey.f5,
  'f6': PhysicalKeyboardKey.f6,
  'f7': PhysicalKeyboardKey.f7,
  'f8': PhysicalKeyboardKey.f8,
  'f9': PhysicalKeyboardKey.f9,
  'f10': PhysicalKeyboardKey.f10,
  'f11': PhysicalKeyboardKey.f11,
  'f12': PhysicalKeyboardKey.f12,
  'space': PhysicalKeyboardKey.space,
  'enter': PhysicalKeyboardKey.enter,
  'tab': PhysicalKeyboardKey.tab,
  'escape': PhysicalKeyboardKey.escape,
  'esc': PhysicalKeyboardKey.escape,
  'backspace': PhysicalKeyboardKey.backspace,
  'insert': PhysicalKeyboardKey.insert,
  'delete': PhysicalKeyboardKey.delete,
  'home': PhysicalKeyboardKey.home,
  'end': PhysicalKeyboardKey.end,
  'pageup': PhysicalKeyboardKey.pageUp,
  'pagedown': PhysicalKeyboardKey.pageDown,
  'up': PhysicalKeyboardKey.arrowUp,
  'down': PhysicalKeyboardKey.arrowDown,
  'left': PhysicalKeyboardKey.arrowLeft,
  'right': PhysicalKeyboardKey.arrowRight,
};

class HotkeyService {
  Future<bool> register(String spec, VoidCallback onPressed) async {
    // hotkey_manager_linux uses keybinder (XGrabKey, X11 only). Under Wayland
    // the plugin still returns true even though no global key is delivered;
    // report unavailable so the UI shows the tray/relaunch fallback notice.
    if (isWaylandSession) return false;
    final binding = HotkeyBinding.tryParse(spec) ?? HotkeyBinding.tryParse(kDefaultHotkey);
    if (binding == null) return false;
    await unregister();
    try {
      final hotKey = HotKey(
        key: binding.key,
        modifiers: binding.modifiers,
        scope: HotKeyScope.system,
      );
      await hotKeyManager.register(hotKey, keyDownHandler: (_) => onPressed());
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> unregister() async {
    try {
      await hotKeyManager.unregisterAll();
    } catch (_) {}
  }
}

/// Returns true when [spec] can be parsed and is safe for global registration.
bool isValidHotkeySpec(String spec) => HotkeyBinding.tryParse(spec) != null;

// ---- Helpers for the in-app hotkey recorder --------------------------------

final Map<PhysicalKeyboardKey, String> _physicalKeyNames = {
  for (final entry in _keys.entries) entry.value: entry.key,
};

final Set<PhysicalKeyboardKey> _modifierPhysicalKeys = {
  PhysicalKeyboardKey.controlLeft,
  PhysicalKeyboardKey.controlRight,
  PhysicalKeyboardKey.shiftLeft,
  PhysicalKeyboardKey.shiftRight,
  PhysicalKeyboardKey.altLeft,
  PhysicalKeyboardKey.altRight,
  PhysicalKeyboardKey.metaLeft,
  PhysicalKeyboardKey.metaRight,
  PhysicalKeyboardKey.capsLock,
  PhysicalKeyboardKey.fn,
};

/// Canonical key name (as used by [HotkeyBinding.tryParse]) for a physical key.
String? hotkeyKeyNameForPhysicalKey(PhysicalKeyboardKey key) => _physicalKeyNames[key];

bool isHotkeyModifierPhysicalKey(PhysicalKeyboardKey key) => _modifierPhysicalKeys.contains(key);

/// Uppercase token stored in config.json, e.g. `Numpad7`, `F9`, `V`, `Space`.
String hotkeyKeyToken(String keyName) {
  final lower = keyName.toLowerCase();
  if (lower.length == 1) return lower.toUpperCase();
  final fn = RegExp(r'^f(\d+)$').firstMatch(lower);
  if (fn != null) return 'F${fn.group(1)}';
  if (lower.startsWith('numpad')) return 'Numpad${lower.substring(6)}';
  const special = {
    'space': 'Space',
    'enter': 'Enter',
    'tab': 'Tab',
    'escape': 'Escape',
    'esc': 'Escape',
    'backspace': 'Backspace',
    'insert': 'Insert',
    'delete': 'Delete',
    'home': 'Home',
    'end': 'End',
    'pageup': 'PageUp',
    'pagedown': 'PageDown',
    'up': 'Up',
    'down': 'Down',
    'left': 'Left',
    'right': 'Right',
  };
  return special[lower] ?? keyName;
}

/// Builds a config.json-compatible spec, e.g. `Ctrl+Alt+V` or `Alt+Numpad7`.
String buildHotkeySpec({required Set<HotKeyModifier> modifiers, required String keyName}) {
  final parts = <String>[];
  if (modifiers.contains(HotKeyModifier.control)) parts.add('Ctrl');
  if (modifiers.contains(HotKeyModifier.alt)) parts.add('Alt');
  if (modifiers.contains(HotKeyModifier.shift)) parts.add('Shift');
  if (modifiers.contains(HotKeyModifier.meta)) parts.add('Win');
  parts.add(hotkeyKeyToken(keyName));
  return parts.join('+');
}
