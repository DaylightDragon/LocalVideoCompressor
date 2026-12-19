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
    final captionColor = calloc<Uint32>();
    final textColor = calloc<Uint32>();
    try {
      final hwnd = findWindow(nullptr, title);
      if (hwnd == 0) return;

      dark.value = 1;
      // DWMWA_USE_IMMERSIVE_DARK_MODE: attribute 20 on Windows 10 2004+,
      // legacy attribute 19 on earlier Windows 10 builds.
      var hr = setAttribute(hwnd, 20, dark.cast<Void>(), 4);
      if (hr != 0) {
        hr = setAttribute(hwnd, 19, dark.cast<Void>(), 4);
      }

      // Windows 11 only: match the caption to the app header (#141720) and
      // keep caption text light (#E6EAF5). On Windows 10 these calls are
      // harmless no-ops while attribute 20 above still darkens the title bar.
      captionColor.value = 0x00201714; // COLORREF = 0x00BBGGRR
      textColor.value = 0x00F5EAE6;
      setAttribute(hwnd, 35, captionColor.cast<Void>(), 4); // DWMWA_CAPTION_COLOR
      setAttribute(hwnd, 36, textColor.cast<Void>(), 4); // DWMWA_TEXT_COLOR
    } catch (_) {
      // Purely cosmetic; never break startup because of the title bar.
    } finally {
      calloc.free(title);
      calloc.free(dark);
      calloc.free(captionColor);
      calloc.free(textColor);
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
