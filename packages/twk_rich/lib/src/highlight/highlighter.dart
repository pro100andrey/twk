/// Source kept lexed through edits: [Highlighter].
///
/// @docImport 'code_view.dart';
library;

import 'dart:typed_data';

import 'package:twk/twk.dart' show FrameJob;

import 'lexer.dart';
import 'token.dart';

/// Source in a [language], split into lines and lexed line by line, each
/// line from the state the line before ended in, on demand.
///
/// Nothing is lexed when the source is made. What a line has for tokens
/// ([lineTokens]) is lexed when it is asked for, from the nearest line
/// before it whose state is known: the state a line ends in is kept for
/// every [checkpointInterval]th line, and lexing a line asks for the
/// checkpoint above it, which lexes the lines between the last known
/// checkpoint and it, their tokens thrown away. The tokens of the lines
/// lately asked for are kept packed in an arena ([LineTokens]) of a few
/// hundred lines; those of the rest are lexed again when asked. So a
/// source of a hundred thousand lines holds its text, a checkpoint per 64
/// lines and the tokens of the window shown, and an edit forgets the
/// checkpoints below it and lexes nothing: what it changes is lexed when
/// it is looked at, so a line is always lexed as the whole text would lex
/// it. [catchUp] ([HighlighterCatchUp]) makes the checkpoints known in the
/// background, so a jump to the end of the source finds them there.
///
/// A line break is `\n` or `\r\n`; text that ends in one ends in an empty
/// line.
///
/// A line of JSON lexed, and lexed again alone after an edit to it:
///
/// ```dart
/// final source = Highlighter(languageNamed('json'), '{"a": 1}');
/// source.tokens(0); // punctuation `{`, key `"a"`, punctuation `:`, …
/// source.update('{"a": 2}'); // the line changed
/// ```
///
/// See also:
///
///  * [CodeView], which shows source highlighted and keeps one of these
///    through changes to its code.
final class Highlighter {
  /// [text] in [language], empty by default, split into lines, none lexed.
  Highlighter(this.language, [String text = '']) : _lines = splitLines(text);

  /// The lines between the checkpoints, whose states are kept.
  static const checkpointInterval = 64;

  /// How many lines' tokens are kept at most.
  static const cachedLines = 512;

  // the words the arena of tokens holds, and the longest line it takes
  static const _arenaWords = 16384;
  static const int _arenaLine = _arenaWords ~/ 4;

  /// The language the lines are lexed in.
  final Language language;

  final List<String> _lines;

  // the state at the start of line 64 * k, for each k known: the state of
  // the first line is null
  final List<Object?> _checkpoints = [null];

  // the tokens of the lines lexed lately, in an arena that is replaced by
  // a new one, and the cache emptied, when it is full
  var _arena = Uint32List(_arenaWords);
  var _used = 0;
  final _cache = <int, LineTokens>{};

  // lexing goes on from here when the line asked for is the next: the
  // state at the start of line [_cursor], -1 for none
  var _cursor = -1;
  Object? _cursorState;

  final _scanner = TokenScanner('');

  /// How many lines the source has, at least one.
  int get lineCount => _lines.length;

  /// The text of line [index], without its line break.
  String line(int index) => _lines[index];

  /// The tokens of line [index] packed, which give back its text in order
  /// with [LineTokens.tokenStart] and [LineTokens.tokenEnd], the rest of
  /// the line past the last one plain. Lexes the line if it is not among
  /// those kept, and the lines between it and the checkpoint above it.
  LineTokens lineTokens(int index) {
    RangeError.checkValidIndex(index, _lines);
    final cached = _cache[index];
    if (cached != null) {
      return cached;
    }
    final checkpoint = index ~/ checkpointInterval;
    var at = checkpoint * checkpointInterval;
    Object? state;
    if (_cursor >= at && _cursor <= index) {
      at = _cursor;
      state = _cursorState;
    } else {
      _know(checkpoint);
      state = _checkpoints[checkpoint];
    }
    final lexer = language.lexer;
    final s = _scanner;
    for (; at <= index; at++) {
      s.reset(_lines[at]);
      state = lexer.lexLine(s, state);
      if (!_cache.containsKey(at)) {
        _keep(at, s.packed);
      }
    }
    _cursor = index + 1;
    _cursorState = state;
    return _cache[index]!;
  }

  /// The tokens of line [index] as [Token]s, each with its text: the
  /// packed ones ([lineTokens]) of a line, for what wants them so.
  List<Token> tokens(int index) => lineTokens(index).toTokens(_lines[index]);

  void _keep(int index, LineTokens tokens) {
    final count = tokens.count;
    if (count == 0) {
      _cache[index] = LineTokens.empty;
      return;
    }
    if (count > _arenaLine) {
      _cache[index] = LineTokens(
        Uint32List.fromList(Uint32List.sublistView(tokens.arena, 0, count)),
        0,
        count,
      );
      return;
    }
    if (_used + count > _arena.length || _cache.length >= cachedLines) {
      _arena = Uint32List(_arenaWords);
      _used = 0;
      _cache.clear();
    }
    _arena.setRange(_used, _used + count, tokens.arena);
    _cache[index] = LineTokens(_arena, _used, count);
    _used += count;
  }

  // makes checkpoint [k] known, lexing from the last known one, the tokens
  // thrown away
  void _know(int k) {
    while (_checkpoints.length <= k) {
      _lexCheckpoint();
    }
  }

  // lexes the 64 lines after the last known checkpoint and makes the one
  // they end at known; returns the code units it lexed
  int _lexCheckpoint() {
    var units = 0;
    final from = (_checkpoints.length - 1) * checkpointInterval;
    var state = _checkpoints.last;
    final lexer = language.lexer;
    final s = _scanner;
    for (var i = from; i < from + checkpointInterval; i++) {
      s.reset(_lines[i]);
      state = lexer.lexLine(s, state);
      units += s.line.length + 1;
    }
    _checkpoints.add(state);
    return units;
  }

  /// Whether the state of every checkpoint is known, so that no line is
  /// asked for through lexing others.
  bool get isCaughtUp =>
      _checkpoints.length > (_lines.length - 1) ~/ checkpointInterval;

  /// Makes the checkpoints known that are not, from the last known one on,
  /// lexing about [codeUnits] code units of lines (a checkpoint's worth at
  /// a time) and keeping none of their tokens. Returns how many it lexed,
  /// 0 when it [isCaughtUp].
  int catchUp(int codeUnits) {
    var lexed = 0;
    while (lexed < codeUnits && !isCaughtUp) {
      lexed += _lexCheckpoint();
    }
    return lexed;
  }

  /// Replaces the lines from [start] up to [end] with [lines]. Lexes
  /// nothing: the checkpoints and tokens of the lines from [start] on are
  /// forgotten and made again when asked for.
  void replaceLines(int start, int end, List<String> lines) {
    RangeError.checkValidRange(start, end, _lines.length);
    _lines.replaceRange(start, end, lines);
    if (_lines.isEmpty) {
      _lines.add('');
    }
    final keep = start ~/ checkpointInterval + 1;
    if (_checkpoints.length > keep) {
      _checkpoints.length = keep;
    }
    if (_cursor > start) {
      _cursor = -1;
    }
    _cache.removeWhere((line, _) => line >= start);
  }

  /// Makes [text] the source: replaces the lines from the first that
  /// differs from the old one to the last that does ([replaceLines]).
  void update(String text) {
    final lines = splitLines(text);
    final shorter = lines.length < _lines.length ? lines.length : _lines.length;
    var head = 0;
    while (head < shorter && lines[head] == _lines[head]) {
      head++;
    }
    var tail = 0;
    while (tail < shorter - head &&
        lines[lines.length - 1 - tail] == _lines[_lines.length - 1 - tail]) {
      tail++;
    }
    if (head + tail == lines.length && head + tail == _lines.length) {
      return;
    }
    replaceLines(
      head,
      _lines.length - tail,
      lines.sublist(head, lines.length - tail),
    );
  }

  /// The lines of [text], split at `\n` and `\r\n`.
  static List<String> splitLines(String text) => [
    for (final line in text.split('\n'))
      if (line.endsWith('\r')) line.substring(0, line.length - 1) else line,
  ];
}

/// The background work of making the checkpoints of a [Highlighter] known,
/// for a `FrameWorkScheduler`: lexes a slice of the lines a frame, tokens
/// thrown away.
///
/// A source an edit changed is no longer caught up, and a job that is done
/// is not called again: schedule another after an edit that matters.
final class HighlighterCatchUp implements FrameJob {
  /// The job of catching [source] up.
  HighlighterCatchUp(this.source);

  /// The source whose checkpoints it makes known.
  final Highlighter source;

  /// Units one code unit of a line costs a lexer that emits tokens (twice
  /// the cheapest work: [FrameJob]).
  static const _unitsPerCodeUnit = 2;

  @override
  bool get isDone => source.isCaughtUp;

  @override
  int step(int units) =>
      source.catchUp(units ~/ _unitsPerCodeUnit) * _unitsPerCodeUnit;
}
