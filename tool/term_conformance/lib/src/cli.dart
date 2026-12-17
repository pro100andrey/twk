/// What the bins of this package share: reading their options, and holding a
/// generated document to what a run says.
library;

import 'dart:io';

/// The options of one bin: `--name` flags, `--name=value` values, and what
/// follows a `--` as [rest]. Anything else is a usage error: parsing says so
/// on stderr and exits 64. No package:args: the bins' forms are this small.
final class CliArgs {
  CliArgs._(this._flags, this._values, this.rest);

  /// Reads [args]; only the [flags] and [values] names (without the `--`)
  /// are known. A bin that takes [rest] passes [allowRest].
  factory CliArgs.parse(
    List<String> args, {
    Set<String> flags = const {},
    Set<String> values = const {},
    bool allowRest = false,
  }) {
    final gotFlags = <String>{};
    final gotValues = <String, String>{};
    var rest = <String>[];
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (allowRest && a == '--') {
        rest = args.sublist(i + 1);
        break;
      }
      if (a.startsWith('--')) {
        final eq = a.indexOf('=');
        if (eq < 0 && flags.contains(a.substring(2))) {
          gotFlags.add(a.substring(2));
          continue;
        }
        if (eq > 0 && values.contains(a.substring(2, eq))) {
          gotValues[a.substring(2, eq)] = a.substring(eq + 1);
          continue;
        }
      }
      stderr.writeln('unknown argument $a');
      exit(64);
    }
    return CliArgs._(gotFlags, gotValues, rest);
  }

  final Set<String> _flags;
  final Map<String, String> _values;

  /// What came after `--`.
  final List<String> rest;

  /// Whether `--[name]` was given.
  bool flag(String name) => _flags.contains(name);

  /// The value of `--[name]=value`, or null.
  String? value(String name) => _values[name];
}

/// Holds the document at [path] to [expected], what a run says: written when
/// [write] (its directory made), else compared. Returns the failure, null
/// where the file is what the run says. [shown] is the path as the messages
/// give it (the repository's), [says] what the failure blames ("the checks
/// say") and [command] what regenerates the file.
String? syncDocument(
  String path,
  String expected, {
  required bool write,
  required String shown,
  required String says,
  required String command,
}) {
  final file = File(path);
  if (write) {
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(expected);
    stdout.writeln('wrote $shown');
    return null;
  }
  if (!file.existsSync() || file.readAsStringSync() != expected) {
    return '$shown is not what $says: run $command --write';
  }
  return null;
}
