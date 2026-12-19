import 'dart:async';
import 'dart:io';

import 'package:tray_manager/tray_manager.dart';

import '../app_controller.dart';
import '../logger.dart';
import 'autostart_service.dart';

/// System tray icon + menu. [TrayService] is kept alive by main().
class TrayService with TrayListener {
  TrayService({
    required this.controller,
    required this.autostart,
    required this.log,
    required this.onExit,
  });

  final AppController controller;
  final AutostartService autostart;
  final Clip8Log log;
  final Future<void> Function() onExit;

  static const _keyShow = 'show';
  static const _keyOpenSource = 'open_source';
  static const _keyOpenOutput = 'open_output';
  static const _keyAutostart = 'autostart';
  static const _keyExit = 'exit';

  Future<void> init() async {
    trayManager.addListener(this);
    try {
      // tray_manager expects .ico on Windows and .png on macOS/Linux.
      final iconPath = Platform.isWindows ? 'assets/icons/tray_icon.ico' : 'assets/icons/tray_icon.png';
      await trayManager.setIcon(iconPath);
      await trayManager.setToolTip('VideoCompressor — сжатие видео для Discord (${controller.hotkeyDisplay})');
    } catch (error) {
      log.error('tray icon init failed', error);
    }
    await rebuildMenu();
  }

  Future<void> rebuildMenu() async {
    bool autostartEnabled = false;
    try {
      autostartEnabled = await autostart.isEnabled();
    } catch (_) {}
    final menu = Menu(items: [
      MenuItem(key: _keyShow, label: 'Открыть VideoCompressor'),
      MenuItem.separator(),
      MenuItem(key: _keyOpenSource, label: 'Открыть последнюю папку'),
      MenuItem(key: _keyOpenOutput, label: 'Открыть готовые файлы'),
      MenuItem.separator(),
      MenuItem.checkbox(
        key: _keyAutostart,
        label: 'Запускать при входе в систему',
        checked: autostartEnabled,
      ),
      MenuItem.separator(),
      MenuItem(key: _keyExit, label: 'Выход'),
    ]);
    try {
      await trayManager.setContextMenu(menu);
    } catch (error) {
      log.error('tray menu setup failed', error);
    }
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(controller.handleShowRequest());
  }

  @override
  void onTrayIconRightMouseDown() {
    if (!Platform.isLinux) {
      unawaited(trayManager.popUpContextMenu());
    }
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    switch (menuItem.key) {
      case _keyShow:
        unawaited(controller.handleShowRequest());
      case _keyOpenSource:
        unawaited(controller.openLastFolder());
      case _keyOpenOutput:
        unawaited(controller.openOutputFolder());
      case _keyAutostart:
        unawaited(_toggleAutostart(menuItem));
      case _keyExit:
        unawaited(onExit());
    }
  }

  Future<void> _toggleAutostart(MenuItem menuItem) async {
    final target = !(menuItem.checked ?? false);
    final ok = await autostart.setEnabled(target);
    if (!ok) {
      controller.reportExternalError(
        target
            ? 'Не удалось включить автозапуск. Проверьте права на папку автозагрузки.'
            : 'Не удалось отключить автозапуск.',
      );
    }
    await rebuildMenu();
  }

  Future<void> disposeTray() async {
    trayManager.removeListener(this);
    try {
      await trayManager.destroy();
    } catch (_) {}
  }
}
