// The viewport as a SelectableSurface below an explicit SelectionArea: a
// drag selects by the cells of the painters and copies the document's own
// text, a selection is the document's (it is the same out of view and
// across an insert above it), a drag in one pane takes that pane only, the
// text of a widget item is copied in its place, a copy of a document of a
// hundred thousand items takes room for one item, and a screen reader is
// given the items in view.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart'
    show ClipboardWriter, Pen, clipboardSequence;
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

final int selected = const Color.indexed(237).value;

DocPane pane(String text, {int id = 0}) => DocPane(
  id: id,
  content: SpanDocContent([(text, const Pen())]),
  rawText: text,
);

TextDocItem line(Object key, String text) =>
    TextDocItem(key: key, panes: [pane(text)]);

ListDocument lines(int n) =>
    ListDocument([for (var i = 0; i < n; i++) line(i, 'line $i')]);

/// A document of [count] lines `line N` built only when asked.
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
  }) {
    final text = 'line $index';
    final s = startOffset < 0 ? 0 : startOffset;
    final e = endOffset > text.length ? text.length : endOffset;
    if (s < e) {
      out.write(text.substring(s, e));
    }
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {}
}

Widget app(
  RichDocument document, {
  required RichDocumentController controller,
  required SelectionAreaController area,
  void Function(String)? onCopy,
  PainterPool? pool,
}) => Theme.terminal(
  child: SelectionArea(
    controller: area,
    onCopy: onCopy,
    child: RichViewport(
      document: document,
      controller: controller,
      pool: pool,
      autofocus: true,
    ),
  ),
);

/// The columns of row [y] from [from] to [to] with the selection's
/// background, as `x`, and without, as `.`.
String marked(TwkTester t, int y, int from, int to) => [
  for (var x = from; x < to; x++)
    if (t.vt.cell(x, y).bg == selected) 'x' else '.',
].join();

TextDocItem twoPanes(Object key, String left, String right) => TextDocItem(
  key: key,
  panes: [
    pane(left),
    pane(right, id: 1),
  ],
  copySeparator: ' | ',
);

void main() {
  testTwk(
    'a selection whose last item was removed names the item it falls to',
    (t) async {
      final doc = ListDocument([line(0, 'a'), line(1, 'b'), line(2, 'c')]);
      final area = SelectionAreaController();
      final c = RichDocumentController(selectionArea: area);
      addTearDown(() {
        c.dispose();
        area.dispose();
      });
      await t.pumpWidget(
        Theme.terminal(
          child: SelectionArea(
            controller: area,
            child: RichViewport(document: doc, controller: c, autofocus: true),
          ),
        ),
        size: (20, 6),
      );
      doc.add(line(3, 'd'));
      await t.pump();
      c.selectAll();
      await t.pump();
      doc.removeRange(3, 1);
      await t.pump();
      expect((c.selection!.end as DocPosition).key, isNot(3));
    },
  );

  testTwk(
    'a select all after a removal and an append is applied, not taken for '
    'the selection it replaces',
    (t) async {
      final doc = ListDocument([line(0, 'a'), line(1, 'b'), line(2, 'c')]);
      final area = SelectionAreaController();
      final c = RichDocumentController(selectionArea: area);
      addTearDown(() {
        c.dispose();
        area.dispose();
      });
      await t.pumpWidget(
        Theme.terminal(
          child: SelectionArea(
            controller: area,
            child: RichViewport(document: doc, controller: c, autofocus: true),
          ),
        ),
        size: (20, 6),
      );
      doc.add(line(3, 'd'));
      await t.pump();
      c.selectAll();
      await t.pump();
      doc.removeRange(3, 1);
      await t.pump();
      expect((c.selection!.end as DocPosition).key, isNot(3));
      doc.add(line(4, 'e'));
      await t.pump();
      c.selectAll();
      await t.pump();
      expect(c.copySelection()!.split('\n'), ['a', 'b', 'c', 'e']);
    },
  );

  late RichDocumentController controller;
  late SelectionAreaController area;

  setUp(() {
    area = SelectionAreaController();
    controller = RichDocumentController(selectionArea: area);
  });

  tearDown(() {
    controller.dispose();
    area.dispose();
  });

  testTwk("a drag selects the cells it covers and copies the document's "
      'text of them', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(lines(30), controller: controller, area: area, onCopy: copies.add),
      size: (20, 6),
    );
    await t.mouse(MouseKind.down, 2, 1);
    await t.mouse(MouseKind.drag, 3, 3);
    await t.mouse(MouseKind.up, 3, 3);
    await t.pump();
    expect(copies, ['ne 1\nline 2\nline']);
    expect(marked(t, 1, 0, 8), '..xxxx..');
    expect(marked(t, 2, 0, 8), 'xxxxxx..');
    expect(marked(t, 3, 0, 8), 'xxxx....');
    expect(controller.hasSelection, isTrue);
    expect(controller.copySelection(), 'ne 1\nline 2\nline');
  });

  testTwk("what is selected stays the document's out of view, and across "
      'an insert above it', (t) async {
    final document = lines(100);
    await t.pumpWidget(
      app(document, controller: controller, area: area),
      size: (20, 6),
    );
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 4, 2);
    await t.mouse(MouseKind.up, 4, 2);
    await t.pump();
    expect(controller.copySelection(), 'line 1\nline ');
    expect(marked(t, 1, 0, 8), 'xxxxxx..');

    controller.jumpToItem(60);
    await t.pump();
    expect(t.lines.first, 'line 60');
    expect(marked(t, 1, 0, 8), '........');
    expect(controller.copySelection(), 'line 1\nline ');

    controller.jumpToItem(0);
    await t.pump();
    expect(marked(t, 1, 0, 8), 'xxxxxx..');
    expect(marked(t, 2, 0, 8), 'xxxxx...');

    // three items above: the view keeps its row of item 0, the selection
    // is of the same lines (found by key, not by index)
    document.insertAll(0, [for (var i = 0; i < 3; i++) line('new $i', 'new')]);
    await t.pump();
    expect(controller.copySelection(), 'line 1\nline ');
    expect(t.lines.first, 'line 0');
    expect(marked(t, 1, 0, 8), 'xxxxxx..');
    controller.jumpToItem(0);
    await t.pump();
    expect(t.lines.take(5), ['new', 'new', 'new', 'line 0', 'line 1']);
    expect(marked(t, 4, 0, 8), 'xxxxxx..');
    expect(marked(t, 5, 0, 8), 'xxxxx...');
  });

  testTwk('a pane the selection covers whole keeps its range in the '
      "painter's selection slot while the drag goes on, no overlay made", (
    t,
  ) async {
    final pool = PainterPool();
    await t.pumpWidget(
      app(lines(30), controller: controller, area: area, pool: pool),
      size: (20, 6),
    );
    await t.mouse(MouseKind.down, 2, 1);
    await t.mouse(MouseKind.drag, 3, 3);
    await t.pump();
    // item 2 is between the ends: all of it is selected
    final inside = pool.peek(2)!.slots[0].painter;
    expect((inside.selectionStart, inside.selectionEnd), (0, 'line 2'.length));
    expect(inside.overlays, isEmpty, reason: 'the selection is no overlay');
    for (final x in [4, 5, 6]) {
      await t.mouse(MouseKind.drag, x, 3);
      await t.pump();
      expect(
        (inside.selectionStart, inside.selectionEnd),
        (0, 'line 2'.length),
        reason: 'a move of the end, in item 3, leaves item 2 as it was',
      );
    }
    // the end's own item is the one that changes
    expect(pool.peek(3)!.slots[0].painter.selectionEnd, 6);
    await t.mouse(MouseKind.up, 6, 3);
  });

  testTwk('a drag in one pane copies that pane only, across the rows, and a '
      'selection with no lock copies the panes with the separator', (t) async {
    final copies = <String>[];
    final document = ListDocument([
      for (var i = 0; i < 6; i++) twoPanes(i, 'left $i', 'right $i'),
    ]);
    await t.pumpWidget(
      app(document, controller: controller, area: area, onCopy: copies.add),
      size: (30, 6),
    );
    // from the left pane of row 1, over the right pane of row 3
    await t.mouse(MouseKind.down, 1, 1);
    await t.mouse(MouseKind.drag, 25, 3);
    await t.mouse(MouseKind.up, 25, 3);
    await t.pump();
    expect(copies, ['eft 1\nleft 2\nleft 3\n']);
    expect(controller.selection?.paneId, 0);
    // the right pane of the rows is not drawn selected
    expect(marked(t, 2, 15, 25), '..........');
    // and by the area, all panes of the rows
    area.select(
      (object: area.start!.object, offset: 0),
      (object: area.start!.object, offset: 1 << 30),
    );
    await t.pump();
    expect(controller.selection?.paneId, isNull);
    expect(
      controller.copySelection(),
      [for (var i = 0; i < 6; i++) 'left $i | right $i'].join('\n'),
    );
  });

  testTwk('the text of a widget item is copied in its place among the '
      'lines', (t) async {
    final copies = <String>[];
    final document = ListDocument([
      line(0, 'line 0'),
      const WidgetDocItem(
        key: 'w',
        widget: Text('in the widget'),
      ),
      line(2, 'line 2'),
      line(3, 'line 3'),
    ]);
    await t.pumpWidget(
      app(document, controller: controller, area: area, onCopy: copies.add),
      size: (20, 6),
    );
    expect(t.lines.take(4), ['line 0', 'in the widget', 'line 2', 'line 3']);
    await t.mouse(MouseKind.down, 3, 0);
    await t.mouse(MouseKind.drag, 3, 2);
    await t.mouse(MouseKind.up, 3, 2);
    await t.pump();
    expect(copies, ['e 0\nin the widget\nline']);
    expect(marked(t, 1, 0, 13), 'xxxxxxxxxxxxx');
    // the area has one surface: the viewport, with the widget's in it
  });

  testTwk('a widget item outside the window gives its plain text to a copy, '
      'and a mounted one the text of its surfaces', (t) async {
    final document = ListDocument([
      for (var i = 0; i < 20; i++) line(i, 'line $i'),
      const WidgetDocItem(
        key: 'img',
        widget: Text('mounted text'),
        plainText: 'alt of the image',
      ),
      line(21, 'line 21'),
    ]);
    await t.pumpWidget(
      app(document, controller: controller, area: area),
      size: (20, 4),
    );
    controller.selectAll();
    await t.pump();
    final unmounted = controller.copySelection()!.split('\n');
    expect(unmounted[19], 'line 19');
    expect(unmounted[20], 'alt of the image');
    expect(unmounted[21], 'line 21');
    controller.jumpToItem(19);
    await t.pump();
    expect(t.lines, containsAllInOrder(['line 19', 'mounted text', 'line 21']));
    expect(controller.copySelection()!.split('\n')[20], 'mounted text');
  });

  testTwk('a surface under an ExcludeSelection inside a widget item is not '
      'selected nor copied', (t) async {
    final document = ListDocument([
      line(0, 'line 0'),
      const WidgetDocItem(
        key: 'w',
        widget: Column(
          children: [
            Text('shown'),
            ExcludeSelection(child: Text('hidden')),
            Text('also'),
          ],
        ),
      ),
      line(2, 'line 2'),
    ]);
    await t.pumpWidget(
      app(document, controller: controller, area: area),
      size: (20, 6),
    );
    expect(
      [for (final l in t.lines.take(5)) l.trim()],
      ['line 0', 'shown', 'hidden', 'also', 'line 2'],
    );
    controller.selectAll();
    await t.pump();
    expect(controller.copySelection(), 'line 0\nshown\nalso\nline 2');
  });

  testTwk('under a pane lock an item without that pane adds no line to a '
      'copy', (t) async {
    final copies = <String>[];
    final document = ListDocument([
      twoPanes(0, 'left 0', 'right 0'),
      line(1, 'single'),
      const WidgetDocItem(key: 'w', widget: Text('widget')),
      twoPanes(3, 'left 3', 'right 3'),
    ]);
    await t.pumpWidget(
      app(document, controller: controller, area: area, onCopy: copies.add),
      size: (30, 6),
    );
    await t.mouse(MouseKind.down, 16, 0);
    await t.mouse(MouseKind.drag, 25, 3);
    await t.mouse(MouseKind.up, 25, 3);
    await t.pump();
    expect(controller.selection?.paneId, 1);
    expect(copies, ['ight 0\nright 3']);
  });

  testTwk('a second drag after one in another pane is locked to its own '
      'pane, in one app instance', (t) async {
    final copies = <String>[];
    final document = ListDocument([
      for (var i = 0; i < 6; i++) twoPanes(i, 'left $i', 'right $i'),
    ]);
    await t.pumpWidget(
      app(document, controller: controller, area: area, onCopy: copies.add),
      size: (30, 6),
    );
    await t.mouse(MouseKind.down, 1, 1);
    await t.mouse(MouseKind.drag, 3, 2);
    await t.mouse(MouseKind.up, 3, 2);
    await t.pump();
    expect(copies.last, 'eft 1\nleft');
    await t.mouse(MouseKind.down, 17, 1);
    await t.mouse(MouseKind.drag, 19, 3);
    await t.mouse(MouseKind.up, 19, 3);
    await t.pump();
    expect(controller.selection?.paneId, 1);
    expect(copies.last, 'ght 1\nright 2\nright');
    // and back to the left one
    await t.mouse(MouseKind.down, 1, 4);
    await t.mouse(MouseKind.drag, 3, 5);
    await t.mouse(MouseKind.up, 3, 5);
    await t.pump();
    expect(copies.last, 'eft 4\nleft');
  });

  testTwk('Ctrl+C writes the selection to the terminal as OSC 52', (t) async {
    final document = lines(10);
    await t.pumpWidget(
      app(document, controller: controller, area: area),
      size: (20, 4),
    );
    controller.selectAll();
    await t.pump();
    await t.press('ctrl+c');
    await t.pump();
    expect(
      t.written(),
      contains(
        clipboardSequence([for (var i = 0; i < 10; i++) 'line $i'].join('\n')),
      ),
    );
  });

  testTwk('Ctrl+C is listed as a key hint only while something is selected', (
    t,
  ) async {
    await t.pumpWidget(
      app(lines(10), controller: controller, area: area),
      size: (20, 4),
    );
    List<String> hints() => [
      for (final k in t.binding.focusManager.activeKeys)
        if (k.hint != null) '$k',
    ];
    expect(hints(), isNot(contains('ctrl+c copy')));
    controller.selectAll();
    await t.pump();
    expect(hints(), contains('ctrl+c copy'));
    controller.clearSelection();
    await t.pump();
    expect(hints(), isNot(contains('ctrl+c copy')));
  });

  testTwk('a capped copy never runs over the cap: a separator that does not '
      'fit is not written, at the boundary and with a trailing line break', (
    t,
  ) async {
    // 'one\ntwo\nthree' and 'one\ntwo\n' (an empty last line)
    final plain = ListDocument([
      line(0, 'one'),
      line(1, 'two'),
      line(2, 'three'),
    ]);
    final trailing = ListDocument([
      line(0, 'one'),
      line(1, 'two'),
      line(2, ''),
    ]);
    String copy(int cap) {
      final out = StringBuffer();
      controller.writeSelection(out, trimTrailingBlanks: false, maxBytes: cap);
      return '$out';
    }

    await t.pumpWidget(
      app(plain, controller: controller, area: area),
      size: (20, 6),
    );
    controller.selectAll();
    await t.pump();
    expect(copy(3), 'one');
    expect(copy(4), 'one\n');
    expect(copy(7), 'one\ntwo');
    expect(copy(8), 'one\ntwo\n');
    expect(copy(13), 'one\ntwo\nthree');
    for (var cap = 0; cap < 14; cap++) {
      expect(copy(cap).length, lessThanOrEqualTo(cap), reason: '$cap');
    }
    await t.pumpWidget(
      app(trailing, controller: controller, area: area),
      size: (20, 6),
    );
    controller.selectAll();
    await t.pump();
    expect(copy(7), 'one\ntwo');
    expect(copy(8), 'one\ntwo\n');
    expect(copy(9), 'one\ntwo\n');
  });

  testTwk('a copy of a hundred thousand items takes room for one item, '
      'builds none of them and gives each its text', (t) async {
    final document = GeneratedDocument(100000);
    final pool = PainterPool(capacity: 8);
    await t.pumpWidget(
      app(document, controller: controller, area: area, pool: pool),
      size: (20, 6),
    );
    controller.selectAll();
    await t.pump();
    expect(controller.hasSelection, isTrue);
    final built = document.built;
    // the 1.1 MB of text meet the wire's limit: refused, the buffers never
    // more than the limit's
    final writer = ClipboardWriter();
    expect(controller.writeSelection(writer), isTrue);
    expect(writer.refused, isTrue);
    expect(writer.peakBufferBytes, lessThanOrEqualTo(128 * 1024));
    // no item built for it but the ends of the range
    expect(document.built - built, lessThanOrEqualTo(2));
    expect(pool.size, lessThan(40));
    final out = _Counter();
    controller.writeSelection(out);
    var expected = 0;
    for (var i = 0; i < 100000; i++) {
      expected += 'line $i'.length + 1;
    }
    expect(out.length, expected - 1);
    // as it is found: an item's text at a time
    expect(out.largest, lessThanOrEqualTo('line 99999'.length + 1));
    expect(out.last, 'line 99999');
  });

  testTwk('a wide character is selected whole, from either of its cells', (
    t,
  ) async {
    final copies = <String>[];
    final document = ListDocument([line(0, 'a漢字b')]);
    await t.pumpWidget(
      app(document, controller: controller, area: area, onCopy: copies.add),
      size: (20, 3),
    );
    // 漢 is at columns 1 and 2, 字 at 3 and 4
    await t.mouse(MouseKind.down, 2, 0);
    await t.mouse(MouseKind.drag, 3, 0);
    await t.mouse(MouseKind.up, 3, 0);
    await t.pump();
    expect(copies, ['漢字']);
    expect(marked(t, 0, 0, 6), '.xxxx.');
  });

  testTwk('a drag in a view scrolled along its columns selects the text '
      'it is over, not the text of the columns of the screen', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      app(
        ListDocument([line(0, 'abcdefghijklmnopqrstuvwxyz')]),
        controller: controller,
        area: area,
        onCopy: copies.add,
      ),
      size: (10, 2),
    );
    controller.scrollBy(columns: 5);
    await t.pump();
    expect(t.lines.first, 'fghijklmno');
    await t.mouse(MouseKind.down, 1, 0);
    await t.mouse(MouseKind.drag, 3, 0);
    await t.mouse(MouseKind.up, 3, 0);
    await t.pump();
    expect(copies, ['ghi']);
    expect(marked(t, 0, 0, 5), '.xxx.');
  });

  testTwk('a drag holds the end of a growing document where it is, and the '
      'view follows it again after', (t) async {
    final document = lines(20);
    controller.stickToEnd = true;
    await t.pumpWidget(
      app(document, controller: controller, area: area),
      size: (20, 4),
    );
    expect(t.lines, ['line 16', 'line 17', 'line 18', 'line 19']);
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 3, 2);
    document.add(line(20, 'line 20'));
    await t.pump();
    expect(t.lines.first, 'line 16');
    await t.mouse(MouseKind.up, 3, 2);
    await t.pump();
    document.add(line(21, 'line 21'));
    await t.pump();
    expect(t.lines.last, 'line 21');
  });

  testTwk('a drag past the bottom scrolls the viewport and extends the '
      'selection', (t) async {
    final copies = <String>[];
    await t.pumpWidget(
      Theme.terminal(
        child: SelectionArea(
          controller: area,
          onCopy: copies.add,
          child: Column(
            children: [
              SizedBox(
                height: 3,
                child: RichViewport(
                  document: lines(50),
                  controller: controller,
                ),
              ),
            ],
          ),
        ),
      ),
      size: (20, 5),
    );
    await t.mouse(MouseKind.down, 0, 0);
    await t.mouse(MouseKind.drag, 3, 3);
    await t.pump(const Duration(milliseconds: 300));
    await t.mouse(MouseKind.up, 3, 3);
    await t.pump();
    expect(controller.scrollRow, greaterThan(0));
    final text = copies.single;
    expect(text, startsWith('line 0\nline 1\nline 2\nline 3'));
    expect(text.split('\n').length, greaterThan(4));
  });

  testTwk('Ctrl+A selects all of the document and what is selected goes '
      'when its items do', (t) async {
    final document = lines(10);
    await t.pumpWidget(
      app(document, controller: controller, area: area),
      size: (20, 4),
    );
    await t.press('ctrl+a');
    await t.pump();
    expect(
      controller.copySelection(),
      [
        for (var i = 0; i < 10; i++) 'line $i',
      ].join('\n'),
    );
    document.removeRange(0, 10);
    await t.pump();
    expect(controller.hasSelection, isFalse);
    expect(controller.copySelection(), isNull);
  });

  testTwk('the viewport reads as the items in view, headings by their '
      'role', (t) async {
    final document = lines(50);
    late BuildContext context;
    await t.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return RichViewport(
            document: document,
            controller: controller,
            semanticsRole: (item) =>
                item.key == 1 ? SemanticsRole.heading : null,
          );
        },
      ),
      size: (20, 3),
    );
    final nodes = SemanticsNode.of(context).children;
    final flat = <String>[];
    void walk(SemanticsNode n) {
      if (n.label != null) {
        flat.add('${n.role?.word} ${n.label}');
      }
      n.children.forEach(walk);
    }

    nodes.forEach(walk);
    expect(flat, ['listitem line 0', 'heading line 1', 'listitem line 2']);
  });
}

// writes nothing down but how much, and the last line
final class _Counter implements StringSink {
  var length = 0;
  var last = '';
  var largest = 0;
  final _tail = StringBuffer();

  @override
  void write(Object? object) {
    final s = '$object';
    length += s.length;
    if (s.length > largest) {
      largest = s.length;
    }
    _tail.write(s);
    if (_tail.length > 64) {
      final text = _tail.toString();
      _tail
        ..clear()
        ..write(text.substring(text.length - 32));
    }
    last = _tail.toString().split('\n').last;
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    var first = true;
    for (final o in objects) {
      if (!first) {
        write(separator);
      }
      first = false;
      write(o);
    }
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}
