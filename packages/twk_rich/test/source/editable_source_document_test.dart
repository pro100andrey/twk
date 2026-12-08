// EditableSourceDocument: a piece table and a B-tree of chunks of lines, held
// to a string model by seeded random edits, and to a bound on the nodes an
// edit at the top of a large file looks at.
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

// the lines of [text] as SourceDocument has them
List<String> modelLines(String text) => [
  for (final line in text.split('\n'))
    if (line.endsWith('\r')) line.substring(0, line.length - 1) else line,
];

String randomText(math.Random random, int length, {String alphabet = 'ab \n'}) {
  final out = StringBuffer();
  for (var i = 0; i < length; i++) {
    out.write(alphabet[random.nextInt(alphabet.length)]);
  }
  return out.toString();
}

void expectSame(EditableSourceDocument doc, String model, String reason) {
  expect(doc.length, model.length, reason: reason);
  expect(doc.text, model, reason: reason);
  final lines = modelLines(model);
  expect(doc.lineCount, lines.length, reason: reason);
  var start = 0;
  final raw = model.split('\n');
  for (var i = 0; i < lines.length; i++) {
    expect(doc.line(i), lines[i], reason: '$reason: line $i');
    expect(doc.readLine(i), lines[i], reason: '$reason: readLine $i');
    expect(doc.lineLength(i), lines[i].length, reason: '$reason: length $i');
    expect(doc.lineStart(i), start, reason: '$reason: start of $i');
    expect(doc.lineAt(start), i, reason: '$reason: line at start of $i');
    expect(
      doc.lineAt(start + raw[i].length),
      i,
      reason: '$reason: line at end of $i',
    );
    start += raw[i].length + 1;
  }
  doc.checkInvariants();
}

void main() {
  group('against a string model', () {
    for (final seed in [1, 2, 3, 4, 5]) {
      test('seeded edits of a small text, seed $seed', () {
        final random = math.Random(seed);
        var model = randomText(random, 40, alphabet: 'ab \n\r');
        final doc = EditableSourceDocument(model);
        expectSame(doc, model, 'start');
        for (var step = 0; step < 300; step++) {
          final from = random.nextInt(model.length + 1);
          final to = math.min(model.length, from + random.nextInt(12));
          final text = randomText(
            random,
            random.nextInt(10),
            alphabet: 'ab \n\r',
          );
          model = model.replaceRange(from, to, text);
          doc.replaceRange(from, to, text);
          expectSame(doc, model, 'seed $seed step $step');
        }
      });
    }

    for (final seed in [11, 12, 13]) {
      test('seeded edits across many leaves, seed $seed', () {
        final random = math.Random(seed);
        var model = [
          for (var i = 0; i < 6000; i++) 'line ${random.nextInt(1000)}',
        ].join('\n');
        final doc = EditableSourceDocument(model);
        expect(doc.treeHeight, greaterThan(2));
        expectSame(doc, model, 'start');
        for (var step = 0; step < 120; step++) {
          final from = random.nextInt(model.length + 1);
          // mostly small edits; now and then a big one, in and out
          final big = random.nextInt(10) == 0;
          final to = math.min(
            model.length,
            from + (big ? random.nextInt(9000) : random.nextInt(60)),
          );
          final text = big && random.nextBool()
              ? randomText(random, random.nextInt(9000), alphabet: 'abc d\n')
              : randomText(random, random.nextInt(40));
          model = model.replaceRange(from, to, text);
          doc.replaceRange(from, to, text);
          if (step % 10 == 0 || big) {
            expectSame(doc, model, 'seed $seed step $step');
          }
        }
        expectSame(doc, model, 'seed $seed end');
      });
    }

    test('edits that empty the text and fill it again', () {
      final doc = EditableSourceDocument('a\nb\nc');
      doc.replaceRange(0, doc.length, '');
      expectSame(doc, '', 'emptied');
      expect(doc.lineCount, 1);
      doc.replaceRange(0, 0, 'x\ny');
      expectSame(doc, 'x\ny', 'filled');
    });

    test('a piece table of many edits keeps few pieces', () {
      final random = math.Random(7);
      var model = randomText(random, 5000);
      final doc = EditableSourceDocument(model);
      for (var step = 0; step < 4000; step++) {
        final from = random.nextInt(model.length + 1);
        final to = math.min(model.length, from + random.nextInt(4));
        final text = randomText(random, random.nextInt(4));
        model = model.replaceRange(from, to, text);
        doc.replaceRange(from, to, text);
        expect(doc.pieceCount, lessThanOrEqualTo(1100));
      }
      expectSame(doc, model, 'end');
    });
  });

  group('the edits it tells', () {
    test('are the lines replaced, and what took their place', () {
      final doc = EditableSourceDocument('a\nb\nc\nd');
      final edits = <String>[];
      doc
        ..addEditListener((e) => edits.add('$e'))
        ..replaceRange(2, 5, 'X\nY\nZ') // b\nc -> X Y Z: lines 1..3
        ..replaceRange(0, 0, 'new\n') // a line in front
        ..replaceRange(0, 4, '') // and out again
        ..replaceRange(doc.length, doc.length, '!'); // at the very end
      expect(edits, [
        'LineEdit(1, 3, 3)',
        'LineEdit(0, 1, 2)',
        'LineEdit(0, 2, 1)',
        'LineEdit(4, 5, 1)',
      ]);
      expect(doc.text, 'a\nX\nY\nZ\nd!');
    });

    test('are told after the document is what it came to be', () {
      final doc = EditableSourceDocument('a\nb');
      var lines = -1;
      void listener(LineEdit edit) => lines = doc.lineCount;
      doc
        ..addEditListener(listener)
        ..insert(1, '\n\n');
      expect(lines, 4);
      doc
        ..removeEditListener(listener)
        ..insert(0, '\n');
      expect(lines, 4);
    });
  });

  group('nodes touched', () {
    int editAtTop(int lines) {
      final doc = EditableSourceDocument(
        [for (var i = 0; i < lines; i++) 'int v$i = $i;'].join('\n'),
      );
      expect(doc.lineCount, lines);
      doc.replaceRange(0, 0, 'new line\n');
      final inserted = doc.lastEditNodes;
      expect(doc.line(0), 'new line');
      doc.replaceRange(0, doc.lineStart(1), '');
      final removed = doc.lastEditNodes;
      expect(doc.line(0), 'int v0 = 0;');
      doc.checkInvariants();
      return math.max(inserted, removed);
    }

    test('an edit at line 0 of 100000 looks at a handful of nodes', () {
      final doc = EditableSourceDocument(
        [for (var i = 0; i < 100000; i++) 'int v$i = $i;'].join('\n'),
      );
      expect(doc.leafCount, greaterThan(1500));
      doc.replaceRange(0, 0, 'new line\n');
      // a descent to find the lines, one to take their leaves and one to put
      // the new ones in: a few levels each, and nothing in proportion to
      // 100000
      expect(doc.lastEditNodes, lessThanOrEqualTo(3 * doc.treeHeight));
      expect(doc.lastEditNodes, lessThan(20));
      doc.checkInvariants();
    });

    test('does not grow with the text', () {
      final small = editAtTop(200);
      final large = editAtTop(100000);
      expect(large, lessThanOrEqualTo(small + 12));
      expect(large, lessThan(24));
    });

    test('an edit at the end or the middle looks at as few', () {
      final doc = EditableSourceDocument(
        [for (var i = 0; i < 100000; i++) 'int v$i = $i;'].join('\n'),
      );
      doc.replaceRange(doc.length, doc.length, '\nlast');
      expect(doc.lastEditNodes, lessThan(24));
      final middle = doc.lineStart(50000);
      doc.replaceRange(middle, middle, 'mid\n');
      expect(doc.lastEditNodes, lessThan(24));
      doc.replaceRange(middle, middle + 4, '');
      expect(doc.lastEditNodes, lessThan(24));
      doc.checkInvariants();
    });
  });
}
