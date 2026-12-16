// The color variables of the developer's shell do not reach the program a
// session starts.
@Tags(['process'])
@TestOn('linux || mac-os')
library;

import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart' show compiledProgram;

void main() {
  // compiled once and kept, as `dart test/app/env_probe.dart` compiles
  // twk_driver and what it imports for each run: over 10 s on a loaded
  // machine, which a test's 30 s did not always hold twice
  late String probeProgram;
  setUpAll(
    () async => probeProgram = await compiledProgram(
      'test/app/env_probe.dart',
      packages: (await Isolate.packageConfig)!.toFilePath(),
      cache: '.dart_tool/twk_driver/programs',
    ),
  );

  Future<String> probe([List<String> args = const []]) async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      [probeProgram, ...args],
      // the shell of a developer who wants no colors
      environment: {'NO_COLOR': '1', 'FORCE_COLOR': '1', 'KEPT': 'yes'},
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  test('NO_COLOR and FORCE_COLOR of the host are empty to the program, '
      'other variables pass', () async {
    expect(await probe(), 'colors:[][][yes]');
  });

  test('what the caller gives is kept', () async {
    expect(await probe(['given']), 'colors:[given][][yes]');
  });
}
