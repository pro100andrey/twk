// Sends every capability of terminfo's xterm-256color to twk_term's emulator
// and holds its effect to what terminfo says:
//
//     dart run tool/term_conformance/bin/terminfo_check.dart [--write] [--doc=PATH]
//
// Fails on a capability that fails and is not in lib/src/terminfo_known.dart,
// on one that is there and passes, and on a doc/internals/terminal/terminfo.md
// that is not what the run writes; `--write` writes it.
import 'dart:io';

import 'package:twk_term_conformance/src/terminfo_report.dart';

const _defaultDoc = 'doc/internals/terminal/terminfo.md';

Future<void> main(List<String> args) async {
  var doc = _defaultDoc;
  var write = false;
  for (final a in args) {
    if (a == '--write') {
      write = true;
    } else if (a.startsWith('--doc=')) {
      doc = a.substring(6);
    } else {
      stderr.writeln('unknown argument $a');
      exit(64);
    }
  }
  final rows = runTerminfoChecks();
  final extras = runExtraChecks();
  final all = [...rows, ...extras];
  final n = countVerdicts(all);
  stdout.writeln(
    '${all.length} capabilities: ${n[Verdict.pass]} pass, '
    '${n[Verdict.bug]} fail (bugs), ${n[Verdict.intended]} fail (intended), '
    '${n[Verdict.notApplicable]} not applicable',
  );
  var failed = false;
  for (final f in gateFailures(all)) {
    stderr.writeln('FAIL $f');
    failed = true;
  }
  final text = terminfoDocument(rows, extras);
  final file = File(doc);
  if (write) {
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    stdout.writeln('wrote $doc');
  } else if (!file.existsSync() || file.readAsStringSync() != text) {
    stderr.writeln(
      '$doc is not what the checks say: run '
      'dart run tool/term_conformance/bin/terminfo_check.dart --write',
    );
    failed = true;
  }
  if (failed) {
    exit(1);
  }
}
