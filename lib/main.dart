import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'app_controller.dart';
import 'config_store.dart';
import 'desktop/autostart_service.dart';
import 'desktop/hotkey_service.dart';
import 'desktop/linux_desktop_entry.dart';
import 'desktop/single_instance.dart';
import 'desktop/tray_service.dart';
import 'ffmpeg.dart';
import 'l10n.dart';
import 'logger.dart';
import 'platform/android_native.dart';

class _MainWindowListener with WindowListener {
  _MainWindowListener(this.onClose);
  final VoidCallback onClose;

  @override
  void onWindowClose() => onClose();
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // Streaming editor playback (libmpv: audio + hardware decoding).
  MediaKit.ensureInitialized();

  // Detect the UI language from the system locale: Russian systems get
  // Russian, every other language falls back to English. Resolved before the
  // controller, tray or window are created so all text uses one language.
  // VIDEOCOMPRESSOR_LANG=en|ru can override it (handy for testing/screenshots).
  final systemLocale = WidgetsBinding.instance.platformDispatcher.locale;
  final override = Platform.environment['VIDEOCOMPRESSOR_LANG']?.trim().toLowerCase();
  final languageCode =
      (override == kLanguageEnglish || override == kLanguageRussian)
          ? override!
          : resolveLanguageCode(systemLocale);
  S = AppStrings.forLanguageCode(languageCode);

  if (Platform.isAndroid) {
    await _runAndroid(args, systemLocale);
    return;
  }

  final paths = AppPaths.resolve();
  final log = Clip8Log(paths.logFile);
  final sessionType = (Platform.environment['XDG_SESSION_TYPE'] ?? '').trim();
  final sessionPart = sessionType.isEmpty ? '' : ', session=$sessionType';
  log.info('--- VideoCompressor startup (${Platform.operatingSystem} ${Platform.version.split(' ').first}, locale=${systemLocale.toLanguageTag()}, ui=${S.languageCode}$sessionPart) ---');

  ensureLinuxDesktopEntry(log: log);

  final launchHidden = isBackgroundLaunchArgs(args);

  // Single instance: a second manual launch asks the running VideoCompressor
  // to show itself; an autostart launch keeps an already running instance
  // hidden instead of popping its window up.
  final single = SingleInstanceService();
  final isFirst = await single.start(command: launchHidden ? 'noop' : 'show');
  if (!isFirst) {
    log.info(launchHidden
        ? 'second background launch detected; existing instance left unchanged'
        : 'second instance detected; asked the existing instance to show');
    exit(0);
  }

  final controller = AppController(paths: paths, log: log);
  await controller.init();

  await windowManager.ensureInitialized();
  final options = WindowOptions(
    size: const Size(1040, 780),
    minimumSize: const Size(900, 700),
    center: true,
    title: S.windowTitle,
    backgroundColor: const Color(0xFF141720),
    skipTaskbar: launchHidden,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: false,
  );
  await windowManager.waitUntilReadyToShow(options, () {});
  // Remove the native outline/resize frame so no dark border surrounds the
  // Flutter view; resizing is handled by DragToResizeArea on all edges.
  await windowManager.setAsFrameless();
  var hiddenInTray = launchHidden;
  if (launchHidden) {
    // Login autostart: stay in the tray without flashing the window. The
    // native runners also skip their initial auto-show on --autostart/--hidden.
    // Show it later from the tray, the global hotkey (X11), or by launching
    // the app again (single-instance activation).
    log.info('background startup: window left hidden until requested');
    try {
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
    } catch (error) {
      log.error('background startup: hiding window failed', error);
    }
  } else {
    await windowManager.show();
    await windowManager.focus();
  }

  var exiting = false;

  Future<void> showMainWindow() async {
    hiddenInTray = false;
    try {
      await windowManager.setSkipTaskbar(false);
      if (await windowManager.isMinimized()) {
        await windowManager.restore();
      }
      await windowManager.show();
      await windowManager.focus();
      } catch (error) {
      log.error('show window failed', error);
    }
  }

  Future<void> hideMainWindow() async {
    if (exiting) return;
    hiddenInTray = true;
    try {
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
    } catch (error) {
      log.error('hide window failed', error);
    }
    // Lets the editor pause live playback instead of leaving audio running
    // while the app sits in the tray.
    controller.notifyWindowHidden();
  }

  controller.showWindow = showMainWindow;
  controller.hideWindow = hideMainWindow;
  controller.isWindowVisible = () async {
    if (hiddenInTray) return false;
    try {
      return await windowManager.isVisible();
    } catch (_) {
      return true;
    }
  };

  // Closing the window only hides it to the tray; the hotkey must keep working.
  final windowListener = _MainWindowListener(() => unawaited(hideMainWindow()));
  await windowManager.setPreventClose(true);
  windowManager.addListener(windowListener);

  // Global hotkey (Alt+Numpad7 by default). It works as a toggle: when VideoCompressor
  // is visible AND focused, pressing it again hides the window back to the
  // tray; otherwise it shows/focuses the window (or just brings a running
  // compression back to the front).
  final hotkeyService = HotkeyService();

  Future<void> handleHotkeyToggle() async {
    if (exiting) return;
    var visible = false;
    var focused = false;
    try {
      visible = !hiddenInTray && await windowManager.isVisible();
      focused = visible && await windowManager.isFocused();
    } catch (error) {
      log.error('hotkey: focus check failed', error);
    }
    if (visible && focused) {
      log.info('hotkey: window is focused, hiding to tray (toggle)');
      await hideMainWindow();
      return;
    }
    await controller.revealWindow();
  }

  controller.hotkeyRegisterer = (spec, _, {bool forcePrompt = false}) =>
      hotkeyService.register(spec, () {
        log.info('hotkey: activation received');
        unawaited(handleHotkeyToggle());
      }, forcePrompt: forcePrompt);
  controller.hotkeyUnregisterer = hotkeyService.unregister;
  controller.hotkeySuspender = hotkeyService.suspend;
  // Don't block the first frame on the Wayland GlobalShortcuts portal: the
  // desktop permission dialog is shown asynchronously and may wait for the
  // user while the app window is already visible.
  unawaited(controller.resumeCurrentHotkey());

  final autostart = AutostartService(log: log);
  late final TrayService tray;

  Future<void> exitApp() async {
    if (exiting) return;
    if (controller.isBusy) {
      final context = appNavigatorKey.currentContext;
      bool confirmed = false;
      if (context != null) {
        final answer = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(S.exitBusyTitle),
            content: Text(S.exitBusyBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: Text(S.stay),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(S.cancelAndExit),
              ),
            ],
          ),
        );
        confirmed = answer ?? false;
      }
      if (!confirmed) return;
      controller.cancelCurrent();
      await Future<void>.delayed(const Duration(milliseconds: 350));
    }

    exiting = true;
    log.info('exit requested');
    try {
      await hotkeyService.unregister();
    } catch (_) {}
    try {
      await tray.disposeTray();
    } catch (_) {}
    await single.dispose();
    controller.dispose();
    windowManager.removeListener(windowListener);
    try {
      await windowManager.setPreventClose(false);
      await windowManager.destroy();
    } catch (_) {}
    exit(0);
  }

  tray = TrayService(controller: controller, autostart: autostart, log: log, onExit: exitApp);
  await tray.init();

  // Commands from a second launch (show the window / refresh newest file).
  single.commands.listen((command) {
    if (command == 'show') {
      unawaited(controller.handleShowRequest());
    }
  });

  runApp(Clip8App(controller: controller));
}

/// Mobile bootstrap: no desktop window/tray/hotkey/autostart services, app
/// files live in path_provider directories and FFmpeg comes from the bundled
/// native libraries extracted into nativeLibraryDir.
Future<void> _runAndroid(List<String> args, Locale systemLocale) async {
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFFF1F2F4),
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  final support = await getApplicationSupportDirectory();
  final temp = await getTemporaryDirectory();
  Directory? external;
  try {
    external = await getExternalStorageDirectory();
  } catch (_) {}
  AppRuntimePaths.supportDir = support;
  AppRuntimePaths.tempDir = temp;
  AppRuntimePaths.externalFilesDir = external;

  final nativeLibraryDir = await AndroidNative.init();
  FfmpegLocator.setAndroidNativeLibraryDir(nativeLibraryDir);

  final paths = AppPaths.resolve();
  final log = Clip8Log(paths.logFile);
  log.info(
    '--- VideoCompressor Android startup (${Platform.operatingSystem} '
    '${Platform.version.split(' ').first}, locale=${systemLocale.toLanguageTag()}, '
    'ui=${S.languageCode}, nativeLib=$nativeLibraryDir) ---',
  );

  final controller = AppController(paths: paths, log: log);
  await controller.init();
  runApp(Clip8App(controller: controller));
}
