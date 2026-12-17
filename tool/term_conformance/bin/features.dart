// The feature table of twk_term's emulator (lib/src/features_table.dart) held
// to its tests, and packages/twk_term/doc/emulation.md to the table:
//
//     dart run tool/term_conformance/bin/features.dart [--write]
//
// Runs the package's tests (`dart test -x process --reporter json`, a few
// seconds) and fails on a row that names a test the run does not have or that
// did not pass, on a supported or refused row with no test, on evidence that
// is not in the other reports, and on an emulation.md whose generated lists
// (between the `features:` and `not-spoken:` markers) are not what the table
// says; `--write` writes the lists again.
import 'dart:io';

import 'package:twk_term_conformance/src/features_render.dart';
import 'package:twk_term_conformance/src/features_table.dart';

const _doc = 'packages/twk_term/doc/emulation.md';
const _package = 'packages/twk_term';

Future<void> main(List<String> args) async {
  var write = false;
  for (final a in args) {
    if (a == '--write') {
      write = true;
    } else {
      stderr.writeln('unknown argument $a');
      exit(64);
    }
  }
  final failures = <String>[];
  final run = await runPackageTests(_package);
  failures.addAll(checkFeatures(features, run, loadEvidence('.')));
  final file = File(_doc);
  final text = file.readAsStringSync();
  final spliced = spliceDocument(text, features);
  if (spliced == null) {
    failures.add('$_doc has no $tablesBegin or $notSpokenBegin marker pair');
  } else if (spliced != text) {
    if (write) {
      file.writeAsStringSync(spliced);
      stdout.writeln('wrote $_doc');
    } else {
      failures.add(
        '$_doc is not what the table says: run '
        'dart run tool/term_conformance/bin/features.dart --write',
      );
    }
  }
  final named = {for (final f in features) ...f.tests};
  stdout.writeln(
    '${features.length} rows, ${named.length} tests named of '
    '${run.length} run',
  );
  for (final f in failures) {
    stderr.writeln('FAIL $f');
  }
  if (failures.isNotEmpty) {
    exit(1);
  }
}
