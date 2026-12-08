// The SelectionArea page.
part of 'mouse.dart';

/// The SelectionArea page's `view` option.
const _selectionareaView = ChoiceOption<String>(
  'view',
  'selected in',
  values: ['texts', 'log', 'listing'],
  labels: ['two Texts', 'a painted log', 'a numbered listing'],
);

/// The SelectionArea page's `copy` option.
const _selectionareaCopy = SwitchOption(
  'copy',
  'copy on release',
  initial: true,
);

/// The SelectionArea page's `style` option.
const _selectionareaStyle = ChoiceOption<String>(
  'style',
  'style',
  values: ['selection', 'reverse'],
  labels: ["the theme's", 'reverse'],
);

final _selectionareaPage = GalleryPage(
  group: _group,
  title: 'SelectionArea',
  options: const [
    _selectionareaView,
    _selectionareaCopy,
    _selectionareaStyle,
  ],
  build: (context, o) => o(_selectionareaView) == 'log'
      ? _SelectionLog(
          copyOnRelease: o(_selectionareaCopy),
          reverse: o(_selectionareaStyle) == 'reverse',
        )
      : _Selection(
          listing: o(_selectionareaView) == 'listing',
          copyOnRelease: o(_selectionareaCopy),
          reverse: o(_selectionareaStyle) == 'reverse',
        ),
  code: (o) =>
      o(_selectionareaView) == 'log' ? _selectionLogCode(o) : _selectionCode(o),
);

/// The SelectionArea's width.
const _selW = 44;

const _readsMouse =
    'An app that reads the mouse keeps the terminal from selecting its '
    'text, so it selects the text itself.';

const _numbers = '1\n2\n3';

const _lines = 'void main() {\n  run();\n}';

const _copiedLine =
    "                _copied.isEmpty ? 'nothing' : "
    r"_copied.replaceAll('\n', ' '),";

/// Two paragraphs the mouse selects, and what was copied last.
final class _Selection extends StatefulWidget {
  const _Selection({
    required this.listing,
    required this.copyOnRelease,
    required this.reverse,
  });

  /// Lines with their numbers left out of the selection, in place of the
  /// two paragraphs.
  final bool listing;
  final bool copyOnRelease;
  final bool reverse;

  @override
  State<_Selection> createState() => _SelectionState();
}

final class _SelectionState extends State<_Selection> {
  var _copied = '';
  var _copies = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: _selW,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 1,
        children: [
          SelectionArea(
            copyOnRelease: widget.copyOnRelease,
            style: widget.reverse ? const Style(attrs: Attr.reverse) : null,
            onCopy: (text) => setState(() {
              _copied = text;
              _copies++;
            }),
            child: widget.listing
                ? const Row(
                    spacing: 1,
                    children: [
                      ExcludeSelection(child: Text(_numbers)),
                      Text(_lines),
                    ],
                  )
                : const Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 1,
                    children: [
                      Text(_readsMouse),
                      Text('A drag goes on from one paragraph to the next.'),
                    ],
                  ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 1,
            children: [
              Text('copied:', style: theme.muted),
              Expanded(
                child: LitText(
                  _copied.isEmpty ? 'nothing' : _copied.replaceAll('\n', ' '),
                  serial: _copies,
                  style: _copied.isEmpty ? theme.muted : const Style(),
                  maxLines: 2,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _selectionCode(Options o) => [
  "var _copied = '';",
  '',
  '@override',
  'Widget build(BuildContext context) {',
  '  final theme = Theme.of(context);',
  '  return SizedBox(',
  '    width: $_selW,',
  '    child: Column(',
  '      mainAxisSize: .min,',
  '      crossAxisAlignment: .start,',
  '      spacing: 1,',
  '      children: [',
  '        SelectionArea(',
  if (!o(_selectionareaCopy)) '          copyOnRelease: false,',
  if (o(_selectionareaStyle) == 'reverse')
    '          style: const Style(attrs: Attr.reverse),',
  '          onCopy: (text) => setState(() => _copied = text),',
  if (o(_selectionareaView) == 'listing') ...[
    '          child: const Row(',
    '            spacing: 1,',
    '            children: [',
    '              // the numbers are not selected nor copied',
    r"              ExcludeSelection(child: Text('1\n2\n3')),",
    r"              Text('void main() {\n  run();\n}'),",
    '            ],',
    '          ),',
  ] else ...[
    '          child: const Column(',
    '            mainAxisSize: .min,',
    '            crossAxisAlignment: .start,',
    '            spacing: 1,',
    '            children: [',
    '              Text(',
    "                'An app that reads the mouse keeps the terminal from '",
    "                'selecting its text, so it selects the text itself.',",
    '              ),',
    "              Text('A drag goes on from one paragraph to the next.'),",
    '            ],',
    '          ),',
  ],
  '        ),',
  '        // what was copied, in the width the label leaves',
  '        Row(',
  '          crossAxisAlignment: .start,',
  '          spacing: 1,',
  '          children: [',
  "            Text('copied:', style: theme.muted),",
  '            Expanded(',
  '              child: Text(',
  _copiedLine,
  '                style: _copied.isEmpty ? theme.muted : const Style(),',
  '                maxLines: 2,',
  '                overflow: .ellipsis,',
  '              ),',
  '            ),',
  '          ],',
  '        ),',
  '      ],',
  '    ),',
  '  );',
  '}',
].join('\n');

/// The painted log's lines.
final List<String> _logLines = [
  for (var i = 1; i <= 20; i++)
    '12:00:${'$i'.padLeft(2, '0')} GET /files/$i ${i % 7 == 0 ? 404 : 200}',
];

/// A SelectionArea over a [_Log] in a box that Tab focuses, and what was
/// copied from it.
final class _SelectionLog extends StatefulWidget {
  const _SelectionLog({required this.copyOnRelease, required this.reverse});

  final bool copyOnRelease;
  final bool reverse;

  @override
  State<_SelectionLog> createState() => _SelectionLogState();
}

final class _SelectionLogState extends State<_SelectionLog> {
  var _copied = '';
  var _copies = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: _selW,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 1,
        children: [
          SelectionArea(
            copyOnRelease: widget.copyOnRelease,
            style: widget.reverse ? const Style(attrs: Attr.reverse) : null,
            onCopy: (text) => setState(() {
              _copied = text;
              _copies++;
            }),
            child: FocusBuilder(
              builder: (context, hasFocus, log) => Box(
                border: Border.all(
                  type: BorderType.rounded,
                  style: hasFocus ? theme.primary : theme.border,
                ),
                child: log,
              ),
              child: Focus(child: _Log(_logLines)),
            ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 1,
            children: [
              Text('copied:', style: theme.muted),
              Expanded(
                child: LitText(
                  _copied.isEmpty ? 'nothing' : _copied.replaceAll('\n', ' '),
                  serial: _copies,
                  style: _copied.isEmpty ? theme.muted : const Style(),
                  maxLines: 2,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A log painted row by row, the number of each line in a gutter that is
/// no text: a SelectableSurface, which a SelectionArea selects in as in a
/// Text, and which a drag past its top or bottom scrolls.
final class _Log extends LeafRenderObjectWidget {
  const _Log(this.lines);

  final List<String> lines;

  @override
  _RenderLog createRenderObject(BuildContext context) =>
      _RenderLog(lines, Theme.of(context).muted);

  @override
  void updateRenderObject(BuildContext context, _RenderLog renderObject) =>
      renderObject.numbers = Theme.of(context).muted;
}

final class _RenderLog extends RenderObject with SelectableSurface {
  _RenderLog(this.lines, this._numbers)
    : _text = lines.map((line) => '$line\n').join();

  final List<String> lines;

  // the text of all the lines, each ended by a line break
  final String _text;

  Style _numbers;
  Style get numbers => _numbers;
  set numbers(Style value) {
    if (value != _numbers) {
      _numbers = value;
      markNeedsPaint();
    }
  }

  /// The first line shown, and the columns of the numbers.
  var _top = 0;
  static const _gutter = 4;

  // what is selected of the text, in what pen
  (int, int)? _selected;
  var _pen = const Pen();

  /// Where line [i] starts in the text.
  int _start(int i) => [
    for (final line in lines.take(i)) line.length + 1,
  ].fold(0, (a, b) => a + b);

  @override
  bool get hasSelectableContent => lines.isNotEmpty;

  @override
  SelectionAnchor? get firstSelectionAnchor => const TextAnchor(0);

  @override
  SelectionAnchor? get lastSelectionAnchor => TextAnchor(_text.length);

  @override
  bool hitTestSelection(
    int x,
    int y,
    SurfaceHitBuffer into, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) {
    final i = _top + y;
    final end = _text.length;
    var (from, to) = i < 0 ? (0, 0) : (end, end);
    if (i >= 0 && i < lines.length) {
      final start = _start(i);
      final column = x - _gutter;
      final next = start + lines[i].length + 1;
      (from, to) = column < 0
          ? (start, start)
          : column >= lines[i].length
          ? (next, next)
          : (start + column, start + column + 1);
      if (granularity == SelectionGranularity.line) {
        (from, to) = (start, next - 1);
      } else if (granularity == SelectionGranularity.word &&
          words != null &&
          from < to) {
        into.set(from - start, to - start);
        words(lines[i], into);
        (from, to) = (start + into.from, start + into.to);
      }
    }
    into.set(from, to);
    return true;
  }

  @override
  void applySelection(SurfaceSelection? selection, Pen pen) {
    _selected = selection == null
        ? null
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
    _text,
    (selection.start as TextAnchor).offset,
    (selection.end as TextAnchor).offset,
    out,
    trim: trimTrailingBlanks,
    maxBytes: maxBytes,
  );

  @override
  bool scrollSelectionBy(int rows, int columns) {
    final most = lines.length > height ? lines.length - height : 0;
    final top = (_top + rows).clamp(0, most);
    if (top == _top) {
      return false;
    }
    _top = top;
    markNeedsPaint();
    return true;
  }

  @override
  void performLayout(BoxConstraints c) {
    width = c.maxWidth;
    height = c.constrainHeight(5);
  }

  @override
  void paint(PaintContext ctx) {
    final canvas = ctx.canvas;
    final styles = canvas.styles;
    final numbers = _numbers.penIn(styles);
    final selected = styles.pen(_pen);
    final plain = const Style().penIn(styles);
    for (var y = 0; y < height && _top + y < lines.length; y++) {
      final i = _top + y;
      canvas.text(0, y, '${i + 1}'.padLeft(_gutter - 1), numbers);
      final start = _start(i);
      for (var k = 0; k < lines[i].length && _gutter + k < width; k++) {
        final at = start + k;
        final marked = switch (_selected) {
          (final a, final b) => at >= a && at < b,
          null => false,
        };
        canvas.text(
          _gutter + k,
          y,
          lines[i][k],
          marked ? selected : plain,
        );
      }
    }
  }
}

// The log Code's lines too long for a line of Dart.
const _logLine0 =
    r"    '12:00:${'$i'.padLeft(2, '0')} GET /files/$i ${i % 7 == 0 ? 404 : 200}',";

const _logLine1 =
    r"                _copied.isEmpty ? 'nothing' : _copied.replaceAll('\n', ' '),";

String _selectionLogCode(Options o) => [
  "var _copied = '';",
  '',
  'static final _lines = [',
  '  for (var i = 1; i <= 20; i++)',
  _logLine0,
  '];',
  '',
  '@override',
  'Widget build(BuildContext context) {',
  '  final theme = Theme.of(context);',
  '  return SizedBox(',
  '    width: 44,',
  '    child: Column(',
  '      mainAxisSize: .min,',
  '      crossAxisAlignment: .start,',
  '      spacing: 1,',
  '      children: [',
  '        SelectionArea(',
  if (!o(_selectionareaCopy)) '          copyOnRelease: false,',
  if (o(_selectionareaStyle) == 'reverse')
    '          style: const Style(attrs: Attr.reverse),',
  '          onCopy: (text) => setState(() => _copied = text),',
  '          // the border primary while the focus is in it: Escape clears',
  '          child: FocusBuilder(',
  '            builder: (context, hasFocus, log) => Box(',
  '              border: .all(',
  '                type: .rounded,',
  '                style: hasFocus ? theme.primary : theme.border,',
  '              ),',
  '              child: log,',
  '            ),',
  '            child: Focus(child: _Log(_lines)),',
  '          ),',
  '        ),',
  '        // what was copied, in the width the label leaves',
  '        Row(',
  '          crossAxisAlignment: .start,',
  '          spacing: 1,',
  '          children: [',
  "            Text('copied:', style: theme.muted),",
  '            Expanded(',
  '              child: Text(',
  _logLine1,
  '                style: _copied.isEmpty ? theme.muted : const Style(),',
  '                maxLines: 2,',
  '                overflow: .ellipsis,',
  '              ),',
  '            ),',
  '          ],',
  '        ),',
  '      ],',
  '    ),',
  '  );',
  '}',
  '',
  '/// A log painted row by row, the number of each line in a gutter that',
  '/// is no text: a SelectableSurface, which a SelectionArea selects in as in',
  '/// a Text, and which a drag past its top or bottom scrolls.',
  'final class _Log extends LeafRenderObjectWidget {',
  '  const _Log(this.lines);',
  '',
  '  final List<String> lines;',
  '',
  '  @override',
  '  _RenderLog createRenderObject(BuildContext context) =>',
  '      _RenderLog(lines, Theme.of(context).muted);',
  '',
  '  @override',
  '  void updateRenderObject(BuildContext context, _RenderLog renderObject) =>',
  '      renderObject.numbers = Theme.of(context).muted;',
  '}',
  '',
  'final class _RenderLog extends RenderObject with SelectableSurface {',
  '  _RenderLog(this.lines, this._numbers)',
  r"    : _text = lines.map((line) => '$line\n').join();",
  '',
  '  final List<String> lines;',
  '',
  '  // the text of all the lines, each ended by a line break',
  '  final String _text;',
  '',
  '  Style _numbers;',
  '  Style get numbers => _numbers;',
  '  set numbers(Style value) {',
  '    if (value != _numbers) {',
  '      _numbers = value;',
  '      markNeedsPaint();',
  '    }',
  '  }',
  '',
  '  /// The first line shown, and the columns of the numbers.',
  '  var _top = 0;',
  '  static const _gutter = 4;',
  '',
  '  // what is selected of the text, in what pen',
  '  (int, int)? _selected;',
  '  var _pen = const Pen();',
  '',
  '  /// Where line [i] starts in the text.',
  '  int _start(int i) => [',
  '    for (final line in lines.take(i)) line.length + 1,',
  '  ].fold(0, (a, b) => a + b);',
  '',
  '  @override',
  '  bool get hasSelectableContent => lines.isNotEmpty;',
  '',
  '  @override',
  '  SelectionAnchor? get firstSelectionAnchor => const TextAnchor(0);',
  '',
  '  @override',
  '  SelectionAnchor? get lastSelectionAnchor => TextAnchor(_text.length);',
  '',
  '  @override',
  '  bool hitTestSelection(',
  '    int x,',
  '    int y,',
  '    SurfaceHitBuffer into, {',
  '    SelectionGranularity granularity = SelectionGranularity.grapheme,',
  '    int? paneLock,',
  '    WordRange? words,',
  '  }) {',
  '    final i = _top + y;',
  '    final end = _text.length;',
  '    var (from, to) = i < 0 ? (0, 0) : (end, end);',
  '    if (i >= 0 && i < lines.length) {',
  '      final start = _start(i);',
  '      final column = x - _gutter;',
  '      final next = start + lines[i].length + 1;',
  '      (from, to) = column < 0',
  '          ? (start, start)',
  '          : column >= lines[i].length',
  '          ? (next, next)',
  '          : (start + column, start + column + 1);',
  '      if (granularity == SelectionGranularity.line) {',
  '        (from, to) = (start, next - 1);',
  '      } else if (granularity == SelectionGranularity.word &&',
  '          words != null &&',
  '          from < to) {',
  '        into.set(from - start, to - start);',
  '        words(lines[i], into);',
  '        (from, to) = (start + into.from, start + into.to);',
  '      }',
  '    }',
  '    into.set(from, to);',
  '    return true;',
  '  }',
  '',
  '  @override',
  '  void applySelection(SurfaceSelection? selection, Pen pen) {',
  '    _selected = selection == null',
  '        ? null',
  '        : (',
  '            (selection.start as TextAnchor).offset,',
  '            (selection.end as TextAnchor).offset,',
  '          );',
  '    _pen = pen;',
  '    markNeedsPaint();',
  '  }',
  '',
  '  @override',
  '  void writeSelectedText(',
  '    SurfaceSelection selection,',
  '    StringSink out, {',
  '    required bool trimTrailingBlanks,',
  '    int? maxBytes,',
  '  }) => writeSelectedTextRange(',
  '    _text,',
  '    (selection.start as TextAnchor).offset,',
  '    (selection.end as TextAnchor).offset,',
  '    out,',
  '    trim: trimTrailingBlanks,',
  '    maxBytes: maxBytes,',
  '  );',
  '',
  '  @override',
  '  bool scrollSelectionBy(int rows, int columns) {',
  '    final most = lines.length > height ? lines.length - height : 0;',
  '    final top = (_top + rows).clamp(0, most);',
  '    if (top == _top) {',
  '      return false;',
  '    }',
  '    _top = top;',
  '    markNeedsPaint();',
  '    return true;',
  '  }',
  '',
  '  @override',
  '  void performLayout(BoxConstraints c) {',
  '    width = c.maxWidth;',
  '    height = c.constrainHeight(5);',
  '  }',
  '',
  '  @override',
  '  void paint(PaintContext ctx) {',
  '    final canvas = ctx.canvas;',
  '    final styles = canvas.styles;',
  '    final numbers = _numbers.penIn(styles);',
  '    final selected = styles.pen(_pen);',
  '    final plain = const Style().penIn(styles);',
  '    for (var y = 0; y < height && _top + y < lines.length; y++) {',
  '      final i = _top + y;',
  r"      canvas.text(0, y, '${i + 1}'.padLeft(_gutter - 1), numbers);",
  '      final start = _start(i);',
  '      for (var k = 0; k < lines[i].length && _gutter + k < width; k++) {',
  '        final at = start + k;',
  '        final marked = switch (_selected) {',
  '          (final a, final b) => at >= a && at < b,',
  '          null => false,',
  '        };',
  '        canvas.text(',
  '          _gutter + k,',
  '          y,',
  '          lines[i][k],',
  '          marked ? selected : plain,',
  '        );',
  '      }',
  '    }',
  '  }',
  '}',
].join('\n');
