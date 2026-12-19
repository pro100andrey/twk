import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term_conformance/src/census.dart';
import 'package:twk_term_conformance/src/census_programs.dart';
import 'package:twk_term_conformance/src/census_report.dart';

void main() {
  final root = Directory('corpus');
  final doc = File('../../doc/internals/terminal/census.md');

  test('every kept recording replays to the counts census.json has', () {
    expect(checkCorpus(root), isEmpty);
  });

  test('the report is the one written from the corpus', () {
    expect(
      doc.readAsStringSync(),
      renderReport(loadCorpus(root)),
      reason: 'dart run tool/term_conformance/bin/census.dart --report',
    );
  });

  test('every decision is for something the corpus has', () {
    final corpus = loadCorpus(root);
    final keys = {
      for (final programs in corpus.values)
        for (final e in programs.values)
          if (e['counts'] case final Map<String, Object?> c) ...c.keys,
    };
    expect(decisions.keys.toSet().difference(keys), isEmpty);
  });

  test('a program that is recorded has its script', () {
    final names = programs(root.path).map((p) => p.name).toSet();
    for (final programs in loadCorpus(root).values) {
      expect(names, containsAll(programs.keys));
    }
  });

  test('unknown sequences are counted by the emulator hook', () {
    expect(
      countUnknown('\x1b[?9999h\x1b[?9999h\x1b_Gx\x1b\\'.codeUnits),
      {'CSI ? 9999 h': 2, 'APC G': 1},
    );
  });
}
