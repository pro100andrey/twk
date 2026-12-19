// A render object holds the record of what it seldom has (RenderObject's
// cold record) only once it has something: writing a default into it, the
// keepers' cap put back to 16 after the list was cleared, the underlay's
// origin and size at zero, does not make one.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

// the objects with a cold record, the paragraphs not counted: those keep an
// underlay, which is what the record is for
int _cold(RenderObject o) {
  var n = o is! RenderParagraph && o.debugHasColdRecord ? 1 : 0;
  o.visitChildren((c) => n += _cold(c));
  return n;
}

void main() {
  test('objects that listed keepers and forgot them have no cold record', () {
    final styles = StyleTable();
    final glyphs = GlyphTable();
    final surface = Surface(40, 20);
    final canvas = Canvas(surface, styles, glyphs);
    final presenter = Presenter(40, 20, styles, glyphs);
    final pen = styles.pen(const Pen(bg: Color.rgb(16, 18, 24)));
    final panels = [
      for (var i = 0; i < 8; i++)
        RenderBox(
          pen: pen,
          boundary: true,
          child: RenderParagraph([
            ('word ' * 6, const Pen()),
          ], keepsPaint: true),
        ),
    ];
    final root = RenderBox(
      pen: pen,
      boundary: true,
      child: RenderColumn([for (final p in panels) (p, 2)]),
    );
    final owner = PipelineOwner(() {}, segmenter: canvas.segmenter)
      ..root = root
      ..debugRelayoutHighlight = true;
    final ctx = PaintContext(canvas, surface, presenter);
    for (var i = 0; i < 3; i++) {
      owner.markAllDirty();
      canvas.surface = surface;
      owner
        ..flushLayout(40, 20)
        ..flushPaint(ctx);
    }
    expect(_cold(root), 0);
  });
}
