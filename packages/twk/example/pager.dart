// A pager for a file of any size, what `less` in a pseudo-terminal is for:
// the file read by windows and counted in the background (the count and
// the scrollbar grow while it runs), followed while it is written to,
// filtered and searched over its whole length, its lines at a level
// that their text says.
//
// The arrows, Page Up, Page Down, Home and End scroll; End goes to the last
// line counted and follows the file as it grows, as `G` does in `less`.
// `/` types a search (n and N go to the next and the previous match), `f`
// a filter that keeps the lines with it in, `l` the level from which lines
// show (every line, then warnings and errors, then errors), Escape ends
// the typing and Ctrl+Q quits.
//
//   dart run example/pager.dart <file>
import 'dart:io';

import 'package:twk/log.dart';
import 'package:twk/twk.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1 || !File(args.single).existsSync()) {
    stderr.writeln('usage: dart run example/pager.dart <file>');
    exitCode = 2;
    return;
  }
  await runApp(Pager(path: args.single));
}

/// The level of a line from what it says: `ERROR` or `FATAL` an error,
/// `WARN` a warning, any other line info.
LogLevel levelOfSpans(List<Span> spans) {
  final text = spans.map((s) => s.text).join();
  if (text.contains('ERROR') || text.contains('FATAL')) {
    return .error;
  }
  return text.contains('WARN') ? .warning : .info;
}

/// What the text field below the log is typing, if anything.
enum Typing { none, search, filter }

/// The file at [path] in a [LogView], with the keys to search it, filter
/// it and choose the level; [poll] is how often it looks for what was
/// written to the file.
final class Pager extends StatefulWidget {
  const Pager({
    required this.path,
    this.poll = const Duration(seconds: 1),
    super.key,
  });

  final String path;
  final Duration poll;

  @override
  State<Pager> createState() => _PagerState();
}

final class _PagerState extends State<Pager> {
  late final LogController _log;
  final _field = TextEditingController();
  final _fieldNode = FocusNode(debugLabel: 'typing');
  final _logNode = FocusNode(debugLabel: 'log');
  Typing _typing = .none;

  /// The levels the `l` key goes through.
  static const List<LogLevel> _levels = [
    LogLevel.debug,
    LogLevel.warning,
    LogLevel.error,
  ];

  @override
  void initState() {
    super.initState();
    _log = LogController.file(
      widget.path,
      poll: widget.poll,
      levelOf: levelOfSpans,
    )..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _log.dispose();
    _field.dispose();
    _fieldNode.dispose();
    _logNode.dispose();
    super.dispose();
  }

  void _type(Typing what) => setState(() {
    _typing = what;
    _field.text = what == .filter ? _log.filter : _log.query;
    AppBinding.of(context)
        .addPostFrameCallback((_) => _fieldNode.requestFocus());
  });

  void _endTyping() {
    setState(() => _typing = .none);
    AppBinding.of(context).addPostFrameCallback((_) => _logNode.requestFocus());
  }

  void _edited(String text) {
    if (_typing == .filter) {
      _log.filter = text;
    } else {
      _log.query = text;
      _log.nextMatch();
    }
  }

  void _nextLevel() {
    final next = (_levels.indexOf(_log.level) + 1) % _levels.length;
    _log.level = _levels[next];
  }

  String _summary() {
    final scanning = _log.scanProgress < 1
        ? ' scanning ${(_log.scanProgress * 100).round()} %'
        : '';
    return '${_log.shownLength} of ${_log.length} lines$scanning';
  }

  @override
  Widget build(BuildContext context) => KeyBindings(
    {
      '/': () => _type(.search),
      'f': () => _type(.filter),
      'l': _nextLevel,
      'ctrl+q': () => AppBinding.of(context).quit(),
    },
    hints: const {
      '/': 'search',
      'f': 'filter',
      'l': 'level',
      'ctrl+q': 'quit',
    },
    child: Column(
      crossAxisAlignment: .stretch,
      children: [
        Expanded(
          child: LogView(
            controller: _log,
            showTime: false,
            wrap: false,
            focusNode: _logNode,
            autofocus: true,
          ),
        ),
        if (_typing == .none)
          // the path gives way (its middle is cut) so the summary is never
          // split by a wrap, whatever the path's length
          Row(
            children: [
              Expanded(
                child: Text.line(
                  ' ${widget.path}',
                  overflow: .ellipsisMiddle,
                ),
              ),
              Text('  ${_log.level.name}+  ${_summary()} '),
            ],
          )
        else
          KeyBindings(
            {'escape': _endTyping},
            child: Row(
              children: [
                Text(_typing == .filter ? ' filter: ' : ' search: '),
                Expanded(
                  child: TextField(
                    controller: _field,
                    semanticsLabel: 'Search or filter',
                    focusNode: _fieldNode,
                    onChanged: _edited,
                    onSubmitted: (_) => _endTyping(),
                  ),
                ),
              ],
            ),
          ),
        const KeyHintsBar(),
      ],
    ),
  );
}
