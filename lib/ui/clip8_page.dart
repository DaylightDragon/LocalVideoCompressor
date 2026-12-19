import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart' show HotKeyModifier;
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../desktop/hotkey_service.dart';
import '../formatting.dart';
import '../models.dart';
import 'file_browser.dart';
import 'widgets.dart';

class Clip8Page extends StatefulWidget {
  const Clip8Page({super.key, required this.controller});

  final AppController controller;

  @override
  State<Clip8Page> createState() => _VideoCompressorPageState();
}

class _VideoCompressorPageState extends State<Clip8Page> {
  final FocusNode _rootFocus = FocusNode(debugLabel: 'clip8-root');
  final GlobalKey<FileBrowserState> _browserKey = GlobalKey<FileBrowserState>();
  bool _hotkeyDialogOpen = false;
  bool _customLimitDialogOpen = false;
  bool _draggingFiles = false;

  AppController get c => widget.controller;

  @override
  void dispose() {
    _rootFocus.dispose();
    super.dispose();
  }

  void _refocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final browser = _browserKey.currentState;
      if (browser != null) {
        browser.requestFocus();
      } else {
        _rootFocus.requestFocus();
      }
    });
  }

  void _handleEnter() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen) return;
    if (c.phase == AppPhase.idle) {
      // Folders/non-video entries are consumed by the file browser; a
      // highlighted video falls through here and starts compression.
      final consumed = _browserKey.currentState?.activateHighlighted() ?? false;
      if (consumed) return;
      if (c.selectedPath != null && c.selectedFile != null && !c.isScanning) {
        unawaited(c.compressSelected());
      }
    } else if (c.phase == AppPhase.result) {
      if (!c.copyingResult && !c.openingDiscord) {
        unawaited(c.copyAndOpenDiscord());
      }
    }
  }

  void _handleEscape() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen) return;
    if (c.isBusy) {
      c.cancelCurrent();
    } else {
      unawaited(c.hideToTray());
    }
  }

  void _handleRefresh() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen) return;
    if (c.phase == AppPhase.idle) {
      final browser = _browserKey.currentState;
      if (browser != null) {
        unawaited(browser.reload());
      } else {
        unawaited(c.refreshFiles(selectNewest: true));
      }
    }
  }

  Future<void> _pickFile() async {
    if (!c.canEdit) return;
    try {
      final sourceExists = Directory(c.config.sourceFolder).existsSync();
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: 'Видео', extensions: kVideoExtensions.toList()..sort()),
        ],
        initialDirectory: sourceExists ? c.config.sourceFolder : null,
        confirmButtonText: 'Выбрать',
      );
      if (file != null) {
        await c.selectFile(file.path);
        final browser = _browserKey.currentState;
        if (browser != null) {
          await browser.navigateTo(p.dirname(file.path));
        }
      }
    } catch (error) {
      c.reportExternalError('Не удалось открыть диалог выбора файла: $error');
    }
    _refocus();
  }

  Future<void> _pickFolder() async {
    if (!c.canEdit) return;
    try {
      final sourceExists = Directory(c.config.sourceFolder).existsSync();
      final folder = await getDirectoryPath(
        initialDirectory: sourceExists ? c.config.sourceFolder : null,
        confirmButtonText: 'Выбрать папку',
      );
      if (folder != null) {
        await c.changeSourceFolder(folder);
      }
    } catch (error) {
      c.reportExternalError('Не удалось открыть диалог выбора папки: $error');
    }
    _refocus();
  }

  Future<void> _editHotkey() async {
    if (!c.canEdit) return;
    // Release the current global hotkey while recording so pressing it does
    // not toggle the window instead of reaching the dialog. The flag also
    // suppresses the "not registered" banner while we intentionally hold it.
    _hotkeyDialogOpen = true;
    await c.suspendHotkey();
    if (!mounted) {
      _hotkeyDialogOpen = false;
      return;
    }
    String? newSpec;
    try {
      newSpec = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _HotkeyDialog(initialSpec: c.activeHotkeySpec),
      );
    } finally {
      _hotkeyDialogOpen = false;
    }
    if (!mounted) return;

    String? error;
    if (newSpec == null) {
      await c.resumeCurrentHotkey();
    } else {
      error = await c.applyNewHotkey(newSpec);
    }
    if (!mounted) return;
    if (error != null) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(error, style: const TextStyle(fontWeight: FontWeight.w600)),
          behavior: SnackBarBehavior.floating,
          backgroundColor: ClipColors.danger,
          duration: const Duration(seconds: 6),
        ),
      );
    }
    _refocus();
  }

  void _setCustomLimitDialogOpen(bool open) {
    if (!mounted) return;
    setState(() => _customLimitDialogOpen = open);
  }

  void _showSnack(String message, {bool error = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(fontWeight: FontWeight.w600)),
        backgroundColor: error ? ClipColors.danger : ClipColors.ink,
        duration: Duration(seconds: error ? 5 : 3),
      ),
    );
  }

  Future<void> _handleDroppedItems(List<DropItem> items) async {
    if (items.isEmpty) return;
    if (c.isBusy) {
      _showSnack(
        'Сейчас идёт сжатие — дождитесь завершения или отмените его (Esc), затем перетащите файл.',
        error: true,
      );
      return;
    }

    final paths = items.map((item) => item.path).where((path) => path.isNotEmpty).toList();
    String? videoPath;
    String? directoryPath;
    String? rejectedName;
    for (final path in paths) {
      FileSystemEntityType type;
      try {
        type = FileSystemEntity.typeSync(path);
      } catch (_) {
        type = FileSystemEntityType.notFound;
      }
      if (type == FileSystemEntityType.directory) {
        directoryPath ??= path;
        continue;
      }
      if (type != FileSystemEntityType.file) continue;
      final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
      if (kVideoExtensions.contains(ext)) {
        videoPath ??= path;
      } else {
        rejectedName ??= p.basename(path);
      }
    }

    if (videoPath != null) {
      final name = p.basename(videoPath);
      final inCurrentFolder = _browserKey.currentState?.isPathInCurrentFolder(videoPath) ?? false;
      final ok = await c.selectDroppedFile(videoPath);
      if (!mounted) return;
      if (ok) {
        _showSnack(
          inCurrentFolder
              ? 'Выбран файл «$name»'
              : 'Выбран файл «$name» из другой папки — можно сразу нажимать «Сжать»',
        );
        _refocus();
      } else {
        _showSnack('Не удалось выбрать файл «$name».', error: true);
      }
      return;
    }

    if (directoryPath != null) {
      final browser = _browserKey.currentState;
      if (browser != null) {
        await browser.navigateTo(directoryPath);
        _refocus();
      }
      return;
    }

    _showSnack(
      rejectedName != null
          ? '«$rejectedName» не поддерживается. Перетащите видеофайл: mp4, mov, mkv, webm, avi и т.п.'
          : 'Не удалось распознать перетаскиваемый объект.',
      error: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      enable: !_hotkeyDialogOpen && !_customLimitDialogOpen,
      onDragEntered: (_) {
        if (!_draggingFiles) setState(() => _draggingFiles = true);
      },
      onDragExited: (_) {
        if (_draggingFiles) setState(() => _draggingFiles = false);
      },
      onDragDone: (details) {
        if (_draggingFiles) setState(() => _draggingFiles = false);
        unawaited(_handleDroppedItems(details.files));
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.enter): _handleEnter,
          const SingleActivator(LogicalKeyboardKey.numpadEnter): _handleEnter,
          const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
          const SingleActivator(LogicalKeyboardKey.f5): _handleRefresh,
          const SingleActivator(LogicalKeyboardKey.keyO, control: true): () => unawaited(_pickFile()),
        },
        child: Focus(
          focusNode: _rootFocus,
          child: Scaffold(
            backgroundColor: ClipColors.bgTop,
            body: AnimatedBuilder(
              animation: c,
              builder: (context, _) {
                final notice = c.systemNotice;
                final showNotice = notice != null && !_hotkeyDialogOpen;
                return ColoredBox(
                  color: ClipColors.bgTop,
                  child: Column(
                    children: [
                      _Header(
                        controller: c,
                        onHotkeyTap: () => unawaited(_editHotkey()),
                      ),
                      Expanded(
                        child: Stack(
                          children: [
                            Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 1320),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                                  child: Column(
                                    children: [
                                      if (showNotice) ...[
                                        _NoticeBanner(text: notice),
                                        const SizedBox(height: 8),
                                      ],
                                      Expanded(
                                        child: Stack(
                                          children: [
                                            Column(
                                              children: [
                                                _SettingsBar(
                                                  controller: c,
                                                  onPickFolder: () => unawaited(_pickFolder()),
                                                  onPickFile: () => unawaited(_pickFile()),
                                                  onRefocus: _refocus,
                                                  onLimitDialogVisibility: _setCustomLimitDialogOpen,
                                                ),
                                                const SizedBox(height: 10),
                                                Expanded(
                                                  child: FileBrowser(
                                                    key: _browserKey,
                                                    controller: c,
                                                    enabled: c.canEdit,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            // On the result screen a click anywhere in the
                                            // settings bar or file browser dismisses the result
                                            // and returns to picking the next file.
                                            if (c.phase == AppPhase.result)
                                              Positioned.fill(
                                                child: Semantics(
                                                  button: true,
                                                  label: 'Вернуться к выбору файла',
                                                  child: MouseRegion(
                                                    cursor: SystemMouseCursors.click,
                                                    child: GestureDetector(
                                                      behavior: HitTestBehavior.opaque,
                                                      onTap: () {
                                                        c.resetToIdleAndRefresh();
                                                        _refocus();
                                                      },
                                                      child: const SizedBox.expand(),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      if (c.phase == AppPhase.result)
                                        MouseRegion(
                                          cursor: SystemMouseCursors.click,
                                          child: GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: () {
                                              c.resetToIdleAndRefresh();
                                              _refocus();
                                            },
                                            child: _DetailsStrip(controller: c),
                                          ),
                                        )
                                      else
                                        _DetailsStrip(controller: c),
                                      const SizedBox(height: 8),
                                      _ActionPanel(controller: c, onRefocus: _refocus),
                                      const SizedBox(height: 6),
                                      const _Footer(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (_draggingFiles)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: _DropOverlay(busy: c.isBusy),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.onHotkeyTap});

  final AppController controller;
  final VoidCallback onHotkeyTap;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final registered = c.hotkeyRegistered;
    final chipFg = registered ? const Color(0xFFE2E7F2) : const Color(0xFFFFD38A);
    final chipBorder = registered
        ? const Color(0xFF3A4359)
        : const Color(0xFFFFB74D).withValues(alpha: 0.6);
    final dotColor = registered ? const Color(0xFF62D19A) : const Color(0xFFFFB74D);
    final tooltip = registered
        ? 'Глобальная горячая клавиша: открывает VideoCompressor поверх любого окна. '
            'Повторное нажатие, когда окно VideoCompressor в фокусе, прячет его обратно в трей. '
            'Нажмите, чтобы изменить сочетание.'
        : 'Горячая клавиша не зарегистрирована (вероятно, занята другой программой). '
            'Нажмите, чтобы выбрать другое сочетание, или открывайте VideoCompressor из трея.';
    final radius = BorderRadius.circular(3);

    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: ClipColors.headerStart,
        border: Border(bottom: BorderSide(color: Color(0xFF2B3244))),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: Image.asset(
              'assets/icons/app_icon.png',
              width: 30,
              height: 30,
              filterQuality: FilterQuality.high,
            ),
          ),
          const SizedBox(width: 10),
          const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'VideoCompressor',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14.8,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.25,
                  height: 1.0,
                ),
              ),
              SizedBox(height: 3),
              Text(
                'ЛОКАЛЬНЫЙ КОМПРЕССОР ВИДЕО ДЛЯ DISCORD',
                style: TextStyle(
                  color: Color(0xFF8C97B0),
                  fontSize: 8.4,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.15,
                  height: 1.0,
                ),
              ),
            ],
          ),
          const Spacer(),
          Tooltip(
            message: tooltip,
            waitDuration: const Duration(milliseconds: 400),
            child: Material(
              color: const Color(0xFF1D2332),
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: BorderSide(color: chipBorder),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onHotkeyTap,
                hoverColor: Colors.white.withValues(alpha: 0.06),
                splashColor: Colors.white.withValues(alpha: 0.09),
                child: SizedBox(
                  height: 30,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Icon(Icons.keyboard_rounded, size: 14, color: chipFg.withValues(alpha: 0.8)),
                        const SizedBox(width: 6),
                        Text(
                          c.hotkeyDisplay,
                          style: TextStyle(
                            color: chipFg,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Icon(Icons.edit_outlined, size: 12.5, color: chipFg.withValues(alpha: 0.7)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: text,
      waitDuration: const Duration(milliseconds: 500),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: ClipColors.warningBg,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: ClipColors.warningBorder),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.info_outline_rounded, size: 14.5, color: ClipColors.warning),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFF7D4A08),
                  fontSize: 11.8,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Settings bar: source folder, target limit, resolution ceiling
// ---------------------------------------------------------------------------

class _DropdownOption<T> {
  const _DropdownOption(this.value, this.label);
  final T value;
  final String label;
}

class _SettingsBar extends StatelessWidget {
  const _SettingsBar({
    required this.controller,
    required this.onPickFolder,
    required this.onPickFile,
    required this.onRefocus,
    required this.onLimitDialogVisibility,
  });

  final AppController controller;
  final VoidCallback onPickFolder;
  final VoidCallback onPickFile;
  final VoidCallback onRefocus;
  final ValueChanged<bool> onLimitDialogVisibility;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final editable = c.canEdit;
    final folder = c.config.sourceFolder;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      decoration: cardDecoration(radius: 4, elevated: false),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: '$folder\nНажмите, чтобы выбрать другую исходную папку',
              waitDuration: const Duration(milliseconds: 500),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(3),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: editable ? onPickFolder : null,
                  hoverColor: ClipColors.hover,
                  splashColor: ClipColors.accent.withValues(alpha: 0.07),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                    child: Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: ClipColors.folderSoft,
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(color: const Color(0xFFE4D8BE)),
                          ),
                          child: const Icon(Icons.folder_open_rounded, size: 16, color: ClipColors.folder),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                c.isScanning ? 'ИСХОДНАЯ ПАПКА · ОБНОВЛЯЮ…' : 'ИСХОДНАЯ ПАПКА',
                                style: const TextStyle(
                                  color: ClipColors.muted,
                                  fontSize: 9.2,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.9,
                                  height: 1.1,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                folder,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: ClipColors.text,
                                  fontSize: 12.6,
                                  fontWeight: FontWeight.w600,
                                  height: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _LimitDropdown(
            controller: c,
            onRefocus: onRefocus,
            onDialogVisibility: onLimitDialogVisibility,
          ),
          const SizedBox(width: 6),
          _CeilingDropdown(controller: c, onRefocus: onRefocus),
          const SizedBox(width: 6),
          SecondaryButton(
            label: 'Папка',
            icon: Icons.drive_folder_upload_outlined,
            onPressed: editable ? onPickFolder : null,
            height: 32,
            fontSize: 12.2,
            iconSize: 15,
            horizontalPadding: 10,
            tooltip: 'Выбрать исходную папку с видео',
          ),
          const SizedBox(width: 6),
          SecondaryButton(
            label: 'Файл',
            icon: Icons.video_file_outlined,
            onPressed: editable ? onPickFile : null,
            height: 32,
            fontSize: 12.2,
            iconSize: 15,
            horizontalPadding: 10,
            tooltip: 'Выбрать конкретный видеофайл через системный диалог (Ctrl+O)',
          ),
        ],
      ),
    );
  }
}

class _LimitDropdown extends StatelessWidget {
  const _LimitDropdown({
    required this.controller,
    required this.onRefocus,
    required this.onDialogVisibility,
  });
  final AppController controller;
  final VoidCallback onRefocus;
  final ValueChanged<bool> onDialogVisibility;

  static const double _customSizeValue = -1;

  Future<void> _handleSelected(BuildContext context, double value) async {
    final c = controller;
    if (value > 0) {
      await c.setTargetMB(value);
      onRefocus();
      return;
    }
    onDialogVisibility(true);
    double? custom;
    try {
      custom = await showDialog<double>(
        context: context,
        builder: (_) => _CustomLimitDialog(initialMB: c.targetMB),
      );
    } finally {
      onDialogVisibility(false);
    }
    if (custom != null) {
      await c.setTargetMB(custom);
    }
    onRefocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final enabled = c.canEdit;
    return _MenuDropdown<double>(
      icon: Icons.tune_rounded,
      label: 'Лимит',
      value: formatTargetLabel(c.targetMB),
      tooltip: 'Лимит размера файла для Discord. По умолчанию 20 МБ (лимит сервера без бустов); доступны '
          '8, 10, 12, 20, 25, 50 и 100 МБ, а также пункт «Другой размер…». Выбор запоминается между запусками. '
          'Сжатие всегда целится чуть ниже лимита.',
      enabled: enabled,
      selected: c.targetMB,
      options: [
        for (final value in c.targetOptions) _DropdownOption<double>(value, formatTargetLabel(value)),
        const _DropdownOption<double>(_customSizeValue, 'Другой размер…'),
      ],
      onSelected: (value) => unawaited(_handleSelected(context, value)),
    );
  }
}

class _CustomLimitDialog extends StatefulWidget {
  const _CustomLimitDialog({required this.initialMB});

  final double initialMB;

  @override
  State<_CustomLimitDialog> createState() => _CustomLimitDialogState();
}

class _CustomLimitDialogState extends State<_CustomLimitDialog> {
  late final TextEditingController _textController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: formatTarget(widget.initialMB));
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _apply() {
    final raw = _textController.text.trim().replaceAll(',', '.');
    final parsed = double.tryParse(raw);
    if (parsed == null || !parsed.isFinite) {
      setState(() => _error = 'Введите число, например 45 или 49,5.');
      return;
    }
    if (parsed < 0.5 || parsed > 2000) {
      setState(() => _error = 'Допустимый диапазон: от 0,5 до 2000 МБ.');
      return;
    }
    final normalized = double.parse(parsed.toStringAsFixed(1));
    Navigator.of(context).pop(normalized);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
      },
      child: Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: const BorderSide(color: ClipColors.borderStrong),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: ClipColors.accentSoft,
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: ClipColors.accentBorder),
                      ),
                      child: const Icon(Icons.tune_rounded, size: 17, color: ClipColors.accent),
                    ),
                    const SizedBox(width: 9),
                    const Expanded(
                      child: Text(
                        'Другой размер файла',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ClipColors.text),
                      ),
                    ),
                    IconAction(
                      icon: Icons.close_rounded,
                      tooltip: 'Закрыть',
                      size: 28,
                      iconSize: 18,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'Лимит в мегабайтах: 1 МБ = 1 000 000 байт, шаг — 0,1 МБ. '
                  'Готовый файл гарантированно не превысит это значение (кодирование целится примерно в 96,5% лимита).',
                  style: TextStyle(fontSize: 12.0, color: ClipColors.textSecondary, height: 1.35),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _textController,
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                    LengthLimitingTextInputFormatter(8),
                  ],
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ClipColors.text,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _apply(),
                  decoration: InputDecoration(
                    hintText: '49,5',
                    suffixText: 'МБ',
                    errorText: _error,
                    filled: true,
                    fillColor: ClipColors.field,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 12),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: ClipColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: ClipColors.accent, width: 1.4),
                    ),
                    errorBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: ClipColors.danger),
                    ),
                    focusedErrorBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(3),
                      borderSide: const BorderSide(color: ClipColors.danger, width: 1.4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    SecondaryButton(
                      label: 'Отмена',
                      onPressed: () => Navigator.of(context).pop(),
                      height: 34,
                      fontSize: 12.4,
                      horizontalPadding: 12,
                    ),
                    const SizedBox(width: 6),
                    PrimaryButton(
                      label: 'Применить',
                      icon: Icons.check_rounded,
                      onPressed: _apply,
                      height: 34,
                      fontSize: 12.6,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CeilingDropdown extends StatelessWidget {
  const _CeilingDropdown({required this.controller, required this.onRefocus});
  final AppController controller;
  final VoidCallback onRefocus;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final enabled = c.canEdit;
    return _MenuDropdown<int>(
      icon: Icons.aspect_ratio_rounded,
      label: 'Потолок',
      value: formatResolutionCeiling(c.config.maxHeight),
      tooltip: 'Потолок разрешения результата. VideoCompressor не апскейлит: если исходник меньше, он останется как есть. '
          'Меньший потолок даёт более чистую картинку в пределах того же лимита.',
      enabled: enabled,
      selected: c.config.maxHeight,
      options: [
        for (final height in c.maxHeightOptions) _DropdownOption<int>(height, formatResolutionCeiling(height)),
      ],
      onSelected: (value) {
        unawaited(c.setMaxHeight(value));
        onRefocus();
      },
    );
  }
}

class _MenuDropdown<T> extends StatelessWidget {
  const _MenuDropdown({
    required this.icon,
    required this.label,
    required this.value,
    required this.tooltip,
    required this.enabled,
    required this.selected,
    required this.options,
    required this.onSelected,
  });

  final IconData icon;
  final String label;
  final String value;
  final String tooltip;
  final bool enabled;
  final T selected;
  final List<_DropdownOption<T>> options;
  final ValueChanged<T> onSelected;

  bool _isSelected(T value) {
    if (value is double && selected is double) {
      return ((value as double) - (selected as double)).abs() < 0.001;
    }
    return value == selected;
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: PopupMenuButton<T>(
        enabled: enabled,
        tooltip: '',
        position: PopupMenuPosition.under,
        onSelected: onSelected,
        itemBuilder: (context) => [
          for (final option in options)
            PopupMenuItem<T>(
              value: option.value,
              height: 34,
              child: Row(
                children: [
                  SizedBox(
                    width: 20,
                    child: _isSelected(option.value)
                        ? const Icon(Icons.check_rounded, size: 15, color: ClipColors.accent)
                        : null,
                  ),
                  Text(
                    option.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: _isSelected(option.value) ? FontWeight.w700 : FontWeight.w500,
                      color: ClipColors.text,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: enabled ? Colors.white : ClipColors.field,
              borderRadius: BorderRadius.circular(3),
              border: Border.all(color: enabled ? ClipColors.border : ClipColors.divider),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14.5, color: enabled ? ClipColors.muted : ClipColors.faint),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.2,
                    fontWeight: FontWeight.w500,
                    color: enabled ? ClipColors.muted : ClipColors.faint,
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: enabled ? ClipColors.text : ClipColors.faint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 1),
                Icon(Icons.expand_more_rounded, size: 16, color: enabled ? ClipColors.textSecondary : ClipColors.faint),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Details strip under the file browser
// ---------------------------------------------------------------------------

class _DetailsStrip extends StatelessWidget {
  const _DetailsStrip({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final file = c.selectedFile;
    if (file == null || c.selectedPath == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 2),
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded, size: 14, color: ClipColors.muted),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                'Видео не выбрано — кликните по видеофайлу в проводнике выше или нажмите «Файл».',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.8, color: ClipColors.muted, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
      );
    }

    final media = c.selectedMedia;
    final plan = c.selectedPlan;
    final loading = c.detailsLoading;
    final error = c.detailsError;

    String line2;
    Color line2Color = ClipColors.textSecondary;
    if (c.selectedIsWriting && c.phase == AppPhase.idle) {
      line2 = 'Файл ещё дописывается — можно нажать «Сжать», VideoCompressor сам дождётся завершения рендера.';
      line2Color = ClipColors.warning;
    } else if (error != null) {
      line2 = error;
      line2Color = ClipColors.danger;
    } else if (media == null || plan == null) {
      line2 = loading ? 'Чтение параметров файла…' : 'Параметры пока неизвестны.';
      line2Color = ClipColors.muted;
    } else if (c.selectedFitsLimit) {
      line2 = '${formatBytes(file.sizeBytes)} ≤ ${formatTargetLabel(c.targetMB)}  ·  '
          '${formatDuration(media.durationSeconds)}  ·  ${media.width}×${media.height} @ ${formatFps(media.fps)} fps  ·  сжатие не требуется';
    } else {
      final resolution = plan.resize
          ? '${media.width}×${media.height} → ${plan.outputWidth}×${plan.outputHeight}'
          : '${plan.outputWidth}×${plan.outputHeight}';
      line2 = '${formatBytes(file.sizeBytes)} → ≈ ${formatMegabytes(plan.budgetBytes)}  ·  '
          '${formatDuration(media.durationSeconds)}  ·  $resolution @ ${formatFps(plan.outputFps)} fps  ·  '
          '~${plan.videoKbps} кбит/с видео${plan.hasAudio ? ' + ${plan.audioKbps} аудио' : ''}';
    }

    Widget pill;
    if (c.selectedIsWriting && c.phase == AppPhase.idle) {
      pill = const StatusPill(
        text: 'ещё пишется — подожду',
        foreground: ClipColors.warning,
        background: ClipColors.warningBg,
        border: ClipColors.warningBorder,
        spinner: true,
        tooltip: 'Файл ещё пишется (рендерится). Нажмите «Сжать» (Enter) — VideoCompressor подождёт, пока рендер закончится, и только потом начнёт сжатие. Оригинал не изменяется.',
      );
    } else if (error != null) {
      pill = StatusPill(
        text: media == null ? 'недоступно' : 'лимит не подходит',
        foreground: ClipColors.danger,
        background: ClipColors.dangerBg,
        border: ClipColors.dangerBorder,
        icon: Icons.error_outline_rounded,
        tooltip: error,
      );
    } else if (c.phase == AppPhase.encoding) {
      pill = const StatusPill(
        text: 'сжимаю…',
        foreground: ClipColors.accentDark,
        background: ClipColors.accentSoft,
        border: ClipColors.accentBorder,
        spinner: true,
      );
    } else if (c.phase == AppPhase.result) {
      pill = const StatusPill(
        text: 'готово',
        foreground: ClipColors.success,
        background: ClipColors.successBg,
        border: ClipColors.successBorder,
        icon: Icons.check_circle_outline_rounded,
      );
    } else if (c.selectedFitsLimit) {
      pill = const StatusPill(
        text: 'уже ≤ лимита',
        foreground: ClipColors.success,
        background: ClipColors.successBg,
        border: ClipColors.successBorder,
        icon: Icons.check_circle_outline_rounded,
      );
    } else if (media == null && loading) {
      pill = const StatusPill(
        text: 'проверяю…',
        foreground: ClipColors.textSecondary,
        background: ClipColors.field,
        border: ClipColors.divider,
        spinner: true,
      );
    } else {
      pill = const StatusPill(
        text: 'готов к сжатию',
        foreground: ClipColors.success,
        background: ClipColors.successBg,
        border: ClipColors.successBorder,
        icon: Icons.check_circle_outline_rounded,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Tooltip(
                        message: file.path,
                        waitDuration: const Duration(milliseconds: 500),
                        child: Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.8,
                            fontWeight: FontWeight.w700,
                            color: ClipColors.text,
                            height: 1.2,
                          ),
                        ),
                      ),
                    ),
                    if (loading && media != null) ...[
                      const SizedBox(width: 8),
                      const SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(strokeWidth: 1.5, color: ClipColors.accent),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Tooltip(
                  message: line2,
                  waitDuration: const Duration(milliseconds: 600),
                  child: Text(
                    line2,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.7,
                      color: line2Color,
                      fontWeight: FontWeight.w500,
                      height: 1.27,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          pill,
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Action panel (idle / waiting / encoding / result)
// ---------------------------------------------------------------------------

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({required this.controller, required this.onRefocus});

  final AppController controller;
  final VoidCallback onRefocus;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final Widget child;
    final String animationKey;

    switch (c.phase) {
      case AppPhase.idle:
        child = _buildIdle(context);
        animationKey = 'idle';
      case AppPhase.waitingRender:
        child = _buildWaiting(context);
        animationKey = 'waiting';
      case AppPhase.encoding:
        child = _buildEncoding(context);
        animationKey = 'encoding';
      case AppPhase.result:
        child = _buildResult(context);
        animationKey = 'result';
    }

    return Container(
      width: double.infinity,
      decoration: cardDecoration(radius: 4, elevated: true),
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: KeyedSubtree(key: ValueKey<String>(animationKey), child: child),
      ),
    );
  }

  Widget _buildIdle(BuildContext context) {
    final c = controller;
    final file = c.selectedFile;
    final hasSelection = c.selectedPath != null && file != null;
    final canPress = c.canEdit && hasSelection && !c.isScanning;
    final fits = c.selectedFitsLimit;
    final targetLabel = formatTargetLabel(c.targetMB);

    final label = fits ? 'Скопировать в буфер для Discord' : 'Сжать до $targetLabel';
    final icon = fits ? Icons.content_copy_rounded : Icons.bolt_rounded;

    final String hint;
    if (!hasSelection) {
      hint = 'Выберите видео в проводнике выше. Самый свежий экспорт из исходной папки выбирается автоматически.';
    } else if (fits) {
      hint = 'Файл уже не больше $targetLabel — сжатие не нужно. Enter скопирует оригинал в буфер для Discord.';
    } else {
      hint = 'Enter — начать. Оригинал не изменяется; готовый файл автоматически попадёт в буфер обмена.';
    }

    final String subline;
    Color sublineColor = ClipColors.muted;
    IconData sublineIcon = Icons.folder_outlined;
    if (hasSelection && c.selectedIsWriting) {
      subline = 'Файл ещё дописывается — можно нажать «Сжать», VideoCompressor подождёт завершения рендера.';
      sublineColor = ClipColors.warning;
      sublineIcon = Icons.hourglass_top_rounded;
    } else {
      subline = 'Сохраню в: ${c.config.outputFolder}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            PrimaryButton(
              label: label,
              icon: icon,
              height: 40,
              fontSize: 13.2,
              onPressed: canPress
                  ? () {
                      unawaited(c.compressSelected());
                      onRefocus();
                    }
                  : null,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    hint,
                    style: const TextStyle(
                      fontSize: 12.2,
                      color: ClipColors.text,
                      fontWeight: FontWeight.w500,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Icon(sublineIcon, size: 13, color: sublineColor),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Tooltip(
                          message: subline,
                          waitDuration: const Duration(milliseconds: 500),
                          child: Text(
                            subline,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.3, color: sublineColor, height: 1.2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        if (c.actionError != null) ...[
          const SizedBox(height: 9),
          _InlineMessage(
            icon: Icons.error_outline_rounded,
            text: c.actionError!,
            foreground: ClipColors.danger,
            background: ClipColors.dangerBg,
            border: ClipColors.dangerBorder,
            maxLines: 3,
          ),
        ] else if (c.idleInfoMessage != null) ...[
          const SizedBox(height: 9),
          _InlineMessage(
            icon: Icons.info_outline_rounded,
            text: c.idleInfoMessage!,
            foreground: ClipColors.textSecondary,
            background: ClipColors.field,
            border: ClipColors.divider,
            maxLines: 2,
          ),
        ],
      ],
    );
  }

  Widget _buildWaiting(BuildContext context) {
    final c = controller;
    final ws = c.waitStatus;
    final name = c.activeInputName ?? 'файл';
    final waited = ws?.waited ?? Duration.zero;

    return Row(
      children: [
        const SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.8,
            color: ClipColors.warning,
            backgroundColor: Color(0xFFF0DCB8),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                c.cancelling ? 'Останавливаю ожидание…' : 'Жду завершения рендера…',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: ClipColors.text),
              ),
              const SizedBox(height: 3),
              Text(
                '«$name» ещё записывается. Сжатие начнётся автоматически, как только файл перестанет меняться и рендер отпустит его.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.9, color: ClipColors.textSecondary, height: 1.3),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  MetaItem(icon: Icons.hourglass_bottom_rounded, text: 'жду ${formatDuration(waited.inSeconds)}'),
                  if (ws != null && ws.sizeBytes > 0)
                    MetaItem(icon: Icons.sd_storage_outlined, text: formatBytes(ws.sizeBytes)),
                  if (ws != null && ws.locked)
                    const MetaItem(icon: Icons.lock_outline_rounded, text: 'файл открыт на запись'),
                  if (ws != null && ws.stableSeconds > 0)
                    MetaItem(
                      icon: Icons.timer_outlined,
                      text: 'не меняется ${formatElapsedShort(Duration(milliseconds: (ws.stableSeconds * 1000).round()))}',
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        SecondaryButton(
          label: c.cancelling ? 'Останавливаю…' : 'Отмена (Esc)',
          icon: Icons.close_rounded,
          onPressed: c.cancelling ? null : c.cancelCurrent,
          height: 34,
          fontSize: 12.2,
          iconSize: 15,
        ),
      ],
    );
  }

  Widget _buildEncoding(BuildContext context) {
    final c = controller;
    final progress = c.progress;
    final plan = c.selectedPlan;
    final overall = (progress?.overallFraction ?? 0).clamp(0.0, 1.0).toDouble();
    final pass = progress?.pass ?? 1;
    final attempt = progress?.attempt ?? 1;
    final speed = progress?.speed ?? 0;
    final eta = progress?.eta;
    final elapsed = progress?.elapsed ?? Duration.zero;

    final phaseTitle = pass == 1 ? 'Проход 1 из 2 · анализ и сбор статистики' : 'Проход 2 из 2 · финальное кодирование';
    final percent = (overall * 100).clamp(0, 100).toStringAsFixed(0);
    final etaText = eta == null ? 'осталось — оцениваю…' : 'осталось ~${formatDuration(eta.inSeconds)}';
    final speedText = speed <= 0 ? 'скорость —' : 'скорость ${_formatSpeed(speed)}×';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2, color: ClipColors.accent),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          phaseTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.8, fontWeight: FontWeight.w700, color: ClipColors.text),
                        ),
                      ),
                      if (attempt > 1) ...[
                        const SizedBox(width: 8),
                        StatusPill(
                          text: 'попытка $attempt из 3',
                          foreground: ClipColors.warning,
                          background: ClipColors.warningBg,
                          border: ClipColors.warningBorder,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  ProgressBarFlat(value: overall, height: 8),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 14,
                    runSpacing: 5,
                    children: [
                      MetaItem(icon: Icons.speed_rounded, text: speedText),
                      MetaItem(icon: Icons.timer_outlined, text: etaText),
                      MetaItem(icon: Icons.schedule_rounded, text: 'прошло ${formatDuration(elapsed.inSeconds)}'),
                      if (plan != null)
                        MetaItem(
                          icon: Icons.hd_outlined,
                          text: '${plan.outputWidth}×${plan.outputHeight} · ~${plan.totalKbps} кбит/с',
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$percent%',
                  style: const TextStyle(
                    fontSize: 25,
                    fontWeight: FontWeight.w800,
                    color: ClipColors.accent,
                    height: 0.95,
                    letterSpacing: -0.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 8),
                SecondaryButton(
                  label: c.cancelling ? 'Останавливаю…' : 'Отмена (Esc)',
                  icon: Icons.close_rounded,
                  onPressed: c.cancelling ? null : c.cancelCurrent,
                  height: 32,
                  fontSize: 12.2,
                  iconSize: 15,
                ),
              ],
            ),
          ],
        ),
        if (c.cancelling) ...[
          const SizedBox(height: 7),
          const Text(
            'Останавливаю FFmpeg и удаляю временные файлы…',
            style: TextStyle(fontSize: 11.4, color: ClipColors.muted),
          ),
        ],
      ],
    );
  }

  Widget _buildResult(BuildContext context) {
    final c = controller;
    final r = c.result!;
    final plan = r.plan;
    final skipped = r.skipped;
    final saved = (r.savedFraction * 100).round();
    final title = skipped
        ? 'Файл уже укладывается в лимит'
        : 'Готово: ${formatBytes(r.outputBytes)}  ·  −$saved%';
    final outName = p.basename(r.outputPath);

    final details = skipped
        ? '$outName  ·  ${formatBytes(r.outputBytes)} ≤ ${formatTargetLabel(r.limitMB)}  ·  скопирую оригинал без изменений'
        : '$outName  ·  ${plan!.outputWidth}×${plan.outputHeight} @ ${formatFps(plan.outputFps)} fps  ·  '
            '${formatDuration(plan.durationSeconds)}  ·  ${formatBytes(r.inputBytes)} → ${formatBytes(r.outputBytes)}'
            '${r.attempts > 1 ? '  ·  попыток: ${r.attempts}' : ''}';

    IconData hintIcon;
    String hintText;
    Color hintFg;
    Color hintBg;
    Color hintBorder;

    if (c.copyingResult) {
      hintIcon = Icons.sync_rounded;
      hintText = 'Копирую файл в буфер обмена…';
      hintFg = ClipColors.accentDark;
      hintBg = ClipColors.accentSoft;
      hintBorder = ClipColors.accentBorder;
    } else if (c.clipboardHasResult) {
      if (c.openingDiscord) {
        hintIcon = Icons.open_in_new_rounded;
        hintText = 'Файл в буфере. Открываю Discord…';
        hintFg = ClipColors.success;
        hintBg = ClipColors.successBg;
        hintBorder = ClipColors.successBorder;
      } else if (c.discordOpenFailed) {
        hintIcon = Icons.info_outline_rounded;
        hintText = 'Файл уже в буфере, но открыть Discord автоматически не удалось. '
            'Откройте Discord вручную и нажмите Ctrl+V.';
        hintFg = ClipColors.warning;
        hintBg = ClipColors.warningBg;
        hintBorder = ClipColors.warningBorder;
      } else if (c.revealError != null) {
        hintIcon = Icons.info_outline_rounded;
        hintText = 'Файл уже в буфере обмена. ${c.revealError}';
        hintFg = ClipColors.warning;
        hintBg = ClipColors.warningBg;
        hintBorder = ClipColors.warningBorder;
      } else {
        hintIcon = Icons.check_circle_outline_rounded;
        hintText = 'Файл уже в буфере обмена. Откройте Discord и нажмите Ctrl+V — '
            'или нажмите «Скопировать и открыть Discord».';
        hintFg = ClipColors.success;
        hintBg = ClipColors.successBg;
        hintBorder = ClipColors.successBorder;
      }
    } else {
      hintIcon = Icons.error_outline_rounded;
      hintText = 'Не удалось положить файл в буфер обмена'
          '${c.clipboardError == null ? '' : ' (${c.clipboardError})'}. '
          'Нажмите «Скопировать файл» ещё раз или перетащите файл из папки вручную.';
      hintFg = ClipColors.danger;
      hintBg = ClipColors.dangerBg;
      hintBorder = ClipColors.dangerBorder;
    }

    final busy = c.copyingResult || c.openingDiscord;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: ClipColors.success,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Icon(skipped ? Icons.verified_rounded : Icons.check_rounded, color: Colors.white, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: ClipColors.success,
                      height: 1.15,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Tooltip(
                    message: '${r.outputPath}\n$details',
                    waitDuration: const Duration(milliseconds: 500),
                    child: Text(
                      details,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.8,
                        color: ClipColors.textSecondary,
                        fontWeight: FontWeight.w500,
                        height: 1.28,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 9),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: hintBg,
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: hintBorder),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 0.5),
                child: Icon(hintIcon, size: 15, color: hintFg),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  hintText,
                  style: TextStyle(
                    fontSize: 11.8,
                    color: hintFg,
                    fontWeight: FontWeight.w600,
                    height: 1.28,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 9),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            PrimaryButton(
              label: c.openingDiscord
                  ? 'Открываю Discord…'
                  : (c.copyingResult ? 'Копирую…' : 'Скопировать и открыть Discord'),
              icon: Icons.forum_rounded,
              height: 36,
              fontSize: 12.8,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              onPressed: busy
                  ? null
                  : () {
                      unawaited(c.copyAndOpenDiscord());
                      onRefocus();
                    },
            ),
            SecondaryButton(
              label: c.copyingResult ? 'Копирую…' : 'Скопировать файл',
              icon: Icons.content_copy_rounded,
              height: 36,
              fontSize: 12.2,
              iconSize: 15,
              onPressed: busy
                  ? null
                  : () {
                      unawaited(c.copyResultAgain());
                      onRefocus();
                    },
              tooltip: 'Положить готовый файл в буфер обмена (потом Ctrl+V в Discord)',
            ),
            SecondaryButton(
              label: 'Показать в папке',
              icon: Icons.folder_open_rounded,
              height: 36,
              fontSize: 12.2,
              iconSize: 15,
              onPressed: () {
                unawaited(c.revealResult());
                onRefocus();
              },
              tooltip: r.outputPath,
            ),
            SecondaryButton(
              label: 'Ещё файл',
              icon: Icons.refresh_rounded,
              height: 36,
              fontSize: 12.2,
              iconSize: 15,
              onPressed: () {
                c.resetToIdleAndRefresh();
                onRefocus();
              },
              tooltip: 'Вернуться к исходной папке и выбрать следующий экспорт',
            ),
          ],
        ),
      ],
    );
  }
}

class _InlineMessage extends StatelessWidget {
  const _InlineMessage({
    required this.icon,
    required this.text,
    required this.foreground,
    required this.background,
    required this.border,
    this.maxLines = 2,
  });

  final IconData icon;
  final String text;
  final Color foreground;
  final Color background;
  final Color border;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: text,
      waitDuration: const Duration(milliseconds: 500),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 0.5),
              child: Icon(icon, size: 14.5, color: foreground),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                text,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.8,
                  color: foreground,
                  fontWeight: FontWeight.w600,
                  height: 1.28,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Expanded(
          child: Text(
            'ОРИГИНАЛЫ НЕ ИЗМЕНЯЮТСЯ  ·  FFMPEG  ·  ЛОКАЛЬНО',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.4,
              letterSpacing: 0.7,
              color: ClipColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        SizedBox(width: 12),
        Text(
          'Enter — действие  ·  F5 — обновить  ·  Ctrl+O — файл  ·  Esc — в трей',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10.4, color: ClipColors.muted, fontWeight: FontWeight.w500),
        ),
      ],
    );
  }
}

/// Dark overlay shown while files are dragged over the window.
class _DropOverlay extends StatelessWidget {
  const _DropOverlay({required this.busy});

  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xEB141720),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ClipColors.accent, width: 2),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: const Color(0xFF1D2432),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: const Color(0xFF34405A)),
            ),
            child: const Icon(Icons.file_download_outlined, color: Color(0xFFDCE5FF), size: 28),
          ),
          const SizedBox(height: 14),
          Text(
            busy ? 'СЕЙЧАС ИДЁТ СЖАТИЕ' : 'ОТПУСТИТЕ ВИДЕО',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.3,
            ),
          ),
          const SizedBox(height: 7),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Text(
              busy
                  ? 'Дождитесь завершения текущего сжатия или отмените его (Esc), затем перетащите файл ещё раз.'
                  : 'Файл будет выбран для сжатия, даже если он лежит в другой папке. Переходить в его директорию не нужно.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFB9C4DA), fontSize: 12.4, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hotkey recorder dialog
// ---------------------------------------------------------------------------

class _HotkeyDialog extends StatefulWidget {
  const _HotkeyDialog({required this.initialSpec});

  final String initialSpec;

  @override
  State<_HotkeyDialog> createState() => _HotkeyDialogState();
}

class _HotkeyDialogState extends State<_HotkeyDialog> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'hotkey-recorder');
  String? _capturedSpec;
  String? _error;

  @override
  void initState() {
    super.initState();
    _capturedSpec = isValidHotkeySpec(widget.initialSpec) ? widget.initialSpec : kDefaultHotkey;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Set<HotKeyModifier> _pressedModifiers() {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    final modifiers = <HotKeyModifier>{};
    if (pressed.any((key) => key == LogicalKeyboardKey.controlLeft || key == LogicalKeyboardKey.controlRight)) {
      modifiers.add(HotKeyModifier.control);
    }
    if (pressed.any((key) => key == LogicalKeyboardKey.altLeft || key == LogicalKeyboardKey.altRight)) {
      modifiers.add(HotKeyModifier.alt);
    }
    if (pressed.any((key) => key == LogicalKeyboardKey.shiftLeft || key == LogicalKeyboardKey.shiftRight)) {
      modifiers.add(HotKeyModifier.shift);
    }
    if (pressed.any((key) => key == LogicalKeyboardKey.metaLeft || key == LogicalKeyboardKey.metaRight)) {
      modifiers.add(HotKeyModifier.meta);
    }
    return modifiers;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;

    final physical = event.physicalKey;
    if (isHotkeyModifierPhysicalKey(physical)) {
      return KeyEventResult.handled;
    }

    final modifiers = _pressedModifiers();

    if ((event.logicalKey == LogicalKeyboardKey.escape || physical == PhysicalKeyboardKey.escape) &&
        modifiers.isEmpty) {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (physical == PhysicalKeyboardKey.tab &&
        (modifiers.isEmpty || (modifiers.length == 1 && modifiers.contains(HotKeyModifier.shift)))) {
      return KeyEventResult.ignored;
    }

    final keyName = hotkeyKeyNameForPhysicalKey(physical);
    if (keyName == null) {
      setState(() {
        _error = 'Эта клавиша пока не поддерживается. Используйте буквы, цифры, Numpad, F1–F12, Space, Enter, стрелки или навигационные клавиши.';
      });
      return KeyEventResult.handled;
    }
    if (modifiers.isEmpty) {
      setState(() {
        _error = 'Добавьте хотя бы один модификатор: Ctrl, Alt, Shift или Win.';
      });
      return KeyEventResult.handled;
    }

    final spec = buildHotkeySpec(modifiers: modifiers, keyName: keyName);
    if (!isValidHotkeySpec(spec)) {
      setState(() {
        _error = 'Это сочетание не поддерживается. Попробуйте другое.';
      });
      return KeyEventResult.handled;
    }
    setState(() {
      _capturedSpec = spec;
      _error = null;
    });
    return KeyEventResult.handled;
  }

  void _resetToDefault() {
    setState(() {
      _capturedSpec = kDefaultHotkey;
      _error = null;
    });
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: ClipColors.borderStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: ClipColors.accentSoft,
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(color: ClipColors.accentBorder),
                      ),
                      child: const Icon(Icons.keyboard_rounded, size: 17, color: ClipColors.accent),
                    ),
                    const SizedBox(width: 9),
                    const Expanded(
                      child: Text(
                        'Глобальная горячая клавиша',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ClipColors.text),
                      ),
                    ),
                    IconAction(
                      icon: Icons.close_rounded,
                      tooltip: 'Закрыть',
                      size: 28,
                      iconSize: 18,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'Нажмите новое сочетание клавиш. Старая клавиша временно отключена, пока открыт этот диалог.',
                  style: TextStyle(fontSize: 12.2, color: ClipColors.textSecondary, height: 1.35),
                ),
                const SizedBox(height: 12),
                Focus(
                  focusNode: _focusNode,
                  autofocus: true,
                  onKeyEvent: _handleKey,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _focusNode.requestFocus(),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
                      decoration: BoxDecoration(
                        color: ClipColors.field,
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: _error != null ? ClipColors.dangerBorder : ClipColors.accentBorder,
                          width: 1.2,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'НОВОЕ СОЧЕТАНИЕ',
                            style: TextStyle(
                              fontSize: 9.4,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.9,
                              color: ClipColors.muted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _capturedSpec == null ? 'Нажмите сочетание клавиш…' : formatHotkey(_capturedSpec!),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: ClipColors.ink,
                              height: 1.15,
                              letterSpacing: 0.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _error ??
                      'Например: Alt + Numpad 7, Ctrl + Alt + V или Ctrl + Shift + F9. '
                          'Нужен хотя бы один модификатор: Ctrl, Alt, Shift или Win.',
                  style: TextStyle(
                    fontSize: 11.6,
                    color: _error != null ? ClipColors.danger : ClipColors.muted,
                    fontWeight: _error != null ? FontWeight.w600 : FontWeight.w500,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    SecondaryButton(
                      label: 'Сбросить на Alt+Numpad7',
                      onPressed: _resetToDefault,
                      height: 34,
                      fontSize: 12.0,
                      horizontalPadding: 10,
                      foreground: ClipColors.textSecondary,
                    ),
                    const Spacer(),
                    SecondaryButton(
                      label: 'Отмена',
                      onPressed: () => Navigator.of(context).pop(),
                      height: 34,
                      fontSize: 12.4,
                      horizontalPadding: 12,
                    ),
                    const SizedBox(width: 6),
                    PrimaryButton(
                      label: 'Сохранить',
                      icon: Icons.check_rounded,
                      height: 34,
                      fontSize: 12.6,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      onPressed: _capturedSpec == null ? null : () => Navigator.of(context).pop(_capturedSpec),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _formatSpeed(double speed) {
  if (speed >= 10) return speed.round().toString();
  final text = speed.toStringAsFixed(1);
  return text.replaceAll('.', ',');
}
