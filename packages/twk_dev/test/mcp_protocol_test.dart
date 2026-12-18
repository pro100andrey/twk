// `twk mcp`'s protocol: initialize, tools/list, tools/call, the protocol
// version, malformed requests, and the tools' failures as results.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/clock.dart' show Clock;
import 'package:twk_core/terminal.dart' show LogLevel, LogRecord;
import 'package:twk_dev/src/mcp.dart';
import 'package:twk_dev/src/mcp/app_tools.dart'
    show AbandonedWith, AppHost, AppLauncher;
import 'package:twk_dev/src/mcp/jsonrpc.dart';
import 'package:twk_driver/twk_driver.dart';

final class _Echo extends McpTool {
  _Echo(this.name, this._run);

  @override
  final String name;

  final Future<McpResult> Function(JsonMap) _run;

  @override
  String get description => 'echoes';

  @override
  JsonMap get inputSchema => {'type': 'object'};

  @override
  Future<McpResult> call(JsonMap arguments) => _run(arguments);
}

McpServer _server() => McpServer(
  name: 'fake',
  version: '1.2.3',
  instructions: 'be kind',
  tools: [
    _Echo('echo', (a) async => McpResult('${a['text']}')),
    _Echo('fails', (_) async => const McpResult.error('no good')),
    _Echo('throws', (_) async => throw StateError('boom')),
  ],
);

Future<JsonMap> _ask(
  McpServer server,
  String method, [
  Object? params,
  Object? id = 1,
]) async {
  final reply = await server.handleLine(
    jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': ?params,
    }),
  );
  return jsonDecode(reply!) as JsonMap;
}

JsonMap _error(JsonMap reply) => reply['error']! as JsonMap;

void main() {
  _more();
  group('initialize', () {
    test('answers the version asked for when it speaks it', () async {
      for (final v in McpServer.protocolVersions) {
        final r = await _ask(_server(), 'initialize', {'protocolVersion': v});
        expect((r['result']! as JsonMap)['protocolVersion'], v);
      }
    });

    test('answers the newest it speaks to a version it does not', () async {
      final r = await _ask(_server(), 'initialize', {
        'protocolVersion': '1999-01-01',
      });
      final result = r['result']! as JsonMap;
      expect(result['protocolVersion'], McpServer.protocolVersions.first);
      expect(result['serverInfo'], {'name': 'fake', 'version': '1.2.3'});
      expect(result['instructions'], 'be kind');
      expect(result['capabilities'], {
        'tools': {'listChanged': false},
      });
    });

    test('needs a protocolVersion', () async {
      final r = await _ask(_server(), 'initialize', {});
      expect(_error(r)['code'], RpcCode.invalidParams);
    });

    test('echoes the id, a string too', () async {
      final r = await _ask(_server(), 'ping', null, 'abc');
      expect(r, {'jsonrpc': '2.0', 'id': 'abc', 'result': <String, Object?>{}});
    });
  });

  test('a notification is not answered', () async {
    final server = _server();
    expect(
      await server.handleLine(
        '{"jsonrpc":"2.0","method":"notifications/initialized"}',
      ),
      isNull,
    );
    // nor is an error of one
    expect(
      await server.handleLine(
        '{"jsonrpc":"2.0","method":"tools/call","params":{"name":"nope"}}',
      ),
      isNull,
    );
    // not even a tool call of one
    expect(
      await server.handleLine(
        '{"jsonrpc":"2.0","method":"tools/call","params":{"name":"echo"}}',
      ),
      isNull,
    );
  });

  test('tools/list names each tool with its schema', () async {
    final r = await _ask(_server(), 'tools/list');
    final tools = (r['result']! as JsonMap)['tools']! as List<Object?>;
    expect(
      [for (final t in tools) (t! as JsonMap)['name']],
      [
        'echo',
        'fails',
        'throws',
      ],
    );
    expect(tools.first, containsPair('inputSchema', {'type': 'object'}));
    expect(tools.first, containsPair('description', 'echoes'));
  });

  group('tools/call', () {
    test('answers the text of the tool', () async {
      final r = await _ask(_server(), 'tools/call', {
        'name': 'echo',
        'arguments': {'text': 'hi'},
      });
      expect(r['result'], {
        'content': [
          {'type': 'text', 'text': 'hi'},
        ],
        'isError': false,
      });
    });

    test('a failure is a result with its reason', () async {
      final r = await _ask(_server(), 'tools/call', {'name': 'fails'});
      final result = r['result']! as JsonMap;
      expect(result['isError'], isTrue);
      expect(jsonEncode(result), contains('no good'));
    });

    test('a tool that throws is a failed result, not a dead server', () async {
      final server = _server();
      final r = await _ask(server, 'tools/call', {'name': 'throws'});
      final result = r['result']! as JsonMap;
      expect(result['isError'], isTrue);
      expect(jsonEncode(result), contains('boom'));
      expect(await _ask(server, 'ping'), contains('result'));
    });

    test('an unknown tool is invalid params', () async {
      final r = await _ask(_server(), 'tools/call', {'name': 'nope'});
      expect(_error(r)['code'], RpcCode.invalidParams);
      expect(_error(r)['message'], contains('nope'));
    });

    test(
      'a call without a name, or with arguments that are no object',
      () async {
        expect(
          _error(await _ask(_server(), 'tools/call', {}))['code'],
          RpcCode.invalidParams,
        );
        expect(
          _error(
            await _ask(_server(), 'tools/call', {
              'name': 'echo',
              'arguments': [1],
            }),
          )['code'],
          RpcCode.invalidParams,
        );
      },
    );
  });

  group('malformed requests', () {
    test('not JSON', () async {
      final r = jsonDecode((await _server().handleLine('{"jsonrpc'))!);
      expect(_error(r as JsonMap)['code'], RpcCode.parseError);
      expect(r['id'], isNull);
    });

    test('a batch, a scalar', () async {
      for (final line in ['[{"jsonrpc":"2.0","id":1,"method":"ping"}]', '7']) {
        final r = jsonDecode((await _server().handleLine(line))!) as JsonMap;
        expect(_error(r)['code'], RpcCode.invalidRequest);
      }
    });

    test('no jsonrpc version, no method, an id that is no id', () async {
      for (final line in [
        '{"id":1,"method":"ping"}',
        '{"jsonrpc":"2.0","id":1}',
        '{"jsonrpc":"2.0","id":1.5,"method":"ping"}',
        '{"jsonrpc":"2.0","id":1,"method":7}',
      ]) {
        final r = jsonDecode((await _server().handleLine(line))!) as JsonMap;
        expect(_error(r)['code'], RpcCode.invalidRequest, reason: line);
      }
    });

    test('params that are no object', () async {
      final r = await _ask(_server(), 'tools/list', [1]);
      expect(_error(r)['code'], RpcCode.invalidParams);
    });

    test('an unknown method', () async {
      final r = await _ask(_server(), 'resources/list');
      expect(_error(r)['code'], RpcCode.methodNotFound);
    });

    test('a response of the client is no request', () async {
      expect(
        await _server().handleLine('{"jsonrpc":"2.0","id":9,"result":{}}'),
        isNull,
      );
    });
  });

  test('serve answers in order, one line each, until input ends', () async {
    final gate = Completer<void>();
    final server = McpServer(
      name: 'f',
      version: '1',
      instructions: '',
      tools: [
        _Echo('slow', (_) async {
          await gate.future;
          return const McpResult('slow');
        }),
        _Echo('fast', (_) async => const McpResult('fast')),
      ],
    );
    String call(int id, String name) => jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': 'tools/call',
      'params': {'name': name},
    });
    final lines = <String>[];
    final input = StreamController<List<int>>();
    final done = server.serve(input.stream, lines.add);
    input.add(utf8.encode('${call(1, 'slow')}\n\n${call(2, 'fast')}\n'));
    await pumpEventQueue();
    expect(lines, isEmpty);
    gate.complete();
    await input.close();
    await done;
    expect([for (final l in lines) (jsonDecode(l) as JsonMap)['id']], [1, 2]);
  });

  group('the app tools', () {
    Future<String> tool(McpServer s, String name, [JsonMap? args]) async {
      final r = await _ask(s, 'tools/call', {'name': name, 'arguments': ?args});
      final result = r['result']! as JsonMap;
      expect(result['isError'], isTrue, reason: name);
      return ((result['content']! as List).single as JsonMap)['text']!
          as String;
    }

    test('are the twelve of the design, each with a schema', () async {
      final r = await _ask(twkMcpServer(), 'tools/list');
      final tools = ((r['result']! as JsonMap)['tools']! as List)
          .cast<JsonMap>();
      expect(
        [for (final t in tools) t['name']],
        [
          'start_app',
          'screen',
          'tree',
          'find',
          'press',
          'type',
          'tap',
          'wait_for',
          'elapse',
          'hot_reload',
          'logs',
          'stop_app',
        ],
      );
      for (final t in tools) {
        expect((t['inputSchema']! as JsonMap)['type'], 'object');
        expect(t['description'], isNotEmpty);
      }
    });

    test('say there is no app, and what starts one', () async {
      final s = twkMcpServer();
      for (final name in ['screen', 'tree', 'logs', 'hot_reload', 'stop_app']) {
        expect(await tool(s, name), contains('start_app'), reason: name);
      }
      expect(
        await tool(s, 'press', {'keys': 'q'}),
        contains('no app is running'),
      );
    });

    test('start_app names what is wrong with its arguments', () async {
      final s = twkMcpServer();
      expect(await tool(s, 'start_app', {}), contains('"program"'));
      expect(
        await tool(s, 'start_app', {'program': '/nonexistent/main.dart'}),
        contains('no such file'),
      );
    });
  });
}

void _more() {
  group('a server that keeps serving', () {
    test('a request whose handling throws is answered -32603, and the ones '
        'after it are served', () async {
      final server = _ThrowingServer();
      final out = <String>[];
      final lines = [
        '{"jsonrpc":"2.0","id":1,"method":"ping"}',
        '{"jsonrpc":"2.0","id":2,"method":"ping"}',
        '{"jsonrpc":"2.0","method":"ping"}',
        '{"jsonrpc":"2.0","id":3,"method":"ping"}',
      ];
      await server.serve(
        Stream.value(utf8.encode('${lines.join('\n')}\n')),
        out.add,
      );
      final replies = [for (final l in out) jsonDecode(l) as JsonMap];
      expect(replies.map((r) => r['id']), [1, 2, 3]);
      expect(replies[0]['result'], isNotNull);
      expect(_error(replies[1])['code'], RpcCode.internalError);
      expect(replies[2]['result'], isNotNull);
    });
  });

  group('stop_app', () {
    test('a close that throws still lets the app go: the next start is not '
        '"running already"', () async {
      final file = File('test/mcp_protocol_test.dart').absolute.path;
      final server = twkMcpServer(launcher: _StubbornLauncher());
      Future<JsonMap> call(String tool) => _ask(server, 'tools/call', {
        'name': tool,
        'arguments': {if (tool == 'start_app') 'program': file},
      });
      expect((await call('start_app'))['result'], isNotNull);
      final stopped = (await call('stop_app'))['result']! as JsonMap;
      expect(stopped['isError'], isTrue);
      final again = (await call('start_app'))['result']! as JsonMap;
      expect(jsonEncode(again), isNot(contains('running already')));
      await call('stop_app');
    });

    test('a call to an app that does not answer fails after the session"s '
        'patience, and the next request is served', () async {
      final hung = _HungApp();
      final clock = _ManualClock();
      final launcher = _LiveLauncher(hung: hung);
      final server = twkMcpServer(launcher: launcher, clock: clock);
      final file = File('test/mcp_protocol_test.dart').absolute.path;
      Future<JsonMap> call(String name, [JsonMap? args]) async {
        final r = await _ask(server, 'tools/call', {
          'name': name,
          'arguments': ?args,
        });
        return r['result']! as JsonMap;
      }

      String text(JsonMap r) =>
          ((r['content']! as List).single as JsonMap)['text']! as String;

      await call('start_app', {'program': file});
      for (final name in ['tree', 'hot_reload']) {
        final pending = call(name);
        await pumpEventQueue();
        // the call is out, and only the timer can end it
        expect(hung.asked, isNotEmpty, reason: name);
        clock.fireAll();
        final r = await pending;
        expect(r['isError'], isTrue, reason: name);
        expect(text(r), contains('within 0:00:05'), reason: name);
        if (name == 'hot_reload') {
          expect(text(r), contains('may still take effect'));
        }
      }
      expect(hung.asked, ['tree', 'reloadSources']);
      // the chain is free: stop_app answers
      final stopped = await call('stop_app');
      expect(stopped['isError'], isNot(true));
      expect(launcher.process.killed, isTrue);
    });

    test('the end of the input stops the app that runs', () async {
      final launcher = _LiveLauncher();
      final server = twkMcpServer(launcher: launcher);
      final file = File('test/mcp_protocol_test.dart').absolute.path;
      final input = StreamController<List<int>>();
      final out = <String>[];
      final served = server.serve(input.stream, out.add);
      input.add(
        utf8.encode(
          '${jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': {
              'name': 'start_app',
              'arguments': {'program': file},
            },
          })}\n',
        ),
      );
      await input.close();
      await served;
      expect(launcher.process.killed, isTrue);
    });
  });

  group('serveMcp', () {
    void started(
      StreamController<List<int>> input,
    ) {
      input.add(
        utf8.encode(
          '${jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': {
              'name': 'start_app',
              'arguments': {'program': _self},
            },
          })}\n',
        ),
      );
    }

    for (final (signal, code) in [
      (ProcessSignal.sigint, 130),
      (ProcessSignal.sigterm, 143),
    ]) {
      test('a $signal ends the app and the server, exit $code, the input '
          'still open', () async {
        final launcher = _LiveLauncher();
        final server = twkMcpServer(launcher: launcher);
        final input = StreamController<List<int>>();
        final signals = StreamController<ProcessSignal>();
        final out = <String>[];
        final served = serveMcp(server, input.stream, out.add, signals.stream);
        started(input);
        await waitForOutput(out);
        expect(launcher.process.killed, isFalse);
        signals.add(signal);
        expect(await served, code);
        expect(launcher.process.killed, isTrue);
        await input.close();
        await signals.close();
      });
    }

    String request(int id, String tool) => jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': 'tools/call',
      'params': {'name': tool},
    });

    test('a signal ends the process while a call to the app does not answer, '
        'the requests behind it never run', () async {
      final hung = _HungApp();
      final launcher = _LiveLauncher(hung: hung);
      final server = twkMcpServer(launcher: launcher);
      final input = StreamController<List<int>>();
      final signals = StreamController<ProcessSignal>();
      final out = <String>[];
      final served = serveMcp(server, input.stream, out.add, signals.stream);
      started(input);
      await waitForOutput(out);
      input.add(
        utf8.encode('${request(2, 'tree')}\n${request(3, 'screen')}\n'),
      );
      while (hung.asked.isEmpty) {
        await pumpEventQueue();
      }
      signals.add(ProcessSignal.sigint);
      expect(await served, 130);
      expect(launcher.process.killed, isTrue);
      expect(hung.asked, ['tree']);
      expect(out, hasLength(1), reason: 'the abandoned call is not answered');
      await input.close();
      await signals.close();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('a signal while start_app is launching: the app that attaches '
        'later is stopped, and the server waits for it', () async {
      final gate = Completer<void>();
      final launcher = _LateLauncher(gate.future);
      final server = twkMcpServer(launcher: launcher);
      final input = StreamController<List<int>>();
      final signals = StreamController<ProcessSignal>();
      final out = <String>[];
      final served = serveMcp(server, input.stream, out.add, signals.stream);
      started(input);
      while (!launcher.waiting) {
        await pumpEventQueue();
      }
      signals.add(ProcessSignal.sigterm);
      await pumpEventQueue();
      gate.complete();
      expect(await served, 143);
      expect(launcher.inner.process.killed, isTrue);
      await input.close();
      await signals.close();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('a launch still out when the end loses patience is abandoned: '
        'the program it spawned is killed', () async {
      final clock = _ManualClock();
      final launcher = _NeverAttachesLauncher();
      final server = twkMcpServer(launcher: launcher, clock: clock);
      final input = StreamController<List<int>>();
      final signals = StreamController<ProcessSignal>();
      final out = <String>[];
      final served = serveMcp(server, input.stream, out.add, signals.stream);
      started(input);
      while (!launcher.spawned) {
        await pumpEventQueue();
      }
      signals.add(ProcessSignal.sigterm);
      while (clock.timers.isEmpty) {
        await pumpEventQueue();
      }
      expect(launcher.process.killed, isFalse, reason: 'still within patience');
      clock.fireAll();
      expect(await served, 143);
      expect(launcher.process.killed, isTrue);
      await input.close();
      await signals.close();
    }, timeout: const Timeout(Duration(seconds: 20)));

    test('a second end while a launch is out does not throw, and the end '
        "returns only when the abandoned launch's kill is done", () async {
      final clock = _ManualClock();
      final killGate = Completer<void>();
      final process = _Killable(killGate.future);
      final host = AppHost(
        AppLauncher(spawner: _FakePort(process)),
        clock: clock,
      );
      final file = File('test/mcp_protocol_test.dart').absolute.path;
      final started = host.start({'program': file});
      unawaited(started.then((_) {}, onError: (Object _) {}));
      await pumpEventQueue();
      var firstDone = false;
      final first = host.end().then((_) => firstDone = true);
      await pumpEventQueue();
      expect(clock.timers, hasLength(1), reason: 'the first end waits');
      clock.fireAll(); // patience over: abandoned
      await pumpEventQueue();
      expect(process.killStarted, isTrue);
      final second = host.end();
      await pumpEventQueue();
      expect(firstDone, isFalse, reason: 'the kill is not done yet');
      expect(process.killDone, isFalse);
      killGate.complete();
      await first;
      expect(process.killDone, isTrue, reason: 'end returns after the kill');
      await second; // must not have thrown
      await expectLater(started, throwsA(anything));
    }, timeout: const Timeout(Duration(seconds: 20)));

    test(
      'a second signal exits at once, where ending the app does not end',
      () async {
        final launcher = _LiveLauncher()..process.hangs = true;
        final server = twkMcpServer(launcher: launcher);
        final input = StreamController<List<int>>();
        final signals = StreamController<ProcessSignal>();
        final out = <String>[];
        final exits = <int>[];
        final exited = Completer<void>();
        final served = serveMcp(
          server,
          input.stream,
          out.add,
          signals.stream,
          exitNow: (code) {
            exits.add(code);
            exited.complete();
          },
        );
        unawaited(served);
        started(input);
        await waitForOutput(out);
        signals.add(ProcessSignal.sigterm);
        while (!launcher.process.killed) {
          await pumpEventQueue();
        }
        expect(exits, isEmpty);
        signals.add(ProcessSignal.sigint);
        await exited.future;
        // the code of the first signal
        expect(exits, [143]);
        await input.close();
        await signals.close();
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test('the end of the input is exit 0', () async {
      final input = StreamController<List<int>>();
      final signals = StreamController<ProcessSignal>();
      final served = serveMcp(
        twkMcpServer(),
        input.stream,
        (_) {},
        signals.stream,
      );
      await input.close();
      expect(await served, 0);
      await signals.close();
    });
  });

  group('the abandoning process port', () {
    test('abandoned after the spawn: the program is killed', () async {
      final abandoned = Completer<void>();
      final process = _Killable();
      final port = AbandonedWith(abandoned, inner: _FakePort(process));
      expect(await port.spawn(_anySpec), same(process));
      expect(process.killStarted, isFalse);
      abandoned.complete();
      await pumpEventQueue();
      await port.release();
      expect(process.killDone, isTrue);
    });

    test('released at once after the abandoning, before any microtask ran: '
        'the program is killed', () async {
      final abandoned = Completer<void>();
      final process = _Killable();
      final port = AbandonedWith(abandoned, inner: _FakePort(process));
      await port.spawn(_anySpec);
      abandoned.complete();
      await port.release();
      expect(process.killDone, isTrue);
    });

    test('a launch that is over is not killed by a later abandoning: the '
        'signal is the server end, and the program may be another one by '
        'then', () async {
      final abandoned = Completer<void>();
      final process = _Killable();
      final port = AbandonedWith(abandoned, inner: _FakePort(process));
      await port.spawn(_anySpec);
      await port.release(); // not held up: nothing was abandoned
      abandoned.complete();
      await pumpEventQueue();
      expect(process.killStarted, isFalse);
    });

    test('abandoned before the spawn is done: killed when it spawns, and '
        'the launch fails as abandoned', () async {
      final abandoned = Completer<void>();
      final spawnGate = Completer<void>();
      final process = _Killable();
      final port = AbandonedWith(
        abandoned,
        inner: _FakePort(process, spawnGate: spawnGate.future),
      );
      final spawning = port.spawn(_anySpec);
      final failed = expectLater(
        spawning,
        throwsA(
          isA<DriverError>().having(
            (e) => e.message,
            'message',
            'the launch was abandoned',
          ),
        ),
      );
      abandoned.complete();
      await pumpEventQueue();
      expect(process.killStarted, isFalse, reason: 'nothing spawned yet');
      spawnGate.complete();
      await failed;
      expect(process.killDone, isTrue);
    });

    test('a kill that throws still leaves the launch abandoned', () async {
      final abandoned = Completer<void>();
      final spawnGate = Completer<void>();
      final process = _Killable()..killFails = Exception('already gone');
      final port = AbandonedWith(
        abandoned,
        inner: _FakePort(process, spawnGate: spawnGate.future),
      );
      final spawning = port.spawn(_anySpec);
      final failed = expectLater(
        spawning,
        throwsA(
          isA<DriverError>().having(
            (e) => e.message,
            'message',
            'the launch was abandoned',
          ),
        ),
      );
      abandoned.complete();
      spawnGate.complete();
      await failed;
      expect(process.killStarted, isTrue);
    });

    test('a kill that throws after the spawn is swallowed', () async {
      final abandoned = Completer<void>();
      final process = _Killable()..killFails = Exception('already gone');
      final port = AbandonedWith(abandoned, inner: _FakePort(process));
      await port.spawn(_anySpec);
      abandoned.complete();
      await pumpEventQueue();
      await port.release();
      expect(process.killStarted, isTrue);
    });
  });

  group('a node finder', () {
    test(
      'is taken, alone and inside first, as the tree gives its ids',
      () async {
        final launcher = _LiveLauncher();
        final server = twkMcpServer(launcher: launcher);
        final file = File('test/mcp_protocol_test.dart').absolute.path;
        Future<JsonMap> call(String tool, JsonMap arguments) async =>
            (await _ask(server, 'tools/call', {
                  'name': tool,
                  'arguments': arguments,
                }))['result']!
                as JsonMap;
        await call('start_app', {'program': file});
        for (final finder in [
          {'node': 42},
          {
            'first': {'node': 42},
          },
        ]) {
          final r = await call('find', {'finder': finder});
          expect(r['isError'], isNot(true), reason: '$r');
          expect(
            (((r['content']! as List).single as JsonMap)['text']!) as String,
            'no node matches',
          );
        }
        await call('stop_app', {});
      },
    );
  });

  group('logs', () {
    test(
      'gives the records of the twk.log events since the last call',
      () async {
        final launcher = _LiveLauncher();
        final server = twkMcpServer(launcher: launcher);
        final file = File('test/mcp_protocol_test.dart').absolute.path;
        Future<String> call(String tool) async {
          final r =
              (await _ask(server, 'tools/call', {
                    'name': tool,
                    'arguments': {if (tool == 'start_app') 'program': file},
                  }))['result']!
                  as JsonMap;
          return (((r['content']! as List).single as JsonMap)['text']!)
              as String;
        }

        void post(int from, int to) => launcher.events.add(
          AppEvent('twk.log', {
            'records': [
              for (var i = from; i < to; i++)
                LogRecord(DateTime(2026), LogLevel.info, 'r$i').toJson(),
            ],
          }),
        );

        await call('start_app');
        expect(await call('logs'), 'no log records');
        post(0, 2);
        await pumpEventQueue();
        final first = await call('logs');
        expect(first, allOf(contains('r0'), contains('r1')));
        expect(await call('logs'), 'no log records');
        post(2, 3);
        await pumpEventQueue();
        final next = await call('logs');
        expect(next, contains('r2'));
        expect(next, isNot(contains('r1')));
        // more than the session keeps between two calls: the newest it has
        post(3, 80);
        await pumpEventQueue();
        final many = (await call('logs')).split('\n');
        expect(many.last, contains('r79'));
        expect(many.length, 50);
        await call('stop_app');
      },
    );

    test(
      'counts records, not their text: identical ones are new ones',
      () async {
        final launcher = _LiveLauncher();
        final server = twkMcpServer(launcher: launcher);
        final file = File('test/mcp_protocol_test.dart').absolute.path;
        Future<String> call(String tool) async {
          final r =
              (await _ask(server, 'tools/call', {
                    'name': tool,
                    'arguments': {if (tool == 'start_app') 'program': file},
                  }))['result']!
                  as JsonMap;
          return (((r['content']! as List).single as JsonMap)['text']!)
              as String;
        }

        void post(int n) => launcher.events.add(
          AppEvent('twk.log', {
            'records': [
              for (var i = 0; i < n; i++)
                LogRecord(DateTime(2026), LogLevel.info, 'same').toJson(),
            ],
          }),
        );

        await call('start_app');
        post(2);
        await pumpEventQueue();
        expect((await call('logs')).split('\n'), hasLength(2));
        post(1);
        await pumpEventQueue();
        expect((await call('logs')).split('\n'), hasLength(1));
        post(60);
        await pumpEventQueue();
        expect((await call('logs')).split('\n'), hasLength(50));
        expect(await call('logs'), 'no log records');
        await call('stop_app');
      },
    );

    test(
      'start_app and wait_for reject invalid negative/zero bounds cleanly',
      () async {
        final launcher = _LiveLauncher();
        final server = twkMcpServer(launcher: launcher);
        Future<JsonMap> call(String tool, JsonMap arguments) async =>
            (await _ask(server, 'tools/call', {
                  'name': tool,
                  'arguments': arguments,
                }))['result']!
                as JsonMap;
        final badSize = await call('start_app', {
          'program': _self,
          'width': 0,
          'height': 10,
        });
        expect(badSize['isError'], isTrue);

        await call('start_app', {'program': _self});
        final badWait = await call('wait_for', {'text': 'x', 'budget_ms': -1});
        expect(badWait['isError'], isTrue);
        final badIo = await call('wait_for', {'text': 'x', 'io_ms': -5});
        expect(badIo['isError'], isTrue);
        await call('stop_app', {});
      },
    );

    test('serve tolerates malformed UTF-8 bytes on input stream', () async {
      final server = _server();
      final input = StreamController<List<int>>();
      final out = <String>[];
      final done = server.serve(input.stream, out.add);
      input
        ..add([0xFF, 0xFE, 0x0A])
        ..add(utf8.encode('{"jsonrpc":"2.0","id":7,"method":"ping"}\n'));
      await input.close();
      await done;
      expect(out, hasLength(2));
      expect(jsonDecode(out.last), {
        'jsonrpc': '2.0',
        'id': 7,
        'result': <String, Object?>{},
      });
    });
  });
}

final class _ThrowingServer extends McpServer {
  _ThrowingServer()
    : super(name: 'x', version: '1', instructions: '', tools: const []);

  @override
  Future<String?> handleLine(String line) {
    if (line.contains('"id":2')) {
      throw StateError('escaped');
    }
    return super.handleLine(line);
  }
}

/// A terminal that wrote one line and nothing after.
final class _Terminal implements TerminalPort {
  final _out = StreamController<Uint8List>();

  @override
  bool? nlToCrNl = true;

  @override
  Uint8List? modesAtEnd;

  @override
  Stream<Uint8List> get output => _out.stream;

  void say(String text) => _out.add(Uint8List.fromList(text.codeUnits));

  @override
  void write(List<int> bytes) {}

  @override
  void resize(int width, int height) {}
}

/// A program whose kill fails, as a pseudo-terminal's can.
final class _Stubborn implements Launched {
  @override
  // the type is the fake's, which the interface's would hide from a test
  // ignore: omit_obvious_property_types
  final _Terminal terminal = _Terminal();

  @override
  Future<int?> get exitCode => Completer<int?>().future;

  @override
  Future<Uri> get serviceUri async => Uri.parse('http://fake/');

  @override
  Future<void> kill() async => throw StateError('kill failed');
}

final class _StubbornProcess implements ProcessPort {
  @override
  Future<Launched> spawn(ProcessSpec spec) async {
    final launched = _Stubborn();
    scheduleMicrotask(() => launched.terminal.say('hello'));
    return launched;
  }
}

/// A program that stays, and notes its kill.
final class _Live implements Launched {
  @override
  // the type is the fake's, which the interface's would hide from a test
  // ignore: omit_obvious_property_types
  final _Terminal terminal = _Terminal();

  var killed = false;

  /// Whether the kill never ends, as of a program that does not die.
  var hangs = false;

  @override
  Future<int?> get exitCode => Completer<int?>().future;

  @override
  Future<Uri> get serviceUri async => Uri.parse('http://fake/');

  @override
  Future<void> kill() async {
    killed = true;
    if (hangs) {
      await Completer<void>().future;
    }
  }
}

/// A launcher of one program that stays, whose app posts what the test
/// adds to [events].
final class _LiveLauncher extends AppLauncher {
  /// A launcher whose client, given to the tools, is [hung] where not null.
  _LiveLauncher({this.hung});

  final _HungApp? hung;
  final process = _Live();
  // closed with the test's process: nothing outlives it
  // ignore: close_sinks
  final events = StreamController<AppEvent>.broadcast();

  @override
  Future<Session> start(
    ProcessSpec spec,
    void Function(AppClient app, VmQueries vm) attached,
    Completer<void> abandoned,
  ) {
    scheduleMicrotask(() => process.terminal.say('hello'));
    return Session.start(
      spec,
      driven: false,
      timeout: const Duration(seconds: 5),
      ports: SessionPorts(
        process: _LiveProcess(process),
        connect: (_) async {
          if (hung case final h?) {
            attached(h, h);
          }
          return _Service(events.stream);
        },
      ),
    );
  }
}

/// A launcher whose program is spawned and never attaches: the launch is
/// out until it is abandoned, which kills the program.
final class _NeverAttachesLauncher extends AppLauncher {
  final process = _Live();
  var spawned = false;

  @override
  Future<Session> start(
    ProcessSpec spec,
    void Function(AppClient app, VmQueries vm) attached,
    Completer<void> abandoned,
  ) async {
    spawned = true;
    await abandoned.future;
    await process.kill();
    throw const DriverError('the launch was abandoned');
  }
}

/// A program spawned by a port of a test: [kill] ends it when [killGate]
/// does, and its service address fails then, as a program's does that
/// ended first.
final class _Killable implements Launched {
  _Killable([this.killGate]) {
    _service.future.ignore();
  }

  final Future<void>? killGate;
  var killStarted = false;
  var killDone = false;
  Exception? killFails;
  final _service = Completer<Uri>();

  @override
  TerminalPort get terminal => _Terminal();

  @override
  Future<int?> get exitCode => Completer<int?>().future;

  @override
  Future<Uri> get serviceUri => _service.future;

  @override
  Future<void> kill() async {
    killStarted = true;
    await killGate;
    killDone = true;
    if (!_service.isCompleted) {
      _service.completeError(StateError('ended'));
    }
    if (killFails case final e?) {
      throw e;
    }
  }
}

/// A port that spawns [process] when [spawnGate] has completed.
final class _FakePort implements ProcessPort {
  _FakePort(this.process, {this.spawnGate});

  final _Killable process;
  final Future<void>? spawnGate;
  var spawned = false;

  @override
  Future<Launched> spawn(ProcessSpec spec) async {
    await spawnGate;
    spawned = true;
    return process;
  }
}

const _anySpec = ProcessSpec('x.dart');

/// A launcher whose launch ends when [_gate] does.
final class _LateLauncher extends AppLauncher {
  _LateLauncher(this._gate);

  final Future<void> _gate;
  final inner = _LiveLauncher();
  var waiting = false;

  @override
  Future<Session> start(
    ProcessSpec spec,
    void Function(AppClient app, VmQueries vm) attached,
    Completer<void> abandoned,
  ) async {
    waiting = true;
    await _gate;
    return inner.start(spec, attached, abandoned);
  }
}

final class _LiveProcess implements ProcessPort {
  _LiveProcess(this._launched);

  final _Live _launched;

  @override
  Future<Launched> spawn(ProcessSpec spec) async => _launched;
}

/// An app whose event loop is blocked: its service is open and answers
/// nothing.
final class _HungApp implements AppClient, VmQueries {
  final asked = <String>[];

  @override
  String get name => 'hung';

  @override
  Future<JsonObject> call(String method, [Map<String, String>? params]) {
    asked.add(method);
    return Completer<JsonObject>().future;
  }

  @override
  Future<JsonObject> vm(String method, [Map<String, Object?>? args]) {
    asked.add(method);
    return Completer<JsonObject>().future;
  }

  @override
  Stream<(int, int)?> get picks => const Stream.empty();

  @override
  Future<void> get done => Completer<void>().future;

  @override
  Future<void> close() async {}
}

/// A clock that runs only the timers a test fires.
final class _ManualClock implements Clock {
  final timers = <_ManualTimer>[];

  @override
  int get elapsedMicroseconds => 0;

  @override
  Timer timer(Duration after, void Function() callback) {
    final t = _ManualTimer(after, callback);
    timers.add(t);
    return t;
  }

  @override
  Timer periodic(Duration every, void Function(Timer) callback) =>
      throw UnimplementedError();

  /// Fires the timers that are live.
  void fireAll() {
    for (final t in [...timers]) {
      t.fire();
    }
  }
}

final class _ManualTimer implements Timer {
  _ManualTimer(this.after, this._callback);

  final Duration after;
  final void Function() _callback;
  var _active = true;

  void fire() {
    if (_active) {
      _active = false;
      _callback();
    }
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

final class _StubbornLauncher extends AppLauncher {
  @override
  Future<Session> start(
    ProcessSpec spec,
    void Function(AppClient app, VmQueries vm) attached,
    Completer<void> abandoned,
  ) => Session.start(
    spec,
    driven: false,
    timeout: const Duration(seconds: 5),
    ports: SessionPorts(
      process: _StubbornProcess(),
      connect: (_) async => _Service(),
    ),
  );
}

/// An app service whose app is at its first frame.
final class _Service implements AppServicePort {
  _Service([this._events = const Stream.empty()]);

  final Stream<AppEvent> _events;

  @override
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, String> params = const {},
  ]) async => method == 'find'
      ? {'matches': <Object?>[]}
      : {
          'version': 1,
          'frame': 1,
          'drawn': true,
          'size': {'width': 80, 'height': 24},
          'inputRead': 0,
          'outputWritten': 0,
          'inputPending': false,
          'scheduled': false,
          'frameDue': null,
          'time': 0,
          'nextDue': null,
          'quitting': false,
        };

  @override
  Stream<AppEvent> get events => _events;

  @override
  Future<void> get done => Completer<void>().future;

  @override
  Future<void> close() async {}
}

/// Completes once [out] has a line: the tools' answers are asynchronous.
Future<void> waitForOutput(List<String> out) async {
  while (out.isEmpty) {
    await pumpEventQueue();
  }
}

final String _self = File('test/mcp_protocol_test.dart').absolute.path;
