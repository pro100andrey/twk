/// Where the local services of a project listen (a `twk shell`, an app's
/// log): a Unix domain socket, or on Windows TCP on the loopback
/// interface, with a token a client opens with. Windows has Unix domain
/// sockets too, but node's net, the VS Code extension's, takes a path
/// there for a named pipe: TCP is what every side has. Each service's
/// address is kept in a file beside the project, `.dart_tool/twk/<service>`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:meta/meta.dart' show visibleForTesting;

import '../platform/libc.dart' as libc show chmodPath;

/// A local socket's address and the token a client sends first.
///
/// A service [bind]s one and keeps it in its address file ([write],
/// [fileOf]); a client reads it from there ([read]) and [connect]s. The
/// terminal of the `twk shell` serving the current project:
///
/// ```dart
/// final address = LocalAddress.read(LocalAddress.fileOf('shell'));
/// if (address != null) {
///   final terminal = await Terminal.connect(address);
///   await terminal.close();
/// }
/// ```
final class LocalAddress {
  /// The socket at [address] (a Unix domain socket's path, or the loopback
  /// interface with [port]) that [token] opens.
  const LocalAddress(this.address, this.port, this.token) : _temporary = null;

  const LocalAddress._bound(this.address, this.token, this._temporary)
    : port = 0;

  /// A Unix domain socket's path, or the loopback interface.
  final InternetAddress address;

  /// The TCP port; 0 for a Unix domain socket.
  final int port;

  /// What a client proves it read the address file with: the first thing
  /// it sends.
  final String token;

  /// The temporary directory [bind] made for the socket.
  final String? _temporary;

  /// The longest path of a Unix domain socket everywhere (`sun_path` holds
  /// 104 bytes on macOS, the terminating NUL included).
  static const _maxSocketPath = 103;

  /// The directory of the project [directory] is in: the nearest one, from
  /// [directory] up, holding a `pubspec.yaml`; [directory] when none does.
  /// [directory] is the current directory when not given.
  static String projectOf([String? directory]) {
    final start = Directory(directory ?? Directory.current.path).absolute;
    for (var dir = start; ; dir = dir.parent) {
      if (File('${dir.path}${Platform.pathSeparator}pubspec.yaml')
          .existsSync()) {
        return dir.path;
      }
      if (dir.parent.path == dir.path) {
        return start.path;
      }
    }
  }

  /// The directory a project's address files are kept in:
  /// `<project>/.dart_tool/twk`.
  static String directoryOf(String project) {
    final sep = Platform.pathSeparator;
    return '$project$sep.dart_tool${sep}twk';
  }

  /// The file the address of [service] of the project [directory] is in
  /// ([projectOf]) is kept in.
  static String fileOf(String service, [String? directory]) =>
      '${directoryOf(projectOf(directory))}${Platform.pathSeparator}$service';

  /// Listens on a new local socket: a Unix domain socket `<name>.sock` in
  /// [directory], or in a new directory of the system's temporary one when
  /// that path is too long for a socket; TCP on the loopback interface,
  /// on a port the OS picks, on Windows. A file left at the path (a
  /// socket nobody closed) is replaced.
  static Future<(ServerSocket, LocalAddress)> bind(
    String directory,
    String name,
  ) async {
    final token = _token();
    if (Platform.isWindows) {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      return (server, LocalAddress(server.address, server.port, token));
    }
    Directory(directory).createSync(recursive: true);
    var path = '$directory/$name.sock';
    String? temporary;
    if (utf8.encode(path).length > _maxSocketPath) {
      temporary = Directory.systemTemp.createTempSync('twk').path;
      try {
        _restrict(temporary, _privateDirectory);
      } on Object {
        try {
          Directory(temporary).deleteSync();
        } on FileSystemException {
          // gone already
        }
        rethrow;
      }
      path = '$temporary/$name.sock';
    }
    final file = File(path);
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.unixDomainSock) {
      file.deleteSync();
    }
    final address = InternetAddress(path, type: InternetAddressType.unix);
    final server = await ServerSocket.bind(address, 0);
    return (server, LocalAddress._bound(address, token, temporary));
  }

  /// Connects to the socket; throws [SocketException] when that fails, or
  /// when it hasn't within [timeout], by default none for a Unix domain
  /// socket and half a second for TCP.
  ///
  /// A Unix domain socket nobody listens at is refused at once, but on
  /// Windows a TCP port is refused only after about 2 s, the connect tried
  /// again: an address file left by a server that was killed held every
  /// client up that long. On the loopback interface a server that listens
  /// is connected to at once, by the OS, whatever the server is doing.
  ///
  /// A connect reset by a server that closes before it answers (ECONNRESET)
  /// is thrown by dart:io as a bare [OSError]: it is thrown here as the
  /// [SocketException] every other failed connect is.
  Future<Socket> connect({Duration? timeout}) async {
    try {
      return await Socket.connect(
        address,
        port,
        timeout:
            timeout ??
            (address.type == InternetAddressType.unix
                ? null
                : const Duration(milliseconds: 500)),
      );
    } on OSError catch (e) {
      throw SocketException(
        'Connection failed',
        osError: e,
        address: address,
        port: port,
      );
    }
  }

  /// Removes the socket's file, if it has one (a closed server leaves it
  /// behind), with the temporary directory [bind] made for it.
  void unlink() {
    if (address.type != InternetAddressType.unix) {
      return;
    }
    try {
      File(address.address).deleteSync();
    } on FileSystemException {
      // gone already: closing the server may remove it
    }
    final temporary = _temporary;
    if (temporary != null) {
      try {
        Directory(temporary).deleteSync();
      } on FileSystemException {
        // gone already
      }
    }
  }

  /// The address as an address file holds it: `unix:<path>` or
  /// `tcp:<host>:<port>`, then the token, on lines of their own.
  String encode() {
    final where = address.type == InternetAddressType.unix
        ? 'unix:${address.address}'
        : 'tcp:${address.address}:$port';
    return '$where\n$token\n';
  }

  /// What [encode] made; null for anything else, a TCP address off the
  /// loopback interface (not 127.0.0.0/8 or `::1`) or with a port outside
  /// 1..65535 included.
  static LocalAddress? decode(String text) {
    final lines = const LineSplitter().convert(text);
    if (lines.length < 2 || lines[1].isEmpty) {
      return null;
    }
    final where = lines[0];
    final token = lines[1];
    if (where.startsWith('unix:') && where.length > 5) {
      return LocalAddress(
        InternetAddress(where.substring(5), type: InternetAddressType.unix),
        0,
        token,
      );
    }
    final colon = where.lastIndexOf(':');
    if (where.startsWith('tcp:') && colon > 4) {
      final hostText = where.substring(4, colon);
      final portText = where.substring(colon + 1);
      final host = _loopbackSpelling.hasMatch(hostText)
          ? InternetAddress.tryParse(hostText)
          : null;
      final port = RegExp(r'^\d{1,5}$').hasMatch(portText)
          ? int.parse(portText)
          : null;
      if (host != null &&
          _isLoopback(host) &&
          port != null &&
          port >= 1 &&
          port <= 65535) {
        return LocalAddress(host, port, token);
      }
    }
    return null;
  }

  /// The spellings of a loopback host an address takes, those the writers
  /// write and the VS Code extension reads the same: a dotted IPv4 address
  /// of 127.0.0.0/8 with decimal parts of no leading zero, or exactly `::1`
  /// (`loopback_hosts.golden.json` holds both sides to the list). Any other
  /// spelling of one (`0::1`, `127.000.000.001`) is refused, as a host one
  /// side parses and the other doesn't is one of them connected where the
  /// other is not.
  static final _loopbackSpelling = RegExp(
    r'^(::1|127(\.(0|[1-9]\d{0,2})){3})$',
  );

  /// Whether [host] is on the loopback interface: 127.0.0.0/8 or `::1`.
  /// An address file is read from a directory anyone may have written to,
  /// so a TCP address in it is taken only where it can't lead off the
  /// machine.
  static bool _isLoopback(InternetAddress host) {
    final raw = host.rawAddress;
    return switch (host.type) {
      InternetAddressType.IPv4 => raw[0] == 127,
      InternetAddressType.IPv6 =>
        raw.length == 16 && raw.take(15).every((b) => b == 0) && raw[15] == 1,
      _ => false,
    };
  }

  /// The environment variable that names the `twk shell` an app with no
  /// terminal of its own takes (`Terminal.open`), ahead of the project's
  /// address file: what [toVariable] makes.
  ///
  /// A shell that serves one app, or one session of an editor, passes it
  /// to the app it starts, so that two such shells serve one project
  /// without an address file between them.
  static const shellVariable = 'TWK_SHELL';

  /// The address and its token on one line, as [shellVariable] holds it:
  /// `unix:<path>#<token>` or `tcp:<host>:<port>#<token>`, the token
  /// after the last `#`.
  ///
  /// ```dart
  /// final (server, address) = await LocalAddress.bind('/tmp/twk', 'shell');
  /// final env = {LocalAddress.shellVariable: address.toVariable()};
  /// await server.close();
  /// ```
  String toVariable() => '$this#$token';

  /// What [toVariable] made; null for anything else (no `#`, no token, a
  /// line break, an address [decode] doesn't take).
  static LocalAddress? fromVariable(String value) {
    final hash = value.lastIndexOf('#');
    if (hash < 0 || value.contains('\n') || value.contains('\r')) {
      return null;
    }
    return decode(
      '${value.substring(0, hash)}\n${value.substring(hash + 1)}\n',
    );
  }

  /// The address kept in [file]; null when there is none to read.
  static LocalAddress? read(String file) {
    try {
      return decode(File(file).readAsStringSync());
    } on FileSystemException {
      return null;
    }
  }

  /// Keeps the address in [file], replacing the one there ([writePrivate]
  /// of what [encode] makes).
  Future<void> write(String file) => writePrivate(file, encode());

  /// Keeps [text] in [file], replacing the one there, whole or not at all:
  /// the directories it is in are made as needed. Throws what writing it
  /// throws, of [file], leaving no file of its own behind. What holds a
  /// secret (a token, an auth code) is written with it, by every writer
  /// of such a file (the address files, `twk run`'s service file).
  ///
  /// It is written to a file of this call's own beside [file]
  /// (`<file>.<pid>.<n>`), made exclusively, then renamed over [file]: an
  /// entry already at a name (a leftover of a killed process of the same id,
  /// or one planted) is never followed, written, chmodded or removed, and
  /// the next name is taken: a hundred more after the first at most.
  ///
  /// What is private (0600, 0700 on POSIX): the file, always, made so
  /// before [text] goes in; and the directory [file] is in, when this
  /// call is the one that makes it (it is removed again when it can't be
  /// made private). A directory already there keeps its mode, as do the
  /// ones above a new one that the call makes on the way: a project's
  /// `.dart_tool/twk/` made by something else stays as it was, and the
  /// file in it is what holds the secret private. Two writes making the
  /// same directory at once may both find it made.
  ///
  /// On Windows a file open in another process can't be replaced, nor
  /// renamed: one reading it, or reading the file written for it (a
  /// client, an editor, the virus scanner), is waited for, for up to about
  /// a second and a quarter, the isolate going on meanwhile; a directory
  /// in its place is not.
  static Future<void> writePrivate(String file, String text) async {
    final parent = File(file).parent;
    final made = !parent.existsSync();
    parent.createSync(recursive: true);
    if (made) {
      try {
        _restrict(parent.path, _privateDirectory);
      } on Object {
        // an Error of the call is the same as its failing
        try {
          parent.deleteSync();
        } on FileSystemException {
          // not empty any more, or gone: not ours to remove
        }
        rethrow;
      }
    }
    final written = _makeTemporary(file);
    try {
      _restrict(written.path, _privateFile);
      written.writeAsStringSync(text, flush: true);
      for (var wait = 10; ; wait *= 2) {
        try {
          written.renameSync(file);
          return;
        } on PathAccessException {
          if (!Platform.isWindows ||
              wait > 640 ||
              FileSystemEntity.typeSync(file, followLinks: false) ==
                  FileSystemEntityType.directory) {
            rethrow;
          }
        }
        await Future<void>.delayed(Duration(milliseconds: wait));
      }
    } on Object catch (e, stack) {
      try {
        written.deleteSync();
      } on FileSystemException {
        // never made
      }
      if (e is FileSystemException && e.path == written.path) {
        Error.throwWithStackTrace(_ofFile(e, file), stack);
      }
      rethrow;
    }
  }

  /// A new, empty file beside [file] with a name of this call's own,
  /// the next of `<file>.<pid>.<n>` where one is there already. Fails of
  /// [file] where none can be made.
  static File _makeTemporary(String file) {
    for (var tries = 0; ; tries++) {
      final written = File('$file.$pid.${_writes++}');
      try {
        return written..createSync(exclusive: true);
      } on PathExistsException catch (e, stack) {
        if (tries >= _temporaryNames) {
          Error.throwWithStackTrace(_ofFile(e, file), stack);
        }
      } on FileSystemException catch (e, stack) {
        Error.throwWithStackTrace(_ofFile(e, file), stack);
      }
    }
  }

  /// How many names after the first [writePrivate] tries for its file.
  static const _temporaryNames = 100;

  /// [e], of the file written for [file], said of [file]: what failed is
  /// [file], as the caller knows it.
  static FileSystemException _ofFile(FileSystemException e, String file) {
    final os = e.osError ?? OSError(e.message);
    return switch (e) {
      PathAccessException() => PathAccessException(file, os, e.message),
      PathNotFoundException() => PathNotFoundException(file, os, e.message),
      PathExistsException() => PathExistsException(file, os, e.message),
      _ => FileSystemException(e.message, file, os),
    };
  }

  /// The call that sets a mode, libc's chmod(2) ([libc.chmodPath]: 0, or the
  /// errno); a test replaces it to have one fail.
  @visibleForTesting
  static int Function(String path, int mode) chmod = libc.chmodPath;

  /// The modes of a private directory (octal 700) and file (octal 600).
  static const _privateDirectory = 448;
  static const _privateFile = 384;

  /// Makes the entry at [path] readable by its owner only ([mode], the
  /// permission bits: 700 for a directory, 600 for a file) on POSIX, by
  /// chmod(2) in this process; on Windows the directory's permissions
  /// apply. Throws a [FileSystemException] when it can't be made private.
  static void _restrict(String path, int mode) {
    if (Platform.isWindows) {
      return;
    }
    final error = chmod(path, mode);
    if (error != 0) {
      throw FileSystemException(
        'cannot make private',
        path,
        OSError('chmod failed', error),
      );
    }
  }

  /// How many writes this process made: each one's file is its own.
  static var _writes = 0;

  /// Removes [file] if it still holds this address: a newer server may
  /// have replaced it.
  void forget(String file) {
    if (read(file) == this) {
      try {
        File(file).deleteSync();
      } on FileSystemException {
        // gone already
      }
    }
  }

  @override
  bool operator ==(Object other) =>
      other is LocalAddress &&
      other.address == address &&
      other.port == port &&
      other.token == token;

  @override
  int get hashCode => Object.hash(address, port, token);

  /// `unix:<path>` or `tcp:<host>:<port>`: the address without its token.
  @override
  String toString() => encode().split('\n').first;

  static String _token() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}
