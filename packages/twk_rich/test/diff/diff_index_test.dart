// DiffDocument.parse: the rows of a unified diff by index, in both layouts,
// against the rows a list of them (the model Diff.parse reads) makes.
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_rich/src/diff/diff_index.dart';
import 'package:twk_rich/twk_rich.dart';

/// A random unified diff: files of hunks of runs of context and changes.
String randomPatch(Random random) {
  final out = StringBuffer();
  final files = 1 + random.nextInt(4);
  for (var f = 0; f < files; f++) {
    if (random.nextBool()) {
      out
        ..writeln('diff --git a/f$f.dart b/f$f.dart')
        ..writeln('index 1..2 100644');
    }
    if (random.nextInt(8) != 0) {
      out
        ..writeln('--- a/f$f.dart')
        ..writeln('+++ b/f$f.dart');
    }
    var old = 1 + random.nextInt(3);
    var now = old + random.nextInt(3);
    for (var h = random.nextInt(4); h > 0; h--) {
      old += random.nextInt(5);
      now += random.nextInt(5);
      final lines = <String>[];
      var o = 0;
      var n = 0;
      for (var runs = 1 + random.nextInt(4); runs > 0; runs--) {
        // git never writes a removed line after an added one in a run of
        // changes, and the runs are apart by context
        for (var c = 1 + random.nextInt(3); c > 0; c--) {
          lines.add(' ctx${lines.length}');
          o++;
          n++;
        }
        for (var r = random.nextInt(4); r > 0; r--) {
          lines.add('-old${lines.length}');
          o++;
        }
        for (var a = random.nextInt(4); a > 0; a--) {
          lines.add('+new${lines.length}');
          n++;
        }
        if (random.nextInt(6) == 0) {
          lines.add(r'\ No newline at end of file');
        }
      }
      if (o == 0 && n == 0) {
        continue;
      }
      out.writeln(
        '@@ -${o == 0 ? old - 1 : old},$o +${n == 0 ? now - 1 : now},$n @@'
        '${random.nextBool() ? ' section $h' : ''}',
      );
      lines.forEach(out.writeln);
      old += o;
      now += n;
    }
  }
  return out.toString();
}

/// The rows of [diff] the way a list of them is made, as strings.
List<String> naiveRows(Diff diff, DiffLayout layout) {
  final rows = <String>[];
  String line(DiffLine l, (int, int, int) id) =>
      '${l.kind.name} ${l.oldNumber} ${l.newNumber} ${l.text} $id';
  for (var fi = 0; fi < diff.files.length; fi++) {
    final file = diff.files[fi];
    if (file.path != null) {
      rows.add('file $fi ${file.path}');
    }
    var nextOld = 1;
    var nextNew = 1;
    for (var hi = 0; hi < file.hunks.length; hi++) {
      final lines = file.hunks[hi].lines;
      if (lines.isEmpty) {
        continue;
      }
      final first = lines.first;
      final gap = first.oldNumber != null
          ? first.oldNumber! - nextOld
          : first.newNumber! - nextNew;
      if (gap > 0) {
        rows.add('gap $fi $hi $gap');
      }
      for (var k = 0; k < lines.length;) {
        if (lines[k].kind == DiffLineKind.context) {
          final l = line(lines[k], (fi, hi, k));
          rows.add(layout == DiffLayout.unified ? l : 'pair $l | $l');
          k++;
          continue;
        }
        final removed = <int>[];
        final added = <int>[];
        for (; k < lines.length && lines[k].kind != DiffLineKind.context; k++) {
          (lines[k].kind == DiffLineKind.removed ? removed : added).add(k);
        }
        if (layout == DiffLayout.unified) {
          for (final i in [...removed, ...added]) {
            rows.add(line(lines[i], (fi, hi, i)));
          }
        } else {
          for (var i = 0; i < max(removed.length, added.length); i++) {
            final l = i < removed.length
                ? line(lines[removed[i]], (fi, hi, removed[i]))
                : '-';
            final r = i < added.length
                ? line(lines[added[i]], (fi, hi, added[i]))
                : '-';
            rows.add('pair $l | $r');
          }
        }
      }
      nextOld += gap;
      nextNew += gap;
      for (final l in lines) {
        nextOld = l.oldNumber != null ? l.oldNumber! + 1 : nextOld;
        nextNew = l.newNumber != null ? l.newNumber! + 1 : nextNew;
      }
    }
  }
  return rows;
}

String describe(DiffDocument doc, DiffRow row) {
  String of(DiffLineRef? l) => l == null
      ? '-'
      : '${l.kind.name} ${l.oldNumber} ${l.newNumber} ${doc.textOf(l)} ${l.id}';
  return switch (row.kind) {
    DiffRowKind.file => 'file ${row.file} ${doc.pathOf(row.file)}',
    DiffRowKind.gap => 'gap ${row.file} ${row.hunk} ${row.count}',
    DiffRowKind.line => of(row.line),
    DiffRowKind.pair => 'pair ${of(row.left)} | ${of(row.right)}',
  };
}

void main() {
  test('rowAt is the row of a list, in both layouts, for random diffs', () {
    final random = Random(20260607);
    for (var round = 0; round < 300; round++) {
      final text = randomPatch(random);
      final doc = DiffDocument.parse(SourceDocument.fromString(text));
      final diff = Diff.parse(text);
      for (final layout in DiffLayout.values) {
        final naive = naiveRows(diff, layout);
        expect(doc.rowCount(layout), naive.length, reason: '$layout\n$text');
        // every row in order, and then rows at random
        for (var i = 0; i < naive.length; i++) {
          expect(describe(doc, doc.rowAt(i, layout)), naive[i], reason: text);
        }
        for (var t = 0; t < 20 && naive.isNotEmpty; t++) {
          final i = random.nextInt(naive.length);
          expect(describe(doc, doc.rowAt(i, layout)), naive[i]);
        }
      }
    }
  });

  test('a row is found again from its line in either layout', () {
    final random = Random(7);
    for (var round = 0; round < 100; round++) {
      final doc = DiffDocument.parse(
        SourceDocument.fromString(randomPatch(random)),
      );
      for (final layout in DiffLayout.values) {
        for (var i = 0; i < doc.rowCount(layout); i++) {
          final row = doc.rowAt(i, layout);
          for (final line in [row.line, row.left, row.right]) {
            if (line != null) {
              final found = doc.rowOfLine(line.id, layout);
              expect(found, isNotNull);
              expect(
                describe(doc, doc.rowAt(found!, layout)),
                contains(' ${line.id}'),
              );
            }
          }
        }
      }
    }
  });

  test('a layout switch keeps every line on a row of its own', () {
    final doc = DiffDocument.parse(
      SourceDocument.fromString(
        '--- a/x\n+++ b/x\n@@ -1,4 +1,4 @@\n a\n-b\n-c\n+B\n d\n',
      ),
    );
    expect(doc.rowCount(DiffLayout.unified), 6);
    expect(doc.rowCount(DiffLayout.sideBySide), 5);
    final line = doc.rowAt(4, DiffLayout.unified).line!;
    expect(doc.textOf(line), 'B');
    expect(doc.rowOfLine(line.id, DiffLayout.sideBySide), 2);
  });

  test('an ASCII patch is read without a string for each line', () {
    final text = StringBuffer('--- a/x\n+++ b/x\n@@ -1,3000 +1,3000 @@\n');
    for (var i = 0; i < 3000; i++) {
      text.writeln(' line $i');
    }
    final patch = SourceDocument.fromString(text.toString());
    final doc = DiffDocument.parse(patch);
    expect(doc.rowCount(DiffLayout.unified), 3001);
    // the header lines and the hunk's: the lines of the hunk are not made
    expect(patch.linesMade, lessThan(10));
    // four bytes a line of the patch, and a few blocks
    expect(doc.indexBytes, lessThan(4 * 3000 + 600));
  });
}
