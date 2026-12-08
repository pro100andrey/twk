/// Source kept lexed through edits: [Highlighter].
///
/// @docImport 'code_view.dart';
library;

import 'dart:typed_data';

import 'package:twk/twk.dart' show FrameJob;

import 'lexer.dart';
import 'state_table.dart';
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
/// lines (a [StateId] of the source's [StateTable], so that states compare
/// as integers) and the tokens of the window shown, and an edit lexes
/// nothing: what it changes is lexed when it is looked at, so a line is
/// always lexed as the whole text would lex it. The checkpoints after an
/// edit keep their old states until lexing meets one again, where it stops:
/// an edit that opens a comment lexes the lines to the point the comment
/// closes, not to the end. [catchUp] ([HighlighterCatchUp]) makes the
/// checkpoints known in the background, so a jump to the end of the source
/// finds them there.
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

  // the states are made here, and these ids are of this table
  final _states = StateTable();

  // the state at the start of line 64 * k, as a StateId, for each k: the
  // first [_known] are the states of the lines as they are; those after
  // them, if any, are the states the lines had before an edit that moved
  // nothing past it to another checkpoint (-1 where there is none), and
  // are the states again as soon as lexing a checkpoint ends in the one it
  // had before: then nothing after it changes
  final _checkpoints = <int>[0];
  var _known = 1;

  // the tokens of the lines lexed lately, in an arena that is replaced by
  // a new one, and the cache emptied, when it is full
  var _arena = Uint32List(_arenaWords);
  var _used = 0;
  final _cache = <int, LineTokens>{};

  // lexing goes on from here when the line asked for is the next: the
  // state at the start of line [_cursor], -1 for none
  var _cursor = -1;
  StateId _cursorState = StateId.root;

  late final _scanner = TokenScanner('', _states);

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
    StateId state;
    if (_cursor >= at && _cursor <= index) {
      at = _cursor;
      state = _cursorState;
    } else {
      _know(checkpoint);
      state = StateId(_checkpoints[checkpoint]);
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
    while (_known <= k) {
      _lexCheckpoint();
    }
  }

  // lexes the 64 lines after the last known checkpoint and makes the one
  // they end at known; returns the code units it lexed. When the state it
  // ends in is the one the checkpoint had before an edit, the checkpoints
  // after it are known too: the lines after it are the same and lex alike.
  int _lexCheckpoint() {
    var units = 0;
    final from = (_known - 1) * checkpointInterval;
    var state = StateId(_checkpoints[_known - 1]);
    final lexer = language.lexer;
    final s = _scanner;
    for (var i = from; i < from + checkpointInterval; i++) {
      s.reset(_lines[i]);
      state = lexer.lexLine(s, state);
      units += s.line.length + 1;
    }
    if (_known < _checkpoints.length) {
      if (_checkpoints[_known] == state.id) {
        _known = _checkpoints.length;
        return units;
      }
      _checkpoints[_known] = state.id;
    } else {
      _checkpoints.add(state.id);
    }
    _known++;
    if (_states.wantsCollect) {
      _collectStates();
    }
    return units;
  }

  void _collectStates() {
    final roots = [..._checkpoints, _cursorState.id];
    _states.collect(roots);
    _cursorState = StateId(roots.removeLast());
    _checkpoints
      ..clear()
      ..addAll(roots);
  }

  /// Whether the state of every checkpoint is known, so that no line is
  /// asked for through lexing others.
  bool get isCaughtUp => _known > (_lines.length - 1) ~/ checkpointInterval;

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
  /// nothing: the tokens of the lines from [start] on are forgotten, and so
  /// are the checkpoints from [start] on until lexing meets a state they had
  /// (those that moved by whole checkpoints keep theirs to meet), made again
  /// when asked for.
  void replaceLines(int start, int end, List<String> lines) {
    RangeError.checkValidRange(start, end, _lines.length);
    _lines.replaceRange(start, end, lines);
    if (_lines.isEmpty) {
      _lines.add('');
    }
    final total = (_lines.length - 1) ~/ checkpointInterval + 1;
    final before = _checkpoints.length;
    var head = start ~/ checkpointInterval + 1;
    if (head > before) {
      head = before;
    }
    if (head > total) {
      head = total;
    }
    // what an edit moves by whole checkpoints keeps its old states as the
    // ones lexing is to meet again; another shift leaves no use for them
    final delta = lines.length - (end - start);
    var length = head;
    final shift = delta % checkpointInterval == 0
        ? delta ~/ checkpointInterval
        : null;
    if (shift != null) {
      length = before + shift;
      if (length > total) {
        length = total;
      }
      if (length < head) {
        length = head;
      }
    }
    final old = List<int>.of(_checkpoints);
    _checkpoints.length = head;
    for (var k = head; k < length; k++) {
      final was = k - shift!;
      _checkpoints.add(
        was >= 0 &&
                was < before &&
                k * checkpointInterval >= start + lines.length &&
                was * checkpointInterval >= end
            ? old[was]
            : -1,
      );
    }
    if (_known > head) {
      _known = head;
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
