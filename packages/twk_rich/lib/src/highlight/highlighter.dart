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
      registry = registry ?? LanguageRegistry.standard {
    _attach();
  }

  /// The lines of [lines] in [language], read from it when lexed: nothing
  /// is split or copied, so a [SourceDocument] of a file keeps being what
  /// holds its text.
  ///
  /// Over an [EditableSourceDocument] the highlighter keeps its checkpoints
  /// on the leaves of the document's lines, and is told of each edit as it
  /// is made: what is edited is lexed again when it is looked at ([dispose]
  /// ends the listening).
  Highlighter.over(
    this.language,
    LineSource lines, [
    LanguageRegistry? registry,
  ]) : _lines = lines,
       registry = registry ?? LanguageRegistry.standard {
    _attach();
  }

  /// The lines between the checkpoints, whose states are kept.
  static const checkpointInterval = 64;

  /// How many lines' tokens are kept at most.
  static const cachedLines = 512;

  /// How many checkpoints a line asked for may be past the last one known
  /// before it is lexed [speculatively](lineTokens), without waiting for
  /// the lines above it.
  static const speculateAfter = 8;

  // the words the arena of tokens holds (made when first used), and the
  // longest line it takes
  static const _arenaWords = 8192;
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

  // the state at the start of each checkpoint, as a StateId: the first
  // [_known] are the states of the lines as they are; those after them, if
  // any, are the states the lines had before an edit that did not move the
  // checkpoint (-1 where there is none), and are the states again as soon
  // as lexing a checkpoint at or past [_barrier], the first after the edits
  // not lexed yet, ends in the one it had before: then nothing after it
  // changes
  late CheckpointStore _store;
  var _known = 1;
  var _barrier = 0;

  // the tokens of the lines lexed lately, in an arena that is replaced by
  // a new one, and the cache emptied, when it is full
  Uint32List _arena = _noWords;
  var _used = 0;
  static final _noWords = Uint32List(0);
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
  var _walkerMade = false;

  /// Called when lexing the lines above a line shown showed that its tokens
  /// were lexed from a wrong guess ([lineTokens]), and the lines that were
  /// are forgotten: what shows them asks for them again.
  void Function()? onCorrected;

  /// An estimate of the bytes this highlighter keeps live besides the text:
  /// the arena of packed tokens, the packed tokens of lines too long for
  /// it, the two scanners' token buffers, a map entry and a [LineTokens]
  /// per cached line, the checkpoint states, the guesses and the nodes of
  /// the state table (which holds the stack of an embedded lexer).
  ///
  /// Typed buffers are counted by their length; objects by a fixed size of
  /// a 64-bit VM, not measured, so the figure is a gauge to compare with a
  /// budget, not a heap snapshot. It leaves out the text, and the leaves of
  /// an [EditableSourceDocument] that hold the checkpoints (the document's),
  /// the strings of [StateTable] node texts and what the lexers' `scratch`
  /// holds.
  int get retainedBytes {
    var bytes = _arena.lengthInBytes + _scanner.bufferBytes;
    if (_walkerMade) {
      bytes += _walker.bufferBytes;
    }
    for (final tokens in _cache.values) {
      bytes += _entryBytes;
      if (!identical(tokens.arena, _arena) && tokens.arena.isNotEmpty) {
        bytes += tokens.arena.lengthInBytes;
      }
    }
    bytes += _store.length * 8 + _guesses.length * _entryBytes;
    return bytes + _states.length * _nodeBytes;
  }

  // a map entry and the LineTokens it holds; a state node, its slot and its
  // bucket entry
  static const _entryBytes = 72;
  static const _nodeBytes = 144;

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
    final checkpoint = _store.indexOf(index);
    var at = _store.lineOf(checkpoint);
    // the checkpoint at the first line lexed or after it, and where it starts
    var next = checkpoint;
    StateId state;
    if (_cursor >= at && _cursor <= index) {
      if (_cursor > at) {
        next = checkpoint + 1;
      }
      at = _cursor;
      state = _cursorState;
    } else if (checkpoint < _known) {
      state = StateId(_store[checkpoint]);
    } else if (checkpoint - _known >= speculateAfter) {
      state = StateId(_guesses[checkpoint] ?? 0);
      _guesses[checkpoint] = state.id;
    } else {
      _know(checkpoint);
      state = StateId(_store[checkpoint]);
    }
    var nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
    final lexer = language.lexer;
    final s = _scanner;
    for (; at <= index; at++) {
      if (at == nextLine) {
        if (next >= _known) {
          // a checkpoint not known: what it is lexed from is a guess
          _guess(next, state);
        }
        next++;
        nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
      }
      _feed(s, at);
      state = lexer.lexLine(s, state);
      if (!_cache.containsKey(at)) {
        _keep(at, s.packed);
      }
    }
    s.trim();
    _cursor = index + 1;
    _cursorState = state;
    return _cache[index]!;
  }

  // puts line [at] in the scanner: in place when the source's lines lie in
  // one string, else as the string it reads
  void _feed(TokenScanner s, int at) {
    final lines = _lines;
    if (lines is SourceDocument && lines.hasText) {
      s.resetRange(
        lines.text,
        lines.lineStart(at),
        lines.lineEnd(at),
        first: at == 0,
      );
    } else {
      s.reset(lines.readLine(at), first: at == 0);
    }
  }

  /// How many strings the lexing cut a line out of for a lexer that asked
  /// for the scanner's [TokenScanner.line]: none for a lexer that reads
  /// the line through the scanner's own reads, over a document of a string.
  int get linesSliced => _scanner.linesSliced + _walker.linesSliced;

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

  // a line past all lines
  static const int _noLine = 1 << 40;

  // forgets the tokens of the lines of checkpoint [k], and the cursor if it
  // is among them or at the end of them
  void _forget(int k) {
    final from = _store.lineOf(k);
    final to = k + 1 < _store.length ? _store.lineOf(k + 1) : lineCount;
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
    final first = _store.indexOf(start);
    _know(first);
    var state = StateId(_store[first]);
    final lexer = language.lexer;
    _walkerMade = true;
    final s = _walker;
    var next = first + 1;
    var nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
    for (var at = _store.lineOf(first); at < end; at++) {
      if (at == nextLine) {
        if (next == _known) {
          _learn(state);
          if (_states.wantsCollect) {
            state = _collectStates(state);
          }
        }
        next++;
        nextLine = next < _store.length ? _store.lineOf(next) : _noLine;
      }
      _feed(s, at);
      state = lexer.lexLine(s, state);
      if (at >= start) {
        visit(at, s.packed);
      }
    }
    s.trim();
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
    if (_arena.isEmpty) {
      // made when a line first fits it: a source of lines too long for it
      // keeps no arena
      _arena = Uint32List(_arenaWords);
    } else if (_used + count > _arena.length || _cache.length >= cachedLines) {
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
    final from = _store.lineOf(_known - 1);
    final to = _store.lineOf(_known);
    var state = StateId(_store[_known - 1]);
    final lexer = language.lexer;
    final s = _scanner;
    for (var i = from; i < to; i++) {
      _feed(s, i);
      state = lexer.lexLine(s, state);
      units += s.length + 1;
    }
    s.trim();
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
    final length = _store.length;
    if (_known >= _barrier && _store[_known] == state.id) {
      // the lines from here are as they were, and so are their states, as
      // far as they are known
      var k = _known;
      while (k < length && _store[k] >= 0) {
        _check(k, _store[k]);
        k++;
      }
      _known = k;
      _barrier = 0;
      return;
    }
    _store[_known] = state.id;
    _check(_known, state.id);
    _known++;
    if (_known >= length) {
      _barrier = 0;
    }
  }

  // forgets the states the checkpoints, the guesses and the cursor do not
  // reach, and [live] (a state held by the caller) too; returns [live]
  // renumbered
  StateId _collectStates([StateId live = StateId.root]) {
    final guesses = _guesses.keys.toList();
    final length = _store.length;
    final roots = [
      for (var k = 0; k < length; k++) _store[k],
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
    for (var k = length - 1; k >= 0; k--) {
      _store[k] = roots.removeLast();
    }
    return StateId(liveId);
  }

  /// Whether the state of every checkpoint is known, so that no line is
  /// asked for through lexing others.
  bool get isCaughtUp => _known >= _store.length;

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
    if (_lines is! _ListLines) {
      final copy = _ListLines([
        for (var i = 0; i < _lines.lineCount; i++) _lines.line(i),
      ]);
      if (_lines is EditableSourceDocument) {
        // its checkpoints were on its leaves: the copy has none of them
        _detach();
        _lines = copy;
        _attach();
      } else {
        _lines = copy;
      }
    }
    final own = _lines as _ListLines;
    own.lines.replaceRange(start, end, lines);
    if (own.lines.isEmpty) {
      own.lines.add('');
    }
    _edited(LineEdit(start, end, lines.length));
  }

  // the source is [_lines]: a store for its checkpoints, and the edits of it
  // heard if it is one that is edited in place
  void _attach() {
    final lines = _lines;
    _known = 1;
    _barrier = 0;
    _cursor = -1;
    _guesses.clear();
    _cache.clear();
    if (lines is EditableSourceDocument) {
      _store = lines.openCheckpoints();
      lines.addEditListener(_edited);
    } else {
      _store = FlatCheckpoints(checkpointInterval, () => _lines.lineCount);
    }
  }

  void _detach() {
    final lines = _lines;
    if (lines is EditableSourceDocument) {
      lines.removeEditListener(_edited);
    }
    _store.release();
  }

  /// Stops listening to the source and lets go of what it keeps for this
  /// highlighter. A source that is not [EditableSourceDocument] is not
  /// listened to, and the highlighter is no worse for not being disposed.
  void dispose() => _detach();

  // the lines of [edit] of the source before are the lines now at its place
  void _edited(LineEdit edit) {
    final kept = _store.edited(edit);
    if (_known > kept.head) {
      _known = kept.head;
    }
    // the checkpoints that were after the edit and are not lexed again are
    // the ones to meet, once lexing is past the edits it has not been
    var barrier = kept.barrier;
    if (_barrier > 0 && _barrier >= kept.from) {
      barrier = barrier > _barrier + kept.moved
          ? barrier
          : _barrier + kept.moved;
    }
    _barrier = barrier > _store.length ? _store.length : barrier;
    final start = edit.start;
    if (_cursor > start) {
      _cursor = -1;
    }
    _cache.removeWhere((line, _) => line >= start);
    // the lines after the edit are not those the guesses were lexed from
    _guesses.removeWhere((k, _) => k >= kept.head);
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
    if (identical(old, lines) && lines is EditableSourceDocument) {
      // its edits were heard as they were made
      return;
    }
    if (old is EditableSourceDocument || lines is EditableSourceDocument) {
      // a text that is edited in place keeps its checkpoints on its own
      // leaves: another text has none of them
      _detach();
      _lines = lines;
      _attach();
      return;
    }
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
    _edited(LineEdit(head, oldCount - tail, count - tail - head));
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
