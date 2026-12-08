// The RichViewport page.
part of 'rich.dart';

final _richViewport = GalleryPage(
  group: _group,
  title: 'RichViewport',
  about:
      'A document of thousands of items through a window: only the rows in '
      'view are built and painted, from a pool of painters. Panes sit side '
      'by side, each with a gutter nobody selects; a line wider than the '
      'window scrolls along the other axis. Arrow keys, PageUp and PageDown '
      'and the wheel scroll it.',
  build: (context, o) => const _Viewport(),
  code: (o) => richViewportCode,
);

/// The RichViewport page's view.
final class _Viewport extends StatefulWidget {
  const _Viewport();

  @override
  State<_Viewport> createState() => _ViewportState();
}

/// Its State's members are the page's Code, as they are
/// (`richViewportCode`, tool/snippets.dart).
final class _ViewportState extends State<_Viewport> {
  // #code richViewportCode
  static const _gutter = Pen(attrs: Attr.dim);

  // 3000 items, the third a line far wider than the window
  late final _document = ListDocument([
    for (var i = 0; i < 3000; i++)
      TextDocItem(
        key: i,
        panes: [
          for (final (id, text) in [
            (0, i == 2 ? 'a long line ${'.' * 200} its end' : 'item $i'),
            (1, 'note $i'),
          ])
            DocPane(
              id: id,
              content: SpanDocContent([(text, const Pen())]),
              rawText: text,
              // the line numbers: drawn, never selected or searched
              gutterWidth: 5,
              gutterSpans: [('${i + 1} '.padLeft(5), _gutter)],
            ),
        ],
      ),
  ]);

  final _controller = RichDocumentController();

  @override
  void initState() {
    super.initState();
    // along the other axis once the view has been laid out
    AppBinding.maybeOf(
      context,
    )?.scheduleFrameCallback((_) => _controller.scrollBy(columns: 2));
  }

  @override
  void dispose() {
    _controller.dispose();
    _document.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 50,
    height: 12,
    child: RichViewport(document: _document, controller: _controller),
  );
  // #end
}
