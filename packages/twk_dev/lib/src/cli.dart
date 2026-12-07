/// The `twk` command: [runTwk] runs it on a command line.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'agents.dart';
import 'cast_test_gen.dart';
import 'completion.dart';
import 'create.dart';
import 'decode.dart';
import 'doctor.dart';
import 'inspect.dart';
import 'logs.dart';
import 'mcp.dart';
import 'play.dart';
import 'record.dart';
import 'run.dart';
import 'shell.dart';
import 'tape.dart';
import 'templates/templates.dart' show twkVersion;

// Examples can assume:
// import 'dart:io';

/// The exit code of a command line that names no known subcommand or option.
const usageExitCode = 64;

/// Runs the `twk` command on [arguments] and returns its exit code.
///
/// `--help`, `help` and no arguments at all print the usage and give 0; an
/// unknown subcommand or option prints the error with the usage to stderr
/// and gives [usageExitCode].
///
/// The `twk` executable is this:
///
/// ```dart
/// Future<void> main(List<String> arguments) async {
///   exitCode = await runTwk(arguments);
/// }
/// ```
Future<int> runTwk(List<String> arguments) async {
  final runner = twkRunner();
  try {
    return await runner.run(arguments) ?? 0;
  } on UsageException catch (error) {
    stderr.writeln(error);
    return usageExitCode;
  }
}

/// The `twk` command with its subcommands, not yet run.
CommandRunner<int> twkRunner() => _TwkRunner()
  ..addCommand(CreateCommand())
  ..addCommand(AgentsCommand())
  ..addCommand(DoctorCommand())
  ..addCommand(RunCommand())
  ..addCommand(InspectCommand())
  ..addCommand(LogsCommand())
  ..addCommand(McpCommand())
  ..addCommand(ShellCommand())
  ..addCommand(RecordCommand())
  ..addCommand(PlayCommand())
  ..addCommand(DecodeCommand())
  ..addCommand(CastTestCommand())
  ..addCommand(TapeCommand())
  ..addCommand(CompletionCommand());

final class _TwkRunner extends CommandRunner<int> {
  _TwkRunner() : super('twk', 'Developer tools for apps built on twk.') {
    argParser.addFlag(
      'version',
      negatable: false,
      help: 'Print the twk version.',
    );
  }

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    if (topLevelResults.flag('version')) {
      stdout.writeln('twk $twkVersion');
      return 0;
    }
    return super.runCommand(topLevelResults);
  }
}
