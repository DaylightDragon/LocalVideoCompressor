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

enum HotkeyRegistrationStatus { ok, cancelled, unavailable, failed }

/// True when the desktop is GNOME (or a GNOME-based shell). GNOME's portal
/// does not implement GlobalShortcuts, so there we fall back to a custom
/// keybinding in the media-keys settings that launches this executable.
bool get isGnomeSession {
  final desktop = (Platform.environment['XDG_CURRENT_DESKTOP'] ?? '').toLowerCase();
  final session = (Platform.environment['XDG_SESSION_DESKTOP'] ?? '').toLowerCase();
  return desktop.contains('gnome') ||
      desktop == 'ubuntu' ||
      session.contains('gnome') ||
      session == 'ubuntu';
}

/// Maps a key name used in config specs (e.g. `numpad7`) to an XKB keysym
/// name, which is what the GlobalShortcuts portal and GNOME accelerators use.
String? _xkbKeyName(String keyName) {
  final lower = keyName.toLowerCase();
  if (lower.length == 1) return lower;
  final fn = RegExp(r'^f(\d+)$').firstMatch(lower);
  if (fn != null) return 'F${fn.group(1)}';
  if (lower.startsWith('numpad')) return 'KP_${lower.substring(6)}';
  const special = {
    'space': 'space',
    'enter': 'Return',
    'tab': 'Tab',
    'escape': 'Escape',
    'esc': 'Escape',
    'backspace': 'BackSpace',
    'insert': 'Insert',
    'delete': 'Delete',
    'home': 'Home',
    'end': 'End',
    'pageup': 'Page_Up',
    'pagedown': 'Page_Down',
    'up': 'Up',
    'down': 'Down',
    'left': 'Left',
    'right': 'Right',
  };
  return special[lower];
}

/// Converts a parsed binding into the XDG shortcuts trigger syntax used by
/// org.freedesktop.portal.GlobalShortcuts, e.g. `CTRL+ALT+KP_7`.
String? portalTriggerFromBinding(HotkeyBinding binding) {
  final keyName = hotkeyKeyNameForPhysicalKey(binding.key);
  final key = keyName == null ? null : _xkbKeyName(keyName);
  if (key == null) return null;
  final parts = <String>[];
  if (binding.modifiers.contains(HotKeyModifier.control)) parts.add('CTRL');
  if (binding.modifiers.contains(HotKeyModifier.alt)) parts.add('ALT');
  if (binding.modifiers.contains(HotKeyModifier.shift)) parts.add('SHIFT');
  if (binding.modifiers.contains(HotKeyModifier.meta)) parts.add('LOGO');
  // KDE's XDG shortcut parser turns KP_7 into the main-row key 7; the NUM
  // modifier (Qt KeypadModifier) is what actually keeps it on the numpad.
  if (keyName != null && keyName.toLowerCase().startsWith('numpad')) {
    parts.add('NUM');
  }
  parts.add(key);
  return parts.join('+');
}

/// Converts a parsed binding into GTK/GNOME accelerator syntax, e.g.
/// `<Alt>KP_7` or `<Control><Alt>t`.
String? gnomeAcceleratorFromBinding(HotkeyBinding binding) {
  final keyName = hotkeyKeyNameForPhysicalKey(binding.key);
  final key = keyName == null ? null : _xkbKeyName(keyName);
  if (key == null) return null;
  final buffer = StringBuffer();
  if (binding.modifiers.contains(HotKeyModifier.control)) buffer.write('<Control>');
  if (binding.modifiers.contains(HotKeyModifier.alt)) buffer.write('<Alt>');
  if (binding.modifiers.contains(HotKeyModifier.shift)) buffer.write('<Shift>');
  if (binding.modifiers.contains(HotKeyModifier.meta)) buffer.write('<Super>');
  buffer.write(key);
  return buffer.toString();
}

String _gvariantString(String value) {
  final escaped = value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");
  return "'$escaped'";
}

String _shellQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

class HotkeyService {
  static const MethodChannel _portalChannel = MethodChannel('dev.videocompressor.app/hotkey');

  static const String _gnomeMediaKeysSchema = 'org.gnome.settings-daemon.plugins.media-keys';
  static const String _gnomeCustomPath =
      '/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/videocompressor/';
  static const String _gnomeCustomSchema =
      'org.gnome.settings-daemon.plugins.media-keys.custom-keybinding:$_gnomeCustomPath';

  VoidCallback? _onPressed;
  bool _suppressActivation = false;
  bool _portalHandlerInstalled = false;
  bool _portalSessionActive = false;
  String? _portalActiveSpec;
  bool _gnomeBound = false;
  String? _gnomeActiveSpec;

  Future<HotkeyRegistrationStatus> register(
    String spec,
    VoidCallback onPressed, {
    bool forcePrompt = false,
  }) async {
    // hotkey_manager_linux uses keybinder (XGrabKey, X11 only). Under Wayland
    // the plugin still returns true even though no global key is delivered;
    // ask the XDG Desktop Portal instead, and fall back to GNOME's custom
    // keybinding settings when the portal has no GlobalShortcuts interface.
    if (isWaylandSession) {
      final binding = HotkeyBinding.tryParse(spec) ?? HotkeyBinding.tryParse(kDefaultHotkey);
      if (binding == null) return HotkeyRegistrationStatus.failed;
      _onPressed = onPressed;
      _suppressActivation = false;

      if (_portalSessionActive &&
          _portalActiveSpec == binding.spec &&
          !forcePrompt) {
        return HotkeyRegistrationStatus.ok;
      }
      if (_gnomeBound && _gnomeActiveSpec == binding.spec) {
        return HotkeyRegistrationStatus.ok;
      }

      final trigger = portalTriggerFromBinding(binding);
      final portal = trigger == null
          ? HotkeyRegistrationStatus.failed
          : await _registerPortal(trigger, binding.spec, forcePrompt: forcePrompt);
      if (portal == HotkeyRegistrationStatus.ok ||
          portal == HotkeyRegistrationStatus.cancelled) {
        return portal;
      }
      if (isGnomeSession) {
        _unregisterGnome();
        final gnome = _registerGnome(binding);
        if (gnome == HotkeyRegistrationStatus.ok) return gnome;
        return portal == HotkeyRegistrationStatus.unavailable ? gnome : portal;
      }
      return portal;
    }

    final binding = HotkeyBinding.tryParse(spec) ?? HotkeyBinding.tryParse(kDefaultHotkey);
    if (binding == null) return HotkeyRegistrationStatus.failed;
    await unregister();
    try {
      final hotKey = HotKey(
        key: binding.key,
        modifiers: binding.modifiers,
        scope: HotKeyScope.system,
      );
      await hotKeyManager.register(hotKey, keyDownHandler: (_) => onPressed());
      return HotkeyRegistrationStatus.ok;
    } catch (_) {
      return HotkeyRegistrationStatus.failed;
    }
  }

  /// Temporarily ignores the Wayland portal shortcut while the in-app hotkey
  /// recorder is open, without closing the portal session (so cancelling the
  /// recorder does not require going through the system dialog again).
  Future<void> suspend() async {
    if (isWaylandSession && _portalSessionActive) {
      _suppressActivation = true;
      return;
    }
    await unregister();
  }

  Future<HotkeyRegistrationStatus> _registerPortal(
    String trigger,
    String spec, {
    bool forcePrompt = false,
  }) async {
    if (!_portalHandlerInstalled) {
      _portalHandlerInstalled = true;
      _portalChannel.setMethodCallHandler((call) async {
        if (call.method == 'activated' && !_suppressActivation) {
          _onPressed?.call();
        }
        return null;
      });
    }
    try {
      final result = await _portalChannel.invokeMapMethod<String, dynamic>('register', {
        'trigger': trigger,
        'description': 'Show or hide the Video Compressor window',
        'forcePrompt': forcePrompt,
      });
      final status = result?['status'] as String?;
      final triggerDescription = (result?['triggerDescription'] as String?)?.trim();
      switch (status) {
        case 'ok':
          // KDE's portal reports success with an empty trigger when the
          // shortcut was remembered as unassigned (user denied it earlier).
          if (triggerDescription != null && triggerDescription.isEmpty) {
            _portalSessionActive = false;
            _portalActiveSpec = null;
            return HotkeyRegistrationStatus.cancelled;
          }
          _portalSessionActive = true;
          _portalActiveSpec = spec;
          return HotkeyRegistrationStatus.ok;
        case 'cancelled':
          _portalSessionActive = false;
          _portalActiveSpec = null;
          return HotkeyRegistrationStatus.cancelled;
        case 'unavailable':
          _portalSessionActive = false;
          _portalActiveSpec = null;
          return HotkeyRegistrationStatus.unavailable;
        default:
          _portalSessionActive = false;
          _portalActiveSpec = null;
          return HotkeyRegistrationStatus.failed;
      }
    } on MissingPluginException {
      return HotkeyRegistrationStatus.unavailable;
    } catch (_) {
      return HotkeyRegistrationStatus.failed;
    }
  }

  HotkeyRegistrationStatus _registerGnome(HotkeyBinding binding) {
    final accelerator = gnomeAcceleratorFromBinding(binding);
    if (accelerator == null) return HotkeyRegistrationStatus.failed;
    try {
      final entries = _gnomeCustomPaths();
      if (!entries.contains(_gnomeCustomPath)) entries.add(_gnomeCustomPath);
      final listValue = entries.isEmpty
          ? '@as []'
          : '[${entries.map(_gvariantString).join(', ')}]';
      if (!_gsettingsSet(_gnomeMediaKeysSchema, 'custom-keybindings', listValue)) {
        return HotkeyRegistrationStatus.failed;
      }
      final command = _shellQuote(Platform.resolvedExecutable);
      final ok = _gsettingsSet(_gnomeCustomSchema, 'name', _gvariantString('Video Compressor')) &&
          _gsettingsSet(_gnomeCustomSchema, 'command', _gvariantString(command)) &&
          _gsettingsSet(_gnomeCustomSchema, 'binding', _gvariantString(accelerator));
      if (!ok) return HotkeyRegistrationStatus.failed;
      _gnomeBound = true;
      _gnomeActiveSpec = binding.spec;
      return HotkeyRegistrationStatus.ok;
    } catch (_) {
      return HotkeyRegistrationStatus.failed;
    }
  }

  List<String> _gnomeCustomPaths() {
    final result = Process.runSync(
      'gsettings',
      const ['get', _gnomeMediaKeysSchema, 'custom-keybindings'],
    );
    if (result.exitCode != 0) return <String>[];
    final text = '${result.stdout}'.trim();
    return RegExp(r"'([^']*)'")
        .allMatches(text)
        .map((m) => m.group(1)!)
        .where((path) => path.isNotEmpty)
        .toList();
  }

  bool _gsettingsSet(String schema, String key, String value) {
    final result = Process.runSync('gsettings', ['set', schema, key, value]);
    return result.exitCode == 0;
  }

  void _unregisterGnome() {
    if (!_gnomeBound) return;
    _gnomeBound = false;
    _gnomeActiveSpec = null;
    try {
      final entries = _gnomeCustomPaths()..remove(_gnomeCustomPath);
      final listValue = entries.isEmpty
          ? '@as []'
          : '[${entries.map(_gvariantString).join(', ')}]';
      _gsettingsSet(_gnomeMediaKeysSchema, 'custom-keybindings', listValue);
      for (final key in const ['name', 'command', 'binding']) {
        Process.runSync('gsettings', ['reset', _gnomeCustomSchema, key]);
      }
    } catch (_) {}
  }

  Future<void> unregister() async {
    if (isWaylandSession) {
      if (_portalSessionActive || _portalHandlerInstalled) {
        try {
          await _portalChannel.invokeMethod('unregister');
        } catch (_) {}
        _portalSessionActive = false;
        _portalActiveSpec = null;
      }
      _unregisterGnome();
      return;
    }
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
