import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Cross-platform single-instance guard built on a loopback socket.
///
/// The first instance listens on the first free port from [_ports]. A second
/// launch connects to the existing instance, asks it to show the window and
/// exits. If all ports are taken by unrelated software, the app still starts
/// (just without the guard).
class SingleInstanceService {
  // New port range (Clip8 used 47823–47825) so an old Clip8 instance sitting
  // in the tray cannot swallow the launch of VideoCompressor during migration.
  static const List<int> _ports = [47831, 47832, 47833];

  ServerSocket? _server;
  final StreamController<String> _commands = StreamController<String>.broadcast();

  Stream<String> get commands => _commands.stream;

  /// Returns true if this process is the first instance. Returns false after
  /// successfully notifying an already running instance.
  ///
  /// [command] is sent to the existing instance when this launch is not the
  /// first one. Manual launches use `show`; a background autostart launch uses
  /// `noop` so it never pops the already running window up.
  Future<bool> start({String command = 'show'}) async {
    for (final port in _ports) {
      try {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port, shared: false);
        _server = server;
        server.listen(_handleSocket, onError: (_) {});
        return true;
      } on SocketException {
        if (await _sendToExisting(port, command)) {
          return false;
        }
      }
    }
    // Could not bind or find an existing instance; run anyway.
    return true;
  }

  void _handleSocket(Socket socket) {
    try {
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          final command = line.trim();
          if (command.isNotEmpty) _commands.add(command);
        },
        onError: (_) {},
        onDone: () {
          try {
            socket.destroy();
          } catch (_) {}
        },
        cancelOnError: true,
      );
    } catch (_) {
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  Future<bool> _sendToExisting(int port, String command) async {
    Socket? socket;
    try {
      socket = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(milliseconds: 450));
      socket.add(utf8.encode('$command\n'));
      await socket.flush();
      // Close gracefully: destroy() right after flush can send RST on Windows
      // and drop the tiny command before the other instance reads it.
      await socket.close();
      socket = null;
      return true;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<void> dispose() async {
    try {
      await _server?.close();
    } catch (_) {}
    _server = null;
    await _commands.close();
  }
}
