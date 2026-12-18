/// `twk mcp`: [McpCommand], an MCP server on stdio that lets a coding
/// agent start, drive and look at a twk app.
library;

import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:twk/clock.dart' show Clock;

import 'completion.dart';
import 'mcp/app_tools.dart';
import 'mcp/jsonrpc.dart';

/// What the server tells a client about using it.
const mcpInstructions =
    'Drives one twk app (a terminal UI built on the twk package) in a '
    'pseudo-terminal. start_app first; every action answers with the '
    'screen after it and a line with the frame, the input the app has '
    'read and whether it is quiet. The app runs on time you move: '
    'wait_for and elapse move it, so there is nothing to sleep for. A '
    'failure says why (what covers a node, "never" for an app that is '
    'quiet, "not within" the budget, the app exited): read it rather than '
    'wait longer. stop_app when done.';

/// The server `twk mcp` runs, with its tools; [launcher] starts the apps,
/// [clock] times the calls to them.
McpServer twkMcpServer({AppLauncher? launcher, Clock? clock}) => McpServer(
  name: 'twk',
  version: '0.4.0',
  instructions: mcpInstructions,
  tools: appTools(launcher: launcher, clock: clock),
);

/// `twk mcp`: serves the Model Context Protocol on stdin and stdout, until
/// stdin ends.
final class McpCommand extends Command<int> with Completes {
  @override
  Positionals get positionals => const Positionals.none();

  @override
  String get name => 'mcp';

  @override
  String get invocation => 'twk mcp';

  @override
  String get description =>
      'Serve an MCP server on stdio that drives a twk app.\n\n'
      'A coding agent registers it as a command (`twk mcp`) and gets the '
      'tools start_app, screen, tree, find, press, type, tap, wait_for, '
      'elapse, hot_reload, logs and stop_app. The app runs on time the '
      'server moves, and each tool answers with the screen after it. '
      'Nothing but protocol goes to stdout.';

  @override
  Future<int> run() async {
    final signals = StreamController<ProcessSignal>();
    final watches = [
      for (final signal in [
        ProcessSignal.sigint,
        if (!Platform.isWindows) ProcessSignal.sigterm,
      ])
        signal.watch().listen(signals.add),
    ];
    try {
      return await serveMcp(
        twkMcpServer(),
        stdin,
        stdout.writeln,
        signals.stream,
      );
    } finally {
      for (final w in watches) {
        await w.cancel();
      }
      await signals.close();
    }
  }
}

/// Serves [server] on [input] until it ends or a signal comes on
/// [signals], then lets its tools go (the app they run is ended, its
/// temporary directory removed) before answering: 0 where [input] ended,
/// 128 and the signal's number where a signal did. The first signal ends
/// at once: the request being served is abandoned, the ones queued behind
/// it never run. A second one, while the tools are still being let go,
/// calls [exitNow] with the same code.
Future<int> serveMcp(
  McpServer server,
  Stream<List<int>> input,
  void Function(String line) output,
  Stream<ProcessSignal> signals, {
  void Function(int code) exitNow = exit,
}) async {
  var code = 0;
  final stop = Completer<void>();
  final lines = StreamController<List<int>>();
  final reading = input.listen(
    lines.add,
    onError: lines.addError,
    onDone: lines.close,
  );
  final watching = signals.listen((signal) {
    if (code != 0) {
      exitNow(code);
      return;
    }
    code = 128 + (signal == ProcessSignal.sigint ? 2 : 15);
    stop.complete();
    unawaited(reading.cancel());
    unawaited(lines.close());
  });
  try {
    await server.serve(lines.stream, output, stop: stop.future);
  } finally {
    await watching.cancel();
    await reading.cancel();
  }
  return code;
}
