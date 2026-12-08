// DiffDocument.between: the rows of the changes between two SourceDocuments
// against those of Diff.between over the same texts, the histogram over a
// source against the one over strings, and the gaps expanded.
import 'dart:convert';
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_rich/src/diff/diff_index.dart';
import 'package:twk_rich/src/diff/histogram.dart';
import 'package:twk_rich/twk_rich.dart';

import 'diff_index_test.dart' show describe, naiveRows;

/// A random text: [lines] lines of a few kinds, some repeated, some with
/// characters outside ASCII, and a line break of either kind.
String randomText(Random random, int lines, {bool crlf = false}) {
  const pool = [
    '',
    '}',
    '  }',
    'int a = 1;',
    '  return a;',
    'void f() {',
    'x',
    'é = 2',
    '    // note',
  ];
  final out = StringBuffer();
  for (var i = 0; i < lines; i++) {
    final line = random.nextInt(3) == 0
        ? pool[random.nextInt(pool.length)]
        : 'line ${random.nextInt(lines * 2)}';
    out.write(line);
    if (i < lines - 1 || random.nextBool()) {
      out.write(crlf ? '\r\n' : '\n');
    }
  }
  return out.toString();
}

/// [text] with some of its lines removed, replaced and inserted.
String mutate(Random random, String text) {
  final lines = text.split('\n');
  final out = <String>[];
  for (final line in lines) {
    switch (random.nextInt(12)) {
      case 0:
        break;
      case 1:
        out.add('changed ${random.nextInt(9)}');
      case 2:
        out
          ..add(line)
          ..add('inserted ${random.nextInt(9)}');
      default:
        out.add(line);
    }
  }
  return out.join('\n');
}

List<String> naiveBetween(Diff diff, DiffLayout layout) {
  final rows = naiveRows(diff, layout);
  final file = diff.files.single;
  var end = 0;
  for (final hunk in file.hunks) {
    end = hunk.oldCount > 0 ? hunk.oldStart + hunk.oldCount - 1 : hunk.oldStart;
  }
  final tail = file.oldLines!.length - end;
  return [...rows, if (tail > 0) 'gap 0 -1 $tail'];
}

void main() {
  test('the rows are those of Diff.between, in both layouts, for random '
      'texts', () {
    final random = Random(20260608);
    for (var round = 0; round < 300; round++) {
      final crlf = random.nextInt(4) == 0;
      final before = randomText(random, random.nextInt(60), crlf: crlf);
      final after = random.nextInt(10) == 0
          ? randomText(random, random.nextInt(30))
          : mutate(random, before);
      final context = random.nextInt(4);
      final doc = DiffDocument.between(
        random.nextBool()
            ? SourceDocument.fromUtf8(utf8.encode(before))
            : SourceDocument.fromString(before),
        SourceDocument.fromUtf8(utf8.encode(after)),
        context: context,
        path: random.nextBool() ? 'a.dart' : null,
      );
      final diff = Diff.between(before, after, context: context, path: 'p');
      for (final layout in DiffLayout.values) {
        var naive = naiveBetween(diff, layout);
        if (doc.pathOf(0) == null) {
          // a diff with no path has no row that names the file
          naive = [
            for (final row in naive)
              if (!row.startsWith('file ')) row,
          ];
        }
        final reason = '$layout context $context\n$before\n---\n$after';
        expect(doc.rowCount(layout), naive.length, reason: reason);
        for (var i = 0; i < naive.length; i++) {
          final got = describe(doc, doc.rowAt(i, layout));
          expect(
            got.replaceAll('file 0 a.dart', 'file 0 p'),
            naive[i],
            reason: reason,
          );
        }
      }
    }
  });

  test('a row is found again from its line and from its key', () {
    final random = Random(3);
    for (var round = 0; round < 100; round++) {
      final before = randomText(random, 40);
      final doc = DiffDocument.between(
        SourceDocument.fromString(before),
        SourceDocument.fromString(mutate(random, before)),
        path: 'a',
      );
      for (final layout in DiffLayout.values) {
        for (var i = 0; i < doc.rowCount(layout); i++) {
          final row = doc.rowAt(i, layout);
          for (final line in [row.line, row.left, row.right]) {
            if (line != null) {
              expect(doc.rowOfLine(line.id, layout), isNotNull);
            }
          }
          expect(
            doc.keyAt(i, layout),
            switch (row.kind) {
              DiffRowKind.file => ('file', row.file),
              DiffRowKind.gap => ('gap', row.file, row.hunk),
              DiffRowKind.line => row.line!.id,
              DiffRowKind.pair => (row.left ?? row.right)!.id,
            },
          );
        }
      }
    }
  });

  test('two files of ASCII are compared without a string for any line', () {
    String file(int changed) {
      final out = StringBuffer();
      for (var i = 0; i < 5000; i++) {
        out.writeln(i % 997 == 3 ? 'changed $changed $i' : 'line $i');
      }
      return out.toString();
    }

    final before = SourceDocument.fromUtf8(utf8.encode(file(0)));
    final after = SourceDocument.fromUtf8(utf8.encode(file(1)));
    final doc = DiffDocument.between(before, after);
    expect(doc.hunkCount, 6);
    expect(before.linesMade, 0);
    expect(after.linesMade, 0);
    // the typed lists hold hunks, not lines
    expect(doc.indexBytes, lessThan(2000));
    final row = doc.rowAt(
      doc.rowCount(DiffLayout.unified) ~/ 2,
      DiffLayout.unified,
    );
    expect(row.line, isNotNull);
  });

  test(
    'the histogram over sources finds the changes it finds over strings',
    () {
      final random = Random(11);
      for (var round = 0; round < 300; round++) {
        final a = randomText(random, random.nextInt(80));
        final b = random.nextInt(8) == 0
            ? randomText(random, random.nextInt(80))
            : mutate(random, a);
        for (final algorithm in DiffAlgorithm.values) {
          final aLines = a.isEmpty ? <String>[] : a.split('\n');
          final bLines = b.isEmpty ? <String>[] : b.split('\n');
          final want = diffLines(aLines, bLines, algorithm: algorithm);
          final got = diffLineLists(
            SourceLines(
              SourceDocument.fromUtf8(utf8.encode(a)),
              aLines.length,
            ),
            SourceLines(
              SourceDocument.fromString(b),
              bLines.length,
            ),
            algorithm: algorithm,
          );
          expect(
            [for (final c in got) (c.oldStart, c.oldEnd, c.newStart, c.newEnd)],
            [
              for (final c in want)
                (c.oldStart, c.oldEnd, c.newStart, c.newEnd),
            ],
            reason: '$algorithm\n$a\n---\n$b',
          );
        }
      }
    },
  );

  group('gaps', () {
    SourceDocument text(String s) => SourceDocument.fromString(s);
    final before = [for (var i = 1; i <= 20; i++) 'l$i'].join('\n');
    final after = before.replaceFirst('l5', 'L5').replaceFirst('l15', 'L15');

    test('expand into the lines of context they leave out', () {
      final doc = DiffDocument.between(text(before), text(after), context: 1);
      expect(doc.canExpandGap, isTrue);
      // the file is unnamed: gap(3), hunk(4), gap(7), hunk(4), tail(4)
      expect(doc.rowCount(DiffLayout.unified), 11);
      final rows = doc.rowCount(DiffLayout.unified);
      expect(doc.rowOfGap(0, 1, DiffLayout.unified), isNotNull);
      expect(doc.rowOfTail(0, DiffLayout.unified), isNotNull);
      final revision = doc.revision;
      expect(doc.expandGap(0, 1), isTrue);
      expect(doc.revision, revision + 1);
      expect(doc.rowCount(DiffLayout.unified), rows - 1 + 7);
      expect(doc.rowOfGap(0, 1, DiffLayout.unified), isNull);
      expect(doc.expandGap(0, 1), isFalse, reason: 'already expanded');
      // the lines are context, numbered as the file is, and known by ids
      // before the hunk's own
      final first = doc.rowOfLine((0, 1, -7), DiffLayout.unified)!;
      final line = doc.rowAt(first, DiffLayout.unified).line!;
      expect(doc.textOf(line), 'l7');
      expect((line.oldNumber, line.newNumber), (7, 7));
      expect(line.kind, DiffLineKind.context);
      expect(doc.keyAt(first, DiffLayout.unified), (0, 1, -7));
      // the hunk is still where its first line is: the expanded lines
      expect(doc.hunkRow(1, DiffLayout.unified), first);
      expect(doc.expandGap(0, -1), isTrue);
      expect(doc.rowOfTail(0, DiffLayout.unified), isNull);
      expect(doc.rowCount(DiffLayout.unified), rows - 2 + 7 + 4);
      final last = doc.rowAt(
        doc.rowCount(DiffLayout.unified) - 1,
        DiffLayout.unified,
      );
      expect(doc.textOf(last.line!), 'l20');
      expect(last.line!.newNumber, 20);
      expect(
        doc.rowOfLine(last.line!.id, DiffLayout.unified),
        doc.rowCount(DiffLayout.unified) - 1,
      );
    });

    test('are not there to expand in a parsed diff', () {
      final doc = DiffDocument.parse(
        text('--- a/a\n+++ b/a\n@@ -5,1 +5,1 @@\n-a\n+b\n'),
      );
      expect(doc.canExpandGap, isFalse);
      expect(doc.expandGap(0, 0), isFalse);
    });

    test('a diff of equal texts is one gap', () {
      final doc = DiffDocument.between(text(before), text(before), path: 'f');
      expect(doc.hunkCount, 0);
      expect(doc.rowCount(DiffLayout.unified), 2);
      expect(doc.rowAt(1, DiffLayout.unified).count, 20);
    });
  });
}
