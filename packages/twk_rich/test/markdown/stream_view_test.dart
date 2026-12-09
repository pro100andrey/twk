// MarkdownView.stream: a view of a stream the app adds text to, which
// hears of each piece from the stream, shows what a view of the whole text
// shows, keeps its selection and its headings as the text comes, and is
// given another stream when the app has another.
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

/// Pieces of Markdown the documents are made of.
const _parts = [
  '# A heading\n\n',
  'Some *em*, **strong**, `code` and a [link](https://a.dev).\n',
  'a lazy line\nof a paragraph\n\n',
  '- one\n- two\n  - deeper\n\n- loose\n',
  '1. first\n2. second\n\n',
  '> quoted\n> more\nlazy\n\n',
  '```dart\nvoid main() {\n  print(1);\n}\n```\n',
  '| a | b |\n|---|:-:|\n| 1 | 2 |\n| 3 | 4 |\n\n',
  'See [ref] and [other].\n\n',
  '[ref]: https://ref.dev\n',
  '---\n',
  'Setext\n===\n',
  '    indented code\n\n',
  '- [ ] a task\n- [x] done\n',
  'Wide 你好 and é and 🙂 text.\n\n',
];

const _width = 30;
const _height = 120;

/// The live view of [stream] beside a view made fresh for [text] ([fresh]
/// its key), each in a column [_width] wide.
Widget _pair(MarkdownStream stream, String text, int fresh) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Expanded(
      child: SingleChildScrollView(
        child: MarkdownView.stream(stream, mode: RichScrollMode.inline),
      ),
    ),
    Expanded(
      child: SingleChildScrollView(
        child: MarkdownView(
          text,
          key: ValueKey(fresh),
          mode: RichScrollMode.inline,
        ),
      ),
    ),
  ],
);

/// Row [y] of the column at [x0], each cell with its style and its link.
String _row(TwkTester t, int x0, int y) {
  final row = StringBuffer();
  for (var x = x0; x < x0 + _width; x++) {
    final cell = t.cell(x, y);
    final blank = cell.text == ' ' && cell.attrs & Attr.visibleOnBlank == 0;
    row.write(blank ? '[bg ${cell.bg}] ' : '$cell');
    if (cell.link != null) {
      row.write('<${cell.link}>');
    }
  }
  return '$row';
}

void _expectSame(TwkTester t, String what) {
  for (var y = 0; y < _height; y++) {
    final live = _row(t, 0, y);
    final fresh = _row(t, _width, y);
    if (live != fresh) {
      fail('row $y after $what:\n  live:  $live\n  fresh: $fresh');
    }
  }
}

void main() {
  for (final seed in [1, 2, 3, 4]) {
    testTwk('a stream given pieces at random shows what a view of the text '
        'does (seed $seed)', (t) async {
      final random = math.Random(seed);
      final stream = MarkdownStream();
      addTearDown(stream.dispose);
      final text = StringBuffer();
      for (var step = 0; step < 140; step++) {
        final part = _parts[random.nextInt(_parts.length)];
        final from = random.nextInt(part.length);
        final piece = part.substring(
          from,
          math.min(part.length, from + 1 + random.nextInt(12)),
        );
        text.write(piece);
        stream.add(piece);
        // two pieces between two frames now and then
        if (random.nextInt(5) == 0) {
          stream.add('');
        }
        await t.pumpWidget(
          _pair(stream, '$text', step),
          size: (2 * _width, 120),
        );
        _expectSame(t, 'adding ${_quote(piece)} (step $step)');
      }
      stream.close();
      await t.pump();
      _expectSame(t, 'the close');
    });
  }

  testTwk('the app adds no text to the widget: pieces added to the stream '
      'are shown by the frame after them', (t) async {
    final stream = MarkdownStream('first');
    addTearDown(stream.dispose);
    await t.pumpWidget(
      MarkdownView.stream(stream, mode: RichScrollMode.inline),
      size: (20, 4),
    );
    expect(t.lines.first, 'first');
    stream.add(' and second');
    await t.pump();
    expect(t.lines.first, 'first and second');
    stream.add('\n\n- an item');
    await t.pump();
    expect(t.lines.sublist(0, 3), ['first and second', '', '• an item']);
  });

  testTwk('another stream given is shown in place of the one before, which '
      'is let go of', (t) async {
    final one = MarkdownStream('one');
    final two = MarkdownStream('two');
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await t.pumpWidget(
      MarkdownView.stream(one, mode: RichScrollMode.inline),
      size: (20, 4),
    );
    expect(t.lines.first, 'one');
    await t.pumpWidget(
      MarkdownView.stream(two, mode: RichScrollMode.inline),
      size: (20, 4),
    );
    expect(t.lines.first, 'two');
    // what is added to the first no longer builds the view
    final frames = t.frames.length;
    one.add(' more');
    await t.pump();
    expect(t.frames.length, frames);
    expect(t.lines.first, 'two');
  });

  testTwk('a selection made while the answer streams in is held, and the '
      'view follows the end again once it is made', (t) async {
    final area = SelectionAreaController();
    final controller = MarkdownController(
      stickToEnd: true,
      selectionArea: area,
    );
    addTearDown(area.dispose);
    addTearDown(controller.dispose);
    final copies = <String>[];
    final text = [
      for (var k = 0; k < 12; k++) 'paragraph number $k of the answer',
    ].join('\n\n');
    final stream = MarkdownStream('$text\n\n');
    addTearDown(stream.dispose);
    await t.pumpWidget(
      Theme.terminal(
        child: SelectionArea(
          controller: area,
          onCopy: copies.add,
          child: MarkdownView.stream(stream, controller: controller),
        ),
      ),
      size: (40, 6),
    );
    // at the end of the answer
    expect(t.lines.last, contains('number 11'));
    await t.mouse(MouseKind.down, 10, 1);
    await t.mouse(MouseKind.drag, 18, 1);
    final held = t.lines.toList();
    // text comes while the pointer is down: the view stays
    stream.add('a new paragraph\n\nand another one\n\n');
    await t.pump();
    expect(t.lines, held);
    stream.add('and one more\n\n');
    await t.pump();
    expect(t.lines, held);
    await t.mouse(MouseKind.up, 18, 1);
    await t.pump();
    final selected = copies.single;
    expect(selected, isNotEmpty);
    // the selection is the text, whatever came after it
    stream.add('after the selection\n\n');
    await t.pump();
    expect(controller.copySelection(), selected);
    // and the end is followed again
    expect(t.lines.join('\n'), contains('after the selection'));
    expect(t.lines.last, contains('after the selection'));
  });

  testTwk('the headings of the controller follow the stream, and are not '
      'looked for while none comes', (t) async {
    final controller = MarkdownController();
    final stream = MarkdownStream('# One\n\ntext');
    addTearDown(controller.dispose);
    addTearDown(stream.dispose);
    var told = 0;
    controller.addListener(() => told++);
    await t.pumpWidget(
      MarkdownView.stream(stream, controller: controller),
      size: (30, 10),
    );
    expect(controller.headings.map((h) => h.text), ['One']);
    final first = told;
    for (var k = 0; k < 20; k++) {
      stream.add(' more');
      await t.pump();
    }
    expect(told, first);
    stream.add('\n\n## Two\n\nrest');
    await t.pump();
    expect(controller.headings.map((h) => h.slug), ['one', 'two']);
    expect(told, greaterThan(first));
    expect(controller.scrollToHeading('two'), isTrue);
  });

  testTwk('an open paragraph that grows by pieces keeps its painter: the '
      'pool holds one item, not one for each piece', (t) async {
    final pool = PainterPool();
    final stream = MarkdownStream('# Title\n\nfirst words');
    addTearDown(stream.dispose);
    await t.pumpWidget(
      MarkdownView.stream(stream, mode: RichScrollMode.inline, pool: pool),
      size: (30, 10),
    );
    final items = pool.itemCount;
    for (var k = 0; k < 20; k++) {
      stream.add(' and piece $k');
      await t.pump();
    }
    expect(pool.itemCount, items);
    expect(t.lines.first, 'Title');
    stream.close();
    await t.pump();
    expect(pool.itemCount, items);
  });
}

String _quote(String s) => '"${s.replaceAll('\n', r'\n')}"';
