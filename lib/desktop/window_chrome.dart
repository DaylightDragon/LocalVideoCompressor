import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _FindWindowWNative = IntPtr Function(
  Pointer<Utf16> lpClassName,
  Pointer<Utf16> lpWindowName,
);
typedef _FindWindowWDart = int Function(
  Pointer<Utf16> lpClassName,
  Pointer<Utf16> lpWindowName,
);

typedef _DwmSetWindowAttributeNative = Int32 Function(
  IntPtr hwnd,
  Uint32 dwAttribute,
  Pointer<Void> pvAttribute,
  Uint32 cbAttribute,
);
typedef _DwmSetWindowAttributeDart = int Function(
  int hwnd,
  int dwAttribute,
  Pointer<Void> pvAttribute,
  int cbAttribute,
);

/// Native window chrome tweaks that window_manager 0.5.x does not cover:
/// forcing a dark Windows title bar even when Windows itself is set to the
/// light app theme (window_manager.setBrightness only honours the system theme).
class WindowChrome {
  static const String _windowTitle = 'VideoCompressor — сжатие видео для Discord';

  static final DynamicLibrary? _user32 =
      Platform.isWindows ? DynamicLibrary.open('user32.dll') : null;
  static final DynamicLibrary? _dwmapi =
      Platform.isWindows ? DynamicLibrary.open('dwmapi.dll') : null;

  static final _FindWindowWDart? _findWindowW =
      _user32?.lookupFunction<_FindWindowWNative, _FindWindowWDart>('FindWindowW');
  static final _DwmSetWindowAttributeDart? _dwmSetWindowAttribute =
      _dwmapi?.lookupFunction<_DwmSetWindowAttributeNative, _DwmSetWindowAttributeDart>(
    'DwmSetWindowAttribute',
  );

  static void _applyOnce() {
    if (!Platform.isWindows) return;
    final findWindow = _findWindowW;
    final setAttribute = _dwmSetWindowAttribute;
    if (findWindow == null || setAttribute == null) return;

    final title = _windowTitle.toNativeUtf16();
    final dark = calloc<Int32>();
    try {
      final hwnd = findWindow(nullptr, title);
      if (hwnd == 0) return;

      dark.value = 1;
      // DWMWA_USE_IMMERSIVE_DARK_MODE: attribute 20 on Windows 10 2004+,
      // legacy attribute 19 on earlier Windows 10 builds. This is all we set:
      // custom caption/text colors (attributes 35/36) are Windows 11-only and
      // on Windows 10 DWM they can paint an ugly background box behind the
      // title text, so the standard dark title bar palette is used instead.
      final hr = setAttribute(hwnd, 20, dark.cast<Void>(), 4);
      if (hr != 0) {
        setAttribute(hwnd, 19, dark.cast<Void>(), 4);
      }
    } catch (_) {
      // Purely cosmetic; never break startup because of the title bar.
    } finally {
      calloc.free(title);
      calloc.free(dark);
    }
  }

  /// Call right after the window is shown. Retries briefly because the native
  /// title is set asynchronously by window_manager.
  static Future<void> applyDarkTitleBar() async {
    if (!Platform.isWindows) return;
    _applyOnce();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _applyOnce();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    _applyOnce();
  }
}
