/// What esctest2's results are held to: the failures twk_term is known to
/// have, each with its category, and the report of a run.
library;

import 'esctest_log.dart';

/// Why a test fails and what is to be done about it.
final class Known {
  /// A known failure of [test] in [category] with a [note].
  const Known(this.test, this.category, this.note);

  /// "Class.test_name".
  final String test;

  /// `unsupported-*` (a feature emulation.md says is not spoken), `intended-*`
  /// (a difference that is wanted), `xterm-*` (xterm's own, not twk_term's),
  /// or `bug:<tm alias>` (a twk_term bug, its task).
  final String category;

  /// What is different, in a line.
  final String note;

  /// Whether this is a bug of twk_term.
  bool get isBug => category.startsWith('bug:');
}

/// Reads `known.tsv`: test, category, note per line.
Map<String, Known> parseKnown(String text) {
  final out = <String, Known>{};
  for (final line in text.split('\n')) {
    if (line.trim().isEmpty || line.startsWith('#')) {
      continue;
    }
    final p = line.split('\t');
    if (p.length < 2) {
      throw FormatException('known.tsv: not test, category, note: $line');
    }
    if (out.containsKey(p[0])) {
      throw FormatException('known.tsv: ${p[0]} twice');
    }
    out[p[0]] = Known(p[0], p[1], p.length > 2 ? p[2] : '');
  }
  return out;
}

/// What a run came to against the known failures.
final class Verdict {
  /// A verdict over [results] and [known].
  Verdict(List<EsctestResult> results, Map<String, Known> known)
    : results = results {
    final seen = <String>{};
    for (final r in results) {
      seen.add(r.test);
      final k = known[r.test];
      if (r.status == EsctestStatus.fail && k == null) {
        unknownFailures.add('${r.test}: ${r.reason}');
      } else if (r.status == EsctestStatus.pass && k != null) {
        nowPassing.add(r.test);
      } else if (r.status == EsctestStatus.lost) {
        lost.add(r.test);
      }
    }
    for (final t in known.keys) {
      if (!seen.contains(t)) {
        notRun.add(t);
      }
    }
  }

  /// The results.
  final List<EsctestResult> results;

  /// Failures that are in no category.
  final unknownFailures = <String>[];

  /// Known failures that pass now: take them out of known.tsv.
  final nowPassing = <String>[];

  /// Known failures that were not run.
  final notRun = <String>[];

  /// Tests that began and did not end (timeout, crash).
  final lost = <String>[];

  /// Whether the run is what known.tsv says.
  bool get ok =>
      unknownFailures.isEmpty &&
      nowPassing.isEmpty &&
      notRun.isEmpty &&
      lost.isEmpty;
}

/// The markdown tables of a run: per class pass, fail and skip, and the
/// failures by category.
String reportMarkdown(List<EsctestResult> results, Map<String, Known> known) {
  final byClass = <String, List<EsctestResult>>{};
  for (final r in results) {
    byClass.putIfAbsent(r.cls, () => []).add(r);
  }
  int count(List<EsctestResult> l, EsctestStatus s) =>
      l.where((r) => r.status == s).length;
  final b = StringBuffer()
    ..writeln('| class | tests | pass | fail | skip | failures by category |')
    ..writeln('|---|--:|--:|--:|--:|---|');
  final classes = byClass.keys.toList()..sort();
  for (final c in classes) {
    final l = byClass[c]!;
    final cats = <String, int>{};
    for (final r in l) {
      if (r.status == EsctestStatus.fail) {
        final k = known[r.test]?.category ?? 'UNKNOWN';
        cats[k] = (cats[k] ?? 0) + 1;
      }
    }
    final catText =
        (cats.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))
            .map((e) => '${e.key} ${e.value}')
            .join(', ');
    b.writeln(
      '| $c | ${l.length} | ${count(l, EsctestStatus.pass)} | '
      '${count(l, EsctestStatus.fail)} | ${count(l, EsctestStatus.skip)} | '
      '$catText |',
    );
  }
  b
    ..writeln(
      '| **all** | ${results.length} | '
      '${count(results, EsctestStatus.pass)} | '
      '${count(results, EsctestStatus.fail)} | '
      '${count(results, EsctestStatus.skip)} | |',
    )
    ..writeln();
  final cats = <String, int>{};
  final notes = <String, String>{};
  for (final r in results) {
    if (r.status == EsctestStatus.fail) {
      final k = known[r.test];
      final c = k?.category ?? 'UNKNOWN';
      cats[c] = (cats[c] ?? 0) + 1;
      notes.putIfAbsent(c, () => k?.note ?? '');
    }
  }
  b
    ..writeln('| category | failures | what |')
    ..writeln('|---|--:|---|');
  for (final e
      in (cats.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) {
    b.writeln('| ${e.key} | ${e.value} | ${notes[e.key]} |');
  }
  return b.toString();
}
