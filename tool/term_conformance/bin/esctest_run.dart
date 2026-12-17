// Runs esctest2 against twk_term, a class of tests at a time, each in its own
// host (bin/esctest_host.dart, compiled to --host) so that a hang or a crash
// costs one class, and writes the results:
//
//     dart run tool/term_conformance/bin/esctest_run.dart \
//         --esctest=DIR --host=EXE --out=DIR [--jobs=8] [--timeout=300]
//         [--include=REGEX] [--version=400] [--known=known.tsv]
//         [-- esctest.py arguments, instead of the default
//         --options xtermWinopsEnabled disableWideChars]
//
// `DIR/results.tsv`: class, test, status, reason; one `DIR/<class>.log` each.
import 'dart:async';
import 'dart:io';

import 'package:twk_term_conformance/src/esctest_log.dart';
import 'package:twk_term_conformance/src/esctest_report.dart';

Future<void> main(List<String> args) async {
  String? esctest;
  String? host;
  String? out;
  String? knownFile;
  var jobs = 8;
  var timeout = 300;
  var include = '.*';
  var version = 400;
  final extra = <String>[];
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--') {
      extra.addAll(args.skip(i + 1));
      break;
    } else if (a.startsWith('--esctest=')) {
      esctest = a.substring(10);
    } else if (a.startsWith('--host=')) {
      host = a.substring(7);
    } else if (a.startsWith('--out=')) {
      out = a.substring(6);
    } else if (a.startsWith('--known=')) {
      knownFile = a.substring(8);
    } else if (a.startsWith('--jobs=')) {
      jobs = int.parse(a.substring(7));
    } else if (a.startsWith('--timeout=')) {
      timeout = int.parse(a.substring(10));
    } else if (a.startsWith('--include=')) {
      include = a.substring(10);
    } else if (a.startsWith('--version=')) {
      version = int.parse(a.substring(10));
    } else {
      stderr.writeln('unknown argument $a');
      exit(64);
    }
  }
  if (esctest == null || host == null || out == null) {
    stderr.writeln('--esctest, --host and --out are required');
    exit(64);
  }
  final dir = Directory(out)..createSync(recursive: true);
  final classRe = RegExp(r'^class (\w+)\(', multiLine: true);
  final classes = <String>[
    for (final f in Directory('$esctest/tests').listSync().whereType<File>())
      if (f.path.endsWith('.py') && !f.path.endsWith('__init__.py'))
        for (final m in classRe.allMatches(f.readAsStringSync())) m.group(1)!,
  ]..sort();
  final re = RegExp(include);
  final todo = classes.where(re.hasMatch).toList();
  stdout.writeln('${todo.length} classes, $jobs at a time');
  final results = <EsctestResult>[];
  var next = 0;
  Future<void> worker() async {
    while (next < todo.length) {
      final c = todo[next++];
      final log = '${dir.path}/$c.log';
      final p = await Process.start(
        host!,
        [
          '--',
          'python3',
          'esctest.py',
          '--expected-terminal=xterm',
          '--xterm-version=$version',
          '--include=^$c\\.',
          '--logfile=$log',
          '--no-print-logs',
          ...(extra.isEmpty
              ? const ['--options', 'xtermWinopsEnabled', 'disableWideChars']
              : extra),
        ],
        workingDirectory: esctest,
      );
      unawaited(p.stdout.drain<void>());
      unawaited(p.stderr.drain<void>());
      var timedOut = false;
      final timer = Timer(Duration(seconds: timeout), () {
        timedOut = true;
        p.kill();
      });
      await p.exitCode;
      timer.cancel();
      final f = File(log);
      final rs = f.existsSync()
          ? parseEsctestLog(f.readAsStringSync())
          : <EsctestResult>[];
      results.addAll(rs);
      stdout.writeln(
        '$c: ${rs.length} tests, '
        '${rs.where((r) => r.status == EsctestStatus.pass).length} pass'
        '${timedOut ? ' (TIMED OUT)' : ''}',
      );
    }
  }

  await Future.wait([for (var i = 0; i < jobs; i++) worker()]);
  results.sort((a, b) => a.test.compareTo(b.test));
  final sb = StringBuffer();
  for (final r in results) {
    sb.writeln(
      '${r.cls}\t${r.test}\t${r.status.name}\t'
      '${r.reason.replaceAll('\t', ' ')}',
    );
  }
  File('${dir.path}/results.tsv').writeAsStringSync(sb.toString());
  final n = <EsctestStatus, int>{};
  for (final r in results) {
    n[r.status] = (n[r.status] ?? 0) + 1;
  }
  stdout.writeln('${results.length} tests: $n');
  if (knownFile != null) {
    final known = parseKnown(File(knownFile).readAsStringSync());
    File('${dir.path}/report.md').writeAsStringSync(
      reportMarkdown(results, known),
    );
    final v = Verdict(results, known);
    for (final f in v.unknownFailures) {
      stderr.writeln('FAIL not in known.tsv: $f');
    }
    for (final t in v.nowPassing) {
      stderr.writeln('FAIL passes now, take it out of known.tsv: $t');
    }
    for (final t in v.lost) {
      stderr.writeln('FAIL began and did not end: $t');
    }
    if (include == '.*') {
      for (final t in v.notRun) {
        stderr.writeln('FAIL in known.tsv, not run: $t');
      }
    }
    if (!v.ok && include == '.*') {
      exit(1);
    }
  }
}
