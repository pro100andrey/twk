/// The document written from the feature table, and the checks the table is
/// held to.
library;

import 'dart:convert';
import 'dart:io';

import 'features.dart';

/// The text between these two lines of emulation.md is [renderFeatureTables].
const tablesBegin = '<!-- features:begin -->';

/// See [tablesBegin].
const tablesEnd = '<!-- features:end -->';

/// The text between these two lines of emulation.md is [renderNotSpoken].
const notSpokenBegin = '<!-- not-spoken:begin -->';

/// See [notSpokenBegin].
const notSpokenEnd = '<!-- not-spoken:end -->';

String _cell(String s) => s.replaceAll('|', r'\|');

String _testCell(Feature f) {
  if (f.tests.isEmpty) {
    return '';
  }
  final files = <String, int>{};
  for (final t in f.tests) {
    final file = t.split(' :: ').first.replaceAll('.dart', '');
    files[file] = (files[file] ?? 0) + 1;
  }
  return files.entries
      .map((e) => '`${e.key}`${e.value > 1 ? ' x${e.value}' : ''}')
      .join(', ');
}

String _noteWithEvidence(Feature f) {
  final e = f.evidence.isEmpty ? '' : '(${f.evidence.join(', ')})';
  return [f.note, e].where((s) => s.isNotEmpty).join(' ');
}

String _code(String s) => s.contains('`') ? '`` $s ``' : '`$s`';

/// The tables of every group, as Markdown, between the markers.
String renderFeatureTables(List<Feature> rows) {
  final b = StringBuffer();
  final byStatus = <FeatureStatus, int>{};
  for (final f in rows) {
    byStatus[f.status] = (byStatus[f.status] ?? 0) + 1;
  }
  final counts = [
    for (final s in FeatureStatus.values) '${byStatus[s] ?? 0} ${s.label}',
  ];
  b
    ..writeln('${rows.length} rows: ${counts.join(', ')}.')
    ..writeln();
  for (final g in featureGroups) {
    final group = rows.where((f) => f.group == g).toList();
    if (group.isEmpty) {
      continue;
    }
    b
      ..writeln('### $g')
      ..writeln()
      ..writeln('| sequence | name | status | tests | note |')
      ..writeln('| --- | --- | --- | --- | --- |');
    for (final f in group) {
      b.writeln(
        '| ${_cell(_code(f.seq))} | ${_cell(f.name)} | ${f.status.label} '
        '| ${_testCell(f)} | ${_cell(_noteWithEvidence(f))} |',
      );
    }
    b.writeln();
  }
  return b.toString().trimRight();
}

/// What is not spoken, as a list: the rows of that status.
String renderNotSpoken(List<Feature> rows) {
  final b = StringBuffer(
    'Not spoken (an unknown sequence is dropped and counted by '
    '`onUnsupported`; the evidence is the conformance report that found '
    'it):\n\n',
  );
  for (final f in rows) {
    if (f.status == FeatureStatus.notSpoken) {
      final note = _noteWithEvidence(f);
      final sep = f.note.isEmpty ? ' ' : ': ';
      b.writeln('- ${f.name}${note.isEmpty ? '' : '$sep$note'}');
    }
  }
  return b.toString().trimRight();
}

/// [doc] with the text between its markers replaced by the tables and the
/// paragraph of what is not spoken; null where a marker is missing.
String? spliceDocument(String doc, List<Feature> rows) {
  String? put(String? text, String begin, String end, String body) {
    if (text == null) {
      return null;
    }
    final a = text.indexOf(begin);
    final b = text.indexOf(end);
    if (a < 0 || b < a) {
      return null;
    }
    final head = text.substring(0, a + begin.length);
    return '$head\n$body\n${text.substring(b)}';
  }

  return put(
    put(doc, tablesBegin, tablesEnd, renderFeatureTables(rows)),
    notSpokenBegin,
    notSpokenEnd,
    renderNotSpoken(rows),
  );
}

/// How a test of the package's suite came out.
enum TestOutcome {
  /// It ran and passed.
  passed,

  /// It was skipped, or it failed or errored.
  notPassed,
}

/// The tests of the suite by `file :: full name`, from the lines of
/// `dart test --reporter json`.
Map<String, TestOutcome> parseTestRun(Iterable<String> jsonLines) {
  final suites = <int, String>{};
  final names = <int, String>{};
  final out = <String, TestOutcome>{};
  for (final line in jsonLines) {
    if (!line.startsWith('{')) {
      continue;
    }
    final o = jsonDecode(line) as Map<String, Object?>;
    switch (o['type']) {
      case 'suite':
        final s = o['suite']! as Map<String, Object?>;
        suites[s['id']! as int] = (s['path']! as String).replaceFirst(
          RegExp('^test/'),
          '',
        );
      case 'testStart':
        final t = o['test']! as Map<String, Object?>;
        final name = t['name']! as String;
        if (!name.startsWith('loading ')) {
          names[t['id']! as int] = '${suites[t['suiteID']]} :: $name';
        }
      case 'testDone':
        final name = names[o['testID']];
        if (name != null && o['hidden'] != true) {
          final ok = o['result'] == 'success' && o['skipped'] != true;
          out[name] = ok ? TestOutcome.passed : TestOutcome.notPassed;
        }
    }
  }
  return out;
}

/// Runs the package's suite (the tests not tagged `process`) and lists what
/// ran. Throws where the run did not start.
Future<Map<String, TestOutcome>> runPackageTests(String packageDir) async {
  final p = await Process.run(
    'dart',
    ['test', '-x', 'process', '--reporter', 'json'],
    workingDirectory: packageDir,
    stdoutEncoding: utf8,
  );
  final lines = (p.stdout as String).split('\n');
  final run = parseTestRun(lines);
  if (run.isEmpty) {
    throw StateError('no test ran in $packageDir:\n${p.stderr}\n$lines');
  }
  return run;
}

/// What the evidence entries of rows are checked against.
final class Evidence {
  /// The categories of `esctest/known.tsv`, the sequence keys of the census
  /// and the names of the documents.
  const Evidence({
    required this.esctest,
    required this.census,
    required this.docs,
  });

  /// The `esctest:` categories.
  final Set<String> esctest;

  /// The `census:` keys.
  final Set<String> census;

  /// The `doc:` names (a file of `doc/internals/terminal/` without `.md`).
  final Set<String> docs;
}

/// What is wrong with [rows], given the tests that [run].
List<String> checkFeatures(
  List<Feature> rows,
  Map<String, TestOutcome> run,
  Evidence evidence,
) {
  final bad = <String>[];
  final seen = <String>{};
  for (final f in rows) {
    final who = '${f.group} ${f.seq} (${f.name})';
    if (!featureGroups.contains(f.group)) {
      bad.add('$who: no such group ${f.group}');
    }
    if (!seen.add('${f.group}|${f.seq}|${f.name}')) {
      bad.add('$who: listed twice');
    }
    final needsTest =
        f.status == FeatureStatus.supported ||
        f.status == FeatureStatus.refused;
    if (needsTest && f.tests.isEmpty) {
      bad.add('$who: ${f.status.label}, and no test named');
    }
    for (final t in f.tests) {
      switch (run[t]) {
        case null:
          bad.add('$who: no such test "$t"');
        case TestOutcome.notPassed:
          bad.add('$who: the test "$t" did not pass');
        case TestOutcome.passed:
      }
    }
    if (f.status == FeatureStatus.notSpoken &&
        f.evidence.isEmpty &&
        f.note.isEmpty) {
      bad.add('$who: not spoken, and neither a note nor evidence');
    }
    for (final e in f.evidence) {
      final i = e.indexOf(': ');
      final kind = i < 0 ? '' : e.substring(0, i);
      final key = i < 0 ? e : e.substring(i + 2);
      final ok = switch (kind) {
        'esctest' => evidence.esctest.contains(key),
        'census' => evidence.census.contains(key),
        'doc' => evidence.docs.contains(key),
        _ => false,
      };
      if (!ok) {
        bad.add('$who: no such evidence "$e"');
      }
    }
  }
  return bad;
}

/// The evidence the repository has, read from [root] (the repository's).
Evidence loadEvidence(String root) {
  final esctest = <String>{};
  for (final l in File(
    '$root/tool/term_conformance/esctest/known.tsv',
  ).readAsLinesSync()) {
    final cols = l.split('\t');
    if (!l.startsWith('#') && cols.length > 1) {
      esctest.add(cols[1]);
    }
  }
  final census = <String>{};
  for (final f in Directory('$root/tool/term_conformance/corpus').listSync(
    recursive: true,
  )) {
    if (f is File && f.path.endsWith('census.json')) {
      final j = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
      for (final p in j.values) {
        if (p is Map<String, Object?> && p['counts'] is Map<String, Object?>) {
          census.addAll((p['counts']! as Map<String, Object?>).keys);
        }
      }
    }
  }
  final docs = {
    for (final f in Directory('$root/doc/internals/terminal').listSync())
      if (f is File && f.path.endsWith('.md'))
        f.uri.pathSegments.last.replaceAll('.md', ''),
  };
  return Evidence(esctest: esctest, census: census, docs: docs);
}
