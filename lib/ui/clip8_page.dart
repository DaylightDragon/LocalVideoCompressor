import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart' show HotKeyModifier;
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import '../app_controller.dart';
import '../desktop/hotkey_service.dart';
import '../formatting.dart';
import '../l10n.dart';
import '../models.dart';
import '../platform/android_native.dart';
import '../version.dart';
import '../youtube.dart';
import 'file_browser.dart';
import 'video_editor.dart';
import 'widgets.dart';
import 'youtube_panel.dart';

class Clip8Page extends StatefulWidget {
  const Clip8Page({super.key, required this.controller});

  final AppController controller;

  @override
  State<Clip8Page> createState() => _VideoCompressorPageState();
}

class _VideoCompressorPageState extends State<Clip8Page> with WidgetsBindingObserver {
  final FocusNode _rootFocus = FocusNode(debugLabel: 'clip8-root');
  final GlobalKey<FileBrowserState> _browserKey = GlobalKey<FileBrowserState>();
  bool _hotkeyDialogOpen = false;
  bool _customLimitDialogOpen = false;
  bool _draggingFiles = false;
  bool _editing = false;
  bool _mobilePicking = false;
  int _mobileTab = 0;
  int _lastMobileYouTubeToken = 0;
  bool _mobileStorageDenied = false;
  int? _resultSwipePointer;
  double _resultSwipeStartX = 0;
  double _resultSwipeStartY = 0;
  double _resultSwipeDx = 0;
  double _resultSwipeDy = 0;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastMobileYouTubeToken = c.youtubeNavigateToken;
    c.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (c.youtubeNavigateToken != _lastMobileYouTubeToken) {
      _lastMobileYouTubeToken = c.youtubeNavigateToken;
      if (_mobileTab != 1) setState(() => _mobileTab = 1);
    }
    if (c.storageAccessGranted && _mobileStorageDenied) {
      setState(() => _mobileStorageDenied = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(c.refreshStorageAccess());
    }
  }

  Future<void> _requestStorageAccess() async {
    final granted = await c.requestStorageAccess();
    if (!mounted) return;
    setState(() => _mobileStorageDenied = !granted);
    if (!granted) _showSnack(S.mobileStorageDenied, error: true);
  }

  void _openEditor() {
    if (c.phase != AppPhase.idle) return;
    if (c.selectedPath == null || c.selectedMedia == null || c.selectedFile == null) return;
    if (!c.ffmpegAvailable) return;
    setState(() {
      _editing = true;
    });
  }

  void _closeEditor() {
    if (!_editing) return;
    setState(() {
      _editing = false;
    });
    _refocus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_onControllerChanged);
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
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase == AppPhase.idle) {
      // Folders/non-video entries are consumed by the file browser; a
      // highlighted video falls through here and starts compression.
      final consumed = _browserKey.currentState?.activateHighlighted() ?? false;
      if (consumed) return;
      if (c.selectedPath != null && c.selectedFile != null && !c.isScanning) {
        unawaited(c.compressSelected());
      }
    } else if (c.phase == AppPhase.result) {
      if (!Platform.isAndroid && !c.copyingResult) {
        unawaited(c.copyResultAgain());
      }
    }
  }

  void _handleEscape() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen) return;
    if (_editing) {
      _closeEditor();
      return;
    }
    if (c.isBusy) {
      c.cancelCurrent();
    } else {
      unawaited(c.hideToTray());
    }
  }

  void _handleRefresh() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase == AppPhase.idle) {
      final browser = _browserKey.currentState;
      if (browser != null) {
        unawaited(browser.reload());
      } else {
        unawaited(c.refreshFiles(selectNewest: true));
      }
    }
  }

  /// Mouse side buttons (Back/Forward) navigate the file browser history.
  void _handleMouseNavButton(PointerDownEvent event) {
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase != AppPhase.idle) return;
    final browser = _browserKey.currentState;
    if (browser == null) return;
    if ((event.buttons & kBackMouseButton) != 0) {
      unawaited(browser.goBack());
    } else if ((event.buttons & kForwardMouseButton) != 0) {
      unawaited(browser.goForward());
    }
  }

  void _handleBrowserBack() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase != AppPhase.idle) return;
    final browser = _browserKey.currentState;
    if (browser != null) unawaited(browser.goBack());
  }

  void _handleBrowserForward() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase != AppPhase.idle) return;
    final browser = _browserKey.currentState;
    if (browser != null) unawaited(browser.goForward());
  }

  void _handleBrowserRefresh() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase != AppPhase.idle) return;
    final browser = _browserKey.currentState;
    if (browser != null && !browser.isLoading) unawaited(browser.reload());
  }

  void _handleBrowserHome() {
    if (_hotkeyDialogOpen || _customLimitDialogOpen || _editing) return;
    if (c.phase != AppPhase.idle) return;
    final browser = _browserKey.currentState;
    if (browser != null) unawaited(browser.goHome());
  }

  Future<void> _pickFile() async {
    if (!c.canEdit || _editing) return;
    try {
      final browser = _browserKey.currentState;
      final current = browser?.currentFolder;
      final initial = current != null && Directory(current).existsSync() ? current : null;
      final file = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(label: S.videoTypeGroup, extensions: kVideoExtensions.toList()..sort()),
        ],
        initialDirectory: initial,
        confirmButtonText: S.selectButton,
      );
      if (file != null) {
        await c.selectFile(file.path);
        if (browser != null) {
          await browser.navigateTo(p.dirname(file.path));
        }
      }
    } catch (error) {
      c.reportExternalError(S.fileDialogFailed(error));
    }
    _refocus();
  }

  Future<void> _pickOutputFolder() async {
    if (!c.canEdit) return;
    try {
      final current = c.config.outputFolder;
      final initial = current.isNotEmpty && Directory(current).existsSync() ? current : null;
      final folder = await getDirectoryPath(
        initialDirectory: initial,
        confirmButtonText: S.pickOutputFolderDialog,
      );
      if (folder != null) {
        await c.setOutputFolder(folder);
      }
    } catch (error) {
      c.reportExternalError('${S.pickFolderDialogFailedPrefix}: $error');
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

  Future<void> _handleIncomingYouTubeText(String text) async {
    if (_hotkeyDialogOpen || _customLimitDialogOpen) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (extractYouTubeVideoId(trimmed) == null && !looksLikeYouTubeText(trimmed)) return;
    if (c.isBusy) {
      _showSnack(S.dropBusySnack, error: true);
      return;
    }
    if (_editing) _closeEditor();
    final opened = await c.openYouTubeLink(trimmed);
    if (!mounted) return;
    if (opened) {
      _refocus();
    } else if (c.isBusy) {
      _showSnack(S.dropBusySnack, error: true);
    }
  }

  Future<void> _pasteYouTubeLinkFromClipboard() async {
    ClipboardData? data;
    try {
      data = await Clipboard.getData(Clipboard.kTextPlain);
    } catch (_) {
      return;
    }
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    if (extractYouTubeVideoId(text) == null && !looksLikeYouTubeText(text)) return;
    await _handleIncomingYouTubeText(text);
  }

  KeyEventResult _handleRootKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.keyV) return KeyEventResult.ignored;
    if (!HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
    if (_hotkeyDialogOpen || _customLimitDialogOpen) return KeyEventResult.ignored;
    final primary = FocusManager.instance.primaryFocus;
    final primaryContext = primary?.context;
    if (primaryContext != null &&
        (primaryContext.widget is EditableText ||
            primaryContext.findAncestorWidgetOfExactType<EditableText>() != null)) {
      // A text field is focused (for example the YouTube URL field): let it
      // paste normally instead of intercepting Ctrl+V.
      return KeyEventResult.ignored;
    }
    unawaited(_pasteYouTubeLinkFromClipboard());
    return KeyEventResult.handled;
  }

  Future<void> _handleDroppedItems(List<DropItem> items) async {
    if (items.isEmpty) return;
    if (c.isBusy) {
      _showSnack(S.dropBusySnack, error: true);
      return;
    }
    if (_editing) _closeEditor();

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
        _showSnack(S.droppedSelected(name, fromCurrentFolder: inCurrentFolder));
        _refocus();
      } else {
        _showSnack(S.droppedSelectFailed(name), error: true);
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
      rejectedName != null ? S.dropUnsupported(rejectedName) : S.dropUnrecognized,
      error: true,
    );
  }

  /// Closes the Android result overlay and returns to the main interface
  /// (selected file, current tab and browser state are preserved).
  void _dismissMobileResult() {
    if (c.phase != AppPhase.result) return;
    _resultSwipePointer = null;
    c.resetToIdleAndRefresh();
    _refocus();
  }

  void _onResultSwipeDown(PointerDownEvent event) {
    if (_resultSwipePointer != null) return;
    _resultSwipePointer = event.pointer;
    _resultSwipeStartX = event.position.dx;
    _resultSwipeStartY = event.position.dy;
    _resultSwipeDx = 0;
    _resultSwipeDy = 0;
  }

  void _onResultSwipeMove(PointerMoveEvent event) {
    if (event.pointer != _resultSwipePointer) return;
    _resultSwipeDx = event.position.dx - _resultSwipeStartX;
    _resultSwipeDy = event.position.dy - _resultSwipeStartY;
  }

  void _onResultSwipeEnd(PointerEvent event) {
    if (event.pointer != _resultSwipePointer) return;
    final dx = _resultSwipeDx;
    final dy = _resultSwipeDy;
    _resultSwipePointer = null;
    _resultSwipeDx = 0;
    _resultSwipeDy = 0;
    if (dy > 64 && dy > dx.abs() * 1.4) {
      _dismissMobileResult();
    }
  }

  void _onResultSwipeCancel(PointerEvent event) {
    if (event.pointer != _resultSwipePointer) return;
    _resultSwipePointer = null;
    _resultSwipeDx = 0;
    _resultSwipeDy = 0;
  }

  /// Android: system document picker copies the chosen video into the app
  /// cache and returns a normal file path usable by FFmpeg/ffprobe.
  Future<void> _pickMobileVideo() async {
    if (c.isBusy || _editing || _mobilePicking) return;
    setState(() => _mobilePicking = true);
    try {
      final path = await AndroidNative.pickVideo();
      if (!mounted) return;
      if (path == null || path.isEmpty) return;
      if (c.phase == AppPhase.result) c.resetToIdleAndRefresh();
      await c.selectFile(path, ready: true);
    } catch (error) {
      c.reportExternalError('${S.mobileChooseFileFailed}: $error');
    } finally {
      if (mounted) setState(() => _mobilePicking = false);
    }
  }

  Widget _mobileCard({required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
    return Container(
      width: double.infinity,
      decoration: cardDecoration(radius: 8, elevated: false),
      padding: padding,
      child: child,
    );
  }

  Widget _mobileHeader() {
    return Container(
      decoration: const BoxDecoration(
        color: ClipColors.headerStart,
        border: Border(bottom: BorderSide(color: Color(0xFF2B3244))),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 52,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Image.asset(
                    'assets/icons/app_icon.png',
                    width: 30,
                    height: 30,
                    filterQuality: FilterQuality.high,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'VideoCompressor',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                Text(
                  'v$kAppVersion',
                  style: const TextStyle(
                    color: Color(0xFF8C96AA),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobile(BuildContext context) {
    return Scaffold(
      backgroundColor: ClipColors.bgTop,
      resizeToAvoidBottomInset: false,
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final editingActive = _editing &&
              c.phase == AppPhase.idle &&
              c.ffmpegAvailable &&
              c.selectedPath != null &&
              c.selectedMedia != null &&
              c.selectedFile != null;
          final progressActive =
              c.phase == AppPhase.encoding || c.phase == AppPhase.waitingRender;
          final resultActive = c.phase == AppPhase.result && c.result != null;
          final showNav =
              !editingActive && (c.phase == AppPhase.idle || resultActive);
          final Widget content;
          if (editingActive) {
            content = VideoEditor(
              key: ValueKey('editor-${c.selectedPath}'),
              controller: c,
              path: c.selectedPath!,
              media: c.selectedMedia!,
              onClose: _closeEditor,
            );
          } else if (progressActive) {
            content = _buildMobileProgress();
          } else {
            // Keep the main interface alive behind the result overlay so
            // dismissing it reveals the same file browser/folder instantly.
            content = _buildMobileIdle();
          }
          final main = SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 600;
                return Column(
                  children: [
                    _mobileHeader(),
                    if (!c.ffmpegAvailable) _FfmpegMissingBar(controller: c),
                    Expanded(
                      child: showNav && wide
                          ? Row(
                              children: [
                                _mobileNavRail(),
                                Expanded(child: content),
                              ],
                            )
                          : content,
                    ),
                    if (showNav && !wide) _buildMobileNavBar(),
                  ],
                );
              },
            ),
          );
          final resultOrBusy = resultActive || progressActive;
          return PopScope(
            canPop: !_editing && _mobileTab == 0 && !resultOrBusy,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              if (_editing) {
                _closeEditor();
              } else if (c.phase == AppPhase.result) {
                _dismissMobileResult();
              } else if (_mobileTab != 0) {
                setState(() => _mobileTab = 0);
              }
            },
            child: resultActive
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      main,
                      _buildMobileResultOverlay(),
                    ],
                  )
                : main,
          );
        },
      ),
    );
  }

  Widget _buildMobileNavBar() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: ClipColors.border)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          height: 62,
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          indicatorColor: ClipColors.accentSoft,
          indicatorShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 10.8,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w600,
              color: states.contains(WidgetState.selected)
                  ? ClipColors.accentDark
                  : ClipColors.muted,
            ),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (states) => IconThemeData(
              size: 22,
              color: states.contains(WidgetState.selected)
                  ? ClipColors.accent
                  : ClipColors.muted,
            ),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _mobileTab,
          onDestinationSelected: (index) => setState(() => _mobileTab = index),
          destinations: [
            NavigationDestination(
              icon: const Icon(Icons.folder_outlined),
              selectedIcon: const Icon(Icons.folder_rounded),
              label: S.mobileFilesTab,
            ),
            NavigationDestination(
              icon: const Icon(Icons.smart_display_outlined),
              selectedIcon: const Icon(Icons.smart_display_rounded),
              label: S.mobileYoutubeNav,
            ),
            NavigationDestination(
              icon: const Icon(Icons.tune_rounded),
              selectedIcon: const Icon(Icons.tune_rounded),
              label: S.mobileSettingsTab,
            ),
          ],
        ),
      ),
    );
  }

  Widget _mobileNavRail() {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(right: BorderSide(color: ClipColors.border)),
      ),
      child: NavigationRailTheme(
        data: NavigationRailThemeData(
          backgroundColor: Colors.white,
          indicatorColor: ClipColors.accentSoft,
          selectedIconTheme:
              const IconThemeData(color: ClipColors.accent, size: 24),
          unselectedIconTheme:
              const IconThemeData(color: ClipColors.muted, size: 22),
          selectedLabelTextStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: ClipColors.accentDark,
          ),
          unselectedLabelTextStyle: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: ClipColors.muted,
          ),
        ),
        child: NavigationRail(
          selectedIndex: _mobileTab,
          onDestinationSelected: (index) => setState(() => _mobileTab = index),
          labelType: NavigationRailLabelType.all,
          destinations: [
            NavigationRailDestination(
              icon: const Icon(Icons.folder_outlined),
              selectedIcon: const Icon(Icons.folder_rounded),
              label: Text(S.mobileFilesTab),
            ),
            NavigationRailDestination(
              icon: const Icon(Icons.smart_display_outlined),
              selectedIcon: const Icon(Icons.smart_display_rounded),
              label: Text(S.mobileYoutubeNav),
            ),
            NavigationRailDestination(
              icon: const Icon(Icons.tune_rounded),
              selectedIcon: const Icon(Icons.tune_rounded),
              label: Text(S.mobileSettingsTab),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileNotice(String notice) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: ClipColors.warningBg,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: ClipColors.warningBorder),
        ),
        child: Text(
          notice,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.4,
            color: ClipColors.warning,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
      ),
    );
  }

  Widget _buildMobileQuickSettingsCard({bool twoRows = false}) {
    final limit = _LimitDropdown(
      controller: c,
      onRefocus: _refocus,
      onDialogVisibility: _setCustomLimitDialogOpen,
      compact: true,
    );
    final ceiling = _CeilingDropdown(
      controller: c,
      onRefocus: _refocus,
      compact: true,
    );
    final audio = _AudioDropdown(
      controller: c,
      onRefocus: _refocus,
      compact: true,
    );
    final fileButton = SecondaryButton(
      label: _mobilePicking ? '…' : S.fileButton,
      icon: Icons.video_file_outlined,
      height: 36,
      fontSize: 11.8,
      iconSize: 15,
      horizontalPadding: 6,
      radius: 8,
      tooltip: S.fileButtonTooltip,
      onPressed: c.canEdit && !_mobilePicking
          ? () => unawaited(_pickMobileVideo())
          : null,
    );
    const gap = SizedBox(width: 5);
    final Widget rows;
    if (twoRows) {
      rows = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: limit),
              gap,
              Expanded(child: ceiling),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Expanded(child: audio),
              gap,
              Expanded(child: fileButton),
            ],
          ),
        ],
      );
    } else {
      rows = Row(
        children: [
          Expanded(child: limit),
          gap,
          Expanded(child: ceiling),
          gap,
          Expanded(child: audio),
          gap,
          Expanded(child: fileButton),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: cardDecoration(radius: 8, elevated: false),
      child: rows,
    );
  }

  Widget _buildMobileIdle() {
    final notice = c.systemNotice;
    final isSettings = _mobileTab == 2;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final sources = IndexedStack(
      index: _mobileTab,
      children: [
        _buildMobileFilesSource(),
        Container(
          decoration: cardDecoration(radius: 8, elevated: true),
          clipBehavior: Clip.antiAlias,
          child: YouTubePanel(controller: c),
        ),
        _buildMobileSettings(),
      ],
    );

    if (wide) {
      // Landscape / tablet: rail on the left, content in the middle and a
      // compact sidebar with quick settings + selected-file actions on the
      // right instead of stacking bars vertically on a short screen.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null) _buildMobileNotice(notice),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      10,
                      8,
                      isSettings ? 10 : 0,
                      8,
                    ),
                    child: sources,
                  ),
                ),
                if (!isSettings)
                  SizedBox(
                    width: 256,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildMobileQuickSettingsCard(twoRows: true),
                          const SizedBox(height: 8),
                          _buildMobileBottomPanel(stacked: true),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notice != null) _buildMobileNotice(notice),
        if (!isSettings)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: _buildMobileQuickSettingsCard(),
          ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(10, isSettings ? 8 : 0, 10, 0),
            child: sources,
          ),
        ),
        if (!isSettings) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: _buildMobileBottomPanel(),
          ),
        ],
      ],
    );
  }

  Widget _buildMobileSettings() {
    Widget settingRow({
      required String title,
      required String hint,
      required Widget control,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.4,
                      fontWeight: FontWeight.w700,
                      color: ClipColors.text,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hint,
                    style: const TextStyle(
                      fontSize: 11.2,
                      fontWeight: FontWeight.w500,
                      color: ClipColors.muted,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            control,
          ],
        ),
      );
    }

    Widget infoRow({
      required IconData icon,
      required String title,
      required String hint,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon, size: 18, color: ClipColors.accent),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.2,
                      fontWeight: FontWeight.w700,
                      color: ClipColors.text,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hint,
                    style: const TextStyle(
                      fontSize: 11.2,
                      fontWeight: FontWeight.w500,
                      color: ClipColors.muted,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 6),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: cardDecoration(radius: 8, elevated: true),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 12, 7),
                  child: Row(
                    children: [
                      const Icon(Icons.tune_rounded,
                          size: 18, color: ClipColors.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          S.mobileSettingsTitle,
                          style: const TextStyle(
                            fontSize: 13.8,
                            fontWeight: FontWeight.w700,
                            color: ClipColors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, thickness: 1, color: ClipColors.divider),
                settingRow(
                  title: S.limitLabel,
                  hint: S.mobileSettingLimitHint,
                  control: _LimitDropdown(
                    controller: c,
                    onRefocus: _refocus,
                    onDialogVisibility: _setCustomLimitDialogOpen,
                    compact: true,
                  ),
                ),
                const Divider(height: 1, thickness: 1, color: ClipColors.divider),
                settingRow(
                  title: S.ceilingLabel,
                  hint: S.mobileSettingCeilingHint,
                  control: _CeilingDropdown(
                    controller: c,
                    onRefocus: _refocus,
                    compact: true,
                  ),
                ),
                const Divider(height: 1, thickness: 1, color: ClipColors.divider),
                settingRow(
                  title: S.audioLabel,
                  hint: S.mobileSettingAudioHint,
                  control: _AudioDropdown(
                    controller: c,
                    onRefocus: _refocus,
                    compact: true,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: cardDecoration(radius: 8, elevated: true),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 12, 7),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_outlined,
                          size: 18, color: ClipColors.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          S.mobileSettingsStorageTitle,
                          style: const TextStyle(
                            fontSize: 13.8,
                            fontWeight: FontWeight.w700,
                            color: ClipColors.text,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, thickness: 1, color: ClipColors.divider),
                infoRow(
                  icon: Icons.photo_library_outlined,
                  title: S.mobileSettingsResultTitle,
                  hint: S.mobileSettingsResultHint,
                ),
                const Divider(
                  height: 1,
                  thickness: 1,
                  indent: 40,
                  color: ClipColors.divider,
                ),
                infoRow(
                  icon: Icons.smart_display_outlined,
                  title: S.mobileSettingsYoutubeTitle,
                  hint: S.mobileSettingsYoutubeHint,
                ),
                const Divider(
                  height: 1,
                  thickness: 1,
                  indent: 40,
                  color: ClipColors.divider,
                ),
                infoRow(
                  icon: Icons.info_outline_rounded,
                  title: S.mobileSettingsVersionTitle,
                  hint: 'VideoCompressor v$kAppVersion',
                ),
              ],
            ),
          ),
        ],
          ),
        ),
      ),
    );
  }

  Widget _buildMobileFilesSource() {
    if (!c.storageAccessGranted) return _buildMobileStorageGate();
    return FileBrowser(
      key: _browserKey,
      controller: c,
      enabled: c.canEdit,
    );
  }

  Widget _buildMobileStorageGate() {
    return Container(
      decoration: cardDecoration(radius: 8, elevated: true),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: const BoxDecoration(
              color: Color(0xFFF7F8FA),
              border: Border(bottom: BorderSide(color: ClipColors.border)),
            ),
            child: Row(
              children: [
                const Icon(Icons.menu_rounded, size: 21, color: ClipColors.faint),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_back_rounded, size: 18, color: ClipColors.faint),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_upward_rounded, size: 18, color: ClipColors.faint),
                const SizedBox(width: 6),
                Expanded(
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: ClipColors.border),
                    ),
                    child: Text(
                      S.browserPlaceVideos,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.2,
                        color: ClipColors.faint,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.refresh_rounded, size: 18, color: ClipColors.faint),
                const SizedBox(width: 6),
                const Icon(Icons.more_vert_rounded, size: 19, color: ClipColors.faint),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: ClipColors.accentSoft,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: ClipColors.accentBorder),
                      ),
                      child: const Icon(Icons.folder_shared_outlined, size: 27, color: ClipColors.accent),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      S.mobileStorageTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: ClipColors.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      S.mobileStorageBody,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12.2,
                        color: ClipColors.textSecondary,
                        height: 1.38,
                      ),
                    ),
                    if (_mobileStorageDenied) ...[
                      const SizedBox(height: 8),
                      Text(
                        S.mobileStorageDenied,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 11.4,
                          color: ClipColors.warning,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: PrimaryButton(
                        label: c.storageAccessRequesting ? S.mobileStorageRequesting : S.mobileStorageGrant,
                        icon: Icons.folder_open_rounded,
                        height: 46,
                        fontSize: 13.4,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        radius: 8,
                        onPressed: c.storageAccessRequesting
                            ? null
                            : () => unawaited(_requestStorageAccess()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      S.mobileStorageSingleFileHint,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11.4,
                        color: ClipColors.muted,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 7),
                    SizedBox(
                      width: double.infinity,
                      child: SecondaryButton(
                        label: _mobilePicking ? '…' : S.mobilePickSingleFile,
                        icon: Icons.video_file_outlined,
                        height: 44,
                        fontSize: 13.0,
                        horizontalPadding: 12,
                        radius: 8,
                        onPressed: _mobilePicking || !c.canEdit ? null : () => unawaited(_pickMobileVideo()),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileBottomPanel({bool stacked = false}) {
    final file = c.selectedFile;
    final media = c.selectedMedia;
    final plan = c.selectedPlan;
    final hasSelection = file != null && c.selectedPath != null;
    final targetLabel = formatTargetLabel(c.targetMB);

    String? summary;
    if (hasSelection) {
      if (c.detailsError != null) {
        summary = c.detailsError;
      } else if (media == null || plan == null) {
        summary = c.detailsLoading ? S.readingFileDetails : S.detailsUnknown;
      } else if (c.selectedFitsLimit) {
        summary = '${formatBytes(file.sizeBytes)} ≤ $targetLabel · '
            '${formatDuration(media.durationSeconds)} · ${media.width}×${media.height} @ ${formatFps(media.fps)} fps · '
            '${S.noCompressionNeededSuffix}';
      } else {
        final resolution = plan.resize
            ? '${media.width}×${media.height} → ${plan.outputWidth}×${plan.outputHeight}'
            : '${plan.outputWidth}×${plan.outputHeight}';
        summary = '${formatBytes(file.sizeBytes)} → ≈ ${formatMegabytes(plan.budgetBytes)} · '
            '${formatDuration(media.durationSeconds)} · $resolution @ ${formatFps(plan.outputFps)} fps · '
            '~${plan.videoKbps} ${S.kbpsUnit}${plan.hasAudio ? ' + ${plan.audioKbps} ${S.kbpsUnit}' : ''}';
      }
    }

    final canCompress = c.canEdit &&
        hasSelection &&
        media != null &&
        !c.selectedIsWriting &&
        !c.isScanning;
    final canEditVideo = c.canEdit &&
        hasSelection &&
        media != null &&
        c.ffmpegAvailable &&
        !c.selectedIsWriting &&
        !c.isScanning;

    final compressButton = PrimaryButton(
      label: hasSelection && c.selectedFitsLimit
          ? S.mobileResultAction
          : S.compressToLabel(targetLabel),
      icon: hasSelection && c.selectedFitsLimit
          ? Icons.arrow_forward_rounded
          : Icons.bolt_rounded,
      height: 44,
      fontSize: 12.3,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      radius: 8,
      onPressed: canCompress ? () => unawaited(c.compressSelected()) : null,
    );
    final editButton = SecondaryButton(
      label: c.selectedHasEdit ? S.editButtonModified : S.editButton,
      icon: Icons.content_cut_rounded,
      height: 44,
      fontSize: 12.0,
      iconSize: 15,
      horizontalPadding: 8,
      radius: 8,
      onPressed: canEditVideo ? _openEditor : null,
    );
    final resetEdits = c.editCount > 0
        ? IconAction(
            icon: Icons.restart_alt_rounded,
            tooltip: S.editResetAllCount(c.editCount),
            size: 34,
            iconSize: 18,
            onPressed: c.resetAllEdits,
          )
        : null;
    return Container(
      decoration: cardDecoration(radius: 8, elevated: false),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!hasSelection) ...[
            Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 15, color: ClipColors.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    S.mobileSelectSourceHint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.8,
                      color: ClipColors.muted,
                      fontWeight: FontWeight.w500,
                      height: 1.25,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
          ] else ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.2,
                      fontWeight: FontWeight.w700,
                      color: ClipColors.text,
                      height: 1.2,
                    ),
                  ),
                ),
                if (c.selectedHasEdit) ...[
                  const SizedBox(width: 6),
                  const Icon(Icons.content_cut_rounded, size: 14, color: ClipColors.accent),
                ],
                const SizedBox(width: 4),
                if (c.phase == AppPhase.idle)
                  IconAction(
                    icon: Icons.close_rounded,
                    tooltip: S.browserClearSelectionTooltip,
                    size: 26,
                    iconSize: 15,
                    onPressed: c.canEdit ? () => unawaited(c.clearSelection()) : null,
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              summary ?? '',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.2,
                color: c.detailsError != null ? ClipColors.danger : ClipColors.textSecondary,
                fontWeight: FontWeight.w500,
                height: 1.28,
              ),
            ),
            const SizedBox(height: 7),
          ],
          if (stacked) ...[
            SizedBox(width: double.infinity, child: compressButton),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: editButton),
                if (resetEdits != null) ...[
                  const SizedBox(width: 4),
                  resetEdits,
                ],
              ],
            ),
          ] else
            Row(
              children: [
                Expanded(child: compressButton),
                const SizedBox(width: 6),
                Expanded(child: editButton),
                if (resetEdits != null) ...[
                  const SizedBox(width: 4),
                  resetEdits,
                ],
              ],
            ),
          if (c.actionError != null) ...[
            const SizedBox(height: 8),
            _InlineMessage(
              icon: Icons.error_outline_rounded,
              text: c.actionError!,
              foreground: ClipColors.danger,
              background: ClipColors.dangerBg,
              border: ClipColors.dangerBorder,
              maxLines: 3,
            ),
          ] else if (c.idleInfoMessage != null) ...[
            const SizedBox(height: 8),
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
      ),
    );
  }

  Widget _buildMobileProgress() {
    final waiting = c.phase == AppPhase.waitingRender;
    final progress = c.progress;
    final plan = c.selectedPlan;
    final overall = (progress?.overallFraction ?? 0).clamp(0.0, 1.0).toDouble();
    final pass = progress?.pass ?? 1;
    final attempt = progress?.attempt ?? 1;
    final speed = progress?.speed ?? 0;
    final eta = progress?.eta;
    final elapsed = progress?.elapsed ?? Duration.zero;
    final percent = (overall * 100).clamp(0, 100).toStringAsFixed(0);
    final etaText = eta == null ? S.etaEstimating : S.etaLeft(formatDuration(eta.inSeconds));
    final speedText = speed <= 0 ? S.speedUnknown : S.speedValue(_formatSpeed(speed));
    final name = c.activeInputName ?? S.fileFallbackName;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
      child: _mobileCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              waiting ? S.waitingTitle : S.pillCompressing,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: ClipColors.text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.2, color: ClipColors.textSecondary, height: 1.3),
            ),
            const SizedBox(height: 16),
            if (waiting) ...[
              Row(
                children: [
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: ClipColors.warning),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      c.cancelling ? S.waitingStopping : S.waitingDescription(name),
                      style: const TextStyle(fontSize: 12.5, color: ClipColors.textSecondary, height: 1.35),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: ClipColors.accent),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                S.passTitle(pass),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.4,
                                  fontWeight: FontWeight.w700,
                                  color: ClipColors.text,
                                  height: 1.25,
                                ),
                              ),
                            ),
                            if (attempt > 1) ...[
                              const SizedBox(width: 6),
                              StatusPill(
                                text: S.attemptOf(attempt, 3),
                                foreground: ClipColors.warning,
                                background: ClipColors.warningBg,
                                border: ClipColors.warningBorder,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 10),
                        ProgressBarFlat(value: overall, height: 10),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 12,
                          runSpacing: 5,
                          children: [
                            MetaItem(icon: Icons.speed_rounded, text: speedText),
                            MetaItem(icon: Icons.timer_outlined, text: etaText),
                            MetaItem(
                              icon: Icons.schedule_rounded,
                              text: S.elapsedTime(formatDuration(elapsed.inSeconds)),
                            ),
                            if (plan != null)
                              MetaItem(
                                icon: Icons.hd_outlined,
                                text: '${plan.outputWidth}×${plan.outputHeight} · ~${plan.totalKbps} ${S.kbpsUnit}',
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '$percent%',
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: ClipColors.accent,
                      height: 0.95,
                      letterSpacing: -0.5,
                    ),
                  ),
                ],
              ),
              if (c.cancelling) ...[
                const SizedBox(height: 10),
                Text(
                  S.stoppingFfmpegNote,
                  style: const TextStyle(fontSize: 11.5, color: ClipColors.muted),
                ),
              ],
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: SecondaryButton(
                label: c.cancelling ? S.stoppingButton : S.cancel,
                icon: Icons.close_rounded,
                height: 44,
                fontSize: 13,
                radius: 8,
                onPressed: c.cancelling ? null : c.cancelCurrent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileResultOverlay() {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onResultSwipeDown,
      onPointerMove: _onResultSwipeMove,
      onPointerUp: _onResultSwipeEnd,
      onPointerCancel: _onResultSwipeCancel,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _dismissMobileResult,
            child: const ColoredBox(color: Color(0x5C000000)),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxHeight =
                    constraints.maxHeight > 24 ? constraints.maxHeight - 24 : 0.0;
                return Align(
                  alignment: Alignment.center,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
                      child: SizedBox(
                        width: double.infinity,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {},
                          child: SingleChildScrollView(
                            padding: EdgeInsets.zero,
                            child: _buildMobileResultCard(),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMobileResultCard() {
    final r = c.result!;
    final plan = r.plan;
    final skipped = r.skipped;
    final saved = (r.savedFraction * 100).round();
    final title = skipped ? S.resultFitsTitle : S.resultDoneTitle(formatBytes(r.outputBytes), saved);
    final outName = p.basename(r.outputPath);
    final details = skipped
        ? S.mobileResultFitsDetails(outName, formatBytes(r.outputBytes), formatTargetLabel(r.limitMB))
        : '$outName  ·  ${plan!.outputWidth}×${plan.outputHeight} @ ${formatFps(plan.outputFps)} fps  ·  '
            '${formatDuration(plan.durationSeconds)}  ·  ${formatBytes(r.inputBytes)} → ${formatBytes(r.outputBytes)}'
            '${r.attempts > 1 ? S.resultAttemptsSuffix(r.attempts) : ''}';

    final busy = c.savingResult;

    String statusText;
    IconData statusIcon;
    Color statusFg;
    Color statusBg;
    Color statusBorder;
    if (c.savingResult) {
      statusText = S.resultSavingFile;
      statusIcon = Icons.save_alt_rounded;
      statusFg = ClipColors.accentDark;
      statusBg = ClipColors.accentSoft;
      statusBorder = ClipColors.accentBorder;
    } else if (c.resultSaveError != null) {
      statusText = c.resultSaveError!;
      statusIcon = Icons.error_outline_rounded;
      statusFg = ClipColors.danger;
      statusBg = ClipColors.dangerBg;
      statusBorder = ClipColors.dangerBorder;
    } else if (c.resultSaved) {
      statusText = c.resultSavedLocation != null
          ? S.mobileSavedPictures(c.resultSavedLocation!)
          : S.resultSavedButton;
      statusIcon = Icons.check_circle_outline_rounded;
      statusFg = ClipColors.success;
      statusBg = ClipColors.successBg;
      statusBorder = ClipColors.successBorder;
    } else {
      statusText = S.mobileResultReady;
      statusIcon = Icons.check_circle_outline_rounded;
      statusFg = ClipColors.success;
      statusBg = ClipColors.successBg;
      statusBorder = ClipColors.successBorder;
    }

    return _mobileCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: ClipColors.success,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  skipped ? Icons.verified_rounded : Icons.check_rounded,
                  color: Colors.white,
                  size: 21,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: ClipColors.success,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      details,
                      style: const TextStyle(
                        fontSize: 12,
                        color: ClipColors.textSecondary,
                        fontWeight: FontWeight.w500,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: statusBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: statusBorder),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 0.5),
                  child: Icon(statusIcon, size: 16, color: statusFg),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    statusText,
                    style: TextStyle(
                      fontSize: 12,
                      color: statusFg,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: PrimaryButton(
              label: S.mobileShare,
              icon: Icons.share_rounded,
              height: 48,
              fontSize: 14.2,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              radius: 8,
              onPressed: busy ? null : () => unawaited(c.shareResult()),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SecondaryButton(
              label: c.savingResult
                  ? S.resultSavingButton
                  : (c.resultSaved ? S.resultSavedButton : S.mobileSavePictures),
              icon: c.resultSaved ? Icons.check_rounded : Icons.save_alt_rounded,
              height: 44,
              fontSize: 12.6,
              horizontalPadding: 8,
              radius: 8,
              onPressed: busy || c.resultSaved
                  ? null
                  : () => unawaited(c.saveResult()),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SecondaryButton(
              label: S.mobileResultBack,
              icon: Icons.arrow_back_rounded,
              height: 44,
              fontSize: 13.0,
              radius: 8,
              onPressed: _dismissMobileResult,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (Platform.isAndroid) return _buildMobile(context);
    return DropTarget(
      // Drop stays active in edit mode too so a YouTube/Shorts link can be
      // dragged anywhere in the window; files are handled after closing the
      // editor in _handleDroppedItems.
      enable: !_hotkeyDialogOpen && !_customLimitDialogOpen,
      onDragEntered: (_) {
        if (!_draggingFiles) setState(() => _draggingFiles = true);
      },
      onDragExited: (_) {
        if (_draggingFiles) setState(() => _draggingFiles = false);
      },
      onDragDone: (details) {
        if (_draggingFiles) setState(() => _draggingFiles = false);
        final raw = details.rawText;
        if (raw != null && raw.trim().isNotEmpty) {
          if (extractYouTubeVideoId(raw) != null || looksLikeYouTubeText(raw)) {
            unawaited(_handleIncomingYouTubeText(raw));
            return;
          }
        }
        unawaited(_handleDroppedItems(details.files));
      },
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handleMouseNavButton,
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.enter): _handleEnter,
            const SingleActivator(LogicalKeyboardKey.numpadEnter): _handleEnter,
            const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
            const SingleActivator(LogicalKeyboardKey.f5): _handleRefresh,
            const SingleActivator(LogicalKeyboardKey.browserBack): _handleBrowserBack,
            const SingleActivator(LogicalKeyboardKey.browserForward): _handleBrowserForward,
            const SingleActivator(LogicalKeyboardKey.browserRefresh): _handleBrowserRefresh,
            const SingleActivator(LogicalKeyboardKey.browserHome): _handleBrowserHome,
            const SingleActivator(LogicalKeyboardKey.keyO, control: true): () => unawaited(_pickFile()),
          },
          child: Focus(
            focusNode: _rootFocus,
            onKeyEvent: _handleRootKeyEvent,
            child: Scaffold(
            backgroundColor: ClipColors.bgTop,
            body: DragToResizeArea(
              enableResizeEdges: const [
                ResizeEdge.left,
                ResizeEdge.topLeft,
                ResizeEdge.top,
                ResizeEdge.topRight,
                ResizeEdge.right,
                ResizeEdge.bottomRight,
                ResizeEdge.bottom,
                ResizeEdge.bottomLeft,
              ],
              resizeEdgeSize: 4,
              child: AnimatedBuilder(
              animation: c,
              builder: (context, _) {
                final notice = c.systemNotice;
                final showNotice = notice != null && !_hotkeyDialogOpen;
                final editingActive = _editing &&
                    c.phase == AppPhase.idle &&
                    c.ffmpegAvailable &&
                    c.selectedPath != null &&
                    c.selectedMedia != null &&
                    c.selectedFile != null;
                return ColoredBox(
                  color: ClipColors.bgTop,
                  child: Column(
                    children: [
                      _Header(
                        controller: c,
                        onHotkeyTap: () => unawaited(_editHotkey()),
                      ),
                      if (!c.ffmpegAvailable) _FfmpegMissingBar(controller: c),
                      Expanded(
                        child: editingActive
                            ? VideoEditor(
                                key: ValueKey('editor-${c.selectedPath}'),
                                controller: c,
                                path: c.selectedPath!,
                                media: c.selectedMedia!,
                                onClose: _closeEditor,
                              )
                            : Stack(
                          children: [
                            Padding(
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
                                                  onPickFolder: () => unawaited(_pickOutputFolder()),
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
                                                  label: S.backToFileSelectionSemantics,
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
                                      _ActionPanel(controller: c, onRefocus: _refocus, onEdit: _openEditor),
                                      const SizedBox(height: 6),
                                      const _Footer(),
                                    ],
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
      ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Mobile source tab button
// ---------------------------------------------------------------------------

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
    final tooltip =
        registered ? S.hotkeyChipTooltipRegistered : S.hotkeyChipTooltipUnregistered;
    final radius = BorderRadius.circular(3);

    return DragToMoveArea(
      child: Container(
        height: 64,
        padding: const EdgeInsets.only(left: 16),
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
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'VideoCompressor',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14.8,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.25,
                    height: 1.0,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  S.headerSubtitle,
                  style: const TextStyle(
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
            Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _WindowControls(controller: c),
                Padding(
                  padding: const EdgeInsets.only(right: 10, bottom: 4),
                  child: Tooltip(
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
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WindowControls extends StatefulWidget {
  const _WindowControls({required this.controller});

  final AppController controller;

  @override
  State<_WindowControls> createState() => _WindowControlsState();
}

class _WindowControlsState extends State<_WindowControls> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(_syncMaximized());
  }

  Future<void> _syncMaximized() async {
    try {
      final maximized = await windowManager.isMaximized();
      if (mounted && maximized != _maximized) {
        setState(() => _maximized = maximized);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _maximized = false);
  }

  @override
  void onWindowRestore() {
    unawaited(_syncMaximized());
  }

  Future<void> _toggleMaximize() async {
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _WindowButton(
          icon: Icons.remove_rounded,
          tooltip: S.windowMinimize,
          onTap: () => unawaited(windowManager.minimize()),
        ),
        _WindowButton(
          icon: _maximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
          tooltip: _maximized ? S.windowRestore : S.windowMaximize,
          onTap: () => unawaited(_toggleMaximize()),
        ),
        _WindowButton(
          icon: Icons.close_rounded,
          tooltip: S.windowCloseToTray,
          close: true,
          onTap: () => unawaited(widget.controller.hideToTray()),
        ),
      ],
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.close = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool close;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final background = _hovered
        ? (widget.close ? const Color(0xFFC42B1C) : Colors.white.withValues(alpha: 0.10))
        : Colors.transparent;
    final foreground = _hovered && widget.close ? Colors.white : const Color(0xFFD6DEEB);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            if (!_hovered) setState(() => _hovered = true);
          },
          onExit: (_) {
            if (_hovered) setState(() => _hovered = false);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              width: 44,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: background),
              child: Icon(
                widget.icon,
                size: widget.close ? 16.5 : 14.5,
                color: foreground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Slim startup ribbon shown when FFmpeg/ffprobe are not found. Stays out of
/// the way; detailed setup steps live behind the "How to set up" button.
class _FfmpegMissingBar extends StatelessWidget {
  const _FfmpegMissingBar({required this.controller});

  final AppController controller;

  Future<void> _recheck(BuildContext context) async {
    await controller.recheckFfmpeg();
    if (!context.mounted) return;
    if (!controller.ffmpegAvailable) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(S.ffmpegStillMissing, style: const TextStyle(fontWeight: FontWeight.w600)),
          behavior: SnackBarBehavior.floating,
          backgroundColor: ClipColors.ink,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<void> _openHelp(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _FfmpegHelpDialog(controller: controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: const BoxDecoration(
        color: ClipColors.warningBg,
        border: Border(bottom: BorderSide(color: ClipColors.warningBorder)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, size: 16, color: ClipColors.warning),
          const SizedBox(width: 7),
          Text(
            S.ffmpegMissingTitle,
            style: const TextStyle(
              fontSize: 12.0,
              fontWeight: FontWeight.w700,
              color: ClipColors.text,
              height: 1.1,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '— ${S.ffmpegMissingShort}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: ClipColors.textSecondary,
                fontWeight: FontWeight.w500,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(width: 10),
          SecondaryButton(
            label: S.ffmpegHowToButton,
            icon: Icons.help_outline_rounded,
            height: 26,
            fontSize: 11.3,
            iconSize: 13.5,
            horizontalPadding: 8,
            borderColor: ClipColors.warningBorder,
            onPressed: () => unawaited(_openHelp(context)),
          ),
          const SizedBox(width: 6),
          SecondaryButton(
            label: S.ffmpegRecheckButton,
            icon: Icons.refresh_rounded,
            height: 26,
            fontSize: 11.3,
            iconSize: 13.5,
            horizontalPadding: 8,
            borderColor: ClipColors.warningBorder,
            onPressed: () => unawaited(_recheck(context)),
          ),
        ],
      ),
    );
  }
}

/// Setup instructions opened from the FFmpeg-missing ribbon.
class _FfmpegHelpDialog extends StatefulWidget {
  const _FfmpegHelpDialog({required this.controller});

  final AppController controller;

  @override
  State<_FfmpegHelpDialog> createState() => _FfmpegHelpDialogState();
}

class _FfmpegHelpDialogState extends State<_FfmpegHelpDialog> {
  bool _checking = false;
  bool _stillMissing = false;

  Future<void> _recheck() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _stillMissing = false;
    });
    await widget.controller.recheckFfmpeg();
    if (!mounted) return;
    if (widget.controller.ffmpegAvailable) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _checking = false;
      _stillMissing = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final error = c.ffmpegError;
    const bodyStyle = TextStyle(fontSize: 12.0, color: ClipColors.textSecondary, height: 1.4);
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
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
                      color: ClipColors.warningBg,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: ClipColors.warningBorder),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(Icons.build_circle_outlined, size: 17, color: ClipColors.warning),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      S.ffmpegHelpTitle,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ClipColors.text),
                    ),
                  ),
                  IconAction(
                    icon: Icons.close_rounded,
                    tooltip: S.closeTooltip,
                    size: 28,
                    iconSize: 18,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: ClipColors.divider),
              const SizedBox(height: 10),
              Text(S.ffmpegHelpIntro, style: bodyStyle),
              const SizedBox(height: 8),
              Text(S.ffmpegHelpStep1, style: bodyStyle),
              const SizedBox(height: 5),
              Text(S.ffmpegHelpStep2, style: bodyStyle),
              const SizedBox(height: 5),
              Text(S.ffmpegHelpStep3, style: bodyStyle),
              const SizedBox(height: 6),
              SelectableText(
                S.ffmpegHelpConfigPath(c.paths.configFile.path),
                style: const TextStyle(fontSize: 10.8, color: ClipColors.muted, fontWeight: FontWeight.w500),
              ),
              if (error != null && error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
                  decoration: BoxDecoration(
                    color: ClipColors.dangerBg,
                    borderRadius: BorderRadius.circular(3),
                    border: Border.all(color: ClipColors.dangerBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.ffmpegErrorDetailLabel,
                        style: const TextStyle(
                          fontSize: 9.4,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                          color: ClipColors.danger,
                          height: 1.0,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        error,
                        style: const TextStyle(
                          fontSize: 11.2,
                          color: ClipColors.textSecondary,
                          height: 1.3,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_stillMissing) ...[
                const SizedBox(height: 8),
                Text(
                  S.ffmpegStillMissing,
                  style: const TextStyle(fontSize: 11.5, color: ClipColors.danger, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  SecondaryButton(
                    label: S.ffmpegDownloadButton,
                    icon: Icons.download_rounded,
                    height: 34,
                    fontSize: 12.0,
                    iconSize: 14.5,
                    onPressed: () => unawaited(c.openFfmpegDownload()),
                  ),
                  SecondaryButton(
                    label: S.ffmpegShowConfigButton,
                    icon: Icons.folder_open_rounded,
                    height: 34,
                    fontSize: 12.0,
                    iconSize: 14.5,
                    onPressed: () => unawaited(c.showConfigFile()),
                  ),
                  PrimaryButton(
                    label: S.ffmpegRecheckButton,
                    icon: Icons.refresh_rounded,
                    height: 34,
                    fontSize: 12.2,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    onPressed: _checking ? null : () => unawaited(_recheck()),
                  ),
                ],
              ),
            ],
          ),
        ),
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
    final folder = c.config.outputFolder;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      decoration: cardDecoration(radius: 4, elevated: false),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: S.outputFolderTooltip(folder),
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
                            color: ClipColors.field,
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(color: ClipColors.border),
                          ),
                          child: const Icon(Icons.archive_outlined, size: 16, color: ClipColors.textSecondary),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                S.outputFolderLabel,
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
          _AudioDropdown(controller: c, onRefocus: onRefocus),
          const SizedBox(width: 6),
          SecondaryButton(
            label: S.fileButton,
            icon: Icons.video_file_outlined,
            onPressed: editable ? onPickFile : null,
            height: 32,
            fontSize: 12.2,
            iconSize: 15,
            horizontalPadding: 10,
            tooltip: S.fileButtonTooltip,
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
    this.compact = false,
  });
  final AppController controller;
  final VoidCallback onRefocus;
  final ValueChanged<bool> onDialogVisibility;
  final bool compact;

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
      label: S.limitLabel,
      value: formatTargetLabel(c.targetMB),
      tooltip: S.limitTooltip,
      enabled: enabled,
      selected: c.targetMB,
      options: [
        for (final value in c.targetOptions) _DropdownOption<double>(value, formatTargetLabel(value)),
        _DropdownOption<double>(_customSizeValue, S.customSizeOption),
      ],
      onSelected: (value) => unawaited(_handleSelected(context, value)),
      compact: compact,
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
      setState(() => _error = S.enterNumberError);
      return;
    }
    if (parsed < 0.5 || parsed > 2000) {
      setState(() => _error = S.rangeError);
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
                    Expanded(
                      child: Text(
                        S.customSizeTitle,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ClipColors.text),
                      ),
                    ),
                    IconAction(
                      icon: Icons.close_rounded,
                      tooltip: S.closeTooltip,
                      size: 28,
                      iconSize: 18,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  S.customSizeHelp,
                  style: const TextStyle(fontSize: 12.0, color: ClipColors.textSecondary, height: 1.35),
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
                    hintText: S.customSizeHint,
                    suffixText: S.unitMB,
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
                      label: S.cancel,
                      onPressed: () => Navigator.of(context).pop(),
                      height: 34,
                      fontSize: 12.4,
                      horizontalPadding: 12,
                    ),
                    const SizedBox(width: 6),
                    PrimaryButton(
                      label: S.apply,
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
  const _CeilingDropdown({
    required this.controller,
    required this.onRefocus,
    this.compact = false,
  });
  final AppController controller;
  final VoidCallback onRefocus;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final enabled = c.canEdit;
    return _MenuDropdown<int>(
      icon: Icons.aspect_ratio_rounded,
      label: S.ceilingLabel,
      value: formatResolutionCeiling(c.config.maxHeight),
      tooltip: S.ceilingTooltip,
      enabled: enabled,
      selected: c.config.maxHeight,
      options: [
        for (final height in c.maxHeightOptions) _DropdownOption<int>(height, formatResolutionCeiling(height)),
      ],
      onSelected: (value) {
        unawaited(c.setMaxHeight(value));
        onRefocus();
      },
      compact: compact,
    );
  }
}

class _AudioDropdown extends StatelessWidget {
  const _AudioDropdown({
    required this.controller,
    required this.onRefocus,
    this.compact = false,
  });

  final AppController controller;
  final VoidCallback onRefocus;
  final bool compact;

  String _valueLabel() {
    final c = controller;
    switch (c.config.audioMode) {
      case AudioQualityMode.auto:
        return S.audioAutoOption;
      case AudioQualityMode.source:
        return compact ? S.audioSourceCompact : S.audioSourceOption;
      case AudioQualityMode.bitrate:
        final plan = c.selectedPlan;
        if (plan != null && plan.audioCappedBySource && !compact) {
          return '${c.config.audioKbps} → ${plan.audioKbps} ${S.kbpsUnit}';
        }
        return '${c.config.audioKbps} ${S.kbpsUnit}';
    }
  }

  int _selectedValue() {
    final c = controller;
    switch (c.config.audioMode) {
      case AudioQualityMode.auto:
        return kAudioOptionAuto;
      case AudioQualityMode.source:
        return kAudioOptionSource;
      case AudioQualityMode.bitrate:
        return c.config.audioKbps;
    }
  }

  String _tooltip() {
    final sourceKbps = controller.selectedMedia?.sourceAudioKbps ?? 0;
    if (sourceKbps > 0) {
      return '${S.audioTooltip}\n${S.audioSourceBitrate(sourceKbps)}';
    }
    return S.audioTooltip;
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final sourceKbps = c.selectedMedia?.sourceAudioKbps ?? 0;
    return _MenuDropdown<int>(
      icon: Icons.graphic_eq_rounded,
      label: S.audioLabel,
      value: _valueLabel(),
      tooltip: _tooltip(),
      enabled: c.canEdit,
      selected: _selectedValue(),
      options: [
        _DropdownOption<int>(kAudioOptionAuto, S.audioAutoOption),
        for (final kbps in c.audioBitrateOptions)
          _DropdownOption<int>(
            kbps,
            sourceKbps > 0 && kbps > sourceKbps
                ? S.audioOptionAboveSource('$kbps ${S.kbpsUnit}', sourceKbps)
                : '$kbps ${S.kbpsUnit}',
          ),
        _DropdownOption<int>(kAudioOptionSource, S.audioSourceOption),
      ],
      onSelected: (value) {
        unawaited(c.setAudioOption(value));
        onRefocus();
      },
      compact: compact,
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
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String tooltip;
  final bool enabled;
  final T selected;
  final List<_DropdownOption<T>> options;
  final ValueChanged<T> onSelected;
  final bool compact;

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
          child: compact
              ? Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: enabled ? Colors.white : ClipColors.field,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: enabled ? ClipColors.border : ClipColors.divider),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(icon, size: 14, color: enabled ? ClipColors.muted : ClipColors.faint),
                      const SizedBox(width: 3),
                      Flexible(
                        child: Text(
                          value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.6,
                            fontWeight: FontWeight.w700,
                            color: enabled ? ClipColors.text : ClipColors.faint,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 1),
                      Icon(Icons.expand_more_rounded, size: 15, color: enabled ? ClipColors.textSecondary : ClipColors.faint),
                    ],
                  ),
                )
              : Container(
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
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Row(
          children: [
            const Icon(Icons.info_outline_rounded, size: 14, color: ClipColors.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                S.noVideoSelectedHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.8, color: ClipColors.muted, fontWeight: FontWeight.w500),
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
      line2 = S.fileStillWritingLine;
      line2Color = ClipColors.warning;
    } else if (error != null) {
      line2 = error;
      line2Color = ClipColors.danger;
    } else if (media == null || plan == null) {
      line2 = loading ? S.readingFileDetails : S.detailsUnknown;
      line2Color = ClipColors.muted;
    } else if (c.selectedFitsLimit) {
      final sourceAudio = media.hasAudio && media.sourceAudioKbps > 0
          ? '  ·  ${S.audioSourceQualityLabel(media.sourceAudioKbps)}'
          : '';
      line2 = '${formatBytes(file.sizeBytes)} ≤ ${formatTargetLabel(c.targetMB)}  ·  '
          '${formatDuration(media.durationSeconds)}  ·  ${media.width}×${media.height} @ ${formatFps(media.fps)} fps  ·  '
          '${S.noCompressionNeededSuffix}$sourceAudio';
    } else {
      final resolution = plan.resize
          ? '${media.width}×${media.height} → ${plan.outputWidth}×${plan.outputHeight}'
          : '${plan.outputWidth}×${plan.outputHeight}';
      line2 = '${formatBytes(file.sizeBytes)} → ≈ ${formatMegabytes(plan.budgetBytes)}  ·  '
          '${formatDuration(media.durationSeconds)}  ·  $resolution @ ${formatFps(plan.outputFps)} fps  ·  '
          '~${S.videoBitrate(plan.videoKbps)}${plan.hasAudio ? ' + ${S.audioBitrate(plan.audioKbps)}' : ''}';
    }

    Widget pill;
    if (c.selectedIsWriting && c.phase == AppPhase.idle) {
      pill = StatusPill(
        text: S.pillWriting,
        foreground: ClipColors.warning,
        background: ClipColors.warningBg,
        border: ClipColors.warningBorder,
        spinner: true,
        tooltip: S.pillWritingTooltip,
      );
    } else if (error != null) {
      pill = StatusPill(
        text: media == null ? S.pillUnavailable : S.pillLimitUnsuitable,
        foreground: ClipColors.danger,
        background: ClipColors.dangerBg,
        border: ClipColors.dangerBorder,
        icon: Icons.error_outline_rounded,
        tooltip: error,
      );
    } else if (c.phase == AppPhase.encoding) {
      pill = StatusPill(
        text: S.pillCompressing,
        foreground: ClipColors.accentDark,
        background: ClipColors.accentSoft,
        border: ClipColors.accentBorder,
        spinner: true,
      );
    } else if (c.phase == AppPhase.result) {
      pill = StatusPill(
        text: S.pillDone,
        foreground: ClipColors.success,
        background: ClipColors.successBg,
        border: ClipColors.successBorder,
        icon: Icons.check_circle_outline_rounded,
      );
    } else if (c.selectedFitsLimit) {
      pill = StatusPill(
        text: S.pillAlreadyFits,
        foreground: ClipColors.success,
        background: ClipColors.successBg,
        border: ClipColors.successBorder,
        icon: Icons.check_circle_outline_rounded,
      );
    } else if (media == null && loading) {
      pill = StatusPill(
        text: S.pillChecking,
        foreground: ClipColors.textSecondary,
        background: ClipColors.field,
        border: ClipColors.divider,
        spinner: true,
      );
    } else {
      pill = StatusPill(
        text: S.pillReady,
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
                const SizedBox(height: 4),
                if (c.phase == AppPhase.idle &&
                    error == null &&
                    media != null &&
                    plan != null &&
                    !c.selectedFitsLimit &&
                    !c.selectedIsWriting)
                  _PlanFacts(file: file, media: media, plan: plan)
                else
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
          if (c.editCount > 0 && c.phase == AppPhase.idle) ...[
            SecondaryButton(
              label: S.editResetAllCount(c.editCount),
              icon: Icons.restart_alt_rounded,
              height: 28,
              fontSize: 11.0,
              iconSize: 13.5,
              horizontalPadding: 8,
              onPressed: c.resetAllEdits,
            ),
            const SizedBox(width: 8),
          ],
          pill,
          if (c.phase == AppPhase.idle) ...[
            const SizedBox(width: 6),
            IconAction(
              icon: Icons.close_rounded,
              tooltip: S.browserClearSelectionTooltip,
              size: 26,
              iconSize: 15,
              onPressed: c.canEdit ? () => unawaited(c.clearSelection()) : null,
            ),
          ],
        ],
      ),
    );
  }
}

/// Spacious plan summary: labelled facts in a wrapping row, then the
/// video/audio budget bar and an explanation when audio is capped by the
/// source bitrate.
class _PlanFacts extends StatelessWidget {
  const _PlanFacts({required this.file, required this.media, required this.plan});

  final VideoFile file;
  final MediaInfo media;
  final CompressionPlan plan;

  @override
  Widget build(BuildContext context) {
    final resolution = plan.resize
        ? '${plan.sourceWidth}×${plan.sourceHeight} → ${plan.outputWidth}×${plan.outputHeight} @ ${formatFps(plan.outputFps)} fps'
        : '${plan.outputWidth}×${plan.outputHeight} @ ${formatFps(plan.outputFps)} fps';
    final duration = plan.trimmed
        ? S.editDurationOfSource(
            formatDuration(plan.durationSeconds),
            formatDuration(media.durationSeconds),
          )
        : formatDuration(plan.durationSeconds);
    final String audio;
    if (!plan.hasAudio) {
      audio = S.audioNoTrackFact;
    } else if (plan.audioSourceKbps > 0) {
      audio = plan.audioKbps == plan.audioSourceKbps
          ? S.audioFactSameAsSource(plan.audioKbps)
          : S.audioFactWithSource(plan.audioKbps, plan.audioSourceKbps);
    } else {
      audio = '${plan.audioKbps} ${S.kbpsUnit}';
    }
    Widget fact(String label, String value) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(
                fontSize: 9.0,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.75,
                color: ClipColors.muted,
                height: 1.0,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              style: const TextStyle(
                fontSize: 12.0,
                fontWeight: FontWeight.w600,
                color: ClipColors.text,
                height: 1.15,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 24,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.start,
          children: [
            fact(S.planFactSize, '${formatBytes(file.sizeBytes)} → ≈ ${formatMegabytes(plan.budgetBytes)}'),
            fact(S.planFactDuration, duration),
            fact(S.planFactResolution, resolution),
            fact(S.planFactVideo, '~${plan.videoKbps} ${S.kbpsUnit}'),
            fact(S.planFactAudio, audio),
          ],
        ),
        if (plan.hasAudio) ...[
          const SizedBox(height: 9),
          _BitrateSplitBar(plan: plan),
        ],
        if (plan.audioCappedBySource) ...[
          const SizedBox(height: 5),
          Row(
            children: [
              const Icon(Icons.info_outline_rounded, size: 13, color: ClipColors.muted),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  S.audioCappedBySource(
                    plan.audioRequestedKbps,
                    plan.audioSourceKbps,
                    plan.audioKbps,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10.6,
                    color: ClipColors.textSecondary,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Compact video/audio bitrate split shown under the compression plan, with a
/// warning when audio takes a large share of the budget.
class _BitrateSplitBar extends StatelessWidget {
  const _BitrateSplitBar({required this.plan});

  final CompressionPlan plan;

  @override
  Widget build(BuildContext context) {
    final total = plan.totalKbps <= 0 ? 1 : plan.totalKbps;
    final audioPct = ((plan.audioKbps * 100) / total).round().clamp(0, 100).toInt();
    final videoPct = 100 - audioPct;
    final warn = audioPct >= 33;
    const audioColor = Color(0xFFE59A2E);
    Widget dot(Color color) => Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(1)),
        );
    const legendStyle = TextStyle(
      fontSize: 10.6,
      color: ClipColors.muted,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final tooltip = S.bitrateSplitTooltip(
      '${plan.videoKbps} ${S.kbpsUnit}',
      '${plan.audioKbps} ${S.kbpsUnit}',
      videoPct,
      audioPct,
    );
    return Tooltip(
      message: plan.audioSourceKbps > 0
          ? '$tooltip\n${S.audioSourceBitrate(plan.audioSourceKbps)}'
          : tooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 180,
            height: 8,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: ClipColors.field,
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: ClipColors.divider, width: 0.5),
            ),
            child: Row(
              children: [
                if (videoPct > 0)
                  Expanded(flex: videoPct, child: Container(color: ClipColors.accent)),
                if (audioPct > 0)
                  Expanded(flex: audioPct, child: Container(color: audioColor)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          dot(ClipColors.accent),
          const SizedBox(width: 4),
          Text(S.videoShareLabel(videoPct), style: legendStyle),
          const SizedBox(width: 8),
          dot(audioColor),
          const SizedBox(width: 4),
          Text(S.audioShareLabel(audioPct), style: legendStyle),
          if (warn) ...[
            const SizedBox(width: 5),
            Tooltip(
              message: S.audioBudgetWarning(audioPct),
              waitDuration: const Duration(milliseconds: 400),
              child: const Icon(Icons.warning_amber_rounded, size: 13, color: ClipColors.warning),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Action panel (idle / waiting / encoding / result)
// ---------------------------------------------------------------------------

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({
    required this.controller,
    required this.onRefocus,
    required this.onEdit,
  });

  final AppController controller;
  final VoidCallback onRefocus;
  final VoidCallback onEdit;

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
    final canEditVideo = c.canEdit &&
        hasSelection &&
        !c.isScanning &&
        !c.selectedIsWriting &&
        c.ffmpegAvailable &&
        c.selectedMedia != null;
    final fits = c.selectedFitsLimit;
    final targetLabel = formatTargetLabel(c.targetMB);

    final label = fits ? S.copyToDiscordLabel : S.compressToLabel(targetLabel);
    final icon = fits ? Icons.content_copy_rounded : Icons.bolt_rounded;
    final showCopySource = hasSelection && !fits;
    final canCopySource = c.canEdit &&
        hasSelection &&
        !c.isScanning &&
        !c.selectedIsWriting &&
        !c.copyingSource;

    final String hint;
    if (!hasSelection) {
      hint = S.idleHintNoSelection;
    } else if (fits) {
      hint = S.idleHintFits(targetLabel);
    } else {
      hint = S.idleHintCompress;
    }

    final String subline;
    Color sublineColor = ClipColors.muted;
    IconData sublineIcon = Icons.folder_outlined;
    if (hasSelection && c.selectedIsWriting) {
      subline = S.fileStillWritingLine;
      sublineColor = ClipColors.warning;
      sublineIcon = Icons.hourglass_top_rounded;
    } else {
      subline = S.saveToSubline(c.config.outputFolder);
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
            const SizedBox(width: 8),
            SecondaryButton(
              label: c.selectedHasEdit ? S.editButtonModified : S.editButton,
              icon: Icons.content_cut_rounded,
              height: 40,
              fontSize: 12.2,
              iconSize: 16,
              horizontalPadding: 11,
              tooltip: S.editButtonTooltip,
              onPressed: canEditVideo ? onEdit : null,
            ),
            if (showCopySource) ...[
              const SizedBox(width: 6),
              SubtleIconButton(
                icon: Icons.content_copy_rounded,
                tooltip: S.copySourceTooltip,
                size: 40,
                iconSize: 17,
                onPressed: canCopySource
                    ? () {
                        unawaited(c.copySelectedFile());
                        onRefocus();
                      }
                    : null,
              ),
            ],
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
    final name = c.activeInputName ?? S.fileFallbackName;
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
                c.cancelling ? S.waitingStopping : S.waitingTitle,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: ClipColors.text),
              ),
              const SizedBox(height: 3),
              Text(
                S.waitingDescription(name),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.9, color: ClipColors.textSecondary, height: 1.3),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  MetaItem(icon: Icons.hourglass_bottom_rounded, text: S.waitingFor(formatDuration(waited.inSeconds))),
                  if (ws != null && ws.sizeBytes > 0)
                    MetaItem(icon: Icons.sd_storage_outlined, text: formatBytes(ws.sizeBytes)),
                  if (ws != null && ws.locked)
                    MetaItem(icon: Icons.lock_outline_rounded, text: S.waitingFileOpenForWrite),
                  if (ws != null && ws.stableSeconds > 0)
                    MetaItem(
                      icon: Icons.timer_outlined,
                      text: S.waitingNotChanging(formatElapsedShort(Duration(milliseconds: (ws.stableSeconds * 1000).round()))),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        SecondaryButton(
          label: c.cancelling ? S.stoppingButton : S.cancelEscButton,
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

    final phaseTitle = S.passTitle(pass);
    final percent = (overall * 100).clamp(0, 100).toStringAsFixed(0);
    final etaText = eta == null ? S.etaEstimating : S.etaLeft(formatDuration(eta.inSeconds));
    final speedText = speed <= 0 ? S.speedUnknown : S.speedValue(_formatSpeed(speed));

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
                          text: S.attemptOf(attempt, 3),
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
                      MetaItem(icon: Icons.schedule_rounded, text: S.elapsedTime(formatDuration(elapsed.inSeconds))),
                      if (plan != null)
                        MetaItem(
                          icon: Icons.hd_outlined,
                          text: '${plan.outputWidth}×${plan.outputHeight} · ~${plan.totalKbps} ${S.kbpsUnit}',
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
                  label: c.cancelling ? S.stoppingButton : S.cancelEscButton,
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
          Text(
            S.stoppingFfmpegNote,
            style: const TextStyle(fontSize: 11.4, color: ClipColors.muted),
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
        ? S.resultFitsTitle
        : S.resultDoneTitle(formatBytes(r.outputBytes), saved);
    final outName = p.basename(r.outputPath);

    final details = skipped
        ? S.resultFitsDetails(outName, formatBytes(r.outputBytes), formatTargetLabel(r.limitMB))
        : '$outName  ·  ${plan!.outputWidth}×${plan.outputHeight} @ ${formatFps(plan.outputFps)} fps  ·  '
            '${formatDuration(plan.durationSeconds)}  ·  ${formatBytes(r.inputBytes)} → ${formatBytes(r.outputBytes)}'
            '${r.attempts > 1 ? S.resultAttemptsSuffix(r.attempts) : ''}';

    IconData hintIcon;
    String hintText;
    Color hintFg;
    Color hintBg;
    Color hintBorder;

    if (c.copyingResult) {
      hintIcon = Icons.sync_rounded;
      hintText = S.resultCopyingClipboard;
      hintFg = ClipColors.accentDark;
      hintBg = ClipColors.accentSoft;
      hintBorder = ClipColors.accentBorder;
    } else if (c.savingResult) {
      hintIcon = Icons.save_alt_rounded;
      hintText = S.resultSavingFile;
      hintFg = ClipColors.accentDark;
      hintBg = ClipColors.accentSoft;
      hintBorder = ClipColors.accentBorder;
    } else if (c.resultSaveError != null) {
      hintIcon = Icons.error_outline_rounded;
      hintText = c.resultSaveError!;
      hintFg = ClipColors.danger;
      hintBg = ClipColors.dangerBg;
      hintBorder = ClipColors.dangerBorder;
    } else if (c.clipboardHasResult) {
      if (c.revealError != null) {
        hintIcon = Icons.info_outline_rounded;
        hintText = S.resultInClipboardWithError(c.revealError!);
        hintFg = ClipColors.warning;
        hintBg = ClipColors.warningBg;
        hintBorder = ClipColors.warningBorder;
      } else {
        hintIcon = Icons.check_circle_outline_rounded;
        hintText = S.resultInClipboard;
        hintFg = ClipColors.success;
        hintBg = ClipColors.successBg;
        hintBorder = ClipColors.successBorder;
      }
    } else {
      hintIcon = Icons.error_outline_rounded;
      hintText = S.resultClipboardFailed(c.clipboardError == null ? '' : ' (${c.clipboardError})');
      hintFg = ClipColors.danger;
      hintBg = ClipColors.dangerBg;
      hintBorder = ClipColors.dangerBorder;
    }

    final busy = c.copyingResult || c.savingResult;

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
              label: c.copyingResult ? S.copyingButton : S.copyFile,
              icon: Icons.content_copy_rounded,
              height: 36,
              fontSize: 12.8,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              onPressed: busy
                  ? null
                  : () {
                      unawaited(c.copyResultAgain());
                      onRefocus();
                    },
            ),
            SecondaryButton(
              label: c.savingResult
                  ? S.resultSavingButton
                  : (c.resultSaved ? S.resultSavedButton : S.resultSaveButton),
              icon: c.resultSaved ? Icons.check_rounded : Icons.save_alt_rounded,
              height: 36,
              fontSize: 12.2,
              iconSize: 15,
              onPressed: busy || c.resultSaved
                  ? null
                  : () {
                      unawaited(c.saveResult());
                      onRefocus();
                    },
              tooltip: S.resultSaveTooltip(c.config.outputFolder),
            ),
            SecondaryButton(
              label: S.showInFolder,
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
              label: S.nextFile,
              icon: Icons.refresh_rounded,
              height: 36,
              fontSize: 12.2,
              iconSize: 15,
              onPressed: () {
                c.resetToIdleAndRefresh();
                onRefocus();
              },
              tooltip: S.nextFileTooltip,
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
    return Row(
      children: [
        Expanded(
          child: Text(
            S.footerLeft,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.4,
              letterSpacing: 0.7,
              color: ClipColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          S.footerRight,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 10.4, color: ClipColors.muted, fontWeight: FontWeight.w500),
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
            busy ? S.dropOverlayBusyTitle : S.dropOverlayTitle,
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
              busy ? S.dropOverlayBusyBody : S.dropOverlayBody,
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
        _error = S.hotkeyDialogUnsupportedKey;
      });
      return KeyEventResult.handled;
    }
    if (modifiers.isEmpty) {
      setState(() {
        _error = S.hotkeyDialogNeedModifier;
      });
      return KeyEventResult.handled;
    }

    final spec = buildHotkeySpec(modifiers: modifiers, keyName: keyName);
    if (!isValidHotkeySpec(spec)) {
      setState(() {
        _error = S.hotkeyDialogUnsupportedCombo;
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
                    Expanded(
                      child: Text(
                        S.hotkeyDialogTitle,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ClipColors.text),
                      ),
                    ),
                    IconAction(
                      icon: Icons.close_rounded,
                      tooltip: S.closeTooltip,
                      size: 28,
                      iconSize: 18,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  S.hotkeyDialogDescription,
                  style: const TextStyle(fontSize: 12.2, color: ClipColors.textSecondary, height: 1.35),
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
                          Text(
                            S.hotkeyDialogNewComboLabel,
                            style: const TextStyle(
                              fontSize: 9.4,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.9,
                              color: ClipColors.muted,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _capturedSpec == null ? S.hotkeyDialogPressCombo : formatHotkey(_capturedSpec!),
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
                  _error ?? S.hotkeyDialogExample,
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
                      label: S.hotkeyDialogReset,
                      onPressed: _resetToDefault,
                      height: 34,
                      fontSize: 12.0,
                      horizontalPadding: 10,
                      foreground: ClipColors.textSecondary,
                    ),
                    const Spacer(),
                    SecondaryButton(
                      label: S.cancel,
                      onPressed: () => Navigator.of(context).pop(),
                      height: 34,
                      fontSize: 12.4,
                      horizontalPadding: 12,
                    ),
                    const SizedBox(width: 6),
                    PrimaryButton(
                      label: S.save,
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
