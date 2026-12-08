// A Highlighter over text that is edited: its checkpoints on the leaves of an
// EditableSourceDocument, and the flat ones of a text that is not, held to a
// highlighter made afresh over the final text, with lexing interleaved with
// the edits so that hints of earlier edits are what the later ones meet.
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

const _leaf = 64;

const _pieces = [
  '/*',
  '*/',
  "'''",
  '//',
  '\n',
  '\n',
  '\n',
  'a ',
  'b',
  'x = 1;',
  ' ',
  "'",
  '"',
  '*',
  'final ',
];

String _fragment(math.Random random, int count) {
  final out = StringBuffer();
  for (var i = 0; i < count; i++) {
    out.write(_pieces[random.nextInt(_pieces.length)]);
  }
  return out.toString();
}

String _code(math.Random random, int lines) => [
  for (var i = 0; i < lines; i++)
    if (random.nextInt(25) == 0)
      '/* open $i'
    else if (random.nextInt(25) == 0)
      'close */ $i'
    else
      'int v$i = $i; // $i',
].join('\n');

List<String> _tokens(Highlighter h, int line) => [
  for (final t in h.tokens(line)) '$t',
];

// the lexing of [text] as a whole text has it: every checkpoint known, so
// that no line is lexed from a guess
Highlighter _fresh(Language language, String text) =>
    Highlighter(language, text)..catchUp(1 << 30);

void _expectLexedAsFresh(Highlighter h, String text, String reason) {
  final fresh = _fresh(h.language, text);
  expect(h.lineCount, fresh.lineCount, reason: reason);
  for (var i = 0; i < fresh.lineCount; i++) {
    expect(_tokens(h, i), _tokens(fresh, i), reason: '$reason: line $i');
  }
}

// some lexing of the highlighter, of the sort a view and a background job do
void _look(Highlighter h, math.Random random) {
  switch (random.nextInt(4)) {
    case 0:
      h.lineTokens(random.nextInt(h.lineCount));
    case 1:
      h.catchUp(random.nextInt(2000));
    case 2:
      final a = random.nextInt(h.lineCount);
      h.walk(a, math.min(h.lineCount, a + random.nextInt(150)), (_, _) {});
    default:
      break;
  }
}

void main() {
  group('over an EditableSourceDocument', () {
    for (final seed in [1, 2, 3, 4, 5, 6, 7, 8]) {
      test('is lexed as the final text is, seed $seed', () {
        final random = math.Random(seed);
        var model = _code(random, 700);
        final doc = EditableSourceDocument(model);
        final h = Highlighter.over(dartLanguage, doc);
        addTearDown(h.dispose);
        expect(doc.leafCount, greaterThan(8));
        for (var step = 0; step < 90; step++) {
          if (random.nextInt(3) != 0) {
            _look(h, random);
          }
          final from = random.nextInt(model.length + 1);
          final big = random.nextInt(12) == 0;
          final to = math.min(
            model.length,
            from + (big ? random.nextInt(4000) : random.nextInt(30)),
          );
          final text = _fragment(random, big ? 60 : random.nextInt(4));
          model = model.replaceRange(from, to, text);
          doc.replaceRange(from, to, text);
          if (random.nextInt(10) == 0) {
            // a line far past the checkpoints known is lexed from a guess,
            // and is right once they are known
            h.catchUp(1 << 30);
            final line = random.nextInt(doc.lineCount);
            expect(
              _tokens(h, line),
              _tokens(_fresh(dartLanguage, model), line),
              reason: 'seed $seed step $step line $line',
            );
          }
        }
        h.catchUp(1 << 30);
        _expectLexedAsFresh(h, model, 'seed $seed');
        // and once everything is known, an edit at the very top
        model = model.replaceRange(0, 0, '/* ');
        doc.insert(0, '/* ');
        _expectLexedAsFresh(h, model, 'seed $seed, a comment opened');
      });
    }

    test('two highlighters over one document have checkpoints each', () {
      final random = math.Random(21);
      var model = _code(random, 400);
      final doc = EditableSourceDocument(model);
      final dart = Highlighter.over(dartLanguage, doc);
      final plain = Highlighter.over(languageNamed('json'), doc);
      addTearDown(dart.dispose);
      addTearDown(plain.dispose);
      for (var step = 0; step < 40; step++) {
        _look(dart, random);
        _look(plain, random);
        final from = random.nextInt(model.length + 1);
        final to = math.min(model.length, from + random.nextInt(20));
        final text = _fragment(random, random.nextInt(4));
        model = model.replaceRange(from, to, text);
        doc.replaceRange(from, to, text);
      }
      dart.catchUp(1 << 30);
      plain.catchUp(1 << 30);
      _expectLexedAsFresh(dart, model, 'dart');
      final fresh = _fresh(languageNamed('json'), model);
      for (var i = 0; i < fresh.lineCount; i += 7) {
        expect(_tokens(plain, i), _tokens(fresh, i), reason: 'json line $i');
      }
    });

    test('an edit that changes no state lexes no more than its leaf', () {
      final doc = EditableSourceDocument(
        [for (var i = 0; i < 5000; i++) 'int v$i = $i;'].join('\n'),
      );
      final h = Highlighter.over(dartLanguage, doc);
      addTearDown(h.dispose);
      h.catchUp(1 << 30);
      expect(h.isCaughtUp, isTrue);
      final made = doc.linesMade;
      doc.replaceRange(4, 5, 'x'); // `int x v0`: still no state to carry on
      expect(h.isCaughtUp, isFalse);
      h.catchUp(1 << 30);
      expect(h.isCaughtUp, isTrue);
      // the lines up to the next leaf, which met the state it had
      expect(doc.linesMade - made, lessThanOrEqualTo(2 * _leaf));
    });

    test('a comment that closes lexes to where it closes and no further', () {
      final lines = [for (var i = 0; i < 5000; i++) 'int v$i = $i;'];
      lines[10] = '/* open';
      lines[900] = 'closed */ int c;';
      final doc = EditableSourceDocument(lines.join('\n'));
      final h = Highlighter.over(dartLanguage, doc);
      addTearDown(h.dispose);
      h.catchUp(1 << 30);
      final made = doc.linesMade;
      // the comment is not one any more: the lines to 900 change, no others
      doc.replaceRange(doc.lineStart(10), doc.lineStart(10) + 2, '//');
      h.catchUp(1 << 30);
      expect(doc.linesMade - made, lessThan(900 + 2 * _leaf));
      expect(doc.linesMade - made, greaterThan(800));
      expect(_tokens(h, 500).first, startsWith('type'));
    });

    test('the leaf checkpoints hold their states past an edit at the top', () {
      final doc = EditableSourceDocument(
        [for (var i = 0; i < 20000; i++) 'int v$i = $i;'].join('\n'),
      );
      final h = Highlighter.over(dartLanguage, doc);
      addTearDown(h.dispose);
      h.catchUp(1 << 30);
      final leaves = doc.leafCount;
      doc.replaceRange(0, 0, 'new line\n');
      // no checkpoint moved but the leaf the edit reached: the count of
      // leaves is what it was, give or take the leaf that grew
      expect(doc.leafCount, inInclusiveRange(leaves, leaves + 1));
      expect(doc.lastEditNodes, lessThan(20));
    });

    test('a highlighter over another text drops the checkpoints', () {
      final doc = EditableSourceDocument('a\n/*\nb');
      final h = Highlighter.over(dartLanguage, doc);
      addTearDown(h.dispose);
      expect(_tokens(h, 2), ['comment"b"']);
      h.update('x\ny');
      expect(_tokens(h, 1), ['plain"y"']);
      // the document is not heard any more
      doc.insert(0, 'z\n');
      expect(h.lineCount, 2);
      h.updateSource(doc);
      expect(h.lineCount, 4);
      h.updateSource(doc);
      doc.insert(0, '/*\n');
      expect(_tokens(h, 4), ['comment"b"']);
    });

    test('a highlighter whose lines are replaced by lines is one of lines', () {
      final doc = EditableSourceDocument('a\nb\nc');
      final h = Highlighter.over(dartLanguage, doc);
      addTearDown(h.dispose);
      h.replaceLines(1, 2, ['/*', 'x']);
      expect(h.lineCount, 4);
      expect(_tokens(h, 3), ['comment"c"']);
      // the document it was over is not what it shows any more
      doc.insert(0, 'q');
      expect(h.line(0), 'a');
    });
  });

  group('over lines that are not edited in place', () {
    for (final seed in [1, 2, 3, 4, 5, 6]) {
      test(
        'replaceLines at the same count, with lexing between, seed $seed',
        () {
          final random = math.Random(seed);
          final model = Highlighter.splitLines(_code(random, 500));
          final h = Highlighter(dartLanguage, model.join('\n'));
          for (var step = 0; step < 80; step++) {
            _look(h, random);
            final start = random.nextInt(model.length);
            final count = math.min(model.length - start, 1 + random.nextInt(3));
            // the same number of lines, or 64 more or fewer: what keeps the
            // checkpoints after it
            final lines = [
              for (var i = 0; i < count; i++)
                _pieces[random.nextInt(_pieces.length)].replaceAll('\n', ' '),
            ];
            model.replaceRange(start, start + count, lines);
            h.replaceLines(start, start + count, lines);
          }
          _expectLexedAsFresh(h, model.join('\n'), 'seed $seed');
        },
      );
    }

    for (final seed in [1, 2, 3, 4]) {
      test('replaceLines with 64 lines more or fewer, seed $seed', () {
        final random = math.Random(seed);
        final model = Highlighter.splitLines(_code(random, 900));
        final h = Highlighter(dartLanguage, model.join('\n'));
        for (var step = 0; step < 40; step++) {
          _look(h, random);
          final start = random.nextInt(model.length - 70);
          final grow = random.nextBool();
          final end = grow ? start + 1 : start + 65;
          final lines = [
            for (var i = 0; i < (grow ? 65 : 1); i++)
              _pieces[random.nextInt(_pieces.length)].replaceAll('\n', ' '),
          ];
          model.replaceRange(start, end, lines);
          h.replaceLines(start, end, lines);
          if (model.length < 200) {
            break;
          }
        }
        h.catchUp(1 << 30);
        _expectLexedAsFresh(h, model.join('\n'), 'seed $seed');
      });
    }
  });
}
