// The JSON lines of a test run are long, and the rows are built to be broken.
// ignore_for_file: lines_longer_than_80_chars, prefer_const_constructors
// ignore_for_file: avoid_escaping_inner_quotes
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term_conformance/src/features.dart';
import 'package:twk_term_conformance/src/features_render.dart';
import 'package:twk_term_conformance/src/features_table.dart';

void main() {
  final doc = File('../../packages/twk_term/doc/emulation.md');
  final evidence = loadEvidence('../..');
  // a run in which every test the table names passed
  final run = {
    for (final f in features)
      for (final t in f.tests) t: TestOutcome.passed,
  };

  test('emulation.md is the one written from the table', () {
    expect(
      doc.readAsStringSync(),
      spliceDocument(doc.readAsStringSync(), features),
      reason: 'dart run tool/term_conformance/bin/features.dart --write',
    );
  });

  test('the table holds as its own rules say, given a run of its tests', () {
    expect(checkFeatures(features, run, evidence), isEmpty);
  });

  test('every test file a row names is in the package', () {
    for (final f in features) {
      for (final t in f.tests) {
        final file = t.split(' :: ').first;
        expect(
          File('../../packages/twk_term/test/$file').existsSync(),
          isTrue,
          reason: '${f.name}: $t',
        );
      }
    }
  });

  group('the check fails', () {
    const row = Feature(
      'CSI',
      'CSI Ps @',
      'ICH',
      FeatureStatus.supported,
      tests: ['emulator_test.dart :: editing ICH'],
    );
    final ok = {'emulator_test.dart :: editing ICH': TestOutcome.passed};

    test('on a row naming a test the suite has not', () {
      final bad = checkFeatures([row], {}, evidence);
      expect(bad.single, contains('no such test'));
    });

    test('on a test that did not pass', () {
      final bad = checkFeatures(
        [row],
        {
          'emulator_test.dart :: editing ICH': TestOutcome.notPassed,
        },
        evidence,
      );
      expect(bad.single, contains('did not pass'));
    });

    test('on a supported or refused row without a test', () {
      for (final status in [FeatureStatus.supported, FeatureStatus.refused]) {
        final bad = checkFeatures(
          [Feature('CSI', 'CSI Ps @', 'ICH', status)],
          ok,
          evidence,
        );
        expect(bad.single, contains('no test named'));
      }
    });

    test('on a row not spoken that says nothing, or evidence that is none', () {
      expect(
        checkFeatures(
          [Feature('CSI', 'x', 'X', FeatureStatus.notSpoken)],
          ok,
          evidence,
        ).single,
        contains('neither a note nor evidence'),
      );
      expect(
        checkFeatures(
          [
            Feature(
              'CSI',
              'x',
              'X',
              FeatureStatus.notSpoken,
              evidence: ['esctest: unsupported-nothing'],
            ),
          ],
          ok,
          evidence,
        ).single,
        contains('no such evidence'),
      );
    });

    test('on a row twice and on a group that is not one', () {
      final bad = checkFeatures(
        [row, row, Feature('Nowhere', 'a', 'A', FeatureStatus.ignored)],
        ok,
        evidence,
      );
      expect(bad, hasLength(2));
    });

    test('on an emulation.md that is stale', () {
      final text = doc.readAsStringSync();
      final stale = text.replaceFirst('| ICH |', '| ICX |');
      expect(stale, isNot(text));
      expect(spliceDocument(stale, features), isNot(stale));
      expect(spliceDocument('no markers', features), isNull);
    });
  });

  test('the JSON reporter\'s lines are read into tests by file and name', () {
    final run = parseTestRun([
      '{"suite":{"id":0,"platform":"vm","path":"test/a_test.dart"},"type":"suite"}',
      '{"test":{"id":1,"name":"loading test/a_test.dart","suiteID":0},"type":"testStart"}',
      '{"testID":1,"result":"success","skipped":false,"hidden":true,"type":"testDone"}',
      '{"test":{"id":2,"name":"g one","suiteID":0},"type":"testStart"}',
      '{"testID":2,"result":"success","skipped":false,"hidden":false,"type":"testDone"}',
      '{"test":{"id":3,"name":"g two","suiteID":0},"type":"testStart"}',
      '{"testID":3,"result":"failure","skipped":false,"hidden":false,"type":"testDone"}',
      '{"test":{"id":4,"name":"g three","suiteID":0},"type":"testStart"}',
      '{"testID":4,"result":"success","skipped":true,"hidden":false,"type":"testDone"}',
    ]);
    expect(run, {
      'a_test.dart :: g one': TestOutcome.passed,
      'a_test.dart :: g two': TestOutcome.notPassed,
      'a_test.dart :: g three': TestOutcome.notPassed,
    });
  });
}
