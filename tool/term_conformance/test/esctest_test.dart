import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term_conformance/src/esctest_log.dart';
import 'package:twk_term_conformance/src/esctest_report.dart';

const _log = '''
Run test: ATests.test_a
Passed.

Run test: ATests.test_b
*** TEST ATests.test_b FAILED:
Traceback (most recent call last):
  File "/x/esctest/escutil.py", line 27, in Raise
    raise e
  File "/x/esctest/tests/a.py", line 41, in test_b
    AssertEQ(1, 2)
esctypes.ChecksumException: Checksum failed at the following locations:
At Point(x=3, y=1) expected 'c' (0x63) but got ' ' (0x20)
Actual:
Expected:
  c

Run test: ATests.test_c
Fails as expected: Not supported

Run test: ATests.test_d
Skipped because terminal lacks requisite capability: DECRQM

Run test: ATests.test_e
''';

void main() {
  test('esctest2 log: pass, fail with its reason, known bug, skip, lost', () {
    final r = parseEsctestLog(_log);
    expect(r.map((e) => e.test), [
      'ATests.test_a',
      'ATests.test_b',
      'ATests.test_c',
      'ATests.test_d',
      'ATests.test_e',
    ]);
    expect(r.map((e) => e.status), [
      EsctestStatus.pass,
      EsctestStatus.fail,
      EsctestStatus.skip,
      EsctestStatus.skip,
      EsctestStatus.lost,
    ]);
    expect(
      r[1].reason,
      'esctypes.ChecksumException: Checksum failed at the following '
      "locations: / At Point(x=3, y=1) expected 'c' (0x63) but got ' ' "
      '(0x20) [a.py:41]',
    );
    expect(r[0].cls, 'ATests');
  });

  test('known.tsv: well formed, each category named, each bug a task', () {
    final text = File('esctest/known.tsv').readAsStringSync();
    final known = parseKnown(text);
    expect(known, isNotEmpty);
    final ok = RegExp(
      r'^(unsupported|intended|xterm)-[\w-]+$|^bug:term-bug-[\w-]+$',
    );
    for (final k in known.values) {
      expect(k.category, matches(ok), reason: k.test);
      expect(k.note, isNotEmpty, reason: k.test);
      expect(k.test, matches(RegExp(r'^\w+\.test_\w+$')));
    }
  });

  test('a run is held to known.tsv', () {
    final known = parseKnown(
      'A.test_x\tunsupported-foo\tfoo\nA.test_y\tunsupported-foo\tfoo\n',
    );
    EsctestResult r(String t, EsctestStatus s) => EsctestResult(t, s, '');
    final v = Verdict([
      r('A.test_x', EsctestStatus.fail),
      r('A.test_z', EsctestStatus.fail),
      r('A.test_w', EsctestStatus.lost),
    ], known);
    expect(v.unknownFailures, ['A.test_z: ']);
    expect(v.lost, ['A.test_w']);
    expect(v.notRun, ['A.test_y']);
    expect(v.ok, isFalse);
    final good = Verdict([
      r('A.test_x', EsctestStatus.fail),
      r('A.test_y', EsctestStatus.fail),
    ], known);
    expect(good.ok, isTrue);
    final passing = Verdict([
      r('A.test_x', EsctestStatus.pass),
      r('A.test_y', EsctestStatus.fail),
    ], known);
    expect(passing.nowPassing, ['A.test_x']);
  });
}
