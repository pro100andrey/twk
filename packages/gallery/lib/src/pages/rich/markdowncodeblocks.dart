// The custom code blocks page: MarkdownHooks.
part of 'rich.dart';

final _markdownCodeBlocks = GalleryPage(
  group: _group,
  title: 'MarkdownHooks',
  about:
      'Blocks an app draws itself. MarkdownHooks.codeBlockBuilders maps the '
      'language of a fence to a widget, made once the block is closed: a '
      'chart is a Sparkline, a mermaid fence boxes. A fence that is still '
      'open, the last, shows as plain code, as does the formula of a '
      'math block, until its hook draws it. Copying across a widget gives '
      'its source, in the order of the document.',
  build: (context, o) => const _Blocks(),
  code: (o) => customBlocksCode,
);

/// The MarkdownHooks page's view.
final class _Blocks extends StatefulWidget {
  const _Blocks();

  @override
  State<_Blocks> createState() => _BlocksState();
}

/// Its State's members are the page's Code, as they are
/// (`customBlocksCode`, tool/snippets.dart).
final class _BlocksState extends State<_Blocks> {
  // #code customBlocksCode
  // the answer in pieces, as a model's tokens come
  static const _pieces = [
    '## Custom blocks\n\nA `chart` fence is a widget once it is closed:\n\n',
    '```chart\n3 5 4 8 6 9 7 12 10 14\n',
    '```\n\n',
    'Inline \$x^2\$ is math, \$5 and \$10 are not.\n\n',
    '\$\$\n',
    '\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}\n',
    '\$\$\n\n',
    '```mermaid\ngraph LR\n  parse --> lower\n  lower --> paint\n',
    '```\n',
  ];

  // the last piece, the end of the mermaid fence, is not fed yet
  static const _first = 8;

  // held in fields: hooks that compare equal keep the widgets made
  late final _hooks = MarkdownHooks(
    codeBlockBuilders: {'chart': _chart, 'mermaid': _mermaid},
    mathBlockBuilder: _formula,
    mathInlineBuilder: (latex) => [
      Span(latex, const Style(attrs: Attr.italic)),
    ],
    // a bar at the rows of code drawn as text: a fence still open
    blockChromeBuilder: (block) =>
        block is MdCodeBlock ? (text: '▎ ', style: const Style()) : null,
  );

  int _fed = _first;
  late MarkdownStream _stream = _streamOf(_first);

  MarkdownStream _streamOf(int pieces) => MarkdownStream(
    _pieces.take(pieces).join(),
    SettlePolicy.block,
    MarkdownSyntax.extended,
  );

  Widget _chart(MdCodeBlock block) => Sparkline(
    data: [for (final n in block.code.split(' ')) ?double.tryParse(n.trim())],
    style: Theme.of(context).primary,
  );

  Widget _formula(MdMathBlock block) =>
      Text(block.lines.join(' '), style: Theme.of(context).accent);

  Widget _mermaid(MdCodeBlock block) {
    final names = <String>{
      for (final m in RegExp(r'\w+').allMatches(block.code)) m[0]!,
    }..removeAll(const {'graph', 'LR'});
    return Row(
      spacing: 1,
      children: [
        for (final (i, name) in names.indexed) ...[
          if (i > 0) const Text('→'),
          Text('[$name]', style: Theme.of(context).success),
        ],
      ],
    );
  }

  void _step() => setState(() {
    if (_fed == _pieces.length) {
      _stream.dispose();
      _stream = _streamOf(_fed = _first);
    } else {
      _stream.add(_pieces[_fed++]);
    }
  });

  @override
  void dispose() {
    _stream.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 56,
    height: 18,
    child: Column(
      crossAxisAlignment: .stretch,
      spacing: 1,
      children: [
        Expanded(
          child: MarkdownView.stream(_stream, hooks: _hooks),
        ),
        Button(
          _fed == _pieces.length ? 'start again' : 'close the fence',
          onPressed: _step,
        ),
      ],
    ),
  );
  // #end
}
