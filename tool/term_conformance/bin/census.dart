// Runs programs in twk_term's pty with the emulator's `onUnsupported` hook and
// records what they write and the unknown sequences they send:
//
//     dart run tool/term_conformance/bin/census.dart --record [--label=local]
//         [--only=nvim,fzf]       writes corpus/<label>/ (bytes, census.json)
//     dart run tool/term_conformance/bin/census.dart --report
//         writes doc/internals/terminal/census.md from every corpus/*/census.json
//     dart run tool/term_conformance/bin/census.dart --check
//         replays the kept bytes: their counts must be census.json's
import 'dart:convert';
import 'dart:io';

import 'package:twk_term_conformance/src/census.dart';
import 'package:twk_term_conformance/src/census_programs.dart';
import 'package:twk_term_conformance/src/census_report.dart';

/// Largest recording kept as a fixture.
const int _maxKept = 64 * 1024;

Future<void> main(List<String> args) async {
  final root = Directory.fromUri(Platform.script.resolve('../corpus'));
  var label = 'local';
  Set<String>? only;
  var mode = '';
  for (final a in args) {
    if (a.startsWith('--label=')) {
      label = a.substring(8);
    } else if (a.startsWith('--only=')) {
      only = a.substring(7).split(',').toSet();
    } else if (a == '--record' || a == '--report' || a == '--check') {
      mode = a;
    } else {
      stderr.writeln('unknown argument $a');
      exit(64);
    }
  }
  switch (mode) {
    case '--record':
      await _record(root, label, only);
    case '--report':
      File.fromUri(
        Platform.script.resolve('../../../doc/internals/terminal/census.md'),
      ).writeAsStringSync(renderReport(loadCorpus(root)));
      stdout.writeln('wrote doc/internals/terminal/census.md');
    case '--check':
      final bad = checkCorpus(root)..forEach(stderr.writeln);
      exit(bad.isEmpty ? 0 : 1);
    default:
      stderr.writeln('usage: census.dart --record|--report|--check');
      exit(64);
  }
  exit(0);
}

Future<void> _record(Directory root, String label, Set<String>? only) async {
  final dir = Directory('${root.path}/$label')..createSync(recursive: true);
  final scratch = Directory.systemTemp.createTempSync('twk-census-');
  final out = <String, Object?>{};
  try {
    for (final p in programs(root.path)) {
      if (only != null && !only.contains(p.name)) {
        continue;
      }
      final probe = Process.runSync('sh', ['-c', 'command -v ${p.executable}']);
      if (probe.exitCode != 0) {
        stdout.writeln('${p.name}: ${p.executable} not on the PATH');
        out[p.name] = {'missing': p.executable};
        continue;
      }
      stdout.writeln('${p.name}: running');
      final rec = await record(p, scratchRoot: scratch);
      final bytes = rec.bytes.takeBytes();
      final kept =
          p.keepBytes && rec.failure == null && bytes.length <= _maxKept;
      final bin = File('${dir.path}/${p.name}.bin');
      if (kept) {
        bin.writeAsBytesSync(bytes);
      } else if (bin.existsSync()) {
        bin.deleteSync();
      }
      final keys = rec.counts.keys.toList()..sort();
      out[p.name] = {
        'command': [p.executable, ...p.arguments.map(_relative)],
        'version': rec.version,
        'note': p.note,
        'size': '${p.width}x${p.height}',
        'bytes': bytes.length,
        'kept': kept,
        'exitCode': rec.exitCode,
        'failure': rec.failure,
        'steps': '${rec.stepsDone}/${p.steps.length}',
        'queries': countQueries(bytes, rec.replies.takeBytes()),
        'counts': {for (final k in keys) k: rec.counts[k]},
        'examples': {for (final k in keys) k: rec.examples[k]},
      };
      stdout.writeln(
        '  ${bytes.length} bytes, ${rec.counts.length} kinds, '
        'exit ${rec.exitCode}, steps ${rec.stepsDone}/${p.steps.length}'
        '${rec.failure == null ? '' : ', FAILED: ${rec.failure}'}',
      );
      if (rec.failure != null) {
        stdout.writeln(
          rec.screen.split('\n').map((l) => '  | $l').join('\n'),
        );
      }
    }
  } finally {
    scratch.deleteSync(recursive: true);
  }
  final file = File('${dir.path}/census.json');
  // a partial run (--only) keeps the other programs' entries
  var old = <String, Object?>{};
  if (only != null && file.existsSync()) {
    old = (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>();
  }
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent(' ').convert({...old, ...out})}\n',
  );
}

String _relative(String a) =>
    a.contains('/corpus/') ? a.split('/corpus/').last : a;
