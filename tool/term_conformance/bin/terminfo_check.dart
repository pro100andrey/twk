// Sends every capability of terminfo's xterm-256color to twk_term's emulator
// and holds its effect to what terminfo says:
//
//     dart run tool/term_conformance/bin/terminfo_check.dart [--write]
//
// Fails on a capability that fails and is not in lib/src/terminfo_known.dart,
// on one that is there and passes, and on a doc/internals/terminal/terminfo.md
// that is not what the run writes; `--write` writes it.
import 'dart:io';

import 'package:twk_term_conformance/src/cli.dart';
import 'package:twk_term_conformance/src/ref/ref_paths.dart';
import 'package:twk_term_conformance/src/terminfo_report.dart';

const _doc = 'doc/internals/terminal/terminfo.md';

Future<void> main(List<String> args) async {
  final opts = CliArgs.parse(args, flags: {'write'});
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
  final problem = syncDocument(
    '${repoRoot()}$_doc',
    text,
    write: opts.flag('write'),
    shown: _doc,
    says: 'the checks say',
    command: 'dart run tool/term_conformance/bin/terminfo_check.dart',
  );
  if (problem != null) {
    stderr.writeln(problem);
    failed = true;
  }
  if (failed) {
    exit(1);
  }
}
