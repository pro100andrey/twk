// The Scrollable2D page.
part of 'scrolling.dart';

final _scrollable2dPage = GalleryPage(
  group: _group,
  title: 'Scrollable2D',
  build: (context, o) => const _GridPage(),
  code: (o) => _gridCode,
);

/// The grid's rows and columns.
const _gridRows = 40;

const _gridCols = 100;

/// Row [y] of the grid: its number, then columns counted in tens.
String _gridRow(int y) =>
    '${y + 1}'.padLeft(3) +
    String.fromCharCodes([
      for (var x = 0; x < _gridCols; x++)
        if (x % 10 == 0) 0x7c else 0x30 + x % 10,
    ]);

/// A grid of numbered rows that a Scrollable2D scrolls down and across.
final class _GridPage extends StatefulWidget {
  const _GridPage();

  @override
  State<_GridPage> createState() => _GridPageState();
}

final class _GridPageState extends State<_GridPage> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 1,
    children: [
      _boxed(
        _boxW,
        _scrollH,
        Scrollable2D(
          verticalController: _vertical,
          horizontalController: _horizontal,
          viewportBuilder: (context, vertical, horizontal) => LayoutBuilder(
            builder: (context, constraints) {
              vertical.applyExtents(constraints.maxHeight, _gridRows);
              horizontal.applyExtents(constraints.maxWidth, _gridCols + 3);
              return ListenableBuilder(
                listenable: Listenable.merge([vertical, horizontal]),
                builder: (_, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (
                      var y = vertical.pixels;
                      y < _gridRows &&
                          y < vertical.pixels + constraints.maxHeight;
                      y++
                    )
                      Text(
                        _gridRow(y).substring(
                          horizontal.pixels,
                          horizontal.pixels + constraints.maxWidth,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
      ListenableBuilder(
        listenable: Listenable.merge([_vertical, _horizontal]),
        builder: (context, _) {
          final theme = Theme.of(context);
          return Text.rich([
            Span('row ', theme.muted),
            Span('${_vertical.offset}'),
            Span(', column ', theme.muted),
            Span('${_horizontal.offset}'),
          ]);
        },
      ),
    ],
  );
}

final String _gridCode = [
  'final _vertical = ScrollController();',
  'final _horizontal = ScrollController();',
  '',
  '@override',
  'void dispose() {',
  '  _vertical.dispose();',
  '  _horizontal.dispose();',
  '  super.dispose();',
  '}',
  '',
  '// row y: its number, then the columns, a bar at each ten',
  'String _row(int y) =>',
  r"    '${y + 1}'.padLeft(3) +",
  '    String.fromCharCodes([',
  '      for (var x = 0; x < $_gridCols; x++)',
  '        if (x % 10 == 0) 0x7c else 0x30 + x % 10,',
  '    ]);',
  '',
  '@override',
  'Widget build(BuildContext context) {',
  '  final theme = Theme.of(context);',
  '  return Column(',
  '    mainAxisSize: .min,',
  '    crossAxisAlignment: .start,',
  '    spacing: 1,',
  '    children: [',
  '      SizedBox(',
  '        width: $_boxW,',
  '        height: $_scrollH,',
  ..._focusBox('        '),
  '          child: Scrollable2D(',
  '            verticalController: _vertical,',
  '            horizontalController: _horizontal,',
  '            viewportBuilder: (context, vertical, horizontal) =>',
  '                LayoutBuilder(',
  '              builder: (context, constraints) {',
  '                vertical.applyExtents(constraints.maxHeight, $_gridRows);',
  '                horizontal.applyExtents(',
  '                  constraints.maxWidth,',
  '                  ${_gridCols + 3},',
  '                );',
  '                return ListenableBuilder(',
  '                  listenable: Listenable.merge([vertical, horizontal]),',
  '                  builder: (_, _) => Column(',
  '                    crossAxisAlignment: .start,',
  '                    children: [',
  '                      for (',
  '                        var y = vertical.pixels;',
  '                        y < $_gridRows &&',
  '                            y < vertical.pixels + constraints.maxHeight;',
  '                        y++',
  '                      )',
  '                        Text(',
  '                          _row(y).substring(',
  '                            horizontal.pixels,',
  '                            horizontal.pixels + constraints.maxWidth,',
  '                          ),',
  '                        ),',
  '                    ],',
  '                  ),',
  '                );',
  '              },',
  '            ),',
  '          ),',
  '        ),',
  '      ),',
  '      ListenableBuilder(',
  '        listenable: Listenable.merge([_vertical, _horizontal]),',
  '        builder: (context, _) => Text.rich([',
  "          Span('row ', theme.muted),",
  r"          Span('${_vertical.offset}'),",
  "          Span(', column ', theme.muted),",
  r"          Span('${_horizontal.offset}'),",
  '        ]),',
  '      ),',
  '    ],',
  '  );',
  '}',
].join('\n');
