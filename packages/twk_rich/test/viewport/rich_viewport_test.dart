// The viewport: a document scrolled through a pool of painters, rows of
// text drawn with no widget, panes side by side, tabs, a line too long for
// the window, an item highlight that moves, a widget item, inline mode in a
// scrollable around it, and a view that follows the end of a growing
// document.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show Pen, TextStyleOverlay;
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

DocPane pane(String text, {int id = 0, int gutter = 0, int tabWidth = 1}) =>
    DocPane(
      id: id,
      content: SpanDocContent([(text, const Pen())]),
      rawText: text,
      gutterWidth: gutter,
      tabWidth: tabWidth,
    );

TextDocItem line(Object key, String text, {Pen? rowFill, TextWrap? wrap}) =>
    TextDocItem(
      key: key,
      panes: [pane(text)],
      rowFill: rowFill,
      wrap: wrap ?? TextWrap.none,
    );

ListDocument lines(int n, {String prefix = 'line'}) =>
    ListDocument([for (var i = 0; i < n; i++) line(i, '$prefix $i')]);

/// A document of [count] lines `line N` that builds an item only when asked.
final class GeneratedDocument extends RichDocument {
  GeneratedDocument(this.count);

  final int count;
  var built = 0;

  @override
  int get itemCount => count;

  @override
  int get version => 0;

  @override
  List<DocChange>? changesSince(int sinceVersion) => const [];

  @override
  DocItemKey keyAt(int index) => index;

  @override
  int? indexOfKey(DocItemKey key) =>
      key is int && key >= 0 && key < count ? key : null;

  @override
  int estimateHeight(int index, int width) => 1;

  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    built++;
    return line(index, 'line $index');
  }

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {}

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {}
}

Widget viewOf(
  RichDocument document, {
  RichDocumentController? controller,
  PainterPool? pool,
  RichScrollMode mode = RichScrollMode.viewport,
  PaneOverlaySource? overlays,
}) => RichViewport(
  document: document,
  controller: controller,
  pool: pool,
  mode: mode,
  overlays: overlays,
  autofocus: true,
);

void main() {
  testTwk('shows the first rows of a document and scrolls by the keys', (
    t,
  ) async {
    await t.pumpWidget(viewOf(lines(100)), size: (20, 4));
    expect(t.lines, ['line 0', 'line 1', 'line 2', 'line 3']);
    await t.press('down');
    await t.pump();
    expect(t.lines.first, 'line 1');
    await t.press('pagedown');
    await t.pump();
    expect(t.lines.first, 'line 5');
    await t.press('end');
    await t.pump();
    expect(t.lines, ['line 96', 'line 97', 'line 98', 'line 99']);
    await t.press('home');
    await t.pump();
    expect(t.lines.first, 'line 0');
  });

  testTwk('a million items scroll through a bounded pool and are built only '
      'as they come into view', (t) async {
    final pool = PainterPool(capacity: 8);
    final document = GeneratedDocument(1000000);
    final controller = RichDocumentController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      viewOf(document, controller: controller, pool: pool),
      size: (20, 10),
    );
    controller.jumpToItem(500000);
    await t.pump();
    expect(t.lines.first, 'line 500000');
    expect(t.lines.last, 'line 500009');
    for (var i = 0; i < 20; i++) {
      await t.press('pagedown');
      await t.pump();
    }
    expect(t.lines.first, startsWith('line 5'));
    // the window and a cache of 4 rows either side, and no more
    expect(pool.size, lessThanOrEqualTo(10 + 2 * 4));
    expect(document.built, lessThan(400));
  });

  testTwk('lays panes side by side with their gutters, and chrome before '
      'them', (t) async {
    final document = ListDocument([
      TextDocItem(
        key: 0,
        chrome: const DocRowChrome(
          width: 2,
          leading: [('| ', Pen())],
        ),
        panes: [pane('left', gutter: 3), pane('right', id: 1, gutter: 3)],
      ),
    ]);
    await t.pumpWidget(viewOf(document), size: (24, 2));
    // 24 - 2 for the chrome, 11 columns for each pane, 3 of them its gutter
    expect(t.lines.first, '|    left       right');
  });

  testTwk('native tabs advance to the pane tab stops', (t) async {
    final document = ListDocument([
      TextDocItem(key: 0, panes: [pane('a\tb\tc', tabWidth: 4)]),
    ]);
    await t.pumpWidget(viewOf(document), size: (20, 2));
    expect(t.lines.first, 'a   b   c');
  });

  testTwk('a line of a million columns shows the window at the scroll column '
      'and holds only that text', (t) async {
    final text = List.generate(100000, (i) => '${i % 10}').join();
    final runs = Uint32List.fromList([(text.length << 8) | 0]);
    final document = ListDocument([
      TextDocItem(
        key: 0,
        panes: [
          DocPane(
            id: 0,
            content: PackedDocContent(text, runs, const [Pen()]),
            rawText: text,
          ),
        ],
      ),
    ]);
    final controller = RichDocumentController();
    addTearDown(controller.dispose);
    final pool = PainterPool();
    await t.pumpWidget(
      viewOf(document, controller: controller, pool: pool),
      size: (12, 2),
    );
    expect(t.lines.first, '012345678901');
    // the painter holds a window of the line, not the line
    final slot = pool.peek(0)!.slots.single;
    expect(slot.windowed, isTrue);
    expect(slot.windowEnd - slot.windowStart, lessThan(100));
    controller.scrollBy(columns: 50003);
    await t.pump();
    expect(controller.scrollColumn, 50003);
    expect(t.lines.first, '345678901234');
    expect(slot.windowStart, lessThanOrEqualTo(50003));
    expect(slot.windowEnd, greaterThanOrEqualTo(50015));
    expect(slot.windowEnd - slot.windowStart, lessThan(100));
    controller.scrollBy(columns: 40000);
    await t.pump();
    expect(t.lines.first, '345678901234');
    expect(slot.windowEnd - slot.windowStart, lessThan(100));
  });

  testTwk('a highlight that moves off a row leaves no trace of it', (t) async {
    final controller = RichDocumentController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      viewOf(lines(5), controller: controller),
      size: (12, 5),
    );
    const mark = Color.rgb(200, 0, 0);
    controller.setItemHighlights({1: const Style(bg: mark)});
    await t.pump();
    expect(t, styleAt(0, 1, hasBg(mark)));
    expect(t, styleAt(11, 1, hasBg(mark)));
    controller.setItemHighlights({2: const Style(bg: mark)});
    await t.pump();
    expect(t, styleAt(0, 2, hasBg(mark)));
    for (final x in [0, 3, 11]) {
      expect(t, styleAt(x, 1, isNot(hasBg(mark))));
    }
  });

  testTwk('an overlay from the source that moves leaves no trace either', (
    t,
  ) async {
    final source = _Marks();
    await t.pumpWidget(viewOf(lines(5), overlays: source), size: (12, 5));
    source.index = 1;
    await t.pump();
    expect(t, styleAt(1, 1, hasBg(_Marks.color)));
    expect(t, styleAt(1, 0, isNot(hasBg(_Marks.color))));
    source.index = 2;
    await t.pump();
    expect(t, styleAt(1, 2, hasBg(_Marks.color)));
    expect(t, styleAt(1, 1, isNot(hasBg(_Marks.color))));
  });

  testTwk('follows the end of a document that grows, until it is scrolled '
      'away', (t) async {
    final document = lines(10);
    final controller = RichDocumentController(stickToEnd: true);
    addTearDown(controller.dispose);
    await t.pumpWidget(
      viewOf(document, controller: controller),
      size: (20, 4),
    );
    expect(t.lines.last, 'line 9');
    document.add(line(10, 'line 10'));
    await t.pump();
    expect(t.lines.last, 'line 10');
    document.add(line(11, 'line 11'));
    await t.pump();
    expect(t.lines.last, 'line 11');
    await t.press('up');
    await t.pump();
    expect(t.lines.last, 'line 10');
    document.add(line(12, 'line 12'));
    await t.pump();
    expect(t.lines.last, 'line 10');
    await t.press('end');
    await t.pump();
    expect(t.lines.last, 'line 12');
    document.add(line(13, 'line 13'));
    await t.pump();
    expect(t.lines.last, 'line 13');
  });

  testTwk('keeps the item at the top where it was when items are inserted '
      'above it', (t) async {
    final document = lines(30);
    final controller = RichDocumentController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      viewOf(document, controller: controller),
      size: (20, 4),
    );
    controller.jumpToItem(10);
    await t.pump();
    expect(t.lines.first, 'line 10');
    document.insertAll(2, [line('a', 'new a'), line('b', 'new b')]);
    await t.pump();
    expect(t.lines.first, 'line 10');
    expect(controller.visibleItems, (firstItem: 12, lastItem: 15));
  });

  testTwk('jumps to an item by alignment over the real heights of the items '
      'before it', (t) async {
    // item i is (i % 3) + 1 rows
    final document = ListDocument([
      for (var i = 0; i < 60; i++)
        TextDocItem(
          key: i,
          estimatedHeight: i % 3 + 1,
          panes: [
            pane(
              [
                'item $i',
                for (var k = 1; k < i % 3 + 1; k++) 'more $i',
              ].join('\n'),
            ),
          ],
        ),
    ]);
    final controller = RichDocumentController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      viewOf(document, controller: controller),
      size: (20, 8),
    );
    controller.jumpToItem(30, alignment: 0.5);
    await t.pump();
    // item 30 is 1 row; 4 rows above it: items 29 (3 rows) and 28 (2 rows)
    // reach back past them, into 28
    final rows = t.lines;
    final at = rows.indexOf('item 30');
    expect(at, 4);
    expect(rows[0], 'more 28');
    expect(rows[1], 'item 29');
  });

  testTwk('ensurePositionVisible scrolls by the columns the cells take, not '
      'by the offset', (t) async {
    const wide =
        '日本語日本語日本語日本語日本語日本語'
        'END';
    final document = ListDocument([
      TextDocItem(key: 'w', panes: [pane(wide)]),
    ]);
    final controller = RichDocumentController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      viewOf(document, controller: controller),
      size: (10, 2),
    );
    final offset = wide.indexOf('END');
    controller.ensurePositionVisible(DocPosition('w', 0, 0, offset));
    await t.pump();
    // 18 wide characters take 36 columns: the E is the cells 36 to 37
    expect(controller.scrollColumn, 37 - 10);
    expect(t.lines.first, endsWith('E'));
  });

  testTwk('mounts a widget item as a child and sizes the row by it', (
    t,
  ) async {
    final document = ListDocument([
      line(0, 'before'),
      const WidgetDocItem(key: 'w', widget: Text('inside')),
      line(1, 'after'),
    ]);
    await t.pumpWidget(viewOf(document), size: (20, 4));
    expect(t.lines.take(3), ['before', 'inside', 'after']);
  });

  testTwk('inline mode in a scrollable paints only the items in view and '
      'takes the height of them all', (t) async {
    final pool = PainterPool(capacity: 4);
    final document = lines(1000);
    await t.pumpWidget(
      SingleChildScrollView(
        autofocus: true,
        child: RichViewport(
          document: document,
          mode: RichScrollMode.inline,
          pool: pool,
        ),
      ),
      size: (20, 6),
    );
    expect(t.lines.first, 'line 0');
    expect(pool.size, lessThanOrEqualTo(7));
    await t.press('end');
    await t.pump();
    expect(t.lines.last, 'line 999');
    expect(pool.size, lessThanOrEqualTo(7));
  });
}

/// Colours the text of one item.
final class _Marks extends ChangeNotifier implements PaneOverlaySource {
  static const color = Color.rgb(0, 0, 200);
  var _index = 0;

  int get index => _index;
  set index(int i) {
    _index = i;
    notifyListeners();
  }

  @override
  List<TextStyleOverlay> overlaysFor(int i, TextDocItem item, DocPane pane) =>
      i == _index
      ? [
          const TextStyleOverlay(
            0,
            3,
            Pen(bg: color),
            priority: OverlayLayer.searchMatches,
          ),
        ]
      : const [];
}
