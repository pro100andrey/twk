// The MarkdownStream page: MarkdownView.stream.
part of 'rich.dart';

// a model's tokens: thinking, then 6 characters every 40 ms
const _streamThink = 400;
const _streamPiece = 40;
const _streamPieceLength = 6;

/// The answer the fake model streams: a heading, a block of code and a
/// table.
const _streamAnswer = r'''
## Reading a file

Use `File` from `dart:io`:

```dart
import 'dart:io';

Future<void> main() async {
  final file = File('notes.txt');
  final text = await file.readAsString();
  final lines = text.split('\n');
  print(lines.length);
}
```

Two ways to read it:

| method         | gives          |
|----------------|----------------|
| `readAsString` | the whole text |
| `openRead`     | bytes in chunks |
''';

const int _streamPieces =
    (_streamAnswer.length + _streamPieceLength - 1) ~/ _streamPieceLength;

/// The MarkdownStream page's `eager` option.
const _markdownStreamEager = SwitchOption('eager', 'eager lines');

/// The MarkdownStream page's `width` option.
final _markdownStreamWidth = SliderOption(
  'width',
  'width',
  min: 30,
  max: 72,
  initial: 50,
  format: (v) => '$v cells',
);

final _markdownStream = GalleryPage(
  group: _group,
  title: 'MarkdownStream',
  about:
      'An answer that arrives in pieces: MarkdownStream.add takes each, '
      'MarkdownView.stream shows the stream, making rows of the blocks that '
      'changed and leaving those settled alone. takeSettled gives what an '
      'app puts in the terminal history; with SettlePolicy.eagerLines it '
      'gives a block of code line by line as it is written, not at its '
      'end. restart asks the model again.',
  options: [_markdownStreamEager, _markdownStreamWidth],
  build: (context, o) => inRoom(
    (rw, rh) => _StreamDemo(
      eager: o(_markdownStreamEager),
      width: math.min(o(_markdownStreamWidth).toInt(), rw),
      height: clampTo(rh, 8, 24),
    ),
  ),
  heightIn: (o, room) => clampTo(room.height, 8, 24),
  codeIn: (o, room) {
    final (rw, rh) = codeRoomOf(room);
    final w = math.min(o(_markdownStreamWidth).toInt(), rw);
    final h = clampTo(rh, 8, 24);
    final eager = o(_markdownStreamEager);
    return [
      ..._dartString('_answer', _streamAnswer),
      '',
      '// model tokens: $_streamPieceLength chars every $_streamPiece ms',
      'var _stream = MarkdownStream(',
      "  '',",
      if (eager) '  SettlePolicy.eagerLines,',
      ');',
      'var _fed = 0;',
      'var _history = 0;',
      'late Timer _timer;',
      '',
      '@override',
      'void initState() {',
      '  super.initState();',
      '  _ask();',
      '}',
      '',
      'void _restart() {',
      '  _timer.cancel();',
      '  _stream.dispose();',
      '  setState(() {',
      '    // a stream that is closed takes no more: a new one',
      '    _stream = MarkdownStream(',
      "      '',",
      if (eager) '      SettlePolicy.eagerLines,',
      '    );',
      '    _fed = 0;',
      '    _history = 0;',
      '  });',
      '  _ask();',
      '}',
      '',
      'void _ask() {',
      '  _timer = AppBinding.of(context).startPeriodic(',
      '    const Duration(milliseconds: $_streamPiece),',
      '    (_) {',
      '      final end = _fed + $_streamPieceLength;',
      '      if (end >= _answer.length) {',
      '        _timer.cancel();',
      '        _stream.add(_answer.substring(_fed));',
      '        _stream.close();',
      '      } else {',
      '        _stream.add(_answer.substring(_fed, end));',
      '      }',
      '      _fed = end;',
      '      // what a terminal history would take of it',
      '      setState(() => _history += _stream.takeSettled().length);',
      '    },',
      '  );',
      '}',
      '',
      '@override',
      'void dispose() {',
      '  _timer.cancel();',
      '  _stream.dispose();',
      '  super.dispose();',
      '}',
      '',
      '@override',
      'Widget build(BuildContext context) {',
      '  final theme = Theme.of(context);',
      '  return SizedBox(',
      '    width: $w,',
      '    height: $h,',
      '    child: Column(',
      '      crossAxisAlignment: .stretch,',
      '      spacing: 1,',
      '      children: [',
      '        Expanded(',
      '          child: Scrollbar(',
      '            style: theme.border,',
      '            child: ListView(',
      '              stickToBottom: true,',
      '              children: [',
      '                MarkdownView.stream(',
      '                  _stream,',
      '                  mode: RichScrollMode.inline,',
      '                ),',
      '              ],',
      '            ),',
      '          ),',
      '        ),',
      '        Row(',
      '          spacing: 2,',
      '          children: [',
      "            Button('restart', onPressed: _restart),",
      r"            Text('$_history settled', style: theme.muted),",
      '          ],',
      '        ),',
      '      ],',
      '    ),',
      '  );',
      '}',
    ].join('\n');
  },
);

/// The fake model's answer in a MarkdownView.stream, and the history it
/// would put in the terminal.
final class _StreamDemo extends StatefulWidget {
  const _StreamDemo({
    required this.eager,
    required this.width,
    required this.height,
  });

  final bool eager;
  final int width;
  final int height;

  @override
  State<_StreamDemo> createState() => _StreamDemoState();
}

final class _StreamDemoState extends TimedState<_StreamDemo> {
  MarkdownStream? _stream;
  bool? _eager;
  var _fed = 0;
  var _history = 0;

  /// When the model was asked, on the gallery's clock.
  int get _start => keptOr('start', 0);

  void _restart() => keep('start', clockNow);

  @override
  void dispose() {
    _stream?.dispose();
    super.dispose();
  }

  @override
  Widget buildTimed(BuildContext context) {
    final theme = Theme.of(context);
    final t = now - _start;
    final pieces = t < _streamThink
        ? 0
        : math.min(_streamPieces, (t - _streamThink) ~/ _streamPiece + 1);
    final policy = widget.eager ? SettlePolicy.eagerLines : SettlePolicy.block;
    if (_stream == null || _eager != widget.eager || pieces < _fed) {
      // asked again, or the policy changed: a stream that was closed takes
      // no more
      _stream?.dispose();
      _stream = MarkdownStream('', policy);
      _eager = widget.eager;
      _fed = 0;
      _history = 0;
    }
    final stream = _stream!;
    if (pieces > _fed) {
      final end = math.min(_streamAnswer.length, pieces * _streamPieceLength);
      stream.add(_streamAnswer.substring(_fed * _streamPieceLength, end));
      if (pieces == _streamPieces) {
        stream.close();
      }
      _fed = pieces;
      _history += stream.takeSettled().length;
    }
    final done = pieces == _streamPieces;
    if (!done) {
      wake(
        _start +
            (pieces == 0 ? _streamThink : _streamThink + pieces * _streamPiece),
      );
    }
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 1,
        children: [
          Expanded(
            child: Scrollbar(
              style: theme.border,
              child: ListView(
                stickToBottom: true,
                children: [
                  MarkdownView.stream(stream, mode: RichScrollMode.inline),
                ],
              ),
            ),
          ),
          Row(
            spacing: 2,
            children: [
              Button('restart', onPressed: _restart),
              Text('$_history settled', style: theme.muted),
            ],
          ),
        ],
      ),
    );
  }
}
