// A TextPainter keeps what few texts use (bidi levels, the selection,
// overlays and their damage, an edit's bookkeeping) in a side object made on
// first use. A plain text, laid out, painted, resized, changed and cut with
// an ellipsis, never makes it; each feature that needs it does.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

const plain = Pen();
const red = Pen(fg: Color.rgb(200, 0, 0));
final seg = TextSegmenter();

void paintOn(TextPainter p, {int w = 12}) {
  final surface = Surface(w, 4);
  p.paint(Canvas(surface, StyleTable(), GlyphTable()), 0, 0);
}

const box = BoxConstraints(maxWidth: 12, maxHeight: 4);
const narrow = BoxConstraints(maxWidth: 8, maxHeight: 4);
const tiny = BoxConstraints(maxWidth: 6, maxHeight: 4);

void main() {
  test('a plain text never makes the side object', () {
    final p = TextPainter([('hello wide world, a text of two lines', plain)])
      ..layout(box, segmenter: seg);
    paintOn(p);
    p.layout(narrow, segmenter: seg);
    paintOn(p);
    p
      ..spans = [('another text', red)]
      ..layout(narrow, segmenter: seg);
    paintOn(p);
    p
      ..spans = [('another text, edited', red)]
      ..layout(narrow, segmenter: seg);
    paintOn(p);
    p
      ..overflow = TextOverflow.ellipsis
      ..maxLines = 1
      ..layout(tiny, segmenter: seg);
    paintOn(p);
    p
      ..overlays = const []
      ..clearSelection();
    expect(p.selectionStart, 0);
    expect(p.selectionEnd, 0);
    expect(p.debugHasCold, isFalse);
  });

  test('a selection, overlays and a visual-order text make it', () {
    final s = TextPainter([('select me', plain)])
      ..layout(box, segmenter: seg)
      ..setSelection(1, 4, red);
    paintOn(s);
    expect((s.selectionStart, s.selectionEnd), (1, 4));
    expect(s.debugHasCold, isTrue);
    s.clearSelection();
    expect((s.selectionStart, s.selectionEnd), (0, 0));

    final o = TextPainter([('overlaid', plain)])
      ..layout(box, segmenter: seg)
      ..overlays = const [TextStyleOverlay(0, 3, red)];
    paintOn(o);
    expect(o.debugHasCold, isTrue);

    final b = TextPainter([('abc \u05d0\u05d1\u05d2', plain)])
      ..layout(box, segmenter: seg, order: TextOrder.visual);
    paintOn(b);
    expect(b.debugHasCold, isTrue);
  });
}
