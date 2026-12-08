/// Source kept lexed through edits: [Highlighter].
///
/// @docImport 'code_view.dart';
library;

import 'dart:typed_data';

import 'package:twk/twk.dart' show FrameJob;

import '../source/source.dart';
import 'lexer.dart';
import 'registry.dart';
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
/// checkpoints known in the background; a jump far ahead of them does not
/// wait for it, but lexes the lines shown from a guess ([lineTokens]) and
/// corrects them if the guess was wrong ([onCorrected]). [walk] goes over
/// a range of lines without keeping their tokens.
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
  /// [text] in [language], empty by default, indexed into lines
  /// ([SourceDocument.fromString]), none lexed.
  Highlighter(this.language, [String text = '', LanguageRegistry? registry])
    : _lines = SourceDocument.fromString(text),
      registry = registry ?? LanguageRegistry.standard;

  /// The lines of [lines] in [language], read from it when lexed: nothing
  /// is split or copied, so a [SourceDocument] of a file keeps being what
  /// holds its text.
  Highlighter.over(
    this.language,
    LineSource lines, [
    LanguageRegistry? registry,
  ]) : _lines = lines,
       registry = registry ?? LanguageRegistry.standard;

  /// The lines between the checkpoints, whose states are kept.
  static const checkpointInterval = 64;

  /// How many lines' tokens are kept at most.
  static const cachedLines = 512;

  /// How many checkpoints a line asked for may be past the last one known
  /// before it is lexed [speculatively](lineTokens), without waiting for
  /// the lines above it.
  static const speculateAfter = 8;

  // the words the arena of tokens holds, and the longest line it takes
  static const _arenaWords = 16384;
  static const int _arenaLine = _arenaWords ~/ 4;

  /// The language the lines are lexed in.
  final Language language;

  /// Where the lexer finds the languages it embeds by name, such as those
  /// of Markdown fences: [LanguageRegistry.standard] unless given.
  final LanguageRegistry registry;

  // a SourceDocument, or the lines of an edit by [replaceLines]
  LineSource _lines;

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

  // the state guessed at the start of checkpoint k, for the checkpoints a
  // line was lexed in before they were known: checked when they are
  final _guesses = <int, int>{};

  late final _scanner = TokenScanner('', _states, registry);
  late final _walker = TokenScanner('', _states, registry);

  /// Called when lexing the lines above a line shown showed that its tokens
  /// were lexed from a wrong guess ([lineTokens]), and the lines that were
  /// are forgotten: what shows them asks for them again.
  void Function()? onCorrected;

  /// How many lines the source has, at least one.
  int get lineCount => _lines.lineCount;

  /// The text of line [index], without its line break.
  String line(int index) => _lines.line(index);

  /// The length of line [index] in code units, a source of bytes may tell
  /// without making its string.
  int lineLength(int index) => _lines.lineLength(index);

  /// The tokens of line [index] packed, which give back its text in order
  /// with [LineTokens.tokenStart] and [LineTokens.tokenEnd], the rest of
  /// the line past the last one plain. Lexes the line if it is not among
  /// those kept, and the lines between it and the checkpoint above it.
  ///
  /// A line more than [speculateAfter] checkpoints past the last one known
  /// is not waited for: the lines of its checkpoint are lexed from the
  /// state a source is mostly in (nothing open), a guess, and the tokens
  /// are those of a source where the guess holds. When lexing reaches the
  /// checkpoint ([catchUp]) and finds the guess wrong, the tokens lexed from
  /// it are forgotten and [onCorrected] is called. A jump to the end of a
  /// large source lexes the lines shown, not the lines above them.
  LineTokens lineTokens(int index) {
    RangeError.checkValidIndex(index, this, 'index', lineCount);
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
    } else if (checkpoint < _known) {
      state = StateId(_checkpoints[checkpoint]);
    } else if (checkpoint - _known >= speculateAfter) {
      state = StateId(_guesses[checkpoint] ?? 0);
      _guesses[checkpoint] = state.id;
    } else {
      _know(checkpoint);
      state = StateId(_checkpoints[checkpoint]);
    }
    final lexer = language.lexer;
    final s = _scanner;
    for (; at <= index; at++) {
      if (at % checkpointInterval == 0 && at ~/ checkpointInterval >= _known) {
        // a checkpoint not known: what it is lexed from is a guess
        _guess(at ~/ checkpointInterval, state);
      }
      s.reset(
        at == index ? _lines.line(at) : _lines.readLine(at),
        first: at == 0,
      );
      state = lexer.lexLine(s, state);
      if (!_cache.containsKey(at)) {
        _keep(at, s.packed);
      }
    }
    _cursor = index + 1;
    _cursorState = state;
    return _cache[index]!;
  }

  // notes that the lines of checkpoint [k] are lexed from [state], which is
  // not yet known to be its state
  void _guess(int k, StateId state) {
    final was = _guesses[k];
    if (was != null && was != state.id) {
      // lexed before from another guess: those tokens are not these
      _forget(k);
    }
    _guesses[k] = state.id;
  }

  // forgets the tokens of the lines of checkpoint [k], and the cursor if it
  // is among them or at the end of them
  void _forget(int k) {
    final from = k * checkpointInterval;
    final to = from + checkpointInterval;
    _cache.removeWhere((line, _) => line >= from && line < to);
    if (_cursor >= from && _cursor <= to) {
      _cursor = -1;
    }
  }

  // [state] is the true state of checkpoint [k]: the guess lexed from, if
  // there is one, was wrong or right
  void _check(int k, int state) {
    final guess = _guesses.remove(k);
    if (guess != null && guess != state) {
      _forget(k);
      onCorrected?.call();
    }
  }

  /// Calls [visit] with the tokens of each line from [start] up to [end], in
  /// order, lexing forward and keeping none of them: for what goes over a
  /// whole source, such as a search or a copy, which would empty the lines
  /// kept ([cachedLines]) again and again and lex each line once all the
  /// same. The tokens [visit] gets are good until it returns. Lines that are
  /// not yet known to start a checkpoint make it known as they are passed.
  ///
  /// [visit] must not call this source: lexing it goes on in the middle of
  /// lexing the walk.
  void walk(
    int start,
    int end,
    void Function(int line, LineTokens tokens) visit,
  ) {
    RangeError.checkValidRange(start, end, lineCount);
    if (start == end) {
      return;
    }
    final first = start ~/ checkpointInterval;
    _know(first);
    var state = StateId(_checkpoints[first]);
    final lexer = language.lexer;
    final s = _walker;
    for (var at = first * checkpointInterval; at < end; at++) {
      if (at % checkpointInterval == 0 &&
          at ~/ checkpointInterval == _known &&
          at > 0) {
        _learn(state);
        if (_states.wantsCollect) {
          state = _collectStates(state);
        }
      }
      s.reset(_lines.readLine(at), first: at == 0);
      state = lexer.lexLine(s, state);
      if (at >= start) {
        visit(at, s.packed);
      }
    }
  }

  /// The tokens of line [index] as [Token]s, each with its text: the
  /// packed ones ([lineTokens]) of a line, for what wants them so.
  List<Token> tokens(int index) =>
      lineTokens(index).toTokens(_lines.line(index));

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
  // they end at known; returns the code units it lexed
  int _lexCheckpoint() {
    var units = 0;
    final from = (_known - 1) * checkpointInterval;
    var state = StateId(_checkpoints[_known - 1]);
    final lexer = language.lexer;
    final s = _scanner;
    for (var i = from; i < from + checkpointInterval; i++) {
      s.reset(_lines.readLine(i), first: i == 0);
      state = lexer.lexLine(s, state);
      units += s.line.length + 1;
    }
    _learn(state);
    if (_states.wantsCollect) {
      _collectStates();
    }
    return units;
  }

  // makes the next checkpoint known, as the state [state]. When it is the
  // state the checkpoint had before an edit, the checkpoints after it are
  // known too: the lines after it are the same and lex alike.
  void _learn(StateId state) {
    if (_known < _checkpoints.length) {
      if (_checkpoints[_known] == state.id) {
        for (var k = _known; k < _checkpoints.length; k++) {
          _check(k, _checkpoints[k]);
        }
        _known = _checkpoints.length;
        return;
      }
      _checkpoints[_known] = state.id;
    } else {
      _checkpoints.add(state.id);
    }
    _check(_known, state.id);
    _known++;
  }

  // forgets the states the checkpoints, the guesses and the cursor do not
  // reach, and [live] (a state held by the caller) too; returns [live]
  // renumbered
  StateId _collectStates([StateId live = StateId.root]) {
    final guesses = _guesses.keys.toList();
    final roots = [
      ..._checkpoints,
      for (final k in guesses) _guesses[k]!,
      _cursorState.id,
      live.id,
    ];
    _states.collect(roots);
    final liveId = roots.removeLast();
    _cursorState = StateId(roots.removeLast());
    for (var i = guesses.length - 1; i >= 0; i--) {
      _guesses[guesses[i]] = roots.removeLast();
    }
    _checkpoints
      ..clear()
      ..addAll(roots);
    return StateId(liveId);
  }

  /// Whether the state of every checkpoint is known, so that no line is
  /// asked for through lexing others.
  bool get isCaughtUp => _known > (lineCount - 1) ~/ checkpointInterval;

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
  /// when asked for. A source that is not a list of lines of its own is
  /// copied into one first, each line made a string.
  void replaceLines(int start, int end, List<String> lines) {
    RangeError.checkValidRange(start, end, lineCount);
    final own = _lines is _ListLines
        ? _lines as _ListLines
        : _ListLines([
            for (var i = 0; i < _lines.lineCount; i++) _lines.line(i),
          ]);
    _lines = own;
    own.lines.replaceRange(start, end, lines);
    if (own.lines.isEmpty) {
      own.lines.add('');
    }
    _edited(start, end, lines.length);
  }

  // the lines from [start] up to [end] of the source before are the
  // [inserted] lines from [start] of the one now
  void _edited(int start, int end, int inserted) {
    final total = (lineCount - 1) ~/ checkpointInterval + 1;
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
    final delta = inserted - (end - start);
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
                k * checkpointInterval >= start + inserted &&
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
    // the lines after the edit are not those the guesses were lexed from
    _guesses.removeWhere((k, _) => k >= head);
  }

  /// Makes [text] the source: replaces the lines from the first that
  /// differs from the old one to the last that does ([updateSource]).
  void update(String text) => updateSource(SourceDocument.fromString(text));

  /// Makes [lines] the source: the lines from the first that differs from
  /// the old one to the last that does are what is lexed again, the rest
  /// keeping their tokens and checkpoints. Lines of two [SourceDocument]s
  /// are compared without making strings where they are ASCII
  /// ([SourceDocument.lineEquals]).
  void updateSource(LineSource lines) {
    final old = _lines;
    final oldCount = old.lineCount;
    final count = lines.lineCount;
    final shorter = count < oldCount ? count : oldCount;
    bool same(int a, int b) => old is SourceDocument && lines is SourceDocument
        ? old.lineEquals(a, lines, b)
        : old.line(a) == lines.line(b);
    var head = 0;
    while (head < shorter && same(head, head)) {
      head++;
    }
    var tail = 0;
    while (tail < shorter - head &&
        same(oldCount - 1 - tail, count - 1 - tail)) {
      tail++;
    }
    _lines = lines;
    if (head + tail == count && head + tail == oldCount) {
      return;
    }
    _edited(head, oldCount - tail, count - tail - head);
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

// the lines of a source an edit by [Highlighter.replaceLines] made
final class _ListLines implements LineSource {
  _ListLines(this.lines);

  final List<String> lines;

  @override
  int get lineCount => lines.length;

  @override
  String line(int index) => lines[index];

  @override
  String readLine(int index) => lines[index];

  @override
  int lineLength(int index) => lines[index].length;
}
