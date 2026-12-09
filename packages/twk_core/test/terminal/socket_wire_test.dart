// The wire between an app and a twk shell where it breaks: frames cut
// across reads and too long, a shell that doesn't answer or isn't there,
// flushes left waiting, an app that speaks no hello or an unknown frame;
// and the addresses they meet at.
@Tags(['process'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/terminal/socket.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_test/twk_test.dart'
    show compiledProgram, runProcess, startProcess, waitFor, waitUntil;

import 'fake_link.dart';
import 'wire_client.dart';

/// A server at a new address in [dir] that hands each connection to
/// [accept]; closed when the test ends.
Future<LocalAddress> listen(
  Directory dir,
  void Function(Socket socket) accept,
) async {
  final (server, address) = await LocalAddress.bind(dir.path, 'shell');
  server.listen(accept);
  addTearDown(() async {
    await server.close();
    address.unlink();
  });
  return address;
}

/// A server whose shell welcomes an app and answers no flush: the
/// connections it took, to cut.
Future<(LocalAddress, List<Socket>)> silentShell(Directory dir) async {
  final sockets = <Socket>[];
  final address = await listen(dir, (socket) {
    sockets.add(socket);
    socket
      ..listen((_) {}, onError: (Object _) {})
      ..add(
        jsonFrame(ShellFrame.welcome.byte, {
          'columns': 10,
          'lines': 2,
          'eraseChar': 0x7F,
          'windows': false,
          'environment': <String, String>{},
        }),
      );
  });
  return (address, sockets);
}

/// What `package:twk_core` logs on `twk.wire` (dart:developer's `log`) while
/// a test runs: read from the VM service of this process, which the test
/// asks for, as no package of this one's dependencies reads it.
final class WireLog {
  WireLog._(this._socket) {
    _socket.listen((message) {
      final decoded = jsonDecode(message as String) as Map;
      if (decoded['id'] == 1) {
        // the stream replays what was logged before: left out
        messages.clear();
        _listening.complete();
      }
      final event = decoded['params'];
      final record = event is Map ? (event['event'] as Map?) : null;
      if (record != null && record['kind'] == 'Logging') {
        final log = record['logRecord'] as Map;
        if ((log['loggerName'] as Map)['valueAsString'] == 'twk.wire') {
          messages.add((log['message'] as Map)['valueAsString'] as String);
        }
      }
    });
  }

  /// Listening from here; closed when the test ends.
  static Future<WireLog> start() async {
    final info = await developer.Service.controlWebServer(enable: true);
    final uri = info.serverUri!;
    final socket = await WebSocket.connect(
      uri.replace(scheme: 'ws', path: '${uri.path}ws').toString(),
    );
    final log = WireLog._(socket);
    addTearDown(socket.close);
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'streamListen',
        'params': {'streamId': 'Logging'},
      }),
    );
    await log._listening.future;
    return log;
  }

  final WebSocket _socket;
  final _listening = Completer<void>();

  /// The lines logged, in order.
  final messages = <String>[];

  /// Completes once a line says [text]: those logged before it are in.
  Future<void> until(String text) =>
      waitUntil(() => messages.any((m) => m.contains(text)), 'a log of $text');
}

void main() {
  // the app run in a process of its own, compiled once
  late String socketApp;
  setUpAll(
    () async => socketApp = await compiledProgram(
      'test/terminal/socket_app.dart',
      packages: (await Isolate.packageConfig)!.toFilePath(),
      cache: '.dart_tool/twk_test/programs',
    ),
  );

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('twk_wire'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('FrameReader', () {
    test('cuts frames out whatever the reads split them into, one bigger '
        'than its buffer too', () {
      final big = Uint8List.fromList(List.generate(10000, (i) => i % 251));
      final bytes = [
        ...frame(AppFrame.output.byte, big),
        ...frame(AppFrame.flush.byte),
        ...frame(AppFrame.raw.byte, const [1]),
      ];
      final frames = <(int, List<int>)>[];
      final reader = FrameReader(
        (type, payload) => frames.add((type, payload)),
      );
      for (var i = 0; i < bytes.length; i += 7) {
        reader.add(
          bytes.sublist(i, i + 7 > bytes.length ? bytes.length : i + 7),
        );
      }
      expect(frames.map((f) => f.$1), [
        AppFrame.output.byte,
        AppFrame.flush.byte,
        AppFrame.raw.byte,
      ]);
      expect(frames[0].$2, big);
      expect(frames[1].$2, isEmpty);
      expect(frames[2].$2, [1]);
    });

    test('takes a read more than twice as long as its buffer at once', () {
      final big = Uint8List.fromList(List.generate(20000, (i) => i % 251));
      final frames = <(int, List<int>)>[];
      FrameReader((type, payload) => frames.add((type, payload)))
        ..add([
          ...frame(AppFrame.raw.byte, const [1]),
        ])
        ..add([
          ...frame(AppFrame.output.byte, big),
          ...frame(AppFrame.flush.byte),
        ]);
      expect(frames.map((f) => f.$1), [
        AppFrame.raw.byte,
        AppFrame.output.byte,
        AppFrame.flush.byte,
      ]);
      expect(frames[1].$2, big);
    });

    test('reads on after a frame longer than its buffer, the frames whole '
        'and their payloads their own', () {
      final big = Uint8List.fromList(List.generate(20000, (i) => i % 251));
      final frames = <(int, List<int>)>[];
      final reader = FrameReader((type, payload) => frames.add((type, payload)))
        ..add(frame(AppFrame.output.byte, big))
        ..add(frame(AppFrame.raw.byte, const [1]));
      final split = frame(AppFrame.output.byte, const [7, 8, 9]);
      reader
        ..add(split.sublist(0, 3))
        ..add(split.sublist(3));
      expect(frames.map((f) => f.$1), [
        AppFrame.output.byte,
        AppFrame.raw.byte,
        AppFrame.output.byte,
      ]);
      expect(frames[0].$2, big);
      expect(frames[1].$2, [1]);
      expect(frames[2].$2, [7, 8, 9]);
    });

    test('refuses a frame longer than the wire takes', () {
      final reader = FrameReader((_, _) => fail('no frame'));
      expect(
        () =>
            reader.add(frameHeader(AppFrame.output.byte, Wire.maxPayload + 1)),
        throwsFormatException,
      );
    });
  });

  group('SocketLink', () {
    test('a shell that sends a frame too long is gone: connecting '
        'fails', () async {
      final address = await listen(dir, (socket) {
        socket
          ..listen((_) {}, onError: (Object _) {})
          ..add(frameHeader(ShellFrame.welcome.byte, Wire.maxPayload + 1));
      });
      await expectLater(
        SocketLink.connect(address),
        throwsA(
          isA<TerminalException>().having(
            (e) => e.message,
            'message',
            startsWith('the shell sent'),
          ),
        ),
      );
    });

    for (final (name, welcome) in <(String, Object)>[
      (
        'columns a string',
        {'columns': '80', 'lines': 24, 'environment': <String, Object?>{}},
      ),
      ('columns missing', {'lines': 24, 'environment': <String, Object?>{}}),
      ('environment missing', {'columns': 80, 'lines': 24}),
      (
        'a null in environment',
        {
          'columns': 80,
          'lines': 24,
          'environment': {'A': null},
        },
      ),
      (
        'eraseChar text',
        {
          'columns': 80,
          'lines': 24,
          'eraseChar': 'x',
          'environment': <String, Object?>{},
        },
      ),
      ('a list', [1, 2]),
      (
        'columns 0',
        {'columns': 0, 'lines': 24, 'environment': <String, Object?>{}},
      ),
      (
        'negative lines',
        {'columns': 80, 'lines': -1, 'environment': <String, Object?>{}},
      ),
    ]) {
      test('a welcome with $name fails connecting', () async {
        final address = await listen(dir, (socket) {
          socket
            ..listen((_) {}, onError: (Object _) {})
            ..add(jsonFrame(ShellFrame.welcome.byte, welcome));
        });
        await expectLater(
          SocketLink.connect(address),
          throwsA(
            isA<TerminalException>().having(
              (e) => e.message,
              'message',
              startsWith('the shell sent'),
            ),
          ),
        );
      });
    }

    test(
      'a size frame of the wrong shape ends the link, not the app',
      () async {
        final address = await listen(dir, (socket) {
          socket
            ..listen((_) {}, onError: (Object _) {})
            ..add(
              jsonFrame(ShellFrame.welcome.byte, {
                'columns': 80,
                'lines': 24,
                'environment': <String, Object?>{},
              }),
            )
            ..add(
              jsonFrame(ShellFrame.size.byte, {'columns': '9', 'lines': 1}),
            );
        });
        final link = await SocketLink.connect(address);
        await expectLater(
          link.input,
          emitsError(
            isA<TerminalException>().having(
              (e) => e.message,
              'message',
              startsWith('the shell sent'),
            ),
          ),
        );
        expect(link.columns, 80);
      },
    );

    test('a size frame of 0 columns or lines ends the link, the size '
        'stays', () async {
      final address = await listen(dir, (socket) {
        socket
          ..listen((_) {}, onError: (Object _) {})
          ..add(
            jsonFrame(ShellFrame.welcome.byte, {
              'columns': 80,
              'lines': 24,
              'environment': <String, Object?>{},
            }),
          )
          ..add(jsonFrame(ShellFrame.size.byte, {'columns': 100, 'lines': 0}));
      });
      final link = await SocketLink.connect(address);
      await expectLater(link.input, emitsError(isA<TerminalException>()));
      expect((link.columns, link.lines), (80, 24));
    });

    test("a shell that doesn't answer the hello in time: connecting "
        'fails', () async {
      final address = await listen(dir, (socket) {
        socket.listen((_) {}, onError: (Object _) {});
      });
      await expectLater(
        SocketLink.connect(
          address,
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(
          isA<TerminalException>().having(
            (e) => e.message,
            'message',
            'the shell did not answer',
          ),
        ),
      );
    });

    test("an address file of a shell that isn't there any more: no "
        'shell', () async {
      File('${dir.path}/pubspec.yaml').writeAsStringSync('name: app\n');
      final (server, address) = await LocalAddress.bind(
        LocalAddress.directoryOf(dir.path),
        'shell',
      );
      await address.write(LocalAddress.fileOf('shell', dir.path));
      await server.close();
      address.unlink();
      expect(await SocketLink.toShell(dir.path), isNull);
    });

    test('logs a frame of a type it does not know once per type and '
        'connection', () async {
      final log = await WireLog.start();
      final address = await listen(dir, (socket) {
        socket
          ..listen((_) {}, onError: (Object _) {})
          ..add(
            jsonFrame(ShellFrame.welcome.byte, {
              'columns': 10,
              'lines': 2,
              'environment': <String, String>{},
            }),
          )
          // one type twice, another once, a last to know the rest are read
          ..add(frame(99))
          ..add(frame(99, const [1]))
          ..add(frame(98))
          ..add(frame(97));
      });
      final first = await SocketLink.connect(address);
      await log.until('type 97');
      expect(log.messages, [
        'ignored a frame of type 99 from the shell',
        'ignored a frame of type 98 from the shell',
        'ignored a frame of type 97 from the shell',
      ]);
      // another connection is another count
      final second = await SocketLink.connect(address);
      await waitUntil(() => log.messages.length == 6, 'the second one logged');
      expect(log.messages.skip(3), log.messages.take(3));
      await first.close();
      await second.close();
    });

    test('a flush left waiting completes when the shell goes away; what '
        'is written then is dropped', () async {
      final (address, sockets) = await silentShell(dir);
      final link = await SocketLink.connect(address);
      final errors = <Object>[];
      link.input.listen(null, onError: errors.add);
      final waiting = link.flush();
      sockets.single.destroy();
      await waiting;
      await waitUntil(() => errors.isNotEmpty, 'the input ended');
      expect(errors.single, isA<TerminalException>());
      link.add(const [1, 2, 3]);
      await link.flush();
      await link.close();
    });

    test('a flush left waiting completes when the link is closed', () async {
      final (address, _) = await silentShell(dir);
      final link = await SocketLink.connect(address);
      link.input.listen(null);
      final flush = link.flush();
      await link.close();
      await flush;
    });

    test('closes when nobody listened to its input', () async {
      final (address, _) = await silentShell(dir);
      final link = await SocketLink.connect(address);
      await waitFor(link.close(), 'the link to close');
    });
  });

  test("Terminal.open that fails at the project's twk shell (a trace "
      "file that can't be written) throws, and the shell's terminal is put "
      'back', () async {
    File('${dir.path}/pubspec.yaml').writeAsStringSync('name: app\n');
    final link = FakeLink();
    final file = LocalAddress.fileOf('shell', dir.path);
    final (server, address) = await LocalAddress.bind(
      LocalAddress.directoryOf(dir.path),
      'shell',
    );
    await address.write(file);
    final shell = TerminalShell.serve(link, server, address, file: file);
    addTearDown(shell.stop);
    final process = await startProcess(
      Platform.resolvedExecutable,
      [socketApp],
      workingDirectory: dir.path,
      environment: {'TWK_TRACE_OUTPUT': '${dir.path}/missing/out.trace'},
    );
    final stderr = process.stderr.transform(utf8.decoder).join();
    process.stdout.listen(null);
    final code = await process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () => fail('Terminal.open did not end'),
    );
    expect(code, isNot(0));
    expect(await stderr, contains('PathNotFoundException'));
    await waitUntil(() => !shell.serving, 'the app gone');
    expect(link.raw, isFalse);
    expect(link.text, isEmpty);
  });

  group('TerminalShell', () {
    late FakeLink link;
    late TerminalShell shell;
    late List<ShellEvent> events;

    setUp(() async {
      link = FakeLink();
      events = [];
      final (server, address) = await LocalAddress.bind(dir.path, 'shell');
      shell = TerminalShell.serve(link, server, address, onEvent: events.add);
    });
    tearDown(() => shell.stop());

    test('says a line on the terminal', () {
      shell.say('waiting for an app\r\n');
      expect(link.text, 'waiting for an app\r\n');
    });

    test('a hello that is no JSON is refused', () async {
      final app = await WireClient.connect(shell.address);
      app.send(AppFrame.hello, utf8.encode('{not json'));
      await app.closed;
      expect(app.frames.single.$1, ShellFrame.refused.byte);
      expect(utf8.decode(app.frames.single.$2), 'no hello');
      expect(events, isEmpty);
    });

    test('an app that sends a frame of no known type is not cut off: the '
        'frame is ignored', () async {
      final app = await WireClient.connect(shell.address);
      app
        ..hello(shell.address.token)
        ..send(AppFrame.lost, latin1.encode('<restore>'));
      await app.sync();
      app.sendByte(99);
      await app.sync();
      expect(events, [ShellEvent.connected]);
      expect(shell.serving, isTrue);
      expect(link.raw, isTrue);
      app.socket.destroy();
      await waitUntil(() => !shell.serving, 'the app gone');
      expect(link.text, '<restore>');
      expect(link.raw, isFalse);
      expect(events, [ShellEvent.connected, ShellEvent.disconnected]);
    });

    test('logs a frame of a type it does not know once per type and '
        'connection', () async {
      final log = await WireLog.start();
      final first = await WireClient.connect(shell.address);
      first
        ..hello(shell.address.token)
        ..sendByte(99)
        ..sendByte(99, const [1])
        ..sendByte(98)
        ..sendByte(97);
      await first.sync();
      await log.until('type 97');
      expect(log.messages, [
        'ignored a frame of type 99 from an app',
        'ignored a frame of type 98 from an app',
        'ignored a frame of type 97 from an app',
      ]);
      // another connection is another count
      final second = await WireClient.connect(shell.address);
      second
        ..hello(shell.address.token)
        ..sendByte(99)
        ..sendByte(99);
      await second.sync();
      await waitUntil(() => log.messages.length == 4, 'the second one logged');
      expect(log.messages.last, 'ignored a frame of type 99 from an app');
      first.socket.destroy();
      second.socket.destroy();
    });

    test('an app that sends a frame too long is cut off', () async {
      final app = await WireClient.connect(shell.address);
      app.hello(shell.address.token);
      await app.sync();
      app.socket.add(frameHeader(AppFrame.output.byte, Wire.maxPayload + 1));
      await app.closed;
      expect(events, [ShellEvent.connected, ShellEvent.disconnected]);
      expect(link.raw, isFalse);
    });

    test('a first frame longer than a hello can be is cut off at its '
        'header, not buffered', () async {
      final app = await WireClient.connect(shell.address);
      app.socket.add(frameHeader(AppFrame.hello.byte, Wire.maxHello + 1));
      await app.closed.timeout(
        TerminalShell.helloTimeout ~/ 2,
        onTimeout: () => fail('still connected'),
      );
      expect(events, isEmpty);
    });

    test(
      'a refused hello keeps the cap: a long frame after it is cut off',
      () async {
        final app = await WireClient.connect(shell.address);
        app
          ..send(AppFrame.hello, utf8.encode('{not json'))
          ..socket.add(frameHeader(AppFrame.output.byte, Wire.maxPayload));
        await app.closed.timeout(
          TerminalShell.helloTimeout ~/ 2,
          onTimeout: () => fail('still connected'),
        );
        expect(app.frames.single.$1, ShellFrame.refused.byte);
        expect(events, isEmpty);
      },
    );

    test("an app that has said hello may send frames up to the wire's "
        'maximum', () async {
      final app = await WireClient.connect(shell.address);
      app.hello(shell.address.token);
      await app.sync();
      app.send(AppFrame.output, List.filled(Wire.maxHello * 4, 0x61));
      await app.sync();
      expect(link.text, 'a' * (Wire.maxHello * 4));
    });

    test('stopping cuts off an app that has not said hello yet', () async {
      final silent = await WireClient.connect(shell.address);
      // taken after the silent one: once it has the terminal, the silent
      // one waits for its hello
      final app = await WireClient.connect(shell.address);
      app.hello(shell.address.token);
      await app.sync();
      await shell.stop();
      await silent.closed.timeout(
        TerminalShell.helloTimeout ~/ 2,
        onTimeout: () => fail('still connected'),
      );
      expect(silent.frames, isEmpty);
    });

    test('stops once: stopping again waits for the first', () async {
      final first = shell.stop();
      final again = shell.stop();
      await Future.wait([first, again]);
      expect(link.closed, isTrue);
      await shell.stop();
    });
  });

  group('LocalAddress', () {
    test('a directory with no pubspec.yaml above it is its own project', () {
      final deep = Directory('${dir.path}/a/b')..createSync(recursive: true);
      expect(LocalAddress.projectOf(deep.path), deep.path);
    });

    test('a socket left behind by a process that ended without closing it '
        'is replaced', () async {
      final path = '${dir.path}/svc.sock';
      // a socket bound and never closed: python's leaves its file
      final res = await runProcess('python3', [
        '-c',
        'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])',
        path,
      ]);
      expect(res.exitCode, 0, reason: '${res.stderr}');
      expect(
        FileSystemEntity.typeSync(path),
        FileSystemEntityType.unixDomainSock,
      );
      final (server, address) = await LocalAddress.bind(dir.path, 'svc');
      addTearDown(server.close);
      final accepted = server.first;
      final client = await address.connect();
      await accepted;
      client.destroy();
    }, testOn: '!windows');

    test('on one line for TWK_SHELL: the address, then the token after '
        'the last #', () {
      final unix = LocalAddress(
        InternetAddress('/run/a#b/x.sock', type: InternetAddressType.unix),
        0,
        'abc',
      );
      expect(unix.toVariable(), 'unix:/run/a#b/x.sock#abc');
      expect(LocalAddress.fromVariable(unix.toVariable()), unix);
      final tcp = LocalAddress(InternetAddress.loopbackIPv4, 4567, 'xyz');
      expect(tcp.toVariable(), 'tcp:127.0.0.1:4567#xyz');
      expect(LocalAddress.fromVariable(tcp.toVariable()), tcp);
      expect(LocalAddress.shellVariable, 'TWK_SHELL');
      for (final nothing in [
        '',
        'unix:/run/x.sock',
        'unix:/run/x.sock#',
        '#abc',
        'unix:#abc',
        'tcp:127.0.0.1#abc',
        'tcp:nohost:1#abc',
        'unix:/run/x\n.sock#abc',
        'unix:/run/x.sock#ab\rc',
        '/run/x.sock#abc',
      ]) {
        expect(LocalAddress.fromVariable(nothing), isNull, reason: nothing);
      }
    });

    test('equal addresses hash alike; one prints where it is, not its '
        'token', () {
      LocalAddress unix(String token) => LocalAddress(
        InternetAddress('/run/x.sock', type: InternetAddressType.unix),
        0,
        token,
      );
      expect(unix('abc').hashCode, unix('abc').hashCode);
      expect({unix('abc'), unix('abc'), unix('xyz')}, hasLength(2));
      expect('${unix('abc')}', 'unix:/run/x.sock');
      expect(
        '${LocalAddress(InternetAddress.loopbackIPv4, 4242, 'abc')}',
        'tcp:127.0.0.1:4242',
      );
    });
  });
}
