// Similarity alignment of the lines of a change: which removed line sits
// beside which added one side by side, the budgets of the tables, nothing
// allocated per pair, and the rows a block takes once its lines are aligned
// (the viewport keeping its row where it was).
import 'package:test/test.dart';
import 'package:twk_rich/src/diff/align.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

/// The rows [aligner] makes of the lines, as `removed|added` with `-` for none.
List<String> rowsOf(
  HunkAligner aligner,
  List<String> removed,
  List<String> added,
) {
  final rows = aligner.align(
    removed.length,
    added.length,
    (i) => removed[i],
    (j) => added[j],
  );
  return [
    for (var k = 0; k < rows.length; k += 2)
      '${rows[k] < 0 ? '-' : rows[k]}|${rows[k + 1] < 0 ? '-' : rows[k + 1]}',
  ];
}

String line(int i, [String tail = '']) =>
    'v$i alpha$i beta$i gamma$i delta$i epsilon$i$tail';

void main() {
  group('HunkAligner', () {
    test('puts a line left with no partner beside a blank, not beside a '
        'line that is not like it', () {
      final aligner = HunkAligner();
      // positionally x would sit beside b
      expect(
        rowsOf(
          aligner,
          ['x unrelated words here', 'foo(a, b, c)', 'bar(d, e, f)'],
          ['foo(a, b, 2)', 'bar(d, e, 3)', 'y something else entirely'],
        ),
        ['0|-', '1|0', '2|1', '-|2'],
      );
    });

    test('pairs by place the lines between two pairs that are not alike', () {
      final aligner = HunkAligner();
      expect(
        rowsOf(
          aligner,
          ['alpha beta gamma', 'zzz qqq', 'omega psi chi'],
          ['alpha beta gamma!', 'kkk lll mmm nnn', 'omega psi chi!'],
        ),
        ['0|0', '1|1', '2|2'],
      );
    });

    test('is the same however the lines are asked for', () {
      final aligner = HunkAligner();
      final removed = [for (var i = 0; i < 9; i++) line(i)];
      final added = [for (var i = 3; i < 12; i++) line(i, ' // c')];
      final first = rowsOf(aligner, removed, added);
      expect(rowsOf(aligner, removed, added), first);
      expect(first.length, 12);
      expect(first.first, '0|-');
      expect(first.last, '-|8');
    });

    test('a line of a quarter of the length of another is not like it', () {
      final aligner = HunkAligner()
        ..align(1, 1, (_) => 'a' * 10, (_) => 'a' * 31);
      expect(aligner.similarity(0, 0), 0);
      aligner.align(1, 1, (_) => 'a' * 10, (_) => 'a' * 30);
      expect(aligner.similarity(0, 0), greaterThan(0));
    });

    test('40 lines put at the top of a hunk of 200 are aligned in a band '
        'within the budget, every old line beside its new one', () {
      final aligner = HunkAligner();
      final removed = [for (var i = 0; i < 200; i++) line(i)];
      final added = [
        for (var i = 0; i < 40; i++) 'brand new text number ${i * 7919} here',
        for (var i = 0; i < 200; i++) line(i, ' // changed'),
      ];
      final rows = aligner.align(200, 240, (i) => removed[i], (j) => added[j]);
      expect(aligner.banded, 1);
      expect(aligner.positional, 0);
      expect(aligner.exact, 0);
      expect(rows.length ~/ 2, 240);
      for (var r = 0; r < 240; r++) {
        expect(rows[2 * r], r < 40 ? -1 : r - 40, reason: 'row $r');
        expect(rows[2 * r + 1], r);
      }
      // (R + 1) * (2 * halfW + 1) with halfW = 56
      expect(201 * (2 * 56 + 1), lessThanOrEqualTo(HunkAligner.bandBudget));
    });

    test('anchors cut a change at the lines both sides have once, and '
        'each piece is aligned alone', () {
      final aligner = HunkAligner();
      // 120 lines each side, the same line in the middle of both
      final removed = [
        for (var i = 0; i < 60; i++) line(i),
        'the anchor line is unique',
        for (var i = 60; i < 120; i++) line(i),
      ];
      final added = [
        for (var i = 0; i < 60; i++) line(i, ' // x'),
        'the anchor line is unique',
        for (var i = 60; i < 120; i++) line(i, ' // x'),
      ];
      final rows = aligner.align(121, 121, (i) => removed[i], (j) => added[j]);
      expect(rows.length ~/ 2, 121);
      for (var r = 0; r < 121; r++) {
        expect(rows[2 * r], r);
        expect(rows[2 * r + 1], r);
      }
      // two pieces of 60 × 60 are not over 4096 as one of 121 × 121 is
      expect(aligner.exact, 2);
    });

    test('a piece whose table is over the budget is paired by place', () {
      final aligner = HunkAligner();
      final removed = [for (var i = 0; i < 2000; i++) line(i)];
      final added = [for (var i = 0; i < 2000; i++) line(i, ' // x')];
      final rows = aligner.align(
        2000,
        2000,
        (i) => removed[i],
        (j) => added[j],
      );
      expect(aligner.positional, 1);
      expect(rows.length ~/ 2, 2000);
      expect(rows[2 * 1234], 1234);
      expect(rows[2 * 1234 + 1], 1234);
    });

    test('allocates no buffer for the pairs it compares once its buffers '
        'have grown', () {
      final aligner = HunkAligner();
      final removed = [for (var i = 0; i < 64; i++) line(i)];
      final added = [for (var i = 0; i < 64; i++) line(i, ' // x')];
      aligner.align(64, 64, (i) => removed[i], (j) => added[j]);
      final grown = aligner.growths;
      expect(grown, greaterThan(0));
      // 64 × 64 pairs of an exact table, and as many again compared
      aligner.align(64, 64, (i) => removed[i], (j) => added[j]);
      var sum = 0.0;
      for (var n = 0; n < 5; n++) {
        for (var i = 0; i < 64; i++) {
          for (var j = 0; j < 64; j++) {
            sum += aligner.similarity(i, j);
          }
        }
      }
      expect(sum, greaterThan(0));
      // and a band, a larger one grows the table once and not again
      final big = [for (var i = 0; i < 200; i++) line(i)];
      final bigAdded = [for (var i = 0; i < 240; i++) line(i, ' // x')];
      aligner.align(200, 240, (i) => big[i], (j) => bigAdded[j]);
      final afterBand = aligner.growths;
      aligner.align(200, 240, (i) => big[i], (j) => bigAdded[j]);
      expect(aligner.growths, afterBand);
      expect(afterBand, greaterThan(grown));
      // the 64 × 64 run did not grow anything after the first
      aligner.align(64, 64, (i) => removed[i], (j) => added[j]);
      expect(aligner.growths, afterBand);
    });
  });

  group('DiffDocument side by side', () {
    // each change: a line with no partner first, two lines changed, one with
    // no partner last: R = A = 3, which is 3 rows before the lines are
    // aligned and 4 after
    String text(int changes, {required bool after}) {
      final out = StringBuffer();
      for (var c = 0; c < changes; c++) {
        for (var k = 0; k < 8; k++) {
          out.writeln('context $c $k');
        }
        if (after) {
          out
            ..writeln('foo$c(alpha, beta, gamma, ${c}0);')
            ..writeln('bar$c(delta, epsilon, zeta, ${c}0);')
            ..writeln('tail unique $c to the last row');
        } else {
          out
            ..writeln('head unique $c from the first row')
            ..writeln('foo$c(alpha, beta, gamma, $c);')
            ..writeln('bar$c(delta, epsilon, zeta, $c);');
        }
      }
      return out.toString();
    }

    DiffDocument document(int changes) => DiffDocument.between(
      SourceDocument.fromString(text(changes, after: false)),
      SourceDocument.fromString(text(changes, after: true)),
      context: 2,
    );

    test('a change takes max(R, A) rows until its lines are aligned, then '
        'the rows of the alignment, and the blocks after it move', () {
      final doc = document(4);
      const side = DiffLayout.sideBySide;
      final before = doc.rowCount(side);
      final told = <(int, int, int)>[];
      doc.addAlignListener((from, was, now) => told.add((from, was, now)));
      // the change of the first hunk
      var block = -1;
      for (var b = 0; b < doc.blockCount; b++) {
        if (doc.needsAlignment(b)) {
          block = b;
          break;
        }
      }
      expect(block, greaterThanOrEqualTo(0));
      expect(doc.align(block), isTrue);
      expect(doc.align(block), isFalse);
      expect(doc.rowCount(side), before + 1);
      expect(told.single.$2, 3);
      expect(told.single.$3, 4);
      // the rows: old line with no partner beside a blank, the changed lines
      // beside each other, the line added with no partner beside a blank
      final rows = [
        for (var i = told.single.$1; i < told.single.$1 + 4; i++)
          doc.rowAt(i, side),
      ];
      expect(rows[0].left, isNotNull);
      expect(rows[0].right, isNull);
      expect(doc.textOf(rows[1].left!), startsWith('foo0'));
      expect(doc.textOf(rows[1].right!), startsWith('foo0'));
      expect(doc.textOf(rows[2].left!), startsWith('bar0'));
      expect(doc.textOf(rows[2].right!), startsWith('bar0'));
      expect(rows[3].left, isNull);
      expect(doc.textOf(rows[3].right!), startsWith('tail'));
    });

    test('rows are found by key and by line as they are laid out, before '
        'and after they are aligned', () {
      final doc = document(6);
      const side = DiffLayout.sideBySide;
      void check() {
        for (var i = 0; i < doc.rowCount(side); i++) {
          final key = doc.keyAt(i, side);
          if (key case (final int f, final int h, final int k) when h >= 0) {
            expect(doc.rowOfLine((f, h, k), side), i, reason: 'row $i');
          }
        }
      }

      check();
      for (var b = 0; b < doc.blockCount; b += 2) {
        doc.align(b);
        check();
      }
      for (var b = 0; b < doc.blockCount; b++) {
        doc.align(b);
      }
      check();
      expect(doc.alignedBlocks, 6);
      expect(doc.rowCount(side), doc.rowCount(DiffLayout.unified) - 6 * 2);
    });

    test('keeps the alignments of 64 blocks, and gives the same rows for '
        'one it let go', () {
      final doc = document(70);
      const side = DiffLayout.sideBySide;
      for (var b = 0; b < doc.blockCount; b++) {
        doc.align(b);
      }
      final rows = [
        for (var i = 0; i < doc.rowCount(side); i++)
          (doc.rowAt(i, side).left?.index, doc.rowAt(i, side).right?.index),
      ];
      // asked for again, the first ones are made again, the same
      expect([
        for (var i = 0; i < doc.rowCount(side); i++)
          (doc.rowAt(i, side).left?.index, doc.rowAt(i, side).right?.index),
      ], rows);
    });

    testTwk('the row at the top of the view stays at the top when the lines '
        'of the changes in view and above it are aligned', (t) async {
      final before = SourceDocument.fromString(text(40, after: false));
      final after = SourceDocument.fromString(text(40, after: true));
      final doc = DiffDocument.between(before, after, context: 2);
      const side = DiffLayout.sideBySide;
      final controller = DiffController(layout: side);
      addTearDown(controller.dispose);
      await t.pumpWidget(
        DiffView.document(doc, controller: controller),
        size: (70, 12),
      );
      await t.pump();
      // far down, so that the changes above were never in view: their rows
      // are an estimate
      final target = doc.rowCount(side) ~/ 2;
      controller.jumpToItem(target);
      await t.pump();
      await t.pump();
      final top = controller.visibleItems!.firstItem;
      final key = doc.keyAt(top, side);
      final text0 = t.lines.first;
      // changes above, not in view, are aligned from elsewhere (another view
      // of the document): each takes a row more
      final total = doc.rowCount(side);
      var aligned = 0;
      for (var b = 0; b < doc.blockCount && aligned < 5; b++) {
        if (doc.needsAlignment(b) &&
            doc.rowCount(side) > 0 &&
            doc.blockAt(top, side) > b) {
          doc.align(b);
          aligned++;
        }
      }
      expect(aligned, 5);
      expect(doc.rowCount(side), total + 5);
      await t.pump();
      await t.pump();
      expect(controller.visibleItems!.firstItem, top + 5);
      expect(doc.keyAt(controller.visibleItems!.firstItem, side), key);
      expect(t.lines.first, text0);
    });

    testTwk('a change entering the view is aligned after the frame, and the '
        'row of the view stays', (t) async {
      final doc = DiffDocument.between(
        SourceDocument.fromString(text(40, after: false)),
        SourceDocument.fromString(text(40, after: true)),
        context: 2,
      );
      const side = DiffLayout.sideBySide;
      final controller = DiffController(layout: side);
      addTearDown(controller.dispose);
      await t.pumpWidget(
        DiffView.document(doc, controller: controller),
        size: (70, 12),
      );
      await t.pump();
      expect(doc.alignedBlocks, greaterThan(0));
      expect(doc.alignedBlocks, lessThan(40));
      // the first change: the line with no partner has a blank beside it
      expect(t.lines.any((l) => l.contains('head unique 0')), isTrue);
      final row = t.lines.firstWhere((l) => l.contains('head unique 0'));
      expect(row.contains('│'), isTrue);
      expect(row.split('│').last.trim(), isEmpty);
    });
  });
}
