// Runs Alacritty's ref tests and libvterm's t/*.test against twk_term's emulator
// and holds them to lib/src/ref/ref_known.dart:
//
//     dart run tool/term_conformance/bin/ref_check.dart [--write] [--doc=PATH]
//     dart run tool/term_conformance/bin/ref_check.dart alacritty <case> [--all]
//     dart run tool/term_conformance/bin/ref_check.dart libvterm <file> [--all]
//
// Fails on a case that fails and is not allowed, on an allowed one that passes,
// and on a doc/internals/terminal/ref-tests.md that is not what the run writes;
// `--write` writes it. The two-argument forms print one case's differences.
import 'dart:io';

import 'package:twk_term_conformance/src/ref/alacritty_run.dart';
import 'package:twk_term_conformance/src/ref/libvterm_run.dart';
import 'package:twk_term_conformance/src/ref/ref_paths.dart';
import 'package:twk_term_conformance/src/ref/ref_report.dart';

const _defaultDoc = 'doc/internals/terminal/ref-tests.md';

void main(List<String> args) {
  if (args.length >= 2 && args.first == 'alacritty') {
    final r = runAlacritty(args[1]);
    stdout.writeln(
      '${r.name}: ${r.cells} cells, ${r.diffs.length} differences',
    );
    for (final d in args.length > 2 ? r.diffs : r.diffs.take(20)) {
      stdout.writeln('  $d');
    }
    return;
  }
  if (args.length >= 2 && args.first == 'libvterm') {
    for (final b in runLibvterm(args[1])) {
      if (b.ok && args.length < 3) {
        continue;
      }
      stdout.writeln(
        '${b.key}: ${b.checked} checked, ${b.failures.length} failed',
      );
      for (final f in b.failures) {
        stdout.writeln('  $f');
      }
    }
    return;
  }
  var doc = '${repoRoot()}$_defaultDoc';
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
  final run = runAll();
  var n = 0;
  for (final v in Verdict.values) {
    final c = run.rows.where((r) => r.verdict == v).length;
    stdout.writeln('${v.name}: $c');
    n += c;
  }
  stdout.writeln('$n cases');
  var failed = false;
  for (final f in gateFailures(run)) {
    stderr.writeln('FAIL $f');
    failed = true;
  }
  final text = refDocument(run);
  final file = File(doc);
  if (write) {
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    stdout.writeln('wrote $doc');
  } else if (!file.existsSync() || file.readAsStringSync() != text) {
    stderr.writeln(
      '$doc is not what the checks say: run '
      'dart run tool/term_conformance/bin/ref_check.dart --write',
    );
    failed = true;
  }
  if (failed) {
    exit(1);
  }
}
