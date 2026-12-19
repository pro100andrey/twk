// TextPainter.setPackedRuns: styled runs as (end, pen index) words over one
// text, laid out and painted as the spans of the same texts and pens are.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const _palette = [
  Pen(fg: Color.rgb(1, 2, 3)),
  Pen(fg: Color.rgb(200, 10, 10), attrs: Attr.bold),
  Pen(fg: Color.rgb(10, 200, 10), bg: Color.rgb(5, 5, 50)),
];

final _seg = TextSegmenter();

/// [text] cut at [ends] (the last is the text's end), run k with pen k % 3.
({List<(String, Pen)> spans, Uint32List arena}) _cut(
  String text,
  List<int> ends, {
  int base = 0,
}) {
  final spans = <(String, Pen)>[];
  final arena = Uint32List(ends.length);
  var at = 0;
  for (var k = 0; k < ends.length; k++) {
    spans.add((text.substring(at, ends[k]), _palette[k % 3]));
    arena[k] = ((ends[k] + base) << 8) | (k % 3);
    at = ends[k];
  }
  return (spans: spans, arena: arena);
}

List<int> _ends(String text, int every) => [
  for (var i = every; i < text.length; i += every) i,
  text.length,
];

/// What a painter paints at [w] x [h]: cells and the styles' pens, per cell.
String _painted(TextPainter p, int w, int h) {
  final styles = StyleTable();
  final c = Canvas(Surface(w, h), styles, GlyphTable());
  p.paint(c, 0, 0);
  final b = StringBuffer();
  for (var i = 0; i < w * h; i++) {
    final g = c.surface.glyphAt(i);
    final id = StyleId(c.surface.styleAt(i));
    b.write('$g:${styles.fgOf(id)}:${styles.bgOf(id)}:${styles.attrsOf(id)} ');
  }
  return b.toString();
}

BoxConstraints _box(int w, int h) => BoxConstraints(maxWidth: w, maxHeight: h);

void _same(
  String text,
  List<int> ends, {
  int w = 12,
  int h = 6,
  TextWrap wrap = TextWrap.word,
  TextOverflow overflow = TextOverflow.clip,
  int? maxLines,
  int tab = 1,
  TextOrder order = TextOrder.logical,
  TextAlign align = TextAlign.left,
}) {
  final cut = _cut(text, ends);
  TextPainter make(List<(String, Pen)> spans) => TextPainter(
    spans,
    wrap: wrap,
    overflow: overflow,
    maxLines: maxLines,
    tabWidth: tab,
    align: align,
  );
  final a = make(cut.spans);
  final b = make(const [])..setPackedRuns(text, cut.arena, palette: _palette);
  for (final p in [a, b]) {
    p.layout(_box(w, h), segmenter: _seg, order: order);
  }
  final what = '${text.replaceAll('\n', r'\n')} / $ends';
  expect(b.width, a.width, reason: 'width of $what');
  expect(b.height, a.height, reason: 'height of $what');
  expect(b.lineCount, a.lineCount, reason: 'lines of $what');
  for (var r = 0; r < a.lineCount; r++) {
    expect(b.lineTextRange(r), a.lineTextRange(r), reason: 'row $r of $what');
  }
  expect(b.maxIntrinsicWidth(_seg), a.maxIntrinsicWidth(_seg));
  expect(b.minIntrinsicWidth(_seg), a.minIntrinsicWidth(_seg));
  expect(_painted(b, w, h), _painted(a, w, h), reason: 'paint of $what');
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      expect(b.textRangeAt(x, y), a.textRangeAt(x, y), reason: '($x, $y)');
    }
  }
  expect(b.debugDiffFromFresh(_seg), isNull);
}

const _texts = [
  'let answer = compute(42, "quoted"); // and a comment',
  'one two three four five six seven eight nine ten',
  'a\tb\tcd\tefgh\tijklmnop',
  'wide 你好世界 and emoji \u{1F600}\u{1F468}‍\u{1F469} x',
  'éé combining and \u{1F1FA}\u{1F1E6} flags',
  'line one\nline two is a longer line\n\nlast',
  'abc אבג def דה ghi الع jk',
  '',
  'x',
];

void main() {
  group('the same as spans', () {
    for (final text in _texts) {
      for (final every in [1, 2, 3, 7, 1000]) {
        final ends = _ends(text, every);
        test('${text.length} units in runs of $every', () {
          _same(text, ends);
          _same(text, ends, wrap: TextWrap.none);
          _same(text, ends, wrap: TextWrap.grapheme, w: 7);
          _same(
            text,
            ends,
            wrap: TextWrap.none,
            overflow: TextOverflow.ellipsis,
            w: 9,
            maxLines: 2,
          );
          _same(text, ends, overflow: TextOverflow.ellipsis, maxLines: 2);
          _same(text, ends, tab: 4, wrap: TextWrap.none);
          _same(text, ends, tab: 4, w: 8, h: 8);
          _same(text, ends, order: TextOrder.visual);
          _same(text, ends, order: TextOrder.visual, w: 8, h: 8);
          _same(text, ends, align: TextAlign.right, w: 30);
        });
      }
    }

    test('a cluster across the end of a run is cut as the spans cut it', () {
      const text = 'xéy\u{1F468}‍\u{1F469}z';
      for (final ends in [
        [2, 3, 4, 6, 7, 9, 10],
        [2, 10],
        [1, 3, 6, 10],
      ]) {
        _same(text, ends);
        _same(text, ends, wrap: TextWrap.grapheme, w: 3);
      }
    });

    test('the text past the last end is the pen of index 0', () {
      const text = 'abcdef';
      final p = TextPainter(const [])
        ..setPackedRuns(
          text,
          Uint32List.fromList([(3 << 8) | 1]),
          palette: _palette,
        );
      expect(p.spans, [('abc', _palette[1]), ('def', _palette[0])]);
    });

    test('runs of no text and ends going back are skipped', () {
      const text = 'abcdef';
      final p = TextPainter(const [])
        ..setPackedRuns(
          text,
          Uint32List.fromList([
            (0 << 8) | 1,
            (2 << 8) | 1,
            (2 << 8) | 2,
            (1 << 8) | 2,
            (4 << 8) | 2,
            (99 << 8) | 0,
          ]),
          palette: _palette,
        );
      expect(p.spans, [
        ('ab', _palette[1]),
        ('cd', _palette[2]),
        ('ef', _palette[0]),
      ]);
    });
  });

  group('a window', () {
    test('the runs are offsets of the source, cut by baseOffset', () {
      const source = 'let answer = compute(42, "quoted"); // end';
      final ends = _ends(source, 5);
      final whole = _cut(source, ends);
      final from = source.indexOf('compute');
      const text = 'compute(42, "quoted");';
      final arena = whole.arena;
      final win = TextPainter(const [])
        ..setPackedRuns(
          text,
          arena,
          palette: _palette,
          baseOffset: from,
        );
      // the spans of the source's runs over the window, cut by hand
      final want = <(String, Pen)>[];
      var at = 0;
      for (var k = 0; k < ends.length; k++) {
        final lo = at < from ? from : at;
        final hi = ends[k] > from + text.length ? from + text.length : ends[k];
        if (lo < hi) {
          want.add((source.substring(lo, hi), _palette[k % 3]));
        }
        at = ends[k];
      }
      expect(win.spans, want);
      final plain = TextPainter(want, wrap: TextWrap.none)
        ..layout(_box(40, 2), segmenter: _seg);
      win
        ..wrap = TextWrap.none
        ..layout(_box(40, 2), segmenter: _seg);
      expect(_painted(win, 40, 2), _painted(plain, 40, 2));
    });

    test('the arena slice is read from runOffset for runCount', () {
      const text = 'abcdef';
      final arena = Uint32List.fromList([
        (9 << 8) | 2,
        (3 << 8) | 1,
        (6 << 8) | 2,
        (9 << 8) | 0,
      ]);
      final p = TextPainter(const [])
        ..setPackedRuns(
          text,
          arena,
          palette: _palette,
          runOffset: 1,
          runCount: 2,
        );
      expect(p.spans, [('abc', _palette[1]), ('def', _palette[2])]);
    });

    test('the arena is copied: writing to it later changes nothing', () {
      const text = 'abcdef';
      final arena = Uint32List.fromList([(3 << 8) | 1, (6 << 8) | 2]);
      final p = TextPainter(const [])
        ..setPackedRuns(text, arena, palette: _palette);
      arena.fillRange(0, 2, 0);
      expect(p.spans, [('abc', _palette[1]), ('def', _palette[2])]);
    });
  });

  group('changes', () {
    TextPainter laid(String text, List<int> ends, {int w = 10}) {
      final p = TextPainter(const [])
        ..setPackedRuns(text, _cut(text, ends).arena, palette: _palette)
        ..layout(_box(w, 6), segmenter: _seg)
        ..takeInvalidation();
      return p;
    }

    test('the same text and runs invalidate nothing', () {
      const text = 'let x = 1; let y = 2;';
      final p = laid(text, _ends(text, 4))
        ..setPackedRuns(
          String.fromCharCodes(text.codeUnits),
          _cut(text, _ends(text, 4)).arena,
          palette: _palette,
        );
      expect(p.takeInvalidation(), TextInvalidation.none);
    });

    test('other pens on the same runs only repaint, the clusters kept', () {
      const text = 'let x = 1; let y = 2;';
      final ends = _ends(text, 4);
      final p = laid(text, ends);
      final arena = _cut(text, ends).arena;
      arena[2] = (ends[2] << 8) | 2;
      arena[3] = (ends[3] << 8) | 1;
      p.setPackedRuns(text, arena, palette: _palette);
      expect(p.takeInvalidation(), TextInvalidation.paint);
      final fresh = TextPainter(const [])
        ..setPackedRuns(text, arena, palette: _palette)
        ..layout(_box(10, 6), segmenter: _seg);
      expect(_painted(p, 10, 6), _painted(fresh, 10, 6));
      expect(p.debugDiffFromFresh(_seg), isNull);
    });

    test('a palette with other pens repaints', () {
      const text = 'abcdef';
      final ends = [3, 6];
      final p = laid(text, ends);
      final other = [
        _palette[2],
        _palette[0],
        _palette[1],
      ];
      p.setPackedRuns(text, _cut(text, ends).arena, palette: other);
      expect(p.takeInvalidation(), TextInvalidation.paint);
      expect(p.spans, [('abc', other[0]), ('def', other[1])]);
    });

    test('other run ends or another text lay out again', () {
      const text = 'let x = 1; let y = 2;';
      final p = laid(text, _ends(text, 4))
        ..setPackedRuns(
          text,
          _cut(text, _ends(text, 5)).arena,
          palette: _palette,
        );
      expect(p.takeInvalidation(), TextInvalidation.layout);
      const next = 'let x = 12; let y = 2;';
      p.setPackedRuns(
        next,
        _cut(next, _ends(next, 5)).arena,
        palette: _palette,
      );
      expect(p.takeInvalidation(), TextInvalidation.layout);
      p.layout(_box(10, 6), segmenter: _seg);
      expect(p.debugDiffFromFresh(_seg), isNull);
      final fresh = TextPainter(_cut(next, _ends(next, 5)).spans)
        ..layout(_box(10, 6), segmenter: _seg);
      expect(_painted(p, 10, 6), _painted(fresh, 10, 6));
    });

    test('spans and packed runs follow each other', () {
      const text = 'abc def ghi';
      final cut = _cut(text, [3, 7, 11]);
      final p = TextPainter(cut.spans)
        ..layout(_box(5, 4), segmenter: _seg)
        ..takeInvalidation()
        ..setPackedRuns(text, cut.arena, palette: _palette);
      expect(p.takeInvalidation(), TextInvalidation.layout);
      p.layout(_box(5, 4), segmenter: _seg);
      final want = TextPainter(cut.spans)..layout(_box(5, 4), segmenter: _seg);
      expect(_painted(p, 5, 4), _painted(want, 5, 4));
      const other = 'xyz uvw';
      p.spans = [(other, _palette[1])];
      expect(p.takeInvalidation(), TextInvalidation.layout);
      p.layout(_box(5, 4), segmenter: _seg);
      final fresh = TextPainter([(other, _palette[1])])
        ..layout(_box(5, 4), segmenter: _seg);
      expect(_painted(p, 5, 4), _painted(fresh, 5, 4));
      expect(p.debugDiffFromFresh(_seg), isNull);
    });

    test('overlays lie over packed runs as over spans', () {
      const text = 'let answer = 42; // the rest';
      final cut = _cut(text, _ends(text, 5));
      const overlays = [
        TextStyleOverlay(4, 12, Pen(bg: Color.rgb(255, 255, 0), bgAlpha: 128)),
      ];
      final a = TextPainter(cut.spans, wrap: TextWrap.none)
        ..overlays = overlays
        ..layout(_box(40, 2), segmenter: _seg);
      final b = TextPainter(const [], wrap: TextWrap.none)
        ..setPackedRuns(text, cut.arena, palette: _palette)
        ..overlays = overlays
        ..layout(_box(40, 2), segmenter: _seg);
      expect(_painted(b, 40, 2), _painted(a, 40, 2));
    });

    test('text without bidi copies nothing for the resolver', () {
      const text = 'plain left to right text of some length';
      final p = TextPainter(const [])
        ..setPackedRuns(
          text,
          _cut(text, _ends(text, 3)).arena,
          palette: _palette,
        )
        ..layout(_box(10, 6), segmenter: _seg, order: TextOrder.visual);
      expect(p.debugBidiUnitsCopied, 0);
    });
  });
}
