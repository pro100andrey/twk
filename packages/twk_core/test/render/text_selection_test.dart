// A RenderParagraph as a SelectableSurface: where a cell is, by cluster,
// word and line; the places it holds, answered without its text; what it
// writes of a selection, trimmed and bounded; and a selection applied to
// it, which leaves the spans the owner gave as they are.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const red = Pen(bg: Color.red);

RenderParagraph para(String text, {int width = 20}) =>
    RenderParagraph([(text, const Pen())])
      ..layout(BoxConstraints(maxWidth: width, maxHeight: 10));

/// The blank-delimited word of [text] around [range], as a rule an area
/// gives.
void blankWord(String text, SurfaceHitBuffer range) {
  var s = range.from;
  var e = range.to;
  while (s > 0 && text[s - 1] != ' ') {
    s--;
  }
  while (e < text.length && text[e] != ' ') {
    e++;
  }
  range
    ..from = s
    ..to = e;
}

String written(
  RenderParagraph p,
  int start,
  int end, {
  bool trim = false,
  int? maxBytes,
}) {
  final out = StringBuffer();
  p.writeSelectedText(
    SurfaceSelection(TextAnchor(start), TextAnchor(end)),
    out,
    trimTrailingBlanks: trim,
    maxBytes: maxBytes,
  );
  return '$out';
}

void main() {
  group('the places it holds', () {
    test('are its first and last offset, known without joining its text', () {
      final p = para('one two');
      expect(p.hasSelectableContent, isTrue);
      expect(p.firstSelectionAnchor, const TextAnchor(0));
      expect(p.lastSelectionAnchor, const TextAnchor(7));
    });

    test('are none for a text with nothing in it', () {
      final p = RenderParagraph([('', const Pen()), ('', const Pen())]);
      expect(p.hasSelectableContent, isFalse);
      expect(p.firstSelectionAnchor, isNull);
      expect(p.lastSelectionAnchor, isNull);
    });

    test('follow the spans it is given', () {
      final p = para('ab')..spans = [('abc', const Pen()), ('de', red)];
      expect(p.lastSelectionAnchor, const TextAnchor(5));
    });
  });

  group('hitTestSelection', () {
    test(
      'answers the cluster drawn at a cell, at either cell of a wide one',
      () {
        final p = para('a世b');
        for (final (x, start, end) in [
          (0, 0, 1),
          (1, 1, 2),
          (2, 1, 2),
          (3, 2, 3),
        ]) {
          final hit = SurfaceHitBuffer();
          expect(p.hitTestSelection(x, 0, hit), isTrue);
          expect((hit.from, hit.to), (start, end));
          expect(hit.paneId, isNull);
        }
      },
    );

    test('answers the word by the rule it is given, the cluster without', () {
      final p = para('one two three');
      final word = SurfaceHitBuffer();
      expect(
        p.hitTestSelection(
          5,
          0,
          word,
          granularity: SelectionGranularity.word,
          words: blankWord,
        ),
        isTrue,
      );
      expect((word.from, word.to), (4, 7));
      final plain = SurfaceHitBuffer();
      expect(
        p.hitTestSelection(
          5,
          0,
          plain,
          granularity: SelectionGranularity.word,
        ),
        isTrue,
      );
      expect((plain.from, plain.to), (5, 6));
    });

    test(
      'answers the line between the line breaks, not the row it wraps to',
      () {
        final p = para('one two\nthree four five', width: 8);
        expect(p.height, greaterThan(2));
        final line = SurfaceHitBuffer();
        expect(
          p.hitTestSelection(
            1,
            3,
            line,
            granularity: SelectionGranularity.line,
          ),
          isTrue,
        );
        expect((line.from, line.to), (8, 23));
      },
    );

    test('answers the ends of the text above and below it', () {
      final p = para('one\ntwo');
      final above = SurfaceHitBuffer();
      expect(p.hitTestSelection(2, -3, above), isTrue);
      expect(above.from, 0);
      final below = SurfaceHitBuffer();
      expect(p.hitTestSelection(2, 9, below), isTrue);
      expect(below.to, 7);
    });

    test('answers nothing for a text with nothing in it', () {
      expect(para('').hitTestSelection(0, 0, SurfaceHitBuffer()), isFalse);
    });

    test('makes a place of a hit only where it is asked for', () {
      final p = para('one two');
      final hit = SurfaceHitBuffer();
      p.hitTestSelection(5, 0, hit);
      expect(p.anchorOf(hit, hit.from), const TextAnchor(5));
      expect(p.anchorOf(hit, hit.to), const TextAnchor(6));
    });
  });

  group('writeSelectedText', () {
    test('writes the range into the sink without the rest', () {
      expect(written(para('one two three'), 4, 7), 'two');
    });

    test('leaves out the blanks that end a line when it trims', () {
      final p = para('ab  \ncd  ');
      expect(written(p, 0, 9, trim: true), 'ab\ncd');
      expect(written(p, 0, 9), 'ab  \ncd  ');
    });

    test('keeps the blanks inside what is selected where text follows', () {
      expect(written(para('ab  '), 0, 4, trim: true), 'ab');
      expect(written(para('ab  cd'), 0, 3, trim: true), 'ab ');
      expect(written(para('ab  cd'), 0, 5, trim: true), 'ab  c');
    });

    test('stops at a number of bytes of UTF-8, at a character', () {
      final p = para('aé世😀z', width: 40);
      expect(written(p, 0, 6, maxBytes: 3), 'aé');
      expect(written(p, 0, 6, maxBytes: 6), 'aé世');
      expect(written(p, 0, 6, maxBytes: 9), 'aé世');
      expect(written(p, 0, 6, maxBytes: 10), 'aé世😀');
      expect(written(p, 0, 6, maxBytes: 100), 'aé世😀z');
    });

    test('a high surrogate without its low one counts as the U+FFFD it is '
        'written as, and the character after it is counted too', () {
      String cut(int maxBytes) {
        final out = StringBuffer();
        writeSelectedTextRange(
          'a\uD83D\u00e9',
          0,
          3,
          out,
          trim: false,
          maxBytes: maxBytes,
        );
        return '$out';
      }

      expect(cut(4), 'a\uD83D');
      expect(cut(5), 'a\uD83D', reason: 'the é makes 6');
      expect(cut(6), 'a\uD83D\u00e9');
    });
  });

  group('applySelection', () {
    test(
      'leaves the spans as they were given, and takes the selection off',
      () {
        final spans = [('one two', const Pen())];
        final p = RenderParagraph(spans)
          ..layout(const BoxConstraints(maxWidth: 20, maxHeight: 5))
          ..applySelection(
            const SurfaceSelection(TextAnchor(2), TextAnchor(5)),
            red,
          );
        expect(p.spans, same(spans));
        expect(p.debugDiffFromFresh(), isNull);
        p.applySelection(null, red);
        expect(p.spans, same(spans));
        expect(p.debugDiffFromFresh(), isNull);
      },
    );

    test('keeps the selection across new spans, over the end of a shorter '
        'text as far as it goes', () {
      final p = para('one two')
        ..applySelection(
          const SurfaceSelection(TextAnchor(4), TextAnchor(7)),
          red,
        );
      final next = [('one tw', const Pen())];
      p.spans = next;
      expect(p.spans, same(next));
      expect(p.debugDiffFromFresh(), isNull);
      expect(written(p, 4, 6), 'tw');
    });

    test('an empty or reversed selection selects nothing', () {
      final p = para('one two');
      final spans = p.spans;
      p.applySelection(
        const SurfaceSelection(TextAnchor(3), TextAnchor(3)),
        red,
      );
      expect(p.spans, same(spans));
    });
  });

  group('offsets into the text it writes', () {
    test('map to its places as far as they go, and back', () {
      final p = para('one two');
      expect(p.anchorAtOffset(3), const TextAnchor(3));
      expect(p.anchorAtOffset(-4), const TextAnchor(0));
      expect(p.anchorAtOffset(99), const TextAnchor(7));
      expect(p.offsetOfAnchor(const TextAnchor(5)), 5);
    });
  });

  group('penOver and CountingSink', () {
    test('a pen over another: its colors win, the attributes of both are '
        'drawn', () {
      final merged = penOver(
        const Pen(fg: Color.red, attrs: Attr.bold),
        const Pen(bg: Color.blue, attrs: Attr.italic),
      );
      expect(merged.fg, Color.red);
      expect(merged.bg, Color.blue);
      expect(merged.attrs, Attr.bold | Attr.italic);
    });

    test('count the bytes of UTF-8 written through them', () {
      final out = StringBuffer();
      final sink = CountingSink(out)
        ..write('a')
        ..write('\u00e9')
        ..write('\u20ac')
        ..write('\u{1F600}');
      expect(sink.bytes, 1 + 2 + 3 + 4);
      expect('$out', 'a\u00e9\u20ac\u{1F600}');
    });

    test('count a pair split across two writes as one character, and a '
        'lone surrogate as the U+FFFD it is written as', () {
      final split = CountingSink(StringBuffer())
        ..write('\uD83D')
        ..write('\uDE00');
      expect(split.bytes, utf8.encode('\u{1F600}').length);
      for (final s in ['\uD83D\u00e9', '\uDE00', '\uD83D']) {
        expect(
          (CountingSink(StringBuffer())..write(s)).bytes,
          utf8.encode(s).length,
          reason: s.codeUnits.toString(),
        );
      }
    });
  });
}
