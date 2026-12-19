// The wasm allocation gate: twk_term's emulator compiled with dart2wasm, run
// under node on the standard loads (lib/loads.dart), the bytes V8 allocated
// per byte of input held to lib/budgets.dart. Run from the repository's
// root, as `dart run tool/xtask.dart wasm-alloc` does.
//
//   dart run tool/wasm_alloc/bin/wasm_alloc.dart [options]
//
//   --only=a,b     these loads only
//   --kinds[=a,b]  not the loads: the sequences of lib/kinds.dart (those
//                  named), each repeated, priced one by one. A failed run
//                  prints this too
//   --tighten      print the budgets today's numbers would give (the lower
//                  of those and the file's): the ratchet's step
//   --out=DIR      where the probe is compiled (.dart_tool/wasm_alloc)
//
// Skipped, saying why, where node is not on the PATH or logs collections in
// an older format (node 26 reads; 22 does not).
import 'dart:io';

import 'package:twk_wasm_alloc/gate.dart';
import 'package:twk_wasm_alloc/gc_log.dart';
import 'package:twk_wasm_alloc/host.dart';
import 'package:twk_wasm_alloc/kinds.dart';
import 'package:twk_wasm_alloc/loads.dart';

/// The loads [names], each in the program that runs it.
Future<GcLog> _runLoads(String root, String out, List<String> names) async {
  final measures = <Measure>[];
  final problems = <String>[];
  for (final p in probes) {
    final mine = [
      for (final n in names)
        if (probeOf(n) == p) n,
    ];
    if (mine.isEmpty) {
      continue;
    }
    final log = await runProbe(root, out, 'loads', mine, probe: p);
    measures.addAll(log.measures);
    problems.addAll(log.problems);
  }
  return GcLog(measures, problems);
}

Future<void> main(List<String> args) async {
  String? option(String name) {
    for (final a in args) {
      if (a == '--$name') {
        return '';
      }
      if (a.startsWith('--$name=')) {
        return a.substring(name.length + 3);
      }
    }
    return null;
  }

  List<String> list(String? v, List<String> all) =>
      v == null || v.isEmpty ? all : v.split(',');

  final why = await unavailable();
  if (why != null) {
    stdout.writeln('wasm-alloc: skipped, $why');
    return;
  }
  final root = findRoot();
  final out = option('out') ?? '$root/.dart_tool/wasm_alloc';
  final sw = Stopwatch()..start();
  final failures = await Future.wait([
    for (final p in probes) compileProbe(root, out, probe: p),
  ]);
  final failed = failures.nonNulls.firstOrNull;
  if (failed != null) {
    stdout
      ..writeln(failed)
      ..writeln('wasm-alloc: the probe did not compile');
    exitCode = 1;
    return;
  }

  final kinds = option('kinds');
  if (kinds != null) {
    final log = await runProbe(
      root,
      out,
      'kinds',
      list(kinds, kindUnits.keys.toList()),
    );
    stdout.write(renderKinds(log.measures, kindReps));
    log.problems.forEach(stdout.writeln);
    exitCode = log.problems.isEmpty ? 0 : 1;
    return;
  }

  final names = list(option('only'), loadNames);
  final log = await _runLoads(root, out, names);
  if (option('tighten') != null) {
    stdout.write(tighten(log.measures));
    return;
  }
  final verdict = Verdict(
    log.measures,
    problems: [
      ...log.problems,
      for (final n in names)
        if (!log.measures.any((m) => m.name == n)) 'no measure of $n',
    ],
  );
  stdout.write(verdict.render());
  if (!verdict.passed) {
    final k = await runProbe(root, out, 'kinds', kindUnits.keys.toList());
    stdout
      ..writeln('\nwhere the bytes go, per sequence:')
      ..write(renderKinds(k.measures, kindReps))
      ..writeln(
        'wasm-alloc: over budget; lib/budgets.dart says how a budget moves',
      );
    exitCode = 1;
    return;
  }
  stdout.writeln(
    'wasm-alloc: ${verdict.rows.length} loads within budget '
    '(${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s)',
  );
}
