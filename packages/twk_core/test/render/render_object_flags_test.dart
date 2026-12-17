// A render object keeps its flags in one word and its rare state in a side
// object: one flag changing must leave the others as they were, through a
// layout that throws and its recovery, a mark for layout that drops the
// cached intrinsic sizes, and the keepers of paint past their first cap.
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';

/// A boundary that fills the room it gets; throws in layout while [fail].
final class Probe extends RenderObject {
  Probe([this.pen = 0]);

  final int pen;
  var fail = false;
  var asked = 0;

  @override
  bool get isRepaintBoundary => true;

  @override
  int computeMinIntrinsicWidth(int height) {
    asked++;
    return height % 4;
  }

  @override
  int computeMaxIntrinsicWidth(int height) => 7;

  @override
  void performLayout(BoxConstraints c) {
    if (fail) {
      throw StateError('probe');
    }
    width = c.maxWidth;
    height = c.maxHeight;
  }

  @override
  void paint(PaintContext ctx) =>
      ctx.canvas.fill(0, 0, width, height, pen, 0x78);
}

void main() {
  PipelineOwner.debugCheckIntrinsicsByDefault = false;

  test('each public flag changes alone', () {
    final o = Probe();
    expect(
      [o.paintedWhenCutOff, o.repaintedWhole, o.checkedBeforePaint],
      [false, false, false],
    );
    o.repaintedWhole = true;
    expect(
      [o.paintedWhenCutOff, o.repaintedWhole, o.checkedBeforePaint],
      [false, true, false],
    );
    o
      ..checkedBeforePaint = true
      ..paintedWhenCutOff = true
      ..repaintedWhole = false;
    expect(
      [o.paintedWhenCutOff, o.repaintedWhole, o.checkedBeforePaint],
      [true, false, true],
    );
    o
      ..checkedBeforePaint = false
      ..paintedWhenCutOff = false;
    expect(
      [o.paintedWhenCutOff, o.repaintedWhole, o.checkedBeforePaint],
      [false, false, false],
    );
  });

  test('flags and cached intrinsics survive a layout error and recovery', () {
    final reports = <String>[];
    final screen = Screen(10, 4);
    final owner = PipelineOwner(() {})
      ..onError = (object, phase, error, stack) => reports.add('$error');
    final o = Probe(screen.styles.pen(const Pen()))
      ..paintedWhenCutOff = true
      ..repaintedWhole = true;
    owner.root = o;
    void frame() => owner
      ..flushLayout(10, 4)
      ..flushPaint(
        PaintContext(screen.canvas, screen.surface, screen.presenter),
      );
    frame();
    expect(o.getMinIntrinsicWidth(2), 2);
    expect(o.getMinIntrinsicWidth(2), 2);
    expect(o.asked, 1, reason: 'the second answer is the cached one');
    expect(o.getMinIntrinsicWidth(3), 3);
    expect(o.asked, 2, reason: 'another extent is worked out again');
    expect(o.getMaxIntrinsicWidth(1), 7);
    expect(o.getMinIntrinsicWidth(3), 3);
    expect(o.asked, 2, reason: 'a kind asked after another keeps its own');

    o
      ..fail = true
      ..markNeedsLayout();
    frame();
    expect(reports, ['Bad state: probe']);
    expect(o.paintedWhenCutOff && o.repaintedWhole, isTrue);
    expect(o.checkedBeforePaint, isFalse);
    o.getMinIntrinsicWidth(3);
    expect(o.asked, 3, reason: 'the mark dropped the cached sizes');

    o
      ..fail = false
      ..markNeedsLayout();
    frame();
    expect(reports, hasLength(1), reason: 'recovered, nothing new reported');
    expect(o.paintedWhenCutOff && o.repaintedWhole, isTrue);
    expect(screen.glyphs.stringOf(screen.surface.glyphAt(0)), 'x');
  });

  test('more children that paint than the keepers list holds at first', () {
    final screen = Screen(10, 4);
    final owner = PipelineOwner(() {});
    final children = [
      for (var i = 0; i < 70; i++) Probe(screen.styles.pen(const Pen())),
    ];
    owner.root = RenderColumn([for (final c in children) (c, 1)]);
    void frame() => owner
      ..flushLayout(10, 4)
      ..flushPaint(
        PaintContext(screen.canvas, screen.surface, screen.presenter),
      );
    for (var round = 0; round < 4; round++) {
      frame();
      for (final c in children.reversed.take(40)) {
        c.markNeedsPaint();
      }
      frame();
    }
    expect(screen.glyphs.stringOf(screen.surface.glyphAt(0)), 'x');
  });
}
