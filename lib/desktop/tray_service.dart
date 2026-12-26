import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';

import '../app_controller.dart';
import '../l10n.dart';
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

  static const MethodChannel _trayChannel = MethodChannel('tray_manager');
  // Stable StatusNotifierItem id on Linux. tray_manager 0.5.3 passes a random
  // shortid to app_indicator_new, and KDE Plasma stores the per-application
  // tray visibility ("Always show" etc.) keyed by this id — so a random id
  // made the setting reset on every launch.
  static const String _linuxTrayId = 'videocompressor';

  Future<void> init() async {
    trayManager.addListener(this);
    try {
      // tray_manager expects .ico on Windows and .png on macOS/Linux.
      final iconPath = Platform.isWindows ? 'assets/icons/tray_icon.ico' : 'assets/icons/tray_icon.png';
      if (Platform.isLinux) {
        final resolvedIcon = p.joinAll([
          p.dirname(Platform.resolvedExecutable),
          'data/flutter_assets',
          iconPath,
        ]);
        await _trayChannel.invokeMethod('setIcon', {
          'id': _linuxTrayId,
          'iconPath': resolvedIcon,
          'isTemplate': false,
          'iconPosition': 'left',
          'iconSize': 18,
        });
      } else {
        await trayManager.setIcon(iconPath);
        await trayManager.setToolTip(S.trayTooltip(controller.hotkeyDisplay));
      }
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
      MenuItem(key: _keyShow, label: S.trayOpenApp),
      MenuItem.separator(),
      MenuItem(key: _keyOpenSource, label: S.trayOpenLastFolder),
      MenuItem(key: _keyOpenOutput, label: S.trayOpenOutput),
      MenuItem.separator(),
      MenuItem.checkbox(
        key: _keyAutostart,
        label: S.trayAutostart,
        checked: autostartEnabled,
      ),
      MenuItem.separator(),
      MenuItem(key: _keyExit, label: S.trayExit),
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
        target ? S.autostartEnableFailed : S.autostartDisableFailed,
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
