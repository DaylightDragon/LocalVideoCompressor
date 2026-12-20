import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../app_controller.dart';
import '../config_store.dart';
import '../file_activity.dart';
import '../formatting.dart';
import '../l10n.dart';
import '../models.dart';
import 'widgets.dart';
import 'youtube_panel.dart';

/// Embedded file browser: starts in the last opened folder (falling back to
/// Videos → home → root / first drive), can walk anywhere on the disks, shows
/// all entries and supports list + tile views.
/// Video files are selected into [AppController]; folders are opened on
/// double click (or Enter on the highlighted folder).
class FileBrowser extends StatefulWidget {
  const FileBrowser({
    super.key,
    required this.controller,
    required this.enabled,
  });

  final AppController controller;
  final bool enabled;

  @override
  FileBrowserState createState() => FileBrowserState();
}

enum _EntryKind { folder, drive, video, other }

class _BrowserEntry {
  const _BrowserEntry({
    required this.name,
    required this.path,
    required this.kind,
    this.sizeBytes = 0,
    this.modified,
    this.extension = '',
  });

  final String name;
  final String path;
  final _EntryKind kind;
  final int sizeBytes;
  final DateTime? modified;
  final String extension;

  bool get isFolderLike => kind == _EntryKind.folder || kind == _EntryKind.drive;
  bool get isDrive => kind == _EntryKind.drive;
  bool get isVideo => kind == _EntryKind.video;
}

class _Crumb {
  const _Crumb(this.label, this.path);
  final String label;
  final String? path;
}

class _QuickPlace {
  const _QuickPlace(this.label, this.path, this.icon);
  final String label;
  final String path;
  final IconData icon;
}

class FileBrowserState extends State<FileBrowser> {
  static const double _listThumbWidth = 72;
  static const double _listThumbHeight = 40.5;
  static const double _listGap = 10;
  static const double _listSizeColumn = 86;
  static const double _listDateColumn = 132;
  static const double _listRowExtent = 52;

  final FocusNode _focusNode = FocusNode(debugLabel: 'file-browser');
  final ScrollController _listScroll = ScrollController();
  final ScrollController _gridScroll = ScrollController();

  String? _currentDir;
  List<_BrowserEntry> _entries = [];
  final List<String?> _backStack = [];
  final List<String?> _forwardStack = [];

  String? _highlightedPath;
  bool _loading = true;
  String? _error;
  bool _onlyVideos = Platform.isAndroid;
  bool _gridView = false;
  bool _youTubeMode = false;

  List<_QuickPlace> _places = [];
  List<String> _drives = [];

  int _loadGeneration = 0;
  int _lastNavigateToken = 0;
  int _lastYouTubeToken = 0;
  String? _lastControllerPath;
  String _quickSignature = '';

  int _lastTapAtMs = 0;
  String? _lastTapPath;

  int _lastPlayerOpenAtMs = 0;
  String? _lastPlayerOpenPath;

  int _gridColumns = 3;
  double _gridMainExtent = 140;

  AppController get c => widget.controller;
  bool get _mobile => Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    _lastNavigateToken = c.browserNavigateToken;
    _lastYouTubeToken = c.youtubeNavigateToken;
    _lastControllerPath = c.selectedPath;
    _quickSignature = _quickSignatureOf(c);
    _places = _buildPlaces();
    c.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadInitial());
    });
  }

  @override
  void dispose() {
    _loadGeneration++;
    c.removeListener(_onControllerChanged);
    _focusNode.dispose();
    _listScroll.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  void requestFocus() {
    if (mounted) _focusNode.requestFocus();
  }

  /// Folder currently shown in the browser, or null for the Windows drives view.
  String? get currentFolder => _currentDir;

  Future<void> reload() async {
    if (_loading) return;
    if (_youTubeMode) {
      if (c.youtubeInput.trim().isNotEmpty) {
        unawaited(c.inspectYouTube(c.youtubeInput));
      }
      return;
    }
    await _loadDirectory(_currentDir, highlightHint: _highlightedPath ?? c.selectedPath);
  }

  void openYouTubeTab() {
    if (!mounted) return;
    setState(() {
      _youTubeMode = true;
      _highlightedPath = null;
    });
    _focusNode.requestFocus();
  }

  void _exitYouTubeTab() {
    if (!mounted) return;
    setState(() {
      _youTubeMode = false;
      _highlightedPath = null;
    });
    _focusNode.requestFocus();
  }

  Future<void> navigateTo(String directory) => _navigateToDirectory(directory);

  bool get canGoBack => _canGoBack;
  bool get canGoForward => _canGoForward;
  bool get isLoading => _loading;

  /// Navigates browser history (used by mouse side buttons and the physical
  /// browser Back/Forward keys). No-op while the browser is blocked or busy.
  Future<void> goBack() async {
    if (!widget.enabled || _loading || !_canGoBack) return;
    await _goBack();
    _focusNode.requestFocus();
  }

  Future<void> goForward() async {
    if (!widget.enabled || _loading || !_canGoForward) return;
    await _goForward();
    _focusNode.requestFocus();
  }

  Future<void> goHome() async {
    if (!widget.enabled || _loading) return;
    await _navigateToDirectory(homeFolder());
    _focusNode.requestFocus();
  }

  Future<void> _addFavoriteFolder() async {
    if (!widget.enabled) return;
    String? picked;
    if (Platform.isAndroid) {
      // Android's SAF folder picker (ACTION_OPEN_DOCUMENT_TREE) refuses to
      // grant the root of internal storage or Download ("Can't use this
      // folder"). The app already has All files access for the browser, so
      // pick the directory in-app instead.
      final current = _currentDir;
      final start = current != null && Directory(current).existsSync()
          ? current
          : AppRuntimePaths.androidSharedRoot;
      picked = await showDialog<String>(
        context: context,
        builder: (_) => _MobileFolderPickerDialog(initialDirectory: start),
      );
    } else {
      try {
        picked = await getDirectoryPath(
          initialDirectory: _currentDir,
          confirmButtonText: S.browserAddFavoriteDialog,
        );
      } catch (error) {
        c.reportExternalError('${S.pickFolderDialogFailedPrefix}: $error');
        return;
      }
    }
    if (picked == null || picked.trim().isEmpty) return;
    await c.addFavoriteFolder(picked);
    if (!mounted) return;
    await _navigateToDirectory(picked);
  }

  Future<bool> _confirmRemoveFavoriteFolder(String favorite) async {
    final label = _favoriteLabel(favorite);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
        actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        title: Row(
          children: [
            const Icon(Icons.delete_outline_rounded,
                size: 22, color: ClipColors.danger),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                S.favoriteRemoveTitle,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: ClipColors.text,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: ClipColors.field,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ClipColors.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.folder_special_rounded,
                      size: 20, color: Color(0xFFD99A1E)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.8,
                            fontWeight: FontWeight.w700,
                            color: ClipColors.text,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          favorite,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.6,
                            fontWeight: FontWeight.w500,
                            color: ClipColors.muted,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              S.favoriteRemoveBody,
              style: const TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w500,
                color: ClipColors.textSecondary,
                height: 1.35,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              S.cancel,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                color: ClipColors.textSecondary,
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: ClipColors.danger,
              backgroundColor: ClipColors.dangerBg,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              S.favoriteRemoveConfirm,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _removeFavoriteFolder(String favorite) async {
    if (!await _confirmRemoveFavoriteFolder(favorite)) return;
    await c.removeFavoriteFolder(favorite);
  }

  Future<void> _showFavoriteFoldersSheet() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFFF7F8FA),
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final favorites = c.config.favoriteFolders;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.62,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.folder_special_rounded,
                            size: 21, color: Color(0xFFD99A1E)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            S.mobileFavoriteFoldersTitle,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: ClipColors.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      S.mobileFavoriteFoldersHint,
                      style: const TextStyle(
                        fontSize: 11.4,
                        fontWeight: FontWeight.w500,
                        color: ClipColors.muted,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (favorites.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Text(
                          S.browserFavoritesEmpty,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: ClipColors.muted,
                            height: 1.3,
                          ),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: favorites.length,
                          separatorBuilder: (_, __) => const Divider(
                            height: 1,
                            thickness: 1,
                            color: ClipColors.divider,
                          ),
                          itemBuilder: (context, index) {
                            final favorite = favorites[index];
                            return ListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 2),
                              dense: true,
                              leading: const Icon(Icons.folder_special_rounded,
                                  color: Color(0xFFD99A1E)),
                              title: Text(
                                _favoriteLabel(favorite),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.4,
                                  fontWeight: FontWeight.w600,
                                  color: ClipColors.text,
                                ),
                              ),
                              subtitle: Text(
                                favorite,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.6,
                                  fontWeight: FontWeight.w500,
                                  color: ClipColors.muted,
                                ),
                              ),
                              onTap: () {
                                Navigator.of(context).pop();
                                unawaited(_navigateToDirectory(favorite));
                              },
                              trailing: IconButton(
                                tooltip: S.browserRemoveFavoriteTooltip,
                                icon: const Icon(Icons.delete_outline_rounded,
                                    color: ClipColors.danger),
                                onPressed: widget.enabled
                                    ? () async {
                                        final removed =
                                            await _confirmRemoveFavoriteFolder(
                                                favorite);
                                        if (!removed) return;
                                        await c.removeFavoriteFolder(favorite);
                                        setSheetState(() {});
                                      }
                                    : null,
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (mounted) _focusNode.requestFocus();
  }

  String _favoriteLabel(String path) {
    String normalized;
    try {
      normalized = p.normalize(path);
    } catch (_) {
      normalized = path;
    }
    if (Platform.isAndroid) {
      final root = p.normalize(AppRuntimePaths.androidSharedRoot);
      if (_samePath(normalized, p.join(root, 'DCIM', 'Camera'))) {
        return S.mobileCameraFolder;
      }
      if (_samePath(normalized, p.join(root, 'Download'))) {
        return S.mobileDownloadsFolder;
      }
    }
    final base = p.basename(normalized);
    if (base.isEmpty) return path;
    var sameBase = 0;
    for (final favorite in c.config.favoriteFolders) {
      try {
        if (p.basename(p.normalize(favorite)).toLowerCase() == base.toLowerCase()) sameBase++;
      } catch (_) {}
    }
    if (sameBase > 1) {
      final parentName = p.basename(p.dirname(normalized));
      if (parentName.isNotEmpty) return '$parentName${p.separator}$base';
    }
    return base;
  }

  /// Called by the page shortcut when Enter is pressed while focus is not in
  /// the browser. Returns true if the browser consumed the key (folder opened
  /// or non-video highlighted); returns false for a highlighted video so the
  /// page can start compression.
  bool activateHighlighted() {
    final entries = _visibleEntries;
    if (entries.isEmpty) return true;
    final selected = _findByPath(entries, _highlightedPath);
    if (selected == null) {
      final controllerPath = c.selectedPath;
      if (controllerPath != null &&
          entries.any((entry) => entry.isVideo && p.equals(entry.path, controllerPath))) {
        return false;
      }
      return true;
    }
    if (selected.isFolderLike) {
      unawaited(_navigateToDirectory(selected.path));
      return true;
    }
    if (selected.isVideo) return false;
    return true;
  }

  bool isPathInCurrentFolder(String path) {
    if (_currentDir == null) return false;
    try {
      return _samePath(p.dirname(p.normalize(path)), _currentDir!);
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadInitial() async {
    _drives = FileActivity.driveRoots();
    _quickSignature = _quickSignatureOf(c);
    _places = _buildPlaces();
    final start = c.startFolder;
    final initialHighlight = c.selectedPath;
    if (mounted) setState(() {});
    await _loadDirectory(start, highlightHint: initialHighlight);
  }

  String _quickSignatureOf(AppController controller) {
    return '${controller.config.outputFolder}\u0001${controller.config.favoriteFolders.join('\u0002')}';
  }

  List<_QuickPlace> _buildPlaces() {
    return [
      _QuickPlace(S.browserPlaceHome, homeFolder(), Icons.home_outlined),
      _QuickPlace(S.browserPlaceVideos, defaultVideosFolder(), Icons.video_library_rounded),
      _QuickPlace(S.browserPlaceOutput, c.config.outputFolder, Icons.archive_outlined),
    ];
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final signature = _quickSignatureOf(c);
    if (signature != _quickSignature) {
      _quickSignature = signature;
      setState(() => _places = _buildPlaces());
    }
    if (c.browserNavigateToken != _lastNavigateToken) {
      _lastNavigateToken = c.browserNavigateToken;
      _places = _buildPlaces();
      unawaited(_navigateToDirectory(c.startFolder, recordHistory: true));
      return;
    }
    if (!_mobile && c.youtubeNavigateToken != _lastYouTubeToken) {
      _lastYouTubeToken = c.youtubeNavigateToken;
      if (widget.enabled && mounted) {
        setState(() {
          _youTubeMode = true;
          _highlightedPath = null;
        });
      }
    }

    final selected = c.selectedPath;
    if (selected != _lastControllerPath) {
      _lastControllerPath = selected;
      if (mounted) {
        final match = selected == null ? null : _findByPath(_entries, selected);
        setState(() {
          _highlightedPath = (match != null && match.isVideo) ? match.path : null;
        });
      }
    }
  }

  _BrowserEntry? _findByPath(List<_BrowserEntry> entries, String? path) {
    if (path == null) return null;
    for (final entry in entries) {
      if (p.equals(entry.path, path)) return entry;
    }
    return null;
  }

  FolderSort get _sort =>
      FolderSort.tryParse(c.config.folderSorts[folderSortKey(_currentDir)]) ??
      const FolderSort.defaults();

  void _changeSort(BrowserSortColumn column) {
    final next = _sort.toggled(column);
    unawaited(c.setFolderSort(_currentDir, next));
    setState(() {});
    _focusNode.requestFocus();
  }

  int _compareEntries(_BrowserEntry a, _BrowserEntry b, FolderSort sort) {
    int primary;
    switch (sort.column) {
      case BrowserSortColumn.name:
        primary = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        if (primary == 0) primary = a.name.compareTo(b.name);
        return sort.descending ? -primary : primary;
      case BrowserSortColumn.size:
        primary = a.sizeBytes.compareTo(b.sizeBytes);
      case BrowserSortColumn.modified:
        primary = (a.modified?.millisecondsSinceEpoch ?? 0)
            .compareTo(b.modified?.millisecondsSinceEpoch ?? 0);
    }
    if (primary == 0) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      primary = byName != 0 ? byName : a.name.compareTo(b.name);
    }
    return sort.descending ? -primary : primary;
  }

  List<_BrowserEntry> get _visibleEntries {
    final entries = _onlyVideos
        ? _entries.where((entry) => entry.isFolderLike || entry.isVideo).toList()
        : List<_BrowserEntry>.of(_entries);
    final sort = _sort;
    entries.sort((a, b) => _compareEntries(a, b, sort));
    return entries;
  }

  bool get _isDrivesView => Platform.isWindows && _currentDir == null;

  String? _parentOf(String? dir) {
    if (dir == null) return null;
    if (!Platform.isWindows && p.equals(dir, '/')) return null;
    final parent = p.dirname(dir);
    if (p.equals(parent, dir)) {
      return Platform.isWindows ? null : dir;
    }
    return parent;
  }

  bool get _canGoUp {
    if (_currentDir == null) return false;
    if (!Platform.isWindows && p.equals(_currentDir!, '/')) return false;
    return true;
  }

  bool get _canGoBack => _backStack.isNotEmpty;
  bool get _canGoForward => _forwardStack.isNotEmpty;

  Future<void> _goUp() async {
    if (!_canGoUp) return;
    await _navigateToDirectory(_parentOf(_currentDir));
  }

  Future<void> _goBack() async {
    if (_backStack.isEmpty) return;
    final target = _backStack.removeLast();
    _forwardStack.add(_currentDir);
    await _loadDirectory(target);
  }

  Future<void> _goForward() async {
    if (_forwardStack.isEmpty) return;
    final target = _forwardStack.removeLast();
    _backStack.add(_currentDir);
    await _loadDirectory(target);
  }

  Future<void> _navigateToDirectory(String? target, {bool recordHistory = true}) async {
    if (!widget.enabled && recordHistory) return;
    final normalized = target == null ? null : p.normalize(target);
    final current = _currentDir;
    final same = (normalized == null && current == null) ||
        (normalized != null && current != null && p.equals(normalized, current));
    if (same) {
      await _loadDirectory(normalized, highlightHint: _highlightedPath);
      return;
    }
    if (recordHistory) {
      _backStack.add(current);
      _forwardStack.clear();
    }
    await _loadDirectory(normalized);
  }

  Future<void> _loadDirectory(String? target, {String? highlightHint}) async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _currentDir = target;
        _youTubeMode = false;
        _loading = true;
        _error = null;
        _entries = [];
        _highlightedPath = null;
        _lastTapPath = null;
        _lastTapAtMs = 0;
      });
    }

    List<_BrowserEntry> loaded = [];
    String? error;
    try {
      loaded = await _readEntries(target, generation);
    } on FileSystemException catch (e) {
      error = S.folderAccessDenied(e.message);
    } on Clip8Exception catch (e) {
      error = e.message;
    } catch (e) {
      error = S.folderReadFailed(e);
    }
    if (!mounted || generation != _loadGeneration) return;

    String? highlight;
    final hint = highlightHint;
    if (hint != null) {
      final match = _findByPath(loaded, hint);
      if (match != null) highlight = match.path;
    }
    if (highlight == null && error == null) {
      final selected = c.selectedPath;
      if (selected != null) {
        final match = _findByPath(loaded, selected);
        if (match != null && match.isVideo) highlight = match.path;
      }
    }

    if (mounted) {
      setState(() {
        _entries = loaded;
        _loading = false;
        _error = error;
        _highlightedPath = highlight;
      });
    }

    // Remember the last successfully opened folder (persisted in config).
    if (error == null && target != null) {
      c.rememberOpenedFolder(target);
    }

    // If the selected file lived in this folder and disappeared, clear it.
    final selected = c.selectedPath;
    if (error == null &&
        selected != null &&
        target != null &&
        p.equals(p.normalize(p.dirname(selected)), p.normalize(target)) &&
        !loaded.any((entry) => entry.isVideo && p.equals(entry.path, selected))) {
      unawaited(c.clearSelection());
    }

    if (mounted) _focusNode.requestFocus();
  }

  Future<List<_BrowserEntry>> _readEntries(String? target, int generation) async {
    if (Platform.isWindows && target == null) {
      _drives = FileActivity.driveRoots();
      return [
        for (final root in _drives)
          _BrowserEntry(
            name: _driveLabel(root),
            path: root,
            kind: _EntryKind.drive,
          ),
      ];
    }

    final dirPath = target ?? '/';
    final directory = Directory(dirPath);
    if (!await directory.exists()) {
      throw Clip8Exception(S.folderNotFound(dirPath));
    }

    final folders = <_BrowserEntry>[];
    final files = <_BrowserEntry>[];

    await for (final entity in directory.list(followLinks: false)) {
      if (generation != _loadGeneration) break;
      final name = p.basename(entity.path);
      if (entity is Directory) {
        DateTime? modified;
        try {
          modified = (await entity.stat()).modified;
        } catch (_) {
          // Folder disappeared or is inaccessible: still list it.
        }
        folders.add(_BrowserEntry(
          name: name,
          path: entity.path,
          kind: _EntryKind.folder,
          modified: modified,
        ));
      } else if (entity is File) {
        try {
          final stat = await entity.stat();
          if (stat.type != FileSystemEntityType.file) continue;
          final ext = p.extension(name).toLowerCase().replaceFirst('.', '');
          final isVideo = kVideoExtensions.contains(ext);
          files.add(
            _BrowserEntry(
              name: name,
              path: entity.path,
              kind: isVideo ? _EntryKind.video : _EntryKind.other,
              sizeBytes: stat.size,
              modified: stat.modified,
              extension: ext,
            ),
          );
        } catch (_) {
          // Unreadable file (locked, broken link, permissions): skip it.
        }
      }
    }

    return [...folders, ...files];
  }

  String _driveLabel(String root) {
    if (Platform.isWindows) {
      final clean = root.replaceAll('\\', '').replaceAll('/', '');
      return S.browserDriveLabel(clean);
    }
    if (root == '/') return S.browserRootLabel;
    return S.browserVolumeLabel(root);
  }

  List<_Crumb> _buildCrumbs() {
    if (_currentDir == null) {
      return [_Crumb(S.browserComputer, null)];
    }
    final crumbs = <_Crumb>[];
    if (Platform.isWindows) {
      crumbs.add(_Crumb(S.browserComputer, null));
      final dir = _currentDir!;
      final root = p.rootPrefix(dir);
      if (root.isNotEmpty) {
        crumbs.add(_Crumb(root.replaceAll('\\', ''), root));
        final rest = dir
            .substring(root.length)
            .split(RegExp(r'[\\/]+'))
            .where((segment) => segment.isNotEmpty)
            .toList();
        var accumulated = root;
        for (final segment in rest) {
          accumulated = p.join(accumulated, segment);
          crumbs.add(_Crumb(segment, accumulated));
        }
      }
    } else if (Platform.isAndroid) {
      var accumulated = '';
      for (final segment in _currentDir!.split('/').where((s) => s.isNotEmpty)) {
        accumulated = '$accumulated/$segment';
        crumbs.add(_Crumb(segment, accumulated));
      }
    } else {
      crumbs.add(_Crumb(S.browserComputer, '/'));
      var accumulated = '';
      for (final segment in _currentDir!.split('/').where((s) => s.isNotEmpty)) {
        accumulated = '$accumulated/$segment';
        crumbs.add(_Crumb(segment, accumulated));
      }
    }
    return crumbs;
  }

  // ---- Interaction ---------------------------------------------------------

  void _handleTap(_BrowserEntry entry) {
    if (!widget.enabled) return;
    if (_mobile) {
      if (entry.isFolderLike) {
        unawaited(_navigateToDirectory(entry.path));
      } else {
        _selectEntry(entry);
      }
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final isDouble = _lastTapPath != null &&
        p.equals(_lastTapPath!, entry.path) &&
        now - _lastTapAtMs <= 450 &&
        now - _lastTapAtMs >= 30;
    if (isDouble) {
      _lastTapPath = null;
      _lastTapAtMs = 0;
      unawaited(_activateEntry(entry));
      return;
    }
    _lastTapPath = entry.path;
    _lastTapAtMs = now;
    _selectEntry(entry);
  }

  void _selectEntry(_BrowserEntry entry) {
    if (!widget.enabled) return;
    if (mounted) {
      setState(() {
        _highlightedPath = entry.path;
      });
    }
    if (entry.isVideo) {
      unawaited(c.selectFile(entry.path));
    }
    _focusNode.requestFocus();
  }

  /// A click on a video's preview opens the original in the system player.
  /// The short de-bounce makes a quick double click still open only one
  /// player window instead of spawning two.
  void _openVideoInPlayer(_BrowserEntry entry) {
    if (!widget.enabled || _loading || !entry.isVideo) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastPlayerOpenPath != null &&
        p.equals(_lastPlayerOpenPath!, entry.path) &&
        now - _lastPlayerOpenAtMs < 700) {
      return;
    }
    _lastPlayerOpenPath = entry.path;
    _lastPlayerOpenAtMs = now;
    _selectEntry(entry);
    unawaited(c.openInSystemPlayer(entry.path));
  }

  /// Wraps a video preview in an independent tap target: single click selects
  /// the video, double click opens it in the system player. On hover a faint
  /// play icon is overlaid over the thumbnail.
  Widget _actionableThumb(_BrowserEntry entry, Widget child, {required bool compact}) {
    if (!entry.isVideo || !widget.enabled) return child;
    return _VideoThumbHover(
      tooltip: S.browserOpenInPlayerTooltip,
      iconSize: compact ? 18 : 32,
      onTap: () => _selectEntry(entry),
      onDoubleTap: () => _openVideoInPlayer(entry),
      child: child,
    );
  }

  Future<void> _activateEntry(_BrowserEntry entry) async {
    if (!widget.enabled) return;
    if (entry.isFolderLike) {
      await _navigateToDirectory(entry.path);
      return;
    }
    if (entry.isVideo) {
      if (mounted) {
        setState(() {
          _highlightedPath = entry.path;
        });
      }
      await c.selectFile(entry.path);
      if (!mounted || !widget.enabled) return;
      await c.compressSelected();
    }
  }

  void _moveHighlight(int delta) {
    final entries = _visibleEntries;
    if (entries.isEmpty) return;
    var index = -1;
    for (var i = 0; i < entries.length; i++) {
      if (_highlightedPath != null && p.equals(entries[i].path, _highlightedPath!)) {
        index = i;
        break;
      }
    }
    final int next;
    if (index < 0) {
      next = delta > 0 ? 0 : entries.length - 1;
    } else {
      next = (index + delta).clamp(0, entries.length - 1);
    }
    final entry = entries[next];
    _selectEntry(entry);
    _scrollToIndex(next);
  }

  void _scrollToIndex(int index) {
    if (_gridView) {
      if (!_gridScroll.hasClients) return;
      final position = _gridScroll.position;
      final row = index ~/ math.max(1, _gridColumns);
      final step = _gridMainExtent + 8;
      final viewport = position.viewportDimension;
      final target = (row * step - (viewport - _gridMainExtent) / 2)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      _gridScroll.animateTo(target, duration: const Duration(milliseconds: 110), curve: Curves.easeOut);
    } else {
      if (!_listScroll.hasClients) return;
      final position = _listScroll.position;
      final viewport = position.viewportDimension;
      final target = (index * _listRowExtent - (viewport - _listRowExtent) / 2)
          .clamp(0.0, position.maxScrollExtent)
          .toDouble();
      _listScroll.animateTo(target, duration: const Duration(milliseconds: 110), curve: Curves.easeOut);
    }
  }

  bool _isAltPressed() {
    final pressed = HardwareKeyboard.instance.logicalKeysPressed;
    return pressed.any((key) => key == LogicalKeyboardKey.altLeft || key == LogicalKeyboardKey.altRight);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled || _youTubeMode) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    // Physical browser navigation keys found on multimedia keyboards.
    if (key == LogicalKeyboardKey.browserBack) {
      if (_canGoBack && !_loading) unawaited(_goBack());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.browserForward) {
      if (_canGoForward && !_loading) unawaited(_goForward());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.browserRefresh) {
      if (!_loading) unawaited(reload());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.browserHome) {
      if (!_loading) unawaited(_navigateToDirectory(homeFolder()));
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft && _isAltPressed()) {
      if (_canGoUp && !_loading) {
        unawaited(_goUp());
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (_loading) return KeyEventResult.handled;
      final int delta;
      if (_gridView) {
        if (key == LogicalKeyboardKey.arrowLeft) {
          delta = -1;
        } else if (key == LogicalKeyboardKey.arrowRight) {
          delta = 1;
        } else {
          delta = key == LogicalKeyboardKey.arrowDown ? _gridColumns : -_gridColumns;
        }
      } else {
        delta = (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowRight) ? 1 : -1;
      }
      _moveHighlight(delta);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      return activateHighlighted() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.backspace) {
      if (_canGoUp && !_loading) {
        unawaited(_goUp());
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _changeView(bool grid) {
    if (_gridView == grid) return;
    setState(() => _gridView = grid);
    _focusNode.requestFocus();
    final entries = _visibleEntries;
    final index = entries.indexWhere(
      (entry) => _highlightedPath != null && p.equals(entry.path, _highlightedPath!),
    );
    if (index >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToIndex(index));
    }
  }

  // ---- UI ------------------------------------------------------------------

  /// Returns the selected file when it lives outside the folder currently
  /// shown in the browser (picked via drag-and-drop, the system file dialog,
  /// or after navigating away). Used for the pinned "external selection" bar.
  _BrowserEntry? _externalSelection() {
    final selectedPath = c.selectedPath;
    final selectedFile = c.selectedFile;
    if (selectedPath == null || selectedFile == null) return null;
    final parent = p.dirname(selectedPath);
    if (_currentDir != null && _samePath(parent, _currentDir!)) return null;
    return _BrowserEntry(
      name: selectedFile.name,
      path: selectedPath,
      kind: _EntryKind.video,
      sizeBytes: selectedFile.sizeBytes,
      modified: selectedFile.modified,
    );
  }

  @override
  Widget build(BuildContext context) {
    final entries = _visibleEntries;
    final external = _youTubeMode ? null : _externalSelection();
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKey,
      child: Container(
        decoration: cardDecoration(radius: _mobile ? 8 : 4, elevated: true),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            _buildToolbar(),
            if (_mobile && !_youTubeMode) _buildMobileFavoritesBar(),
            if (external != null)
              _ExternalSelectionBar(
                entry: external,
                enabled: widget.enabled,
                onReveal: widget.enabled
                    ? () => unawaited(_navigateToDirectory(p.dirname(external.path)))
                    : null,
                onClear: widget.enabled ? () => unawaited(c.clearSelection()) : null,
              ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_mobile) _buildSidebar(),
                  Expanded(
                    child: Opacity(
                      opacity: widget.enabled ? 1 : 0.55,
                      child: IgnorePointer(
                        ignoring: !widget.enabled,
                        child: _youTubeMode
                            ? YouTubePanel(controller: c)
                            : _buildContent(entries),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _buildStatusBar(entries),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar() {
    if (_mobile && !_youTubeMode) return _buildMobileToolbar();
    if (_youTubeMode) {
      return Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: const BoxDecoration(
          color: Color(0xFFF7F8FA),
          border: Border(bottom: BorderSide(color: ClipColors.border)),
        ),
        child: Row(
          children: [
            IconAction(
              icon: Icons.arrow_back_rounded,
              tooltip: S.browserBackTooltip,
              size: 28,
              iconSize: 16,
              onPressed: widget.enabled ? _exitYouTubeTab : null,
            ),
            const SizedBox(width: 6),
            const Icon(Icons.smart_display_rounded, size: 17, color: Color(0xFFD32F2F)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                S.youtubeTabTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.4,
                  fontWeight: FontWeight.w700,
                  color: ClipColors.text,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              c.ytDlpAvailable ? 'yt-dlp' : 'yt-dlp?',
              style: TextStyle(
                fontSize: 10.4,
                fontWeight: FontWeight.w600,
                color: c.ytDlpAvailable ? ClipColors.muted : ClipColors.danger,
              ),
            ),
          ],
        ),
      );
    }
    final editable = widget.enabled && !_loading;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: Color(0xFFF7F8FA),
        border: Border(bottom: BorderSide(color: ClipColors.border)),
      ),
      child: Row(
        children: [
          IconAction(
            icon: Icons.arrow_back_rounded,
            tooltip: S.browserBackTooltip,
            size: 28,
            iconSize: 16,
            onPressed: editable && _canGoBack ? () => unawaited(_goBack()) : null,
          ),
          const SizedBox(width: 1),
          IconAction(
            icon: Icons.arrow_forward_rounded,
            tooltip: S.browserForwardTooltip,
            size: 28,
            iconSize: 16,
            onPressed: editable && _canGoForward ? () => unawaited(_goForward()) : null,
          ),
          const SizedBox(width: 1),
          IconAction(
            icon: Icons.arrow_upward_rounded,
            tooltip: S.browserUpTooltip,
            size: 28,
            iconSize: 16,
            onPressed: editable && _canGoUp ? () => unawaited(_goUp()) : null,
          ),
          const SizedBox(width: 8),
          Expanded(child: _buildBreadcrumb()),
          const SizedBox(width: 6),
          IconAction(
            icon: Icons.folder_open_rounded,
            tooltip: S.browserOpenInFileManagerTooltip,
            size: 28,
            iconSize: 16,
            onPressed: widget.enabled && !_loading && _currentDir != null
                ? () => unawaited(c.openFolderExternally(_currentDir!))
                : null,
          ),
          const SizedBox(width: 2),
          IconAction(
            icon: Icons.content_copy_rounded,
            tooltip: S.browserCopyPathTooltip,
            size: 28,
            iconSize: 15,
            onPressed: widget.enabled && !_loading && _currentDir != null
                ? () => unawaited(_copyCurrentPath())
                : null,
          ),
          const SizedBox(width: 2),
          IconAction(
            icon: Icons.refresh_rounded,
            tooltip: S.browserRefreshTooltip,
            size: 28,
            iconSize: 16,
            onPressed: widget.enabled && !_loading ? () => unawaited(reload()) : null,
          ),
          const SizedBox(width: 6),
          _FilterToggle(
            active: _onlyVideos,
            onTap: widget.enabled
                ? () {
                    setState(() => _onlyVideos = !_onlyVideos);
                    _focusNode.requestFocus();
                  }
                : null,
          ),
          const SizedBox(width: 6),
          _ViewSwitch(
            grid: _gridView,
            onChanged: widget.enabled ? _changeView : null,
          ),
        ],
      ),
    );
  }

  Widget _buildMobileFavoritesBar() {
    final favorites = c.config.favoriteFolders;
    final editable = widget.enabled && !_loading;
    return Container(
      height: 48,
      decoration: const BoxDecoration(
        color: Color(0xFFF7F8FA),
        border: Border(bottom: BorderSide(color: ClipColors.border)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        children: [
          for (final favorite in favorites)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _MobilePinnedFolderChip(
                label: _favoriteLabel(favorite),
                active: _currentDir != null && _samePath(_currentDir!, favorite),
                onTap: editable ? () => unawaited(_navigateToDirectory(favorite)) : null,
                onLongPress: widget.enabled && !_loading
                    ? () => unawaited(_showFavoriteFoldersSheet())
                    : null,
              ),
            ),
          _MobileAddFolderChip(
            label: S.mobileAddFolder,
            onTap: editable ? () => unawaited(_addFavoriteFolder()) : null,
          ),
          if (favorites.isNotEmpty) ...[
            const SizedBox(width: 6),
            _MobileManageFoldersChip(
              label: S.mobileManageFolders,
              onTap: widget.enabled ? () => unawaited(_showFavoriteFoldersSheet()) : null,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMobileToolbar() {
    final editable = widget.enabled && !_loading;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: const BoxDecoration(
        color: Color(0xFFF7F8FA),
        border: Border(bottom: BorderSide(color: ClipColors.border)),
      ),
      child: Row(
        children: [
          IconAction(
            icon: Icons.menu_rounded,
            tooltip: S.browserPlacesHeading,
            size: 36,
            iconSize: 21,
            onPressed: widget.enabled ? () => unawaited(_showPlacesSheet()) : null,
          ),
          IconAction(
            icon: Icons.arrow_back_rounded,
            tooltip: S.browserBackTooltip,
            size: 36,
            iconSize: 18,
            onPressed: editable && _canGoBack ? () => unawaited(_goBack()) : null,
          ),
          IconAction(
            icon: Icons.arrow_upward_rounded,
            tooltip: S.browserUpTooltip,
            size: 36,
            iconSize: 18,
            onPressed: editable && _canGoUp ? () => unawaited(_goUp()) : null,
          ),
          const SizedBox(width: 4),
          Expanded(child: _buildBreadcrumb()),
          IconAction(
            icon: Icons.refresh_rounded,
            tooltip: S.browserRefreshTooltip,
            size: 36,
            iconSize: 18,
            onPressed: widget.enabled && !_loading ? () => unawaited(reload()) : null,
          ),
          PopupMenuButton<String>(
            tooltip: '',
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.more_vert_rounded, size: 21, color: ClipColors.textSecondary),
            onSelected: (value) {
              switch (value) {
                case 'open':
                  if (_currentDir != null) unawaited(c.openFolderExternally(_currentDir!));
                case 'copy':
                  if (_currentDir != null) unawaited(_copyCurrentPath());
                case 'filter':
                  if (editable) {
                    setState(() => _onlyVideos = !_onlyVideos);
                  }
                case 'view':
                  if (widget.enabled) _changeView(!_gridView);
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'open',
                enabled: editable && _currentDir != null,
                height: 38,
                child: Row(
                  children: [
                    const Icon(Icons.folder_open_rounded, size: 17, color: ClipColors.textSecondary),
                    const SizedBox(width: 8),
                    Text(S.browserOpenInFileManagerTooltip, style: _menuStyle),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'copy',
                enabled: editable && _currentDir != null,
                height: 38,
                child: Row(
                  children: [
                    const Icon(Icons.content_copy_rounded, size: 16, color: ClipColors.textSecondary),
                    const SizedBox(width: 8),
                    Text(S.browserCopyPathTooltip, style: _menuStyle),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'filter',
                enabled: widget.enabled && !_loading,
                height: 38,
                child: Row(
                  children: [
                    Icon(
                      _onlyVideos ? Icons.filter_alt_rounded : Icons.filter_alt_off_outlined,
                      size: 17,
                      color: _onlyVideos ? ClipColors.accent : ClipColors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Text(S.browserFilterVideos, style: _menuStyle),
                    const Spacer(),
                    if (_onlyVideos) const Icon(Icons.check_rounded, size: 16, color: ClipColors.accent),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'view',
                enabled: editable,
                height: 38,
                child: Row(
                  children: [
                    Icon(_gridView ? Icons.view_list_rounded : Icons.grid_view_rounded, size: 17, color: ClipColors.textSecondary),
                    const SizedBox(width: 8),
                    Text(_gridView ? S.browserViewList : S.browserViewGrid, style: _menuStyle),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static const TextStyle _menuStyle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    color: ClipColors.text,
  );

  Future<void> _showPlacesSheet() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFFF7F8FA),
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: SizedBox(
          height: 420,
          child: _buildSidebar(width: null, border: false, closeSheet: true),
        ),
      ),
    );
    if (mounted) _focusNode.requestFocus();
  }

  Future<void> _copyCurrentPath() async {
    final path = _currentDir;
    if (path == null) return;
    await Clipboard.setData(ClipboardData(text: path));
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(S.browserPathCopied, style: const TextStyle(fontWeight: FontWeight.w600)),
        behavior: SnackBarBehavior.floating,
        backgroundColor: ClipColors.ink,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildBreadcrumb() {
    final crumbs = _buildCrumbs();
    final indices = <int>[];
    if (_mobile && crumbs.length > 3) {
      // Keep the current folder visible in the narrow mobile toolbar.
      indices.addAll([-1, crumbs.length - 1]);
    } else {
      for (var i = 0; i < crumbs.length; i++) {
        indices.add(i);
      }
    }
    return Container(
      height: _mobile ? 32 : 28,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: ClipColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: SelectionArea(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var slot = 0; slot < indices.length; slot++) ...[
                if (slot > 0)
                  const Icon(Icons.chevron_right_rounded, size: 15, color: ClipColors.faint),
                if (indices[slot] < 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Text(
                      '…',
                      style: TextStyle(
                        fontSize: 11.6,
                        fontWeight: FontWeight.w600,
                        color: ClipColors.muted,
                      ),
                    ),
                  )
                else
                  _CrumbButton(
                    crumb: crumbs[indices[slot]],
                    isLast: indices[slot] == crumbs.length - 1,
                    onTap: widget.enabled
                        ? () {
                            final target = crumbs[indices[slot]].path;
                            if (indices[slot] == crumbs.length - 1) {
                              if (!_loading) unawaited(reload());
                            } else {
                              unawaited(_navigateToDirectory(target));
                            }
                          }
                        : null,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSidebar({double? width = 172, bool border = true, bool closeSheet = false}) {
    final disabled = !widget.enabled || _loading;
    final favorites = c.config.favoriteFolders;
    const headingStyle = TextStyle(
      fontSize: 9.4,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.9,
      color: ClipColors.muted,
    );

    void runFromSheet(VoidCallback action) {
      if (closeSheet) Navigator.of(context).pop();
      action();
    }

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(11, 10, 10, 5),
          child: Text(text, style: headingStyle),
        );

    Widget placeItem({
      required String label,
      required IconData icon,
      required bool active,
      required VoidCallback? onTap,
    }) {
      return _SidebarItem(label: label, icon: icon, active: active, onTap: onTap);
    }

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: const Color(0xFFF7F8FA),
        border: border ? const Border(right: BorderSide(color: ClipColors.border)) : null,
      ),
      child: ListView(
        // Reserve a gutter on the right for the overlay scrollbar so sidebar
        // labels and the remove-favorite button never sit underneath it.
        padding: EdgeInsets.only(right: border ? 12 : 0, bottom: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(11, 5, 4, 1),
            child: Row(
              children: [
                Expanded(child: Text(S.browserFavoritesHeading, style: headingStyle)),
                IconAction(
                  icon: Icons.add_rounded,
                  tooltip: S.browserAddFavoriteTooltip,
                  size: 22,
                  iconSize: 16,
                  onPressed: disabled ? null : () => runFromSheet(() => unawaited(_addFavoriteFolder())),
                ),
              ],
            ),
          ),
          if (favorites.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 3, 10, 5),
              child: Text(
                S.browserFavoritesEmpty,
                style: const TextStyle(
                  fontSize: 10.6,
                  color: ClipColors.muted,
                  height: 1.32,
                  fontWeight: FontWeight.w500,
                ),
              ),
            )
          else
            for (final favorite in favorites)
              _FavoriteSidebarItem(
                label: _favoriteLabel(favorite),
                path: favorite,
                active: !_youTubeMode && _currentDir != null && _samePath(_currentDir!, favorite),
                onTap: disabled
                    ? null
                    : () => runFromSheet(() => unawaited(_navigateToDirectory(favorite))),
                onRemove: widget.enabled
                    ? () => runFromSheet(() => unawaited(_removeFavoriteFolder(favorite)))
                    : null,
              ),
          const SizedBox(height: 2),
          heading(S.browserPlacesHeading),
          for (final place in _places)
            placeItem(
              label: place.label,
              icon: place.icon,
              active: !_youTubeMode && _currentDir != null && _samePath(_currentDir!, place.path),
              onTap: disabled
                  ? null
                  : () {
                      runFromSheet(() => unawaited(_navigateToDirectory(place.path)));
                    },
            ),
          if (!_mobile)
            placeItem(
              label: S.browserPlaceYouTube,
              icon: Icons.smart_display_rounded,
              active: _youTubeMode,
              onTap: widget.enabled && !_loading ? openYouTubeTab : null,
            ),
          if (_drives.isNotEmpty) ...[
            const SizedBox(height: 4),
            heading(Platform.isWindows ? S.browserDrivesHeading : S.browserVolumesHeading),
            for (final root in _drives)
              placeItem(
                label: _driveLabel(root),
                icon: Icons.storage_rounded,
                active: !_youTubeMode && _currentDir != null && _samePath(_currentDir!, root),
                onTap: disabled
                    ? null
                    : () {
                        runFromSheet(() => unawaited(_navigateToDirectory(root)));
                      },
              ),
          ],
        ],
      ),
    );
  }

  bool _samePath(String a, String b) {
    try {
      return p.equals(p.normalize(a), p.normalize(b));
    } catch (_) {
      return a == b;
    }
  }

  Widget _buildStatusBar(List<_BrowserEntry> visible) {
    String leftText;
    String rightText =
        _mobile ? (_gridView ? S.browserViewGrid : S.browserViewList) : S.browserModeHint(gridView: _gridView);
    if (_youTubeMode) {
      if (c.youtubeDownloading) {
        leftText = c.youtubeDownloadMerging ? S.youtubeMerging : S.youtubeDownloadingTitle;
      } else if (c.youtubeLoading) {
        leftText = c.youtubeStatus ?? S.youtubeLoadingInfo;
      } else if (!c.ytDlpAvailable) {
        leftText = S.youtubeMissingTitle;
      } else if (c.youtubeError != null) {
        leftText = S.youtubeErrorTitle;
      } else if (c.youtubeInfo != null) {
        leftText = c.youtubeDownloadedSelected
            ? S.youtubeDownloadedReady
            : c.youtubeInfo!.title;
      } else {
        leftText = S.youtubeTabTitle;
      }
      rightText = S.youtubeTabTitle;
    } else if (_loading) {
      leftText = S.browserReadingFolder;
    } else if (_error != null) {
      leftText = S.browserFolderUnavailable;
    } else if (_isDrivesView) {
      leftText = S.browserDisksCount(_entries.length);
    } else {
      final videos = _entries.where((e) => e.isVideo).length;
      final folders = _entries.where((e) => e.isFolderLike).length;
      final other = _entries.where((e) => !e.isVideo && !e.isFolderLike).length;
      leftText = _mobile
          ? S.browserMobileStatus(videos, folders)
          : S.browserStatusBarText(
              videos: videos,
              other: other,
              folders: folders,
              onlyVideos: _onlyVideos,
            );
      rightText =
          _mobile ? (_gridView ? S.browserViewGrid : S.browserViewList) : S.browserModeHint(gridView: _gridView);
    }

    return Container(
      height: _mobile ? 28 : 26,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: Color(0xFFF7F8FA),
        border: Border(top: BorderSide(color: ClipColors.border)),
      ),
      child: Row(
        children: [
          if (_youTubeMode ? c.youtubeLoading : _loading) ...[
            const SizedBox(
              width: 10,
              height: 10,
              child: CircularProgressIndicator(strokeWidth: 1.6, color: ClipColors.accent),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: Text(
              leftText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: _mobile ? 11.4 : 11,
                color: _error != null ? ClipColors.danger : ClipColors.muted,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (!_mobile) ...[
            const SizedBox(width: 12),
            Text(
              rightText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10.7, color: ClipColors.muted, fontWeight: FontWeight.w500),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildContent(List<_BrowserEntry> visible) {
    final favoriteActions = [
      for (final favorite in c.config.favoriteFolders)
        SecondaryButton(
          label: _favoriteLabel(favorite),
          icon: Icons.folder_outlined,
          onPressed: () => unawaited(_navigateToDirectory(favorite)),
        ),
    ];
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: ClipColors.accent),
            ),
            const SizedBox(height: 10),
            Text(S.browserReadingFolder, style: const TextStyle(fontSize: 12, color: ClipColors.muted)),
          ],
        ),
      );
    }
    if (_error != null) {
      return _BrowserMessage(
        icon: Icons.folder_off_outlined,
        title: S.browserOpenFolderFailedTitle,
        message: _error!,
        actions: [
          if (_canGoUp)
            SecondaryButton(
              label: S.browserUpOneLevel,
              icon: Icons.arrow_upward_rounded,
              onPressed: () => unawaited(_goUp()),
            ),
          if (!_samePath(_currentDir ?? '', homeFolder()))
            SecondaryButton(
              label: S.browserHomeButton,
              icon: Icons.home_outlined,
              onPressed: () => unawaited(_navigateToDirectory(homeFolder())),
            ),
          if (!_samePath(_currentDir ?? '', defaultVideosFolder()))
            SecondaryButton(
              label: S.browserVideosFolderButton,
              icon: Icons.video_library_rounded,
              onPressed: () => unawaited(_navigateToDirectory(defaultVideosFolder())),
            ),
          SecondaryButton(
            label: S.browserRetry,
            icon: Icons.refresh_rounded,
            onPressed: () => unawaited(reload()),
          ),
        ],
      );
    }
    if (visible.isEmpty) {
      if (_onlyVideos && _entries.isNotEmpty) {
        return _BrowserMessage(
          icon: Icons.filter_alt_off_outlined,
          title: S.browserNoVideosTitle,
          message: S.browserNoVideosMessage,
          actions: [
            SecondaryButton(
              label: S.browserShowAllFiles,
              icon: Icons.filter_alt_off_outlined,
              onPressed: () => setState(() => _onlyVideos = false),
            ),
          ],
        );
      }
      return _BrowserMessage(
        icon: _isDrivesView ? Icons.storage_outlined : Icons.folder_open_outlined,
        title: _isDrivesView ? S.browserDisksNotFoundTitle : S.browserFolderEmptyTitle,
        message: _isDrivesView
            ? S.browserDisksUnavailable
            : (_mobile
                ? S.browserFolderEmptyMessageMobile(
                    hasFavorites: favoriteActions.isNotEmpty)
                : S.browserFolderEmptyMessage(
                    hasFavorites: favoriteActions.isNotEmpty)),
        actions: [
          if (_canGoUp)
            SecondaryButton(
              label: S.browserUpOneLevel,
              icon: Icons.arrow_upward_rounded,
              onPressed: () => unawaited(_goUp()),
            ),
          ...favoriteActions,
        ],
      );
    }
    return _gridView ? _buildGrid(visible) : _buildList(visible);
  }

  Widget _buildList(List<_BrowserEntry> visible) {
    final sort = _sort;
    final showDate = !_mobile;
    final sizeWidth = _mobile ? 74.0 : _listSizeColumn;
    final thumbWidth = _mobile ? 58.0 : _listThumbWidth;
    final gap = _mobile ? 8.0 : _listGap;
    return Column(
      children: [
        Container(
          height: _mobile ? 30 : 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: const BoxDecoration(
            color: Color(0xFFFAFBFC),
            border: Border(bottom: BorderSide(color: ClipColors.divider)),
          ),
          child: Row(
            children: [
              SizedBox(width: thumbWidth + gap),
              Expanded(
                child: _ListHeaderLabel(
                  S.browserColName,
                  active: sort.column == BrowserSortColumn.name,
                  descending: sort.descending,
                  onTap: () => _changeSort(BrowserSortColumn.name),
                ),
              ),
              SizedBox(
                width: sizeWidth,
                child: _ListHeaderLabel(
                  S.browserColSize,
                  alignRight: true,
                  active: sort.column == BrowserSortColumn.size,
                  descending: sort.descending,
                  onTap: () => _changeSort(BrowserSortColumn.size),
                ),
              ),
              if (showDate)
                SizedBox(
                  width: _listDateColumn,
                  child: _ListHeaderLabel(
                    S.browserColModified,
                    alignRight: true,
                    active: sort.column == BrowserSortColumn.modified,
                    descending: sort.descending,
                    onTap: () => _changeSort(BrowserSortColumn.modified),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            controller: _listScroll,
            padding: EdgeInsets.zero,
            itemExtent: _mobile ? 58 : _listRowExtent,
            itemCount: visible.length,
            itemBuilder: (context, index) => _buildListRow(visible[index]),
          ),
        ),
      ],
    );
  }

  Widget _buildListRow(_BrowserEntry entry) {
    final active = _highlightedPath != null && p.equals(_highlightedPath!, entry.path);
    final videoSelected = entry.isVideo && active;
    final background = active
        ? (entry.isVideo ? ClipColors.rowSelected : const Color(0xFFEDF0F5))
        : Colors.white;
    final leftBar = active
        ? (entry.isVideo ? ClipColors.accent : const Color(0xFF8B97AA))
        : Colors.transparent;

    final sizeText = entry.isFolderLike ? '—' : formatBytes(entry.sizeBytes);
    final dateText = entry.modified == null ? '—' : formatModified(entry.modified!);
    final thumbWidth = _mobile ? 62.0 : _listThumbWidth;
    final thumbHeight = _mobile ? 35.0 : _listThumbHeight;
    final gap = _mobile ? 10.0 : _listGap;
    final sizeWidth = _mobile ? 76.0 : _listSizeColumn;

    return Material(
      color: background,
      child: InkWell(
        onTap: () => _handleTap(entry),
        hoverColor: active ? background : const Color(0xFFF5F7FA),
        splashColor: ClipColors.accent.withValues(alpha: 0.07),
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: leftBar, width: 2),
              bottom: const BorderSide(color: ClipColors.divider, width: 0.5),
            ),
          ),
          padding: EdgeInsets.only(left: _mobile ? 12 : 8, right: 12),
          child: Row(
            children: [
              _actionableThumb(
                entry,
                _EntryThumb(
                  controller: c,
                  entry: entry,
                  width: thumbWidth,
                  height: thumbHeight,
                  compact: true,
                ),
                compact: true,
              ),
              SizedBox(width: gap),
              Expanded(
                child: Tooltip(
                  message: entry.path,
                  waitDuration: const Duration(milliseconds: 650),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: _mobile ? 13.2 : 12.5,
                            fontWeight: videoSelected ? FontWeight.w700 : FontWeight.w600,
                            color: entry.kind == _EntryKind.other ? ClipColors.textSecondary : ClipColors.text,
                            height: 1.2,
                          ),
                        ),
                      ),
                      if (entry.kind == _EntryKind.other && entry.extension.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        _ExtensionTag(entry.extension),
                      ],
                      if (entry.isDrive) ...[
                        const SizedBox(width: 6),
                        _ExtensionTag(S.browserTagDrive),
                      ],
                      if (videoSelected) ...[
                        const SizedBox(width: 7),
                        const Icon(Icons.check_rounded, size: 14, color: ClipColors.accent),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: sizeWidth,
                child: Text(
                  sizeText,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _mobile ? 10.8 : 11.5,
                    color: entry.isVideo ? ClipColors.textSecondary : ClipColors.muted,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (!_mobile)
                SizedBox(
                  width: _listDateColumn,
                  child: Text(
                    dateText,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: ClipColors.muted,
                      fontWeight: FontWeight.w500,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGrid(List<_BrowserEntry> visible) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 8.0;
        const padding = 8.0;
        final available = math.max(120.0, constraints.maxWidth - padding * 2);
        final columns = math.max(2, math.min(8, ((available + spacing) / 168).floor()));
        final tileWidth = (available - spacing * (columns - 1)) / columns;
        final thumbHeight = tileWidth * 9 / 16;
        final tileHeight = thumbHeight + 44;
        _gridColumns = columns;
        _gridMainExtent = tileHeight;

        return GridView.builder(
          controller: _gridScroll,
          padding: const EdgeInsets.all(padding),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: tileHeight,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
          ),
          itemCount: visible.length,
          itemBuilder: (context, index) => _buildGridTile(visible[index], thumbHeight, tileWidth),
        );
      },
    );
  }

  Widget _buildGridTile(_BrowserEntry entry, double thumbHeight, double tileWidth) {
    final active = _highlightedPath != null && p.equals(_highlightedPath!, entry.path);
    final borderColor = active
        ? (entry.isVideo ? ClipColors.accent : const Color(0xFF7F8CA3))
        : ClipColors.border;
    final radius = BorderRadius.circular(3);
    final sizeText = entry.isFolderLike ? '—' : formatBytes(entry.sizeBytes);
    final meta = entry.isDrive
        ? S.browserMetaDrive
        : entry.isFolderLike
            ? (entry.modified == null
                ? S.browserMetaFolder
                : '${S.browserMetaFolder} · ${_shortDate(entry.modified)}')
            : '$sizeText · ${_shortDate(entry.modified)}';

    return Material(
      color: active ? (entry.isVideo ? ClipColors.rowSelected : const Color(0xFFEDF0F5)) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: borderColor, width: active ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _handleTap(entry),
        hoverColor: active ? Colors.transparent : const Color(0xFFF5F7FA),
        splashColor: ClipColors.accent.withValues(alpha: 0.07),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _actionableThumb(
              entry,
              SizedBox(
                height: thumbHeight,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _EntryThumb(
                      controller: c,
                      entry: entry,
                      width: tileWidth,
                      height: thumbHeight,
                      compact: false,
                    ),
                    if (active && entry.isVideo)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: ClipColors.accent,
                            borderRadius: BorderRadius.circular(3),
                            border: Border.all(color: Colors.white, width: 1.2),
                          ),
                          child: const Icon(Icons.check_rounded, size: 13, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
             compact: false,
            ),
            Expanded(
              child: Container(
                padding: const EdgeInsets.fromLTRB(7, 5, 7, 4),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: ClipColors.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.8,
                        fontWeight: active && entry.isVideo ? FontWeight.w700 : FontWeight.w600,
                        color: entry.kind == _EntryKind.other ? ClipColors.textSecondary : ClipColors.text,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.4,
                        color: ClipColors.muted,
                        fontWeight: FontWeight.w500,
                        height: 1.15,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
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
// Small building blocks
// ---------------------------------------------------------------------------

/// Pinned bar in the browser shown when the selected video is outside the
/// folder currently on screen (e.g. dropped from another folder, picked via
/// the system dialog, or left selected after navigating elsewhere).
class _ExternalSelectionBar extends StatelessWidget {
  const _ExternalSelectionBar({
    required this.entry,
    required this.enabled,
    required this.onReveal,
    required this.onClear,
  });

  final _BrowserEntry entry;
  final bool enabled;
  final VoidCallback? onReveal;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 5, 8, 5),
      decoration: const BoxDecoration(
        color: Color(0xFFEAF0FF),
        border: Border(bottom: BorderSide(color: ClipColors.accentBorder)),
      ),
      child: Row(
        children: [
          const Icon(Icons.push_pin_rounded, size: 15, color: ClipColors.accentDark),
          const SizedBox(width: 7),
          Expanded(
            child: Tooltip(
              message: entry.path,
              waitDuration: const Duration(milliseconds: 500),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    S.browserExternalFileTitle,
                    style: const TextStyle(
                      fontSize: 9.2,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color: ClipColors.accentDark,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${entry.name}  ·  ${p.dirname(entry.path)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.4,
                      fontWeight: FontWeight.w600,
                      color: ClipColors.text,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          SecondaryButton(
            label: S.browserGoToFolder,
            icon: Icons.folder_open_rounded,
            height: 26,
            fontSize: 11.2,
            iconSize: 13.5,
            horizontalPadding: 8,
            onPressed: enabled ? onReveal : null,
            tooltip: S.browserGoToFolderTooltip,
          ),
          const SizedBox(width: 4),
          IconAction(
            icon: Icons.close_rounded,
            tooltip: S.browserClearSelectionTooltip,
            size: 26,
            iconSize: 15,
            onPressed: enabled ? onClear : null,
          ),
        ],
      ),
    );
  }
}

class _ListHeaderLabel extends StatelessWidget {
  const _ListHeaderLabel(
    this.text, {
    this.alignRight = false,
    this.active = false,
    this.descending = true,
    this.onTap,
  });

  final String text;
  final bool alignRight;
  final bool active;
  final bool descending;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? ClipColors.accentDark : ClipColors.muted;
    return MouseRegion(
      cursor: onTap == null ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 28,
          child: Row(
            mainAxisAlignment: alignRight ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Flexible(
                child: Text(
                  text,
                  textAlign: alignRight ? TextAlign.right : TextAlign.left,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9.4,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: color,
                  ),
                ),
              ),
              if (active) ...[
                const SizedBox(width: 2),
                Icon(
                  descending ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
                  size: 11,
                  color: color,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ExtensionTag extends StatelessWidget {
  const _ExtensionTag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final label = text.toUpperCase();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
      decoration: BoxDecoration(
        color: ClipColors.field,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: const Color(0xFFE0E4EB)),
      ),
      child: Text(
        label.length > 5 ? label.substring(0, 5) : label,
        style: const TextStyle(
          fontSize: 8.8,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: ClipColors.muted,
          height: 1.1,
        ),
      ),
    );
  }
}

class _CrumbButton extends StatelessWidget {
  const _CrumbButton({required this.crumb, required this.isLast, required this.onTap});
  final _Crumb crumb;
  final bool isLast;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: const Color(0xFFF0F3F8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Text(
            crumb.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.6,
              fontWeight: isLast ? FontWeight.w700 : FontWeight.w500,
              color: isLast ? ClipColors.text : ClipColors.textSecondary,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _MobilePinnedFolderChip extends StatelessWidget {
  const _MobilePinnedFolderChip({
    required this.label,
    required this.active,
    required this.onTap,
    required this.onLongPress,
  });

  final String label;
  final bool active;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: active,
      label: label,
      hint: S.mobilePinnedFolderHint,
      child: Material(
        color: active ? ClipColors.accentSoft : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: active ? ClipColors.accentBorder : ClipColors.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.folder_special_rounded,
                    size: 17,
                    color: active
                        ? ClipColors.accentDark
                        : const Color(0xFFD99A1E),
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 150),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            active ? FontWeight.w700 : FontWeight.w600,
                        color:
                            active ? ClipColors.accentDark : ClipColors.text,
                        height: 1.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileFolderPickerDialog extends StatefulWidget {
  const _MobileFolderPickerDialog({required this.initialDirectory});

  final String initialDirectory;

  @override
  State<_MobileFolderPickerDialog> createState() =>
      _MobileFolderPickerDialogState();
}

class _MobileFolderPickerDialogState extends State<_MobileFolderPickerDialog> {
  late String _directory;
  List<String> _folders = const [];
  bool _loading = true;
  String? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _directory = p.normalize(widget.initialDirectory);
    unawaited(_load(_directory, initial: true));
  }

  String? get _parentDirectory {
    final parent = p.dirname(_directory);
    if (parent == _directory || parent.isEmpty) return null;
    return p.normalize(parent);
  }

  Future<void> _load(String directory, {bool initial = false}) async {
    final generation = ++_loadGeneration;
    final normalized = p.normalize(directory);
    if (initial) {
      _directory = normalized;
    } else {
      setState(() {
        _directory = normalized;
        _loading = true;
        _error = null;
        _folders = const [];
      });
    }
    try {
      final dir = Directory(normalized);
      if (!await dir.exists()) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _loading = false;
          _error = S.folderNotFound(normalized);
        });
        return;
      }
      final folders = <String>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (generation != _loadGeneration) break;
        if (entity is Directory) folders.add(entity.path);
      }
      folders.sort((a, b) => p
          .basename(a)
          .toLowerCase()
          .compareTo(p.basename(b).toLowerCase()));
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _folders = folders;
        _loading = false;
      });
    } on FileSystemException catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = S.folderAccessDenied(error.message);
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = S.folderReadFailed(error);
      });
    }
  }

  Widget _buildFolderList() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2.4),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded,
                  size: 26, color: ClipColors.muted),
              const SizedBox(height: 6),
              Text(
                _error!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: ClipColors.textSecondary,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 10),
              SecondaryButton(
                label: S.browserRetry,
                icon: Icons.refresh_rounded,
                height: 34,
                fontSize: 11.8,
                radius: 8,
                onPressed: () => unawaited(_load(_directory)),
              ),
            ],
          ),
        ),
      );
    }
    if (_folders.isEmpty) {
      return Center(
        child: Text(
          S.mobileFolderPickerEmpty,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: ClipColors.muted,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: _folders.length,
      separatorBuilder: (_, __) => const Divider(
        height: 1,
        thickness: 1,
        indent: 45,
        color: ClipColors.divider,
      ),
      itemBuilder: (context, index) {
        final path = _folders[index];
        return InkWell(
          onTap: () => unawaited(_load(path)),
          child: SizedBox(
            height: 46,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  const Icon(Icons.folder_rounded,
                      size: 21, color: ClipColors.folder),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      p.basename(path),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.2,
                        fontWeight: FontWeight.w600,
                        color: ClipColors.text,
                      ),
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded,
                      size: 20, color: ClipColors.muted),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final parent = _parentDirectory;
    final listHeight = math.max(
      150.0,
      math.min(270.0, MediaQuery.sizeOf(context).height * 0.34),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      backgroundColor: Colors.white,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 2),
            child: Row(
              children: [
                const Icon(Icons.drive_folder_upload_rounded,
                    size: 22, color: ClipColors.accent),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    S.mobileFolderPickerTitle,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: ClipColors.text,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 36, height: 36),
                  icon: const Icon(Icons.close_rounded,
                      size: 20, color: ClipColors.muted),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              S.mobileFolderPickerHint,
              style: const TextStyle(
                fontSize: 11.2,
                fontWeight: FontWeight.w500,
                color: ClipColors.muted,
                height: 1.3,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: ClipColors.field,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ClipColors.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(Icons.folder_outlined,
                        size: 16, color: ClipColors.textSecondary),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _directory,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.4,
                        fontWeight: FontWeight.w600,
                        color: ClipColors.text,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            height: listHeight,
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: ClipColors.divider),
                bottom: BorderSide(color: ClipColors.divider),
              ),
            ),
            child: _buildFolderList(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: SecondaryButton(
                    label: S.mobileFolderPickerUp,
                    icon: Icons.arrow_upward_rounded,
                    height: 42,
                    fontSize: 12.4,
                    radius: 8,
                    onPressed: parent == null || _loading
                        ? null
                        : () => unawaited(_load(parent)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PrimaryButton(
                    label: S.mobileFolderPickerUse,
                    icon: Icons.push_pin_rounded,
                    height: 42,
                    fontSize: 12.4,
                    radius: 8,
                    onPressed: _error == null
                        ? () => Navigator.of(context).pop(_directory)
                        : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileAddFolderChip extends StatelessWidget {
  const _MobileAddFolderChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: ClipColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 34,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.add_rounded, size: 17, color: ClipColors.accent),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ClipColors.accentDark,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MobileManageFoldersChip extends StatelessWidget {
  const _MobileManageFoldersChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: ClipColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 34,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.edit_outlined,
                    size: 15, color: ClipColors.textSecondary),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ClipColors.textSecondary,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active ? ClipColors.accentDark : (onTap == null ? ClipColors.faint : ClipColors.textSecondary);
    return Material(
      color: active ? ClipColors.accentSoft : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: active ? ClipColors.accentSoft : const Color(0xFFEDF0F4),
        child: Container(
          height: 28,
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: active ? ClipColors.accent : Colors.transparent, width: 2),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Row(
            children: [
              Icon(icon, size: 14.5, color: active ? ClipColors.accent : fg),
              const SizedBox(width: 7),
              Expanded(
                child: Tooltip(
                  message: label,
                  waitDuration: const Duration(milliseconds: 600),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.9,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: fg,
                      height: 1.15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FavoriteSidebarItem extends StatelessWidget {
  const _FavoriteSidebarItem({
    required this.label,
    required this.path,
    required this.active,
    required this.onTap,
    required this.onRemove,
  });

  final String label;
  final String path;
  final bool active;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final fg = active ? ClipColors.accentDark : (onTap == null ? ClipColors.faint : ClipColors.textSecondary);
    return Material(
      color: active ? ClipColors.accentSoft : Colors.transparent,
      child: SizedBox(
        height: 28,
        child: Row(
          children: [
            Expanded(
              child: Tooltip(
                message: path,
                waitDuration: const Duration(milliseconds: 550),
                child: InkWell(
                  onTap: onTap,
                  hoverColor: active ? ClipColors.accentSoft : const Color(0xFFEDF0F4),
                  child: Container(
                    height: 28,
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: active ? ClipColors.accent : Colors.transparent, width: 2),
                      ),
                    ),
                    padding: const EdgeInsets.only(left: 9, right: 4),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 14.5, color: active ? ClipColors.accent : fg),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.9,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                              color: fg,
                              height: 1.15,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Tooltip(
                message: S.browserRemoveFavoriteTooltip,
                waitDuration: const Duration(milliseconds: 500),
                child: InkWell(
                  onTap: onRemove,
                  borderRadius: BorderRadius.circular(3),
                  hoverColor: const Color(0x14B42318),
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: Icon(
                      Icons.close_rounded,
                      size: 14.5,
                      color: onRemove == null ? ClipColors.faint : ClipColors.muted,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterToggle extends StatelessWidget {
  const _FilterToggle({required this.active, required this.onTap});
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = !enabled ? ClipColors.faint : (active ? ClipColors.accentDark : ClipColors.textSecondary);
    return Tooltip(
      message: active ? S.browserFilterOnTooltip : S.browserFilterOffTooltip,
      waitDuration: const Duration(milliseconds: 450),
      child: Material(
        color: active ? ClipColors.accentSoft : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(color: active ? ClipColors.accentBorder : ClipColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: const Color(0xFFF0F3F8),
          child: SizedBox(
            height: 28,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.filter_alt_outlined, size: 14.5, color: fg),
                  const SizedBox(width: 5),
                  Text(
                    S.browserFilterVideos,
                    style: TextStyle(fontSize: 11.4, fontWeight: FontWeight.w600, color: fg, height: 1.1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.grid, required this.onChanged});
  final bool grid;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    Widget segment(IconData icon, bool isGrid, String tooltip) {
      final active = grid == isGrid;
      final enabled = onChanged != null;
      return Tooltip(
        message: tooltip,
        waitDuration: const Duration(milliseconds: 450),
        child: Material(
          color: active && enabled ? ClipColors.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(2),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? () => onChanged!(isGrid) : null,
            hoverColor: active ? Colors.white.withValues(alpha: 0.10) : const Color(0xFFEDF0F4),
            child: SizedBox(
              width: 28,
              height: 26,
              child: Icon(
                icon,
                size: 15.5,
                color: !enabled
                    ? ClipColors.faint
                    : (active ? Colors.white : ClipColors.textSecondary),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      height: 28,
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: ClipColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(Icons.view_list_rounded, false, S.browserViewList),
          const SizedBox(width: 1),
          segment(Icons.grid_view_rounded, true, S.browserViewGrid),
        ],
      ),
    );
  }
}

class _BrowserMessage extends StatelessWidget {
  const _BrowserMessage({
    required this.icon,
    required this.title,
    required this.message,
    required this.actions,
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: ClipColors.field,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: ClipColors.border),
              ),
              child: Icon(icon, size: 22, color: ClipColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: ClipColors.text),
            ),
            const SizedBox(height: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.9, color: ClipColors.textSecondary, height: 1.35),
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(height: 11),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 7,
                runSpacing: 7,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Thumbnail cell: real FFmpeg preview for videos, flat icon tiles for folders
/// and other files, extension badge for non-video files.
class _VideoThumbHover extends StatefulWidget {
  const _VideoThumbHover({
    required this.tooltip,
    required this.iconSize,
    required this.onTap,
    required this.onDoubleTap,
    required this.child,
  });

  final String tooltip;
  final double iconSize;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final Widget child;

  @override
  State<_VideoThumbHover> createState() => _VideoThumbHoverState();
}

class _VideoThumbHoverState extends State<_VideoThumbHover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 600),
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
          onDoubleTap: widget.onDoubleTap,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              widget.child,
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _hovered ? 1 : 0,
                    duration: const Duration(milliseconds: 110),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Center(
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: widget.iconSize,
                          color: Colors.white.withValues(alpha: 0.66),
                          shadows: const [
                            Shadow(color: Color(0x66000000), blurRadius: 5),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntryThumb extends StatelessWidget {
  const _EntryThumb({
    required this.controller,
    required this.entry,
    required this.width,
    required this.height,
    required this.compact,
  });

  final AppController controller;
  final _BrowserEntry entry;
  final double width;
  final double height;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (entry.isFolderLike) {
      final isDrive = entry.isDrive;
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: isDrive ? const Color(0xFFEEF1F5) : ClipColors.folderSoft,
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: const Color(0xFFDDE1E8)),
        ),
        alignment: Alignment.center,
        child: Icon(
          isDrive ? Icons.storage_rounded : Icons.folder_rounded,
          size: compact ? 19 : 35,
          color: isDrive ? ClipColors.textSecondary : ClipColors.folder,
        ),
      );
    }

    if (!entry.isVideo) {
      final ext = entry.extension.toUpperCase();
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: const Color(0xFFF1F3F6),
          borderRadius: BorderRadius.circular(2),
          border: Border.all(color: const Color(0xFFDDE1E8)),
        ),
        alignment: Alignment.center,
        child: compact
            ? const Icon(Icons.insert_drive_file_outlined, size: 18, color: ClipColors.muted)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.insert_drive_file_outlined, size: 22, color: ClipColors.muted),
                  if (ext.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      ext.length > 5 ? ext.substring(0, 5) : ext,
                      style: const TextStyle(
                        fontSize: 8.8,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: ClipColors.muted,
                        height: 1.1,
                      ),
                    ),
                  ],
                ],
              ),
      );
    }

    final modified = entry.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
    return FutureBuilder<File?>(
      future: controller.thumbnails.getThumbnail(
        path: entry.path,
        sizeBytes: entry.sizeBytes,
        modified: modified,
        config: controller.config,
      ),
      builder: (context, snapshot) {
        if (snapshot.data != null) {
          return Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: ClipColors.thumbBg,
              borderRadius: BorderRadius.circular(2),
              border: Border.all(color: const Color(0xFFD5DAE3)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Image.file(
              snapshot.data!,
              width: width,
              height: height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, __, ___) => _videoPlaceholder(waiting: false),
            ),
          );
        }
        return _videoPlaceholder(waiting: snapshot.connectionState == ConnectionState.waiting);
      },
    );
  }

  Widget _videoPlaceholder({required bool waiting}) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: ClipColors.thumbBg,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: const Color(0xFFD5DAE3)),
      ),
      alignment: Alignment.center,
      child: waiting
          ? SizedBox(
              width: compact ? 12 : 14,
              height: compact ? 12 : 14,
              child: const CircularProgressIndicator(strokeWidth: 1.7, color: Color(0xFF8792AB)),
            )
          : Icon(
              Icons.movie_outlined,
              size: compact ? 18 : 26,
              color: const Color(0xFF8792AB),
            ),
    );
  }
}

String _shortDate(DateTime? date) {
  if (date == null) return '—';
  final local = date.toLocal();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(local.year, local.month, local.day);
  final diff = today.difference(day).inDays;
  String two(int v) => v.toString().padLeft(2, '0');
  final time = '${two(local.hour)}:${two(local.minute)}';
  if (diff == 0) return S.todayShort(time);
  if (diff == 1) return S.yesterdayShort(time);
  if (local.year == now.year) return S.dayMonthTime(local, time);
  return S.dayMonthYearShort(local);
}
