// What a SelectionArea does with a SelectableSurface: its places, its pen,
// the text it writes, the drag it is told of, and what a Text under the area
// is spared (a build for each change of the selection).
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show Pen, RenderParagraph;
import 'package:twk_test/twk_test.dart';

/// [lines] painted after a gutter of their numbers; a surface that says its
/// places without building its text.
final class Doc extends LeafRenderObjectWidget {
  const Doc(this.lines, {this.rows, this.pane, super.key});

  final List<String> lines;
  final int? rows;
  final int? pane;

  @override
  RenderDoc createRenderObject(BuildContext context) =>
      lastDoc = RenderDoc(lines, rows, pane);

  @override
  void updateRenderObject(BuildContext context, RenderDoc renderObject) {}
}

RenderDoc? lastDoc;

const gutter = 3;

final class RenderDoc extends RenderObject with SelectableSurface {
  RenderDoc(this.lines, this.rows, this.pane) {
    var at = 0;
    for (final l in lines) {
      starts.add(at);
      at += l.length + 1;
    }
    length = at - 1;
  }

  final List<String> lines;
  final int? rows;
  final int? pane;
  final starts = <int>[];
  late final int length;
  var top = 0;

  // what the area asked of it
  var joins = 0;
  final applied = <(SurfaceSelection?, Pen)>[];
  final drags = <bool>[];
  final scrolls = <(int, int)>[];
  final locks = <int?>[];
  var anchors = 0;

  // the callbacks the area walked it with, one for each walk
  final walkedWith = <Function>[];

  @override
  void visitNestedSelectables(
    void Function(SelectableSurface surface, int dx, int dy) visit,
  ) => walkedWith.add(visit);

  String get text {
    joins++;
    return lines.join('\n');
  }

  @override
  int? get paneId => pane;

  @override
  SelectionAnchor anchorOf(SurfaceHitBuffer hit, int offset) {
    anchors++;
    return TextAnchor(offset);
  }

  @override
  bool get hasSelectableContent => lines.isNotEmpty;

  @override
  SelectionAnchor? get firstSelectionAnchor => const TextAnchor(0);

  @override
  SelectionAnchor? get lastSelectionAnchor => TextAnchor(length);

  @override
  bool hitTestSelection(
    int x,
    int y,
    SurfaceHitBuffer into, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    locks.add(paneLock);
    final row = y + top;
    final (start, end) = switch (row) {
      < 0 => (0, 0),
      _ when row >= lines.length => (length, length),
      _ => _cell(row, x - gutter),
    };
    into.set(start, end, paneId: pane);
    switch (granularity) {
      case SelectionGranularity.word when start < end && words != null:
        words(text, into);
      case SelectionGranularity.line when row >= 0 && row < lines.length:
        into.set(starts[row], starts[row] + lines[row].length, paneId: pane);
      case _:
    }
    return true;
  }

  (int, int) _cell(int row, int column) {
    final start = starts[row];
    if (column < 0) {
      return (start, start);
    }
    if (column >= lines[row].length) {
      final next = row + 1 < lines.length ? starts[row + 1] : length;
      return (next, next);
    }
    return (start + column, start + column + 1);
  }

  var _selection = const (0, 0);
  var _pen = const Pen();

  @override
  void applySelection(SurfaceSelection? selection, Pen pen) {
    applied.add((selection, pen));
    _selection = selection == null
        ? const (0, 0)
        : (
            (selection.start as TextAnchor).offset,
            (selection.end as TextAnchor).offset,
          );
    _pen = pen;
    markNeedsPaint();
  }

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) => writeSelectedTextRange(
    text,
    (selection.start as TextAnchor).offset,
    (selection.end as TextAnchor).offset,
    out,
    trim: trimTrailingBlanks,
    maxBytes: maxBytes,
  );

  @override
  bool scrollSelectionBy(int rows, int columns) {
    scrolls.add((rows, columns));
    final shown = this.rows;
    if (shown == null || rows == 0) {
      return false;
    }
    final to = (top + rows).clamp(0, lines.length - shown);
    if (to == top) {
      return false;
    }
    top = to;
    markNeedsPaint();
    return true;
  }

  @override
  void onSelectionDragChanged(bool active) => drags.add(active);

  @override
  void performLayout(BoxConstraints c) {
    width = c.constrainWidth(gutter + 10);
    height = c.constrainHeight(rows ?? lines.length);
  }

  @override
  void paint(PaintContext ctx) {
    final canvas = ctx.canvas;
    for (var i = 0; i < height; i++) {
      final row = i + top;
      if (row >= lines.length) {
        break;
      }
      canvas.text(0, i, '${row + 1}'.padLeft(gutter - 1), 0);
      for (var c = 0; c < lines[row].length; c++) {
        final at = starts[row] + c;
        final selected = at >= _selection.$1 && at < _selection.$2;
        canvas.text(
          gutter + c,
          i,
          lines[row][c],
          selected ? canvas.styles.pen(_pen) : 0,
        );
      }
    }
  }
}

Widget area(
  List<String> copies,
  List<Widget> children, {
  SelectionAreaController? controller,
  bool copyOnRelease = true,
  Duration multiClickInterval = const Duration(milliseconds: 300),
}) => SelectionArea(
  onCopy: copies.add,
  controller: controller,
  copyOnRelease: copyOnRelease,
  multiClickInterval: multiClickInterval,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: children,
  ),
);

Future<void> drag(
  TwkTester t,
  (int, int) from,
  List<(int, int)> through,
) async {
  await t.mouse(MouseKind.down, from.$1, from.$2);
  for (final (x, y) in through) {
    await t.mouse(MouseKind.drag, x, y);
  }
  final (x, y) = through.last;
  await t.mouse(MouseKind.up, x, y);
  await t.pump();
}

String marked(TwkTester t, int y, int width) => [
  for (var x = 0; x < width; x++)
    if (t.vt.cell(x, y).bg == const Color.indexed(237).value) 'x' else '.',
].join();

void main() {
  group('a SelectableSurface', () {
    testTwk('is selected across with the Texts in the order of the tree, '
        'painted in the selection pen and copied from its anchors', (t) async {
      final copies = <String>[];
      await t.pumpWidget(
        Theme.terminal(
          child: area(copies, const [
            Text('head'),
            Doc(['one two', 'three']),
            Text('tail'),
          ]),
        ),
        size: (14, 5),
      );
      await drag(t, (2, 0), [(5, 1), (1, 3)]);
      expect(copies, ['ad\none two\nthree\nta']);
      expect(marked(t, 0, 6), '..xx..');
      expect(marked(t, 1, 12), '...xxxxxxx..');
      expect(marked(t, 2, 12), '...xxxxx....');
      expect(marked(t, 3, 6), 'xx....');
      final applied = lastDoc!.applied;
      expect(applied.last.$1, isNotNull);
      expect(applied.last.$2.bg, const Color.indexed(237));
    });

    testTwk('is asked for its text only when it is copied, and is painted '
        'again without a build of the Text above it', (t) async {
      final controller = SelectionAreaController();
      addTearDown(controller.dispose);
      final copies = <String>[];
      await t.pumpWidget(
        Theme.terminal(
          child: area(
            copies,
            const [
              Text('head'),
              Doc(['one two', 'three']),
            ],
            controller: controller,
            copyOnRelease: false,
          ),
        ),
        size: (14, 4),
      );
      final doc = lastDoc!;
      final paragraph = t.renderObject<RenderParagraph>(
        find.byType(Text).first,
      );
      final spans = paragraph.spans;
      await drag(t, (1, 0), [(5, 1), (4, 2)]);
      expect(doc.joins, 0, reason: 'nothing of its text was built');
      expect(paragraph.spans, same(spans), reason: 'the Text was not built');
      expect(controller.text, 'ead\none two\nth');
      expect(doc.joins, 1);
    });

    testTwk('is asked for a place only of what is kept: the press, and the '
        'one end of the selection a move takes from its hit', (t) async {
      await t.pumpWidget(
        Theme.terminal(
          child: area(<String>[], const [
            Doc(['one two three', 'four']),
          ]),
        ),
        size: (20, 2),
      );
      final doc = lastDoc!;
      final hit = SurfaceHitBuffer();
      for (var x = 0; x < 8; x++) {
        expect(doc.hitTestSelection(x, 0, hit), isTrue);
      }
      expect(doc.anchors, 0, reason: 'a hit alone makes no place');
      await t.mouse(MouseKind.down, gutter, 0);
      expect(doc.anchors, 2, reason: 'the press keeps both ends of its cell');
      for (var x = 1; x <= 5; x++) {
        await t.mouse(MouseKind.drag, gutter + x, 0);
        expect(
          doc.anchors,
          2 + x,
          reason: "a move makes the one end that is not the anchor's",
        );
      }
      await t.mouse(MouseKind.up, gutter + 5, 0);
    });

    testTwk('is walked by the area with one callback however many frames '
        'the drag takes: a move makes no closure', (t) async {
      await t.pumpWidget(
        Theme.terminal(
          child: area(<String>[], const [
            Doc(['one two', 'three']),
          ]),
        ),
        size: (14, 2),
      );
      final doc = lastDoc!;
      await t.mouse(MouseKind.down, 4, 0);
      for (final x in [5, 6, 7, 8, 9]) {
        await t.mouse(MouseKind.drag, x, 0);
        await t.pump();
      }
      await t.mouse(MouseKind.up, 9, 0);
      // a walk for the press and one for each frame of the moves
      expect(doc.walkedWith.length, greaterThan(3));
      for (final visit in doc.walkedWith) {
        expect(visit, same(doc.walkedWith.first));
      }
    });

    testTwk('is told that a drag that selects in it starts and ends, once '
        'each', (t) async {
      final copies = <String>[];
      await t.pumpWidget(
        Theme.terminal(
          child: area(copies, const [
            Doc(['one two', 'three']),
          ]),
        ),
        size: (14, 2),
      );
      await drag(t, (4, 0), [(6, 0), (8, 0), (5, 1)]);
      expect(lastDoc!.drags, [true, false]);
    });

    testTwk('selects by words and lines with the area rule, and holds a '
        'drag to the pane the press was in', (t) async {
      final copies = <String>[];
      await t.pumpWidget(
        Theme.terminal(
          child: area(copies, const [
            Doc(['one two', 'three'], pane: 7),
          ]),
        ),
        size: (14, 2),
      );
      await t.click(8, 0);
      await t.click(8, 0);
      expect(copies.last, 'two');
      await t.pump(const Duration(milliseconds: 400));
      await t.click(5, 1);
      await t.click(5, 1);
      await t.click(5, 1);
      expect(copies.last, 'three');
      await t.pump(const Duration(milliseconds: 400));
      await drag(t, (4, 0), [(6, 1)]);
      expect(lastDoc!.locks.take(1), [null]);
      expect(lastDoc!.locks.last, 7, reason: 'the pane of the press');
    });

    testTwk('scrolls itself by a drag past its edge: the rows and the '
        'columns it is past', (t) async {
      final copies = <String>[];
      await t.pumpWidget(
        Theme.terminal(
          child: area(copies, const [
            Doc(['a', 'b', 'c', 'd', 'e', 'f'], rows: 3),
          ]),
        ),
        size: (14, 6),
      );
      await t.mouse(MouseKind.down, 4, 1);
      await t.mouse(MouseKind.drag, 4, 5);
      expect(lastDoc!.scrolls.first, (3, 0));
      await t.mouse(MouseKind.up, 4, 5);
    });
  });

  group('a SelectionArea', () {
    testTwk('gives the interval of its multi-click to the links below', (
      t,
    ) async {
      late Duration interval;
      await t.pumpWidget(
        SelectionArea(
          multiClickInterval: const Duration(seconds: 2),
          child: Builder(
            builder: (context) {
              interval = MultiClickScope.intervalOf(context);
              return const Text('x');
            },
          ),
        ),
        size: (4, 1),
      );
      expect(interval, const Duration(seconds: 2));
    });
  });
}
