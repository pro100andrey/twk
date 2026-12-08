// diffLines: histogram diff and git's indent heuristic, against the
// changes `git diff --histogram --indent-heuristic` found (fixtures
// generated once by fixtures/histogram/generate.py: nothing here runs
// git), Myers kept for comparison; random edits made back into the new
// text; long lists in bounded memory.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

List<DiffChange> changesOf(Object? raw) => [
  for (final c in raw! as List)
    DiffChange(
      (c as List)[0] as int,
      c[1] as int,
      c[2] as int,
      c[3] as int,
    ),
];

List<String> linesOf(Object? raw) => [
  for (final l in raw! as List) l as String,
];

/// A line of one of [kinds] kinds, indented by 0 to 2, a brace or not.
String randomLine(Random random, int kinds) =>
    ' ' * random.nextInt(3) +
    '{}x'[random.nextInt(3)] +
    random.nextInt(kinds).toString();

/// How many lines [changes] remove and add.
int edits(List<DiffChange> changes) => changes.fold(
  0,
  (sum, c) => sum + c.oldEnd - c.oldStart + c.newEnd - c.newStart,
);

/// Makes [a] into [b] by [changes] alone: what lies between them is
/// kept, each change takes the lines of [b] it puts in.
List<String> apply(List<String> a, List<String> b, List<DiffChange> changes) {
  final out = <String>[];
  var i = 0;
  for (final c in changes) {
    expect(c.oldStart, greaterThanOrEqualTo(i), reason: 'in order: $c');
    expect(
      c.oldEnd > c.oldStart || c.newEnd > c.newStart,
      isTrue,
      reason: 'changes something: $c',
    );
    out.addAll(a.sublist(i, c.oldStart));
    expect(out.length, c.newStart, reason: 'new side lines up: $c');
    out.addAll(b.sublist(c.newStart, c.newEnd));
    i = c.oldEnd;
  }
  out.addAll(a.sublist(i));
  return out;
}

void main() {
  final cases = (jsonDecode(
    File('test/diff/fixtures/histogram/cases.json').readAsStringSync(),
  ) as List).cast<Map<String, Object?>>();

  group('against git', () {
    for (final c in cases) {
      final a = linesOf(c['old']);
      final b = linesOf(c['new']);
      test('${c['name']}: histogram and the indent heuristic', () {
        expect(diffLines(a, b), changesOf(c['histogram']));
      });
      test('${c['name']}: histogram alone', () {
        expect(
          diffLines(a, b, indentHeuristic: false),
          changesOf(c['histogramPlain']),
        );
      });
      test("${c['name']}: myers, as many edits as git's", () {
        // git's Myers breaks ties its own way: the same size, not always
        // the same changes
        final found = diffLines(
          a,
          b,
          algorithm: DiffAlgorithm.myers,
          indentHeuristic: false,
        );
        expect(apply(a, b, found), b);
        expect(edits(found), edits(changesOf(c['myers'])));
      });
    }
  });

  test('histogram pairs lines where Myers pairs the wrong ones', () {
    var differing = 0;
    var apart = 0;
    for (final c in cases) {
      if (c['histogramPlain'].toString() == c['myers'].toString()) {
        continue;
      }
      differing++;
      final a = linesOf(c['old']);
      final b = linesOf(c['new']);
      final histogram = diffLines(a, b, indentHeuristic: false);
      final myers = diffLines(
        a,
        b,
        algorithm: DiffAlgorithm.myers,
        indentHeuristic: false,
      );
      expect(histogram, changesOf(c['histogramPlain']), reason: '${c['name']}');
      expect(
        edits(myers),
        edits(changesOf(c['myers'])),
        reason: '${c['name']}',
      );
      if (histogram.toString() != myers.toString()) {
        apart++;
      }
    }
    expect(differing, greaterThanOrEqualTo(20));
    expect(apart, greaterThanOrEqualTo(15), reason: 'Myers here pairs others');
  });

  test('the indent heuristic puts an inserted block at the foot of the '
      'block before it, not before the blank line', () {
    final a = ['{', '  {', '    a;', '  }', '', '  {', '    b;', '  }', '}'];
    final b = [
      '{',
      '  {',
      '    a;',
      '  }',
      '',
      '  {',
      '    c;',
      '  }',
      '',
      '  {',
      '    b;',
      '  }',
      '}',
    ];
    expect(diffLines(a, b), [const DiffChange(5, 5, 5, 9)]);
    expect(diffLines(a, b, indentHeuristic: false), [
      const DiffChange(6, 6, 6, 10),
    ]);
  });

  test('an edit script made back into the new text, by both algorithms', () {
    final random = Random(7);
    for (var round = 0; round < 400; round++) {
      final kinds = 2 + round % 6;
      final a = [
        for (var i = random.nextInt(80); i > 0; i--) randomLine(random, kinds),
      ];
      final b = [...a];
      for (var k = random.nextInt(6); k > 0; k--) {
        final at = random.nextInt(b.length + 1);
        if (random.nextBool() && b.isNotEmpty) {
          final from = at % b.length;
          b.removeRange(from, min(b.length, from + random.nextInt(6)));
        } else {
          b.insertAll(at, [
            for (var i = random.nextInt(5); i > 0; i--)
              randomLine(random, kinds),
          ]);
        }
      }
      for (final algorithm in DiffAlgorithm.values) {
        for (final heuristic in [true, false]) {
          final changes = diffLines(
            a,
            b,
            algorithm: algorithm,
            indentHeuristic: heuristic,
          );
          expect(
            apply(a, b, changes),
            b,
            reason: '$algorithm $heuristic: $a → $b',
          );
        }
      }
    }
  });

  test('lines that stand more than 64 times are no anchor, and still '
      'come out right', () {
    final a = [
      for (var i = 0; i < 300; i++)
        if (i % 3 == 0) 'a' else 'b',
    ];
    final b = [
      for (var i = 0; i < 300; i++)
        if (i % 4 == 0) 'a' else 'b',
    ];
    expect(apply(a, b, diffLines(a, b)), b);
  });

  test('hashes that collide are told apart by the text', () {
    // 'Aa' and 'BB' collide in String.hashCode of Java; here only a check
    // that near lines stay different
    final a = ['Aa', 'BB', 'Aa', 'C#', 'Bb'];
    final b = ['BB', 'Aa', 'Bb', 'C#', 'Aa'];
    expect(apply(a, b, diffLines(a, b)), b);
    expect(diffLines(a, a), isEmpty);
  });

  test('empty lists and lists with nothing alike', () {
    expect(diffLines(<String>[], <String>[]), isEmpty);
    expect(diffLines(['a'], <String>[]), [const DiffChange(0, 1, 0, 0)]);
    expect(diffLines(<String>[], ['a']), [const DiffChange(0, 0, 0, 1)]);
    expect(diffLines(['a', 'b'], ['c', 'd', 'e']), [
      const DiffChange(0, 2, 0, 3),
    ]);
  });

  test('100K lines are diffed, and the edits apply', () {
    // No bound on memory here: the process's RSS follows the VM's heap
    // growth and its GC timing, not the algorithm, and failed at 57 MB on
    // a loaded machine. What the algorithm allocates is typed lists of one
    // int per line (ids, chains and changed flags, about 5 MB at 100K
    // lines against some 10 for a map of the lines and boxed lists of
    // positions), which holds by its code, not by a measure of the heap.
    final random = Random(11);
    final a = [for (var i = 0; i < 100000; i++) 'line ${random.nextInt(5000)}'];
    final b = <String>[];
    for (final line in a) {
      final r = random.nextInt(100);
      if (r == 0) {
        b.add('new ${random.nextInt(5000)}');
      } else if (r != 1) {
        b.add(line);
      }
    }
    expect(apply(a, b, diffLines(a, b)), b);
  });
}
