// MarkdownHooks: text from builders that the view draws as its own (spans,
// lines, the chrome of a block), the same lines in markdownLines; and
// widgets mounted whole, copied by their plain text where they are not
// mounted.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/markdown_document.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

final syntax = MarkdownSyntax(
  extensions: const {MdExtension.math},
  inlineExtensions: const [_Mention()],
);

/// `@name`, as a custom inline.
final class _Mention extends MdInlineExtension {
  const _Mention();

  @override
  String get triggers => '@';

  @override
  ({int end, MdInline inline})? match(String text, int at) {
    var end = at + 1;
    while (end < text.length && RegExp('[a-z]').hasMatch(text[end])) {
      end++;
    }
    return end == at + 1
        ? null
        : (
            end: end,
            inline: MdCustomInline(
              'mention',
              text.substring(at + 1, end),
              raw: text.substring(at, end),
            ),
          );
  }
}

final _theme = MarkdownTheme.from(const ThemeData.terminal(Brightness.dark));

List<Span> _mathSpans(String latex) => [
  const Span('«', Style(attrs: Attr.bold)),
  Span(latex),
  const Span('»'),
];

List<Span>? _mentionSpans(MdCustomInline inline) =>
    inline.kind == 'mention' ? [Span('<${inline.data}>')] : null;

List<List<Span>>? _mathLines(MdBlock block) => switch (block) {
  MdMathBlock(:final lines) => [
    for (final line in lines) [Span('∑ $line')],
  ],
  _ => null,
};

MarkdownBlockChrome? _mathBar(MdBlock block) =>
    block is MdMathBlock ? (text: '▎ ', style: const Style()) : null;

MarkdownRenderOptions options([MarkdownHooks? hooks]) =>
    MarkdownRenderOptions(theme: _theme, hooks: hooks);

/// The text of each item of the document of [text] made with [hooks].
List<String> itemTexts(String text, MarkdownHooks? hooks) {
  final stream = MarkdownStream(text, SettlePolicy.block, syntax)..close();
  final segmenter = TextSegmenter();
  final document = MarkdownDocument();
  final made = options(hooks);
  document.updateFrom(
    stream,
    options: made,
    segmenter: segmenter,
    marks: ThemeMarks.ofObject(null, segmenter),
    madeWith: (made, segmenter.mode, segmenter.ambiguousWidth),
  );
  return [
    for (var k = 0; k < document.itemCount; k++)
      () {
        final out = StringBuffer();
        document.writePlainText(k, 0, 1 << 20, out);
        return '$out';
      }(),
  ];
}

/// The text of each line of [text] made with [hooks].
List<String> lineTexts(String text, MarkdownHooks? hooks) {
  final stream = MarkdownStream(text, SettlePolicy.block, syntax)..close();
  return [
    for (final line in markdownBlocksToLines(
      TextSegmenter(),
      stream.blocks,
      200,
      definitions: stream.definitions,
      options: options(hooks),
    ))
      line.map((s) => s.text).join().trimRight(),
  ];
}

void main() {
  group('the hooks that make text', () {
    const text = 'Say @bob that \$x+1\$ holds.\n\n\$\$\na\nb\n\$\$\n\nEnd.';

    test('a formula shows as the spans its builder makes', () {
      const hooks = MarkdownHooks(mathInlineBuilder: _mathSpans);
      expect(lineTexts(text, hooks), [
        'Say @bob that «x+1» holds.',
        '',
        ' a',
        ' b',
        '',
        'End.',
      ]);
      final items = itemTexts(text, hooks);
      expect(items.where((t) => t.isNotEmpty), [
        'Say @bob that «x+1» holds.',
        'a',
        'b',
        'End.',
      ]);
    });

    test('without a builder a formula is its source, in the style of code', () {
      expect(lineTexts(text, null).first, 'Say @bob that x+1 holds.');
      final stream = MarkdownStream(r'a $x$', SettlePolicy.block, syntax)
        ..close();
      final lines = markdownBlocksToLines(
        TextSegmenter(),
        stream.blocks,
        20,
        options: options(),
      );
      expect(lines.single.last.text, 'x');
      expect(lines.single.last.style, _theme.code);
    });

    test('an inline of an extension shows as its builder says, the default '
        'where it answers null', () {
      const hooks = MarkdownHooks(inlineBuilder: _mentionSpans);
      expect(lineTexts('hi @bob!', hooks), ['hi <bob>!']);
      expect(itemTexts('hi @bob!', hooks), ['hi <bob>!']);
      expect(lineTexts('hi @bob!', null), ['hi @bob!']);
    });

    test('a block of the syntax shows as the lines its builder makes', () {
      const hooks = MarkdownHooks(linesBlockBuilder: _mathLines);
      final expected = ['∑ a', '∑ b'];
      expect(lineTexts('\$\$\na\nb\n\$\$', hooks), expected);
      expect(itemTexts('\$\$\na\nb\n\$\$', hooks), expected);
      // another block is its own
      expect(lineTexts('# H', hooks), ['H']);
    });

    test('the chrome of a block is drawn before its rows, and is no text', () {
      const hooks = MarkdownHooks(blockChromeBuilder: _mathBar);
      expect(
        [
          for (final l in lineTexts('\$\$\na\nb\n\$\$', hooks))
            l.replaceAll(' ', ''),
        ],
        ['▎a', '▎b'],
      );
      expect(itemTexts('\$\$\na\nb\n\$\$', hooks), ['a', 'b']);
      expect(
        lineTexts('> \$\$\n> a\n> \$\$', hooks).single.replaceAll(' ', ''),
        '│▎a',
      );
    });

    test('hooks are equal when their builders are the same functions', () {
      const a = MarkdownHooks(mathInlineBuilder: _mathSpans);
      const b = MarkdownHooks(mathInlineBuilder: _mathSpans);
      final c = MarkdownHooks(mathInlineBuilder: (latex) => [Span(latex)]);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
      expect(options(a), options(b));
      expect(options(a), isNot(options(c)));
      expect(options(a), isNot(options()));
    });
  });

  group('the hooks that make text, in a view', () {
    testTwk('the chrome of a block is on the screen, the formulas are its '
        'spans', (t) async {
      await t.pumpWidget(
        MarkdownView(
          'a \$x\$\n\n\$\$\np\nq\n\$\$\n\nz',
          theme: _theme,
          syntax: syntax,
          hooks: const MarkdownHooks(
            mathInlineBuilder: _mathSpans,
            blockChromeBuilder: _mathBar,
          ),
        ),
        size: (20, 8),
      );
      final shown = [for (final l in t.lines) l.trimRight()];
      expect(shown.first, 'a «x»');
      expect(
        [for (final l in shown) l.replaceAll(' ', '')],
        containsAllInOrder(['▎p', '▎q', 'z']),
      );
    });
  });

  group('the hooks that make widgets', () {
    Widget chart(MdCodeBlock block) => Text('CHART ${block.code.trim()}');

    final hooks = MarkdownHooks(codeBlockBuilders: {'chart': chart});

    testTwk('a closed block of a language with a builder is its widget, and '
        'the others stay code', (t) async {
      await t.pumpWidget(
        MarkdownView(
          'before\n\n```chart\n1 2 3\n```\n\n```dart\nvar a;\n```\n\nafter',
          theme: _theme,
          hooks: hooks,
        ),
        size: (30, 12),
      );
      final shown = [for (final l in t.lines) l.trim()];
      expect(shown, contains('CHART 1 2 3'));
      expect(shown, isNot(contains('1 2 3')));
      expect(shown.any((l) => l.contains('var a;')), isTrue);
    });

    testTwk('a block still open in a stream is code until its fence closes, '
        'then the widget', (t) async {
      final stream = MarkdownStream('```chart\n1 2');
      addTearDown(stream.dispose);
      await t.pumpWidget(
        MarkdownView.stream(stream, theme: _theme, hooks: hooks),
        size: (30, 6),
      );
      expect(t.lines.map((l) => l.trim()), contains('1 2'));
      stream.add(' 3\n');
      await t.pump();
      expect(t.lines.map((l) => l.trim()), contains('1 2 3'));
      stream.add('```\n\nafter');
      await t.pump();
      expect(t.lines.map((l) => l.trim()), contains('CHART 1 2 3'));
    });

    testTwk('selected and copied in document order, a widget outside the '
        'window by its plain text, and mounted by its own', (t) async {
      final area = SelectionAreaController();
      final controller = MarkdownController(selectionArea: area);
      addTearDown(area.dispose);
      addTearDown(controller.dispose);
      final text = [
        for (var k = 0; k < 20; k++) 'paragraph $k',
        '```chart\n1 2 3\n```',
        'after the chart',
      ].join('\n\n');
      await t.pumpWidget(
        SelectionArea(
          controller: area,
          child: MarkdownView(
            text,
            theme: _theme,
            hooks: hooks,
            controller: controller,
          ),
        ),
        size: (30, 4),
      );
      controller.selectAll();
      await t.pump();
      final unmounted = controller.copySelection()!.split('\n');
      final at = unmounted.indexOf('paragraph 19');
      expect(unmounted.sublist(at, at + 5), [
        'paragraph 19',
        '',
        '1 2 3',
        '',
        'after the chart',
      ]);
      expect(unmounted.indexOf('paragraph 0'), lessThan(at));
      controller.jumpToItem(40);
      await t.pump();
      expect(t.lines.map((l) => l.trim()), contains('CHART 1 2 3'));
      final mounted = controller.copySelection()!.split('\n');
      expect(mounted, contains('CHART 1 2 3'));
      expect(mounted.last, 'after the chart');
    });

    testTwk('an image of a paragraph of its own is the widget of the '
        'imageBuilder of the options, its description the text a copy takes '
        'of it unmounted', (t) async {
      final area = SelectionAreaController();
      final controller = MarkdownController(selectionArea: area);
      addTearDown(area.dispose);
      addTearDown(controller.dispose);
      final text = [
        '![a picture](pic.png)',
        for (var k = 0; k < 20; k++) 'paragraph $k',
      ].join('\n\n');
      await t.pumpWidget(
        SelectionArea(
          controller: area,
          child: MarkdownView(
            text,
            theme: _theme,
            controller: controller,
            imageBuilder: (source, alt, title) => Text('IMG $source'),
          ),
        ),
        size: (30, 4),
      );
      expect(t.lines.first.trim(), 'IMG pic.png');
      controller
        ..jumpToItem(30)
        ..selectAll();
      await t.pump();
      final copied = controller.copySelection()!.split('\n');
      expect(copied.take(3), ['a picture', '', 'paragraph 0']);
    });

    testTwk('a block of mathematics, closed, is the widget of its builder '
        'with its lines as plain text', (t) async {
      final math = MarkdownHooks(
        mathBlockBuilder: (block) => Text('MATH ${block.lines.length}'),
      );
      await t.pumpWidget(
        MarkdownView(
          'a\n\n\$\$\nx\ny\n\$\$\n\nb',
          theme: _theme,
          syntax: syntax,
          hooks: math,
        ),
        size: (30, 8),
      );
      expect(
        [for (final l in t.lines) l.trim()],
        containsAllInOrder([
          'a',
          'MATH 2',
          'b',
        ]),
      );
    });

    testTwk('a blockBuilder takes any block, and the chrome of the block '
        'pads the widget', (t) async {
      final any = MarkdownHooks(
        blockBuilder: (block) =>
            block is MdHeading ? Text('HEADING ${blockTitle(block)}') : null,
      );
      await t.pumpWidget(
        MarkdownView(
          '# Title\n\n> # Quoted\n\ntext',
          theme: _theme,
          hooks: any,
        ),
        size: (30, 8),
      );
      final shown = [for (final l in t.lines) l.trimRight()];
      expect(shown[0], 'HEADING Title');
      expect(shown.any((l) => l.endsWith('HEADING Quoted')), isTrue);
      expect(shown, contains('text'));
    });
  });
}

String blockTitle(MdHeading heading) =>
    (heading.children.single as MdText).text;
