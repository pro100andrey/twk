// A repaint boundary that keeps an underlay paints over what its parent
// painted under it, also when it repaints on its own: the cells' styles
// it marked once (a selection) do not stay, the parent's background
// shows; where its parent has not painted since it moved, nothing is put
// back. One that keeps none keeps its old cells' colors.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

/// A row of [text] over what is under it, with no background of its own:
/// its first cell marked with [mark] while [marked].
final class _Leaf extends RenderObject {
  _Leaf(this.text, this.ink, this.mark, {required this.underlay});

  String text;
  final int ink;
  final int mark;
  final bool underlay;
  var marked = false;

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get keepsUnderlay => underlay;

  @override
  void performLayout(BoxConstraints c) {
    width = c.maxWidth;
    height = 1;
  }

  @override
  void paint(PaintContext ctx) {
    ctx.canvas
      ..fill(0, 0, width, height, ink)
      ..text(0, 0, text, ink);
    if (marked) {
      ctx.canvas.fill(0, 0, 1, 1, mark);
    }
  }
}

/// [leaf] on a box of [background], a column in, on a screen 10 × 3.
final class _View {
  _View({required bool underlay}) : screen = Screen(10, 3) {
    final styles = screen.styles;
    background = styles.pen(const Pen(bg: Color.rgb(0x22, 0x25, 0x2c)));
    leaf = _Leaf(
      'ab',
      styles.pen(const Pen(fg: Color.rgb(0xe6, 0xe8, 0xeb))),
      styles.pen(const Pen(bg: Color.rgb(0x2b, 0x45, 0x66))),
      underlay: underlay,
    );
    box = RenderBox(pen: background, padX: 1, padY: 1, child: leaf);
    owner = PipelineOwner(() {}, segmenter: screen.canvas.segmenter)
      ..root = box;
  }

  final Screen screen;
  late final int background;
  late final _Leaf leaf;
  late final RenderBox box;
  late final PipelineOwner owner;

  void frame() => owner
    ..flushLayout(10, 3)
    ..flushPaint(
      PaintContext(screen.canvas, screen.surface, screen.presenter),
    );

  /// The background of the cell [x], [y].
  Color bgAt(int x, int y) =>
      screen.styles.bgOf(StyleId(screen.surface.styleAt(y * 10 + x)));
}

const _box = Color.rgb(0x22, 0x25, 0x2c);
const _mark = Color.rgb(0x2b, 0x45, 0x66);

void main() {
  PipelineOwner.debugCheckIntrinsicsByDefault = true;
  test("on its parent's background, painted with it and on its own", () {
    final v = _View(underlay: true)..frame();
    expect(v.bgAt(1, 1), _box);
    expect(v.bgAt(5, 1), _box);
    v.leaf
      ..marked = true
      ..markNeedsPaint();
    v.frame();
    expect(v.bgAt(1, 1), _mark);
    // repainted on its own, unmarked: the box's background again
    v.leaf
      ..marked = false
      ..text = 'abc'
      ..markNeedsPaint();
    v.frame();
    expect(v.bgAt(1, 1), _box);
    expect(v.bgAt(2, 1), _box);
  });

  test('without an underlay its old colors stay: why it is kept', () {
    final v = _View(underlay: false)..frame();
    v.leaf
      ..marked = true
      ..markNeedsPaint();
    v.frame();
    v.leaf
      ..marked = false
      ..markNeedsPaint();
    v.frame();
    expect(v.bgAt(1, 1), _mark);
  });

  test("follows its parent's background when the parent repaints", () {
    final v = _View(underlay: true)..frame();
    v.box.pen = v.screen.styles.pen(const Pen(bg: Color.rgb(9, 9, 9)));
    v.frame();
    v.leaf
      ..text = 'x'
      ..markNeedsPaint();
    v.frame();
    expect(v.bgAt(1, 1), const Color.rgb(9, 9, 9));
    expect(v.bgAt(4, 1), const Color.rgb(9, 9, 9));
  });

  test('a computed style held only by the underlay survives a style sweep', () {
    final old = Screen.sweepFloor;
    Screen.sweepFloor = 0;
    addTearDown(() => Screen.sweepFloor = old);
    final screen = Screen(10, 1);
    final styles = screen.styles;
    final leaf = _Whole(styles.pen(const Pen(bg: Color.rgb(0x2b, 0x45, 0x66))));
    // a blend over the default background: a style no pen has
    final box = RenderBox(
      pen: styles.pen(const Pen(bg: Color.rgb(0x22, 0x25, 0x2c))),
      child: RenderBox(
        pen: styles.pen(const Pen(bg: Color.rgb(250, 10, 10), bgAlpha: 90)),
        child: leaf,
      ),
    );
    final owner = PipelineOwner(() {}, segmenter: screen.canvas.segmenter)
      ..root = box;
    void frame() => owner
      ..flushLayout(10, 1)
      ..flushPaint(
        PaintContext(screen.canvas, screen.surface, screen.presenter),
      );
    Color bgAt() => styles.bgOf(StyleId(screen.surface.styleAt(0)));
    frame();
    final blended = bgAt();
    expect(blended, isNot(_mark));
    leaf
      ..marked = true
      ..markNeedsPaint();
    frame();
    expect(bgAt(), _mark);
    // the surface holds no cell of the blend now: only the underlay does
    final sweeps = styles.sweeps;
    screen.sweepIfDue();
    expect(styles.sweeps, sweeps + 1);
    // styles that take the ids it freed
    for (var i = 0; i < 8; i++) {
      styles.style(bg: Color.rgb(i + 1, 3, 4));
    }
    leaf
      ..marked = false
      ..markNeedsPaint();
    frame();
    expect(bgAt(), blended);
  });

  test('underlay keeper is registered on each surface painted', () {
    final screen1 = Screen(10, 1);
    final styles = screen1.styles;
    final glyphs = screen1.glyphs;
    final surface2 = Surface(10, 1);
    final canvas2 = Canvas(
      surface2,
      styles,
      glyphs,
      segmenter: screen1.canvas.segmenter,
    );
    final presenter2 = Presenter(10, 1, styles, glyphs);
    final boxPen = styles.pen(const Pen(bg: Color.rgb(0x22, 0x25, 0x2c)));
    final markPen = styles.pen(const Pen(bg: Color.rgb(0x2b, 0x45, 0x66)));
    final leaf = _Whole(markPen);
    final box = RenderBox(pen: boxPen, child: leaf);
    final owner = PipelineOwner(() {}, segmenter: screen1.canvas.segmenter)
      ..root = box;

    void paintTo(Canvas c, Surface s, Presenter p) => owner
      ..flushLayout(10, 1)
      ..flushPaint(PaintContext(c, s, p));

    Color bgAt(Surface s) => styles.bgOf(StyleId(s.styleAt(0)));

    paintTo(screen1.canvas, screen1.surface, screen1.presenter);
    expect(bgAt(screen1.surface), const Color.rgb(0x22, 0x25, 0x2c));

    box.markNeedsPaint();
    paintTo(canvas2, surface2, presenter2);
    expect(bgAt(surface2), const Color.rgb(0x22, 0x25, 0x2c));

    leaf
      ..marked = true
      ..markNeedsPaint();
    paintTo(canvas2, surface2, presenter2);
    expect(bgAt(surface2), const Color.rgb(0x2b, 0x45, 0x66));

    // Confirm surface2 registered its own CellKeeper: sweep marks underlay
    // style even after screen1's surface is cleared and leaf covers cell 0.
    screen1.canvas.fill(0, 0, 10, 1, 0);
    styles.sweepWordRows((row) {
      row(surface2.words);
      surface2.markKept(row);
    });
    expect(styles.sweeps, 1);

    leaf
      ..marked = false
      ..markNeedsPaint();
    paintTo(canvas2, surface2, presenter2);
    expect(bgAt(surface2), const Color.rgb(0x22, 0x25, 0x2c));
  });
}

/// One row over what is under it: nothing of its own, or [mark] whole.
final class _Whole extends RenderObject {
  _Whole(this.mark);

  final int mark;
  var marked = false;

  @override
  bool get isRepaintBoundary => true;

  @override
  bool get keepsUnderlay => true;

  @override
  void performLayout(BoxConstraints c) {
    width = c.maxWidth;
    height = 1;
  }

  @override
  void paint(PaintContext ctx) {
    if (marked) {
      ctx.canvas.fill(0, 0, width, height, mark);
    }
  }
}
