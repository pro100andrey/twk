// The arrays a TextPainter keeps its lines in are sized for the first layout
// and grown by later ones (one line turned into several by a narrower
// width, several into one by a wider, a text edited into another). A
// painter taken through such a history must answer as one laid out fresh at
// the last width: size, lines, hit tests, selection, ellipsis, tabs, bidi
// and wide glyphs included.
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const plain = Pen();
const red = Pen(fg: Color.rgb(200, 0, 0));
final seg = TextSegmenter();

const pieces = [
  'a', 'b', 'hello', ' ', ' ', 'item number 7', '\t', '\n', '中文',
  'אבג', 'café', 'x́', '\u{1f600}', 'wordy-word', //
];

String randomText(Random r) {
  final n = r.nextInt(8);
  return [for (var i = 0; i < n; i++) pieces[r.nextInt(pieces.length)]].join();
}

/// Everything a caller can ask of a laid out painter, as one string.
String observe(TextPainter p, int w, int h) {
  final b = StringBuffer('${p.width}x${p.height} lines ${p.lineCount}\n');
  for (var i = 0; i < p.lineCount; i++) {
    b.writeln('line $i ${p.lineTextRange(i)}');
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w + 2; x++) {
      b.write('${p.textRangeAt(x, y)} ${p.cellAt(x, y)};');
    }
    b.writeln();
  }
  final surface = Surface(w + 2, h);
  final glyphs = GlyphTable();
  p.paint(Canvas(surface, StyleTable(), glyphs), 0, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w + 2; x++) {
      final c = surface.glyphAt(y * surface.width + x);
      b.write((c & kCont) == 0 ? glyphs.stringOf(c) : '~');
    }
    b.writeln('|');
  }
  return b.toString();
}

TextPainter make(
  String text,
  TextOverflow overflow,
  int? maxLines,
  int tab,
  Pen pen,
) => TextPainter([(text, pen)])
  ..overflow = overflow
  ..maxLines = maxLines
  ..tabWidth = tab;

void main() {
  test(
    'a painter taken through other widths and texts answers as a fresh one',
    () {
      final r = Random(7);
      for (var round = 0; round < 400; round++) {
        final text = randomText(r);
        final overflow =
            TextOverflow.values[r.nextInt(TextOverflow.values.length)];
        final maxLines = r.nextBool() ? null : 1 + r.nextInt(3);
        final tab = 1 + r.nextInt(8);
        final order = r.nextInt(4) == 0 ? TextOrder.visual : TextOrder.logical;
        final finalW = 1 + r.nextInt(30);
        const h = 6;
        BoxConstraints at(int w) => BoxConstraints(maxWidth: w, maxHeight: h);
        final used = make(randomText(r), overflow, maxLines, tab, plain);
        for (var k = 0; k < 1 + r.nextInt(4); k++) {
          used.layout(at(1 + r.nextInt(40)), segmenter: seg, order: order);
        }
        used
          ..spans = [(text, red)]
          ..layout(at(1 + r.nextInt(40)), segmenter: seg, order: order)
          ..layout(at(finalW), segmenter: seg, order: order);
        final fresh = make(text, overflow, maxLines, tab, red)
          ..layout(at(finalW), segmenter: seg, order: order);
        if (r.nextBool()) {
          used.setSelection(0, text.length ~/ 2, red);
          fresh.setSelection(0, text.length ~/ 2, red);
        }
        expect(
          observe(used, finalW, h),
          observe(fresh, finalW, h),
          reason:
              '${text.runes.toList()} $overflow $maxLines tab $tab '
              '$order width $finalW',
        );
      }
    },
  );
}
