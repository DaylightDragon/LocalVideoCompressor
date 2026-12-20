import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

enum FileActivityState {
  /// No other process appears to hold the file open for writing.
  free,

  /// Another process holds a writer handle or denied read access.
  busy,

  /// File does not exist (or is on a disconnected drive).
  missing,
  unknown,
}

typedef _CreateFileWNative = IntPtr Function(
  Pointer<Utf16> lpFileName,
  Uint32 dwDesiredAccess,
  Uint32 dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  Uint32 dwCreationDisposition,
  Uint32 dwFlagsAndAttributes,
  IntPtr hTemplateFile,
);
typedef _CreateFileWDart = int Function(
  Pointer<Utf16> lpFileName,
  int dwDesiredAccess,
  int dwShareMode,
  Pointer<Void> lpSecurityAttributes,
  int dwCreationDisposition,
  int dwFlagsAndAttributes,
  int hTemplateFile,
);

typedef _CloseHandleNative = Int32 Function(IntPtr hObject);
typedef _CloseHandleDart = int Function(int hObject);

typedef _GetLastErrorNative = Uint32 Function();
typedef _GetLastErrorDart = int Function();

typedef _GetLogicalDrivesNative = Uint32 Function();
typedef _GetLogicalDrivesDart = int Function();

/// Detects whether another process is still writing a file.
///
/// On Windows this asks CreateFileW for read access while sharing only reads.
/// That succeeds only when nobody holds the file open for writing, which is a
/// reliable "renderer is still working" signal. On macOS/Linux there is no
/// portable equivalent without native code per OS, so the controller relies on
/// size/mtime stability there (this method returns [FileActivityState.free]).
class FileActivity {
  static final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');
  static final _CreateFileWDart _createFileW =
      _kernel32.lookupFunction<_CreateFileWNative, _CreateFileWDart>('CreateFileW');
  static final _CloseHandleDart _closeHandle =
      _kernel32.lookupFunction<_CloseHandleNative, _CloseHandleDart>('CloseHandle');
  static final _GetLastErrorDart _getLastError =
      _kernel32.lookupFunction<_GetLastErrorNative, _GetLastErrorDart>('GetLastError');
  static final _GetLogicalDrivesDart _getLogicalDrives =
      _kernel32.lookupFunction<_GetLogicalDrivesNative, _GetLogicalDrivesDart>('GetLogicalDrives');

  /// Mount points / drives shown in the "Диски" / "Тома" section:
  /// - Windows: logical drive roots (`C:\`, `D:\`, ...);
  /// - Linux: real filesystems from /proc/mounts (ext4, btrfs, xfs, vfat,
  ///   ntfs, cifs, nfs, FUSE volumes..., plus `/` always);
  /// - macOS: `/` and mounted volumes under `/Volumes/...`.
  static List<String> driveRoots() {
    if (Platform.isWindows) return _windowsDriveRoots();
    if (Platform.isAndroid) return _androidStorageRoots();
    if (Platform.isLinux) return _linuxMountRoots();
    if (Platform.isMacOS) return _macMountRoots();
    return const ['/'];
  }

  static List<String> _androidStorageRoots() {
    final roots = <String>{};
    const primary = '/storage/emulated/0';
    try {
      if (Directory(primary).existsSync()) roots.add(primary);
    } catch (_) {}
    try {
      for (final entity in Directory('/storage').listSync(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = entity.path.split('/').where((s) => s.isNotEmpty).last;
        if (name == 'emulated' || name == 'self' || name == 'sdcard') continue;
        roots.add(entity.path);
      }
    } catch (_) {}
    if (roots.isEmpty) roots.add(primary);
    final list = roots.toList();
    list.sort();
    return list;
  }

  static List<String> _windowsDriveRoots() {
    try {
      final mask = _getLogicalDrives();
      final roots = <String>[];
      for (var i = 0; i < 26; i++) {
        if ((mask & (1 << i)) != 0) {
          roots.add('${String.fromCharCode(65 + i)}:\\');
        }
      }
      return roots;
    } catch (_) {
      return const [];
    }
  }

  static List<String> _linuxMountRoots() {
    final roots = <String>{'/'};
    const ignoredFs = {
      'proc',
      'sysfs',
      'devtmpfs',
      'devpts',
      'tmpfs',
      'cgroup',
      'cgroup2',
      'pstore',
      'securityfs',
      'debugfs',
      'tracefs',
      'configfs',
      'fusectl',
      'hugetlbfs',
      'mqueue',
      'autofs',
      'binfmt_misc',
      'rpc_pipefs',
      'nsfs',
      'efivarfs',
      'ramfs',
      'squashfs',
      'bpf',
      'selinuxfs',
      'overlay',
      'aufs',
      'fuse.portal',
      'fuse.gvfsd-fuse',
    };
    const ignoredPrefixes = ['/snap/', '/var/snap/', '/run/user/', '/sys/', '/proc/', '/dev/'];
    // Bootloader/EFI partitions (/boot, /boot/efi, /efi and anything mounted
    // below them) are system-managed, not user storage — keep them out of the
    // volume list.
    const ignoredBootMounts = {'/boot', '/boot/efi', '/efi'};
    const ignoredBootPrefixes = ['/boot/', '/efi/'];
    try {
      final File file = File('/proc/mounts').existsSync()
          ? File('/proc/mounts')
          : File('/etc/mtab');
      if (file.existsSync()) {
        for (final line in file.readAsLinesSync()) {
          final parts = line.split(RegExp(r'\s+'));
          if (parts.length < 3) continue;
          final mount = _unescapeMount(parts[1]);
          final fs = parts[2].toLowerCase();
          if (ignoredFs.contains(fs)) continue;
          if (mount != '/' && ignoredPrefixes.any(mount.startsWith)) continue;
          if (ignoredBootMounts.contains(mount) ||
              ignoredBootPrefixes.any(mount.startsWith)) {
            continue;
          }
          roots.add(mount);
        }
      }
    } catch (_) {
      // Fall back to the root filesystem only.
    }
    final list = roots.toList();
    list.sort((a, b) {
      if (a == '/') return -1;
      if (b == '/') return 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return list;
  }

  static String _unescapeMount(String value) {
    return value
        .replaceAll(r'\040', ' ')
        .replaceAll(r'\011', '\t')
        .replaceAll(r'\012', '\n')
        .replaceAll(r'\134', '\\');
  }

  static List<String> _macMountRoots() {
    final roots = <String>{'/'};
    try {
      final result = Process.runSync('/sbin/mount', const [], stdoutEncoding: utf8);
      if (result.exitCode == 0) {
        final re = RegExp(r' on (.+?) \(([^,)]+)');
        for (final line in '${result.stdout}'.split('\n')) {
          final match = re.firstMatch(line);
          if (match == null) continue;
          final mount = match.group(1)!.trim();
          final fs = match.group(2)!.toLowerCase();
          if (fs == 'devfs' || fs == 'autofs' || mount.startsWith('/System/Volumes/')) continue;
          if (mount == '/' || mount.startsWith('/Volumes/')) roots.add(mount);
        }
      }
    } catch (_) {
      // Fall back to the root filesystem only.
    }
    final list = roots.toList();
    list.sort((a, b) {
      if (a == '/') return -1;
      if (b == '/') return 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return list;
  }

  static const int _invalidHandleValue = -1;
  static const int _genericRead = 0x80000000;
  static const int _fileShareRead = 0x00000001;
  static const int _openExisting = 3;
  static const int _fileAttributeNormal = 0x00000080;
  static const int _errorSharingViolation = 32;
  static const int _errorLockViolation = 33;
  static const int _errorAccessDenied = 5;
  static const int _errorFileNotFound = 2;
  static const int _errorPathNotFound = 3;

  /// Quick, synchronous check (no file modification, open + close only).
  static FileActivityState lockedForWriting(String path) {
    if (!Platform.isWindows) return FileActivityState.free;

    final ptr = path.toNativeUtf16();
    try {
      final handle = _createFileW(
        ptr,
        _genericRead,
        _fileShareRead,
        nullptr,
        _openExisting,
        _fileAttributeNormal,
        0,
      );
      if (handle != _invalidHandleValue) {
        _closeHandle(handle);
        return FileActivityState.free;
      }
      final error = _getLastError();
      if (error == _errorSharingViolation || error == _errorLockViolation) {
        return FileActivityState.busy;
      }
      if (error == _errorAccessDenied) {
        // A writer holding the file without share-read looks like access denied.
        return FileActivityState.busy;
      }
      if (error == _errorFileNotFound || error == _errorPathNotFound) {
        return FileActivityState.missing;
      }
      return FileActivityState.unknown;
    } catch (_) {
      return FileActivityState.unknown;
    } finally {
      calloc.free(ptr);
    }
  }

  /// Checks that the first bytes can actually be opened for reading.
  static bool looksReadable(String path) {
    try {
      final file = File(path);
      if (!file.existsSync()) return false;
      final raf = file.openSync(mode: FileMode.read);
      try {
        raf.readSync(64);
      } finally {
        raf.closeSync();
      }
      return true;
    } catch (_) {
      return false;
    }
  }
}
