/// [LogView]: `tail -f` for an app — the lines a [LogController] is given,
/// following the newest, filtered by level and text, searched with `n`
/// and `N`.
library;

import 'dart:async' show Completer, Stream, StreamSubscription, unawaited;
import 'dart:math' show max, min;

import 'package:meta/meta.dart' show internal, visibleForTesting;

import 'package:twk_core/twk_core.dart'
    show
        Attr,
        BoxConstraints,
        Color,
        CountingSink,
        DiagnosticPropertiesBuilder,
        HitTestBehavior,
        HitTestResult,
        ListParentData,
        PaintContext,
        Pen,
        RenderList,
        RenderObject,
        RenderObjectWithChildMixin,
        RenderParagraph,
        stringWidth;

import '../../log.dart';
import '../ansi/stream.dart' show AnsiStream;
import '../editing/caret.dart' show clearRestCursor, restCursor;
import '../focus/focus_tree.dart' show FocusNode;
import '../focus/shortcuts.dart' show KeyBindings;
import '../foundation/change_notifier.dart';
import '../foundation/controller_host.dart';
import '../framework/framework.dart';
import '../gestures/gesture_detector.dart' show GestureDetector;
import '../gestures/selectable_surface.dart';
import '../gestures/selection.dart' show SelectionArea;
import '../layout/one_child.dart';
import '../layout/stack.dart';
import '../platform/platform.dart'
    show FileBytes, FileReset, TailEvent, openLogFile, tailFile;
import '../style/style.dart';
import '../text/smartcase.dart';
import '../text/widgets.dart';
import 'line_store.dart';
import 'list_view.dart';
import 'log_file/byte_query.dart';
import 'log_file/file_line_store.dart';
import 'log_file_source.dart';
import 'scrollbar.dart';

// Examples can assume:
// import 'dart:convert';
// import 'dart:io';

/// One line of a [LogController]: its [text], [level] and [time], its
/// [spans] where it is in colors of its own, and its [number], the lines
/// added before it since the controller was made.
final class LogLine {
  /// A line of a log's store: made by the controller and the stores, which
  /// are the library's; an app reads the lines it is given.
  @internal
  const LogLine(this.number, this.text, this.level, this.time, this.spans);

  /// The lines added before this one since the controller was made, those
  /// dropped and cleared too: it tells the line apart for good.
  final int number;

  /// What was logged, as it was given; of a line of [spans], their text.
  final String text;

  /// The pieces of [text] in the styles they were given, each merged over
  /// the style of the line's [level] where a [LogView] shows it (the
  /// colors of a program's output, [LogController.addOutput]); null for a
  /// line all in that style.
  final List<Span>? spans;

  /// How much it matters: what [LogController.level] filters by, and what
  /// a [LogView] colors its level by.
  final LogLevel level;

  /// When it was logged; null shows no time.
  final DateTime? time;

  @override
  String toString() => 'LogLine($number, ${level.name}, $text)';
}

/// The lines a [LogView] shows, and what is done to them: kept, filtered,
/// searched and followed.
///
/// It holds the lines kept, at most [maxLines] of them, the oldest dropped
/// as new ones come; those shown of them, at [level] and above,
/// containing [filter] and kept by [where]; the [query] searched for and
/// the line of the current [match]; and whether the view is [following]
/// the newest line, or else how many [newLines] came since it stopped. It
/// notifies its listeners of each change.
///
/// A line added costs the time it takes to test it against the filter,
/// whatever the lines kept. A [filter] that contains the one before, or a
/// [level] above it, tests only the lines shown; any other change of
/// them tests every line kept. [filter] and [query] ignore the case while
/// they are all in lower case, and heed it otherwise (as vim's smartcase:
/// [Smartcase]).
///
/// Given to one [LogView] at a time; given to one built in place of its
/// view (a key changed), it goes over to that one.
///
/// A log can also be a file read where the view looks, whatever its size
/// ([LogController.file]): a viewer for it, with no cap on its lines and
/// no pseudo-terminal running `less`.
///
/// A log that keeps the last thousand lines, warnings and errors shown:
///
/// ```dart
/// final log = LogController(maxLines: 1000, level: LogLevel.warning)
///   ..add('listening on :8080')
///   ..add('disk 91 % full', level: LogLevel.warning);
/// final view = LogView(controller: log);
/// ```
final class LogController extends ChangeNotifier {
  /// Keeps [maxLines] lines at most (10000 by default; fewer than 1
  /// asserts), and shows those at [level] and above (every level by
  /// default) that contain [filter] and that [where] keeps, with [query]
  /// searched for (both empty by default, for every line and for none;
  /// [where] null for every line).
  LogController({
    int maxLines = 10000,
    this._level = LogLevel.debug,
    this._filter = '',
    this._where,
    this._query = '',
  }) : assert(maxLines > 0, 'a cap of 1 line or more'),
       _maxLines = maxLines,
       _store = MemoryLineStore() {
    assert(
      DisposalTracker.created(this),
      'tracks the object',
    );
  }

  /// A log of the lines of the file at [path], read where they are asked
  /// for, as a [LogView] shows them: a viewer for a file of gigabytes, as
  /// `less` is. See [LogController.fromSource].
  ///
  /// The file is opened now, a `FileSystemException` where it cannot be;
  /// not on the web, which has no files: an [UnsupportedError]. A file that
  /// is written to is followed, looked at every [poll] and when its
  /// directory changes: lines appended are counted, a file cut or replaced
  /// by another at the path (a rotation) is read again from its start.
  ///
  /// ```dart
  /// final log = LogController.file('server.log');
  /// final view = LogView(controller: log, showTime: false);
  /// ```
  LogController.file(
    String path, {
    LogLevel level = LogLevel.info,
    int tabWidth = 8,
    LogLevel Function(List<Span> spans)? levelOf,
    Duration poll = const Duration(seconds: 1),
  }) : this.fromSource(
         openLogFile(path, poll: poll),
         level: level,
         tabWidth: tabWidth,
         levelOf: levelOf,
       );

  /// A log of the lines of the file [source] gives, closed by [dispose].
  ///
  /// The lines are the file's, in its colors as [addOutput] reads them (a
  /// color set and not reset runs on to the lines after it, wherever the
  /// window is), at [level] or at what [levelOf] gives from the spans of
  /// each, a tab to the next multiple of [tabWidth] columns, malformed
  /// UTF-8 U+FFFD; a line is up to a line feed, a carriage return or
  /// vertical tab or form feed in it being as a program's output has them
  /// (the first writes over, the others are a space). A [LogLine.number] is
  /// the line's place in the file, from 0, for good; [LogLine.time] is null.
  ///
  /// It reads the file as the view asks for it and counts its lines in the
  /// background, the first of them at once: the view is usable from the
  /// start, [length] and [shownLength] grow as the count goes, and
  /// [scanProgress] says how far it is (the view tells it at its bottom
  /// right). It opens at the first line, where [following] is false; End and
  /// [follow] go to the last line counted, and follow the count to the end of
  /// the file, and the end of a file that grows ([LogFileSource.changes]); a
  /// line with no line feed yet shows as it is and is read again when it is
  /// whole. A source that starts over drops the lines, and the view that
  /// follows is at the new end. A file that is not UTF-8 is read as it is;
  /// one of lines a block of 256 of which is over 8 MiB has its lines past
  /// that blank.
  ///
  /// It is read, not written to: [add], [addSpans], [addAll], [addOutput],
  /// [followFile], [clear] and [maxLines] throw a [StateError]. [filter],
  /// [level], [where], [nextMatch] and [previousMatch] work over the whole
  /// file, as a scan in the background that the view does not wait for:
  ///
  ///  * A filter that is plain ASCII, with no [where] and no [levelOf] to
  ///    ask, is matched against the bytes of the lines, not decoded ones: as
  ///    the text a log in memory matches, so without the escape sequences in
  ///    it (`ab`, a color change and `cd` contain `abcd`). A line that has
  ///    anything else that changes its text (a carriage return that writes
  ///    over, an erase, a control, a tab where the filter has a space) is
  ///    decoded for it. Any other filter, a [where] and a [levelOf] level
  ///    decode every line (about nine times slower).
  ///  * [shownLength] grows as the scan goes, the lines found so far shown;
  ///    a new filter ends the last scan; the lines found cost 4 bytes each;
  ///    no filter shows the lines as they are, with no list. The scan goes
  ///    on as the file grows, and starts over with a file that does.
  ///  * [nextMatch] and [previousMatch] read the blocks of lines from the
  ///    window on, a few at once; over more of the file than that they go
  ///    on in turns of the event loop and return true meanwhile, and the
  ///    view moves when a line is found (a new [query] ends the search).
  ///
  /// [query] highlights what is in view.
  LogController.fromSource(
    LogFileSource source, {
    LogLevel level = LogLevel.info,
    int tabWidth = 8,
    LogLevel Function(List<Span> spans)? levelOf,
  }) : this._file(
         FileLineStore(
           source,
           level: level,
           tabWidth: tabWidth,
           levelOf: levelOf,
         ),
       );

  LogController._file(FileLineStore store)
    : _level = LogLevel.debug,
      _filter = '',
      _query = '',
      _maxLines = _unbounded,
      _store = store,
      _following = false {
    assert(
      DisposalTracker.created(this),
      'tracks the object',
    );
    store.changed = _scanned;
  }

  // the cap of a log that drops none
  static const int _unbounded = 1 << 52;

  // the sources of addOutput and followFile, cancelled with the controller
  final _sources = <LogSource>{};

  // the lines, kept and shown
  final LineStore _store;

  // whether the lines are those of a file
  bool get _fromFile => _store is FileLineStore;

  // the search of a file that is under way, over more than it looks through
  // at once
  LineSearch? _search;

  // bumped when lines that were blank are read
  var _filled = 0;

  // bumped when the lines shown change other than by lines added: lines
  // dropped from the start, the filter, the level, a clear
  var _reshaped = 0;

  // the number of the current match
  int? _match;

  // whether the view follows the newest line; the first line added since
  // it stopped
  var _following = true;
  var _unseenFrom = 0;

  // the searches for the filter and for the query, made as they are set
  late var _filterCase = Smartcase(_filter);
  late var _queryCase = Smartcase(_query);

  // a move the view is asked for, and how many were asked for
  _Move? _move;
  var _moves = 0;

  // the view it is given to, whose window a search starts from
  final _hosts = ControllerHost<_LogViewState>();

  /// The most lines it keeps; the oldest are dropped past it.
  int get maxLines => _maxLines;
  int _maxLines;
  set maxLines(int n) {
    _writable();
    assert(n > 0, 'a cap of 1 line or more');
    if (n == _maxLines) {
      return;
    }
    _maxLines = n;
    if (_trim()) {
      notifyListeners();
    }
  }

  /// The lines kept.
  int get length => _store.length;

  /// The line kept at [index], the oldest at 0.
  LogLine operator [](int index) {
    RangeError.checkValidIndex(index, this, 'index', length);
    return _store.at(index);
  }

  /// The lines shown: those kept at [level] and above that contain
  /// [filter] and that [where] keeps.
  int get shownLength => _store.shownLength;

  /// The line shown at [index], the oldest at 0.
  LogLine shownAt(int index) {
    RangeError.checkValidIndex(index, null, 'index', shownLength);
    return _store.line(_store.shownNumberAt(index));
  }

  /// Adds a line of [text] at [level], logged at [time] (none shown when
  /// null).
  void add(String text, {LogLevel level = LogLevel.info, DateTime? time}) {
    _writable();
    _add(text, level, time, null);
    _trim();
    notifyListeners();
  }

  /// Adds a line of [spans], in their styles over that of [level], logged
  /// at [time] (none shown when null): filtered and searched by their text.
  void addSpans(
    List<Span> spans, {
    LogLevel level = LogLevel.info,
    DateTime? time,
  }) {
    _writable();
    _add(_textOf(spans), level, time, List.unmodifiable(spans));
    _trim();
    notifyListeners();
  }

  /// Adds the lines of [output], a program's output that comes in pieces
  /// (its stdout, decoded), each line once it ends, at [level], in the
  /// colors its ANSI escape sequences give it: read as an [AnsiStream]
  /// reads it, so a carriage return writes the line over (a progress bar
  /// leaves its last state), a tab moves to the next multiple of
  /// [tabWidth] columns, and no sequence reaches the terminal. The line not
  /// ended when [output] is done is added then. Each line is added as
  /// [map] gives it back, when it is given: the spans to add in its place
  /// (shortened, restyled), or null to leave it out. [levelOf], when it is
  /// given, tells each line's level from its spans (as [map] gave them back),
  /// in place of [level], which the lines it is not given for keep; the
  /// level filter and the colors follow it. A blank line reaches it with an
  /// empty list of spans, so it may not take the first; what it throws ends
  /// the source, as what [map] throws does. Returns the
  /// [LogSource]: cancel it once the lines are not wanted; an error of
  /// [output], or one [map] throws, ends it (the lines before it added),
  /// and its [LogSource.done] completes with that error.
  ///
  /// ```dart
  /// final log = LogController();
  /// final process = await Process.start('dart', ['test']);
  /// final source = log.addOutput(process.stdout.transform(utf8.decoder));
  /// await source.done;
  /// ```
  ///
  /// A server's output, each line at the level its text names:
  ///
  /// ```dart
  /// final log = LogController();
  /// log.addOutput(
  ///   Stream.value('INFO started\nERROR disk full\n'),
  ///   levelOf: (spans) => spans.any((s) => s.text.startsWith('ERROR'))
  ///       ? LogLevel.error
  ///       : LogLevel.info,
  /// );
  /// ```
  LogSource addOutput(
    Stream<String> output, {
    LogLevel level = LogLevel.info,
    int tabWidth = 8,
    List<Span>? Function(List<Span> spans)? map,
    LogLevel Function(List<Span> spans)? levelOf,
  }) {
    _writable();
    return _follow<String>(
      output,
      (reader, text) => reader.add(text),
      level,
      tabWidth,
      map,
      levelOf,
    );
  }

  /// [addOutput] of [output], each event of it read into the stream by
  /// [feed], which may [AnsiStream.reset] it, as a file cut short does: the
  /// line not ended is dropped.
  LogSource _follow<T>(
    Stream<T> output,
    void Function(AnsiStream, T) feed,
    LogLevel level,
    int tabWidth,
    List<Span>? Function(List<Span> spans)? map,
    LogLevel Function(List<Span> spans)? levelOf,
  ) {
    final reader = AnsiStream(tabWidth: tabWidth);
    // what map throws ends the source; the lines before it are added
    void addEnded() {
      final ended = reader.takeSettled();
      var added = false;
      try {
        for (final line in ended) {
          final spans = map == null ? line : map(line);
          if (spans != null) {
            final kept = identical(spans, line)
                ? line
                : List<Span>.unmodifiable(spans);
            _add(_textOf(kept), levelOf?.call(kept) ?? level, null, kept);
            added = true;
          }
        }
      } finally {
        if (added) {
          _trim();
          notifyListeners();
        }
      }
    }

    final source = LogSource._();
    _sources.add(source);
    void finish([Object? error, StackTrace? stack]) {
      _sources.remove(source);
      source._finish(error, stack);
    }

    void fail(Object error, StackTrace stack) {
      finish(error, stack);
      unawaited(source.cancel());
    }

    source._subscription = output.listen(
      (event) {
        try {
          feed(reader, event);
          addEnded();
        } on Object catch (error, stack) {
          fail(error, stack);
        }
      },
      onError: fail,
      onDone: () {
        try {
          reader.close();
          addEnded();
        } on Object catch (error, stack) {
          finish(error, stack);
          return;
        }
        finish();
      },
    );
    source._onCancel = () => _sources.remove(source);
    return source;
  }

  /// Cancels the sources of [addOutput] and [followFile] still live, so no
  /// line reaches a disposed controller; the ones returned stay valid to
  /// cancel again.
  @override
  void dispose() {
    for (final source in _sources.toList()) {
      unawaited(source.cancel());
    }
    _sources.clear();
    _search?.cancel();
    _store.dispose();
    _hosts.dispose();
    super.dispose();
  }

  /// Follows the file at [path], adding the lines written to it as [addOutput]
  /// adds those of a program's output (in its colors, a carriage return
  /// writing a line over, each through [map] when it is given), each line
  /// once it ends: those written from the call on, and before them the whole
  /// lines among the last [backlog] bytes the file had (none by default, the
  /// file's from its start for null; a negative one is a [RangeError]); a
  /// line the backlog begins within is left out. A write
  /// is told by a watch of the file's directory where the system has one, and
  /// found by a look at the file's size each [poll] all the same; a file cut
  /// short (truncated after a clean, written anew) is read again from its
  /// start, and so is one replaced at the path (another renamed over it, as a
  /// log rotation does) where the system's watch tells it; with the poll
  /// alone, a replacement is told only by being shorter than what was read.
  /// One not there yet is waited for. Malformed UTF-8 is U+FFFD. Tabs go to
  /// the next multiple of [tabWidth] columns. [levelOf] gives each line its
  /// level from its spans, as [addOutput] says. Cancel the returned source to
  /// stop following it. Not on the web, which has no files: the source's
  /// [LogSource.done] completes with an [UnsupportedError].
  ///
  /// The poll goes on while no [LogView] shows the controller, as the lines
  /// do: the controller is the log, a view one way of reading it. Measured,
  /// it is one `stat` of the file each [poll], about a system call a second
  /// per follower, and 10 followers took 12 ms of system time over 30
  /// seconds; cancel the source to stop it. Unlike the library's other
  /// timers (`AppBinding.startTimer`), the poll is a real one, not the app's
  /// clock: what it waits for is a real file, so a test awaits its lines with
  /// `waitUntil` rather than a pump.
  ///
  /// ```dart
  /// final log = LogController();
  /// final source = log.followFile('build.log', tabWidth: 4);
  /// await source.cancel();
  /// ```
  ///
  /// A server's log, the lines of its last 64 KiB at the start, without
  /// the lines of the health checks:
  ///
  /// ```dart
  /// final log = LogController();
  /// log.followFile(
  ///   'server.log',
  ///   backlog: 64 * 1024,
  ///   map: (spans) =>
  ///       spans.any((s) => s.text.contains('GET /health')) ? null : spans,
  /// );
  /// ```
  ///
  /// The level of each line from its text, so errors are red and the level
  /// filter hides the rest:
  ///
  /// ```dart
  /// final log = LogController();
  /// log.followFile(
  ///   'server.log',
  ///   levelOf: (spans) => spans.any((s) => s.text.contains(' ERROR '))
  ///       ? LogLevel.error
  ///       : LogLevel.info,
  /// );
  /// ```
  LogSource followFile(
    String path, {
    int? backlog = 0,
    Duration poll = const Duration(seconds: 1),
    LogLevel level = LogLevel.info,
    int tabWidth = 8,
    List<Span>? Function(List<Span> spans)? map,
    LogLevel Function(List<Span> spans)? levelOf,
  }) {
    _writable();
    if (backlog != null) {
      RangeError.checkNotNegative(backlog, 'backlog');
    }
    return _follow<TailEvent>(
      tailFile(path, backlog: backlog, poll: poll),
      (reader, event) => switch (event) {
        FileBytes(:final bytes) => reader.addBytes(bytes),
        // the old file's unended line, and a character cut, are not the
        // start of the next one
        FileReset() => reader.reset(),
      },
      level,
      tabWidth,
      map,
      levelOf,
    );
  }

  static String _textOf(List<Span> spans) => switch (spans) {
    [] => '',
    [final one] => one.text,
    _ => spans.map((s) => s.text).join(),
  };

  /// Adds a line of each of [texts], as [add] does, telling the listeners
  /// once.
  void addAll(
    Iterable<String> texts, {
    LogLevel level = LogLevel.info,
    DateTime? time,
  }) {
    _writable();
    // what [where] throws ends it, the lines before added
    try {
      for (final text in texts) {
        _add(text, level, time, null);
      }
    } finally {
      _trim();
      notifyListeners();
    }
  }

  /// Drops every line; the view follows the lines added next.
  void clear() {
    _writable();
    _store.clear();
    _match = null;
    _following = true;
    _reshaped++;
    notifyListeners();
  }

  /// The least level of the lines shown.
  LogLevel get level => _level;
  LogLevel _level;
  set level(LogLevel level) {
    if (level == _level) {
      return;
    }
    final narrower = level.index > _level.index;
    final before = _level;
    _refilterWith(() => _level = level, () => _level = before, narrower);
  }

  /// What the lines shown contain; empty for every line.
  String get filter => _filter;
  String _filter;
  set filter(String filter) {
    if (filter == _filter) {
      return;
    }
    final narrower = filter.contains(_filter);
    final before = _filter;
    final beforeCase = _filterCase;
    _refilterWith(
      () {
        _filter = filter;
        _filterCase = Smartcase(filter);
      },
      () {
        _filter = before;
        _filterCase = beforeCase;
      },
      narrower,
    );
  }

  /// Which lines are shown, of those at [level] and above that contain
  /// [filter]: those it returns true for; null for every one. Set, it
  /// tests every line kept, and the view stays on the lines it shows, as
  /// it does for [filter]; set again, to the same function too, it tests
  /// them again, for when what it tests by changed. It is called for each
  /// line added too, so it should be quick, and give a line the same
  /// answer until it is set again.
  ///
  /// The lines of some kinds only, told by their text, the kinds changed
  /// later:
  ///
  /// ```dart
  /// final log = LogController();
  /// final kinds = {'GET', 'POST'};
  /// bool shown(LogLine line) => kinds.any(line.text.startsWith);
  /// log.where = shown;
  /// kinds.remove('GET');
  /// log.where = shown; // the lines tested again
  /// ```
  bool Function(LogLine line)? get where => _where;
  bool Function(LogLine line)? _where;
  set where(bool Function(LogLine line)? where) {
    // the same function may answer otherwise now; a narrower test is not
    // known: every line kept is tested, unless there is no test before or
    // after
    if (where == null && _where == null) {
      return;
    }
    final before = _where;
    _refilterWith(() => _where = where, () => _where = before, false);
  }

  /// What [nextMatch] and [previousMatch] look for, highlighted in the
  /// lines shown; empty for nothing. Set, there is no current [match].
  String get query => _query;
  String _query;
  set query(String query) {
    if (query == _query) {
      return;
    }
    _query = query;
    _queryCase = Smartcase(query);
    _match = null;
    _search?.cancel();
    _search = null;
    notifyListeners();
  }

  /// The line of the current match, if it is still kept; null when there
  /// is none.
  LogLine? get match {
    final m = _match;
    return m == null || !_kept(m) ? null : _line(m);
  }

  /// Makes the next line shown that contains [query] the current [match],
  /// after the current one, round to the oldest past the newest; with no
  /// current match, the first at or below the top of the window. The view
  /// scrolls to show it. Returns whether there is a match; over a file that
  /// is too long to look through at once, true while the search goes on.
  bool nextMatch() => _seek(forward: true);

  /// Makes the line shown before the current [match] that contains [query]
  /// the current one, round to the newest past the oldest; with no current
  /// match, the last at or above the bottom of the window. The view
  /// scrolls to show it. Returns whether there is a match; over a file that
  /// is too long to look through at once, true while the search goes on.
  bool previousMatch() => _seek(forward: false);

  /// Whether the view shows the newest line and keeps showing it as lines
  /// are added: until it is scrolled away from the end, and again once it
  /// is back there.
  bool get following => _following;

  /// The lines shown that were added since the view stopped [following]:
  /// 0 while it follows.
  int get newLines =>
      _following || _fromFile ? 0 : shownLength - _shownIndexOf(_unseenFrom);

  /// How much of the file a log over one ([LogController.file]) has read to
  /// count its lines and to find those a [filter], [level] or [where] shows,
  /// from 0 to 1: 1 once all are counted and looked through, and for a log
  /// that is not over a file. [length] is what is counted so far.
  double get scanProgress => _store.scanProgress;

  void _scanned({required bool filled, bool reset = false}) {
    if (filled) {
      _filled++;
    }
    if (reset) {
      // the lines are those of another file now
      _reshaped++;
      _filled++;
      _match = null;
      _search?.cancel();
      _search = null;
    }
    notifyListeners();
  }

  /// Scrolls the view to the end, where it follows the lines added.
  void follow() {
    _following = true;
    _ask(const _ToEnd());
  }

  /// Throws where the lines are a file's: none is added or dropped.
  void _writable() {
    if (_fromFile) {
      throw StateError('a log over a file is read, not written to');
    }
  }

  /// Adds the line, tested by [where] first: what that throws adds none.
  void _add(String text, LogLevel level, DateTime? time, List<Span>? spans) {
    final line = LogLine(_store.next, text, level, time, spans);
    _store.add(line, shown: _passes(line));
  }

  /// Drops the oldest lines past [maxLines]; returns whether it dropped
  /// any.
  bool _trim() {
    if (!_store.trim(_maxLines)) {
      return false;
    }
    _reshaped++;
    return true;
  }

  /// Applies a change of what the lines are tested by and refilters; a
  /// test that throws leaves the controller as it was: [undo] restores
  /// the change, nothing else was written, and the error goes on. The
  /// listeners are told after the change is whole, outside that: an error
  /// of theirs leaves it made.
  void _refilterWith(
    void Function() apply,
    void Function() undo,
    bool narrower,
  ) {
    apply();
    try {
      if (_store case final FileLineStore file) {
        _refilterFile(file);
      } else {
        _store.refilter(_passes, narrower: narrower);
      }
    } catch (_) {
      undo();
      rethrow;
    }
    // a search under way counted by the lines shown before: it ends
    _search?.cancel();
    _search = null;
    _reshaped++;
    notifyListeners();
  }

  /// What a file shows: a scan in the background, over the bytes when all the
  /// lines are tested by is the filter and it is plain ASCII, none at all
  /// when the level shuts every line out.
  void _refilterFile(FileLineStore file) {
    final fixed = file.levelOf == null;
    if (_where == null && fixed && file.level.index < _level.index) {
      file.showNone();
      return;
    }
    final byLevel = fixed || _level == LogLevel.debug;
    if (_where == null && byLevel && _filter.isEmpty) {
      file.showAll();
    } else if (_where == null && byLevel) {
      file.showWhere(_passes, query: ByteQuery.of(_filterCase));
    } else {
      file.showWhere(_passes);
    }
  }

  bool _passes(LogLine line) =>
      line.level.index >= _level.index &&
      (_filter.isEmpty || _filterCase.isIn(line.text)) &&
      (_where?.call(line) ?? true);

  bool _kept(int number) => _store.kept(number);

  LogLine _line(int number) => _store.line(number);

  /// The index among the lines shown of the first whose number is
  /// [number] or more: [shownLength] when there is none.
  int _shownIndexOf(int number) => _store.shownIndexOf(number);

  bool _seek({required bool forward}) {
    _search?.cancel();
    _search = null;
    final n = shownLength;
    if (_query.isEmpty || n == 0) {
      return false;
    }
    // the index the search starts at, which it tests last when it is the
    // current match's
    int start;
    var current = false;
    final m = _match;
    // the first line in the window going forward, the last going back
    final edge = _hosts.host?._windowEdge(top: forward);
    if (m != null) {
      start = _shownIndexOf(m);
      current = start < n && _store.shownNumberAt(start) == m;
      if (!current && !forward) {
        start--;
      }
    } else if (edge != null) {
      start = _shownIndexOf(edge);
      if (!forward && (start >= n || _store.shownNumberAt(start) > edge)) {
        start--;
      }
    } else {
      start = forward ? 0 : n - 1;
    }
    if (_store case final FileLineStore file) {
      return _seekFile(file, start, forward: forward, current: current);
    }
    final step = forward ? 1 : -1;
    for (var k = current ? 1 : 0; k <= n; k++) {
      final i = ((start + step * k) % n + n) % n;
      final line = _line(_store.shownNumberAt(i));
      if (_queryCase.isIn(line.text)) {
        _found(line.number);
        return true;
      }
    }
    return false;
  }

  /// The search of a file: its blocks, from the window on, each read once;
  /// where it goes past what it looks through at once, it goes on in the
  /// turns of the event loop and the view moves when it finds a line.
  bool _seekFile(
    FileLineStore file,
    int start, {
    required bool forward,
    required bool current,
  }) {
    final search = file.search(
      start: start,
      forward: forward,
      current: current,
      query: _queryCase,
    );
    if (search.done) {
      final number = search.number;
      if (number == null) {
        return false;
      }
      _found(number);
      return true;
    }
    _search = search;
    search.whenDone = () {
      if (identical(_search, search)) {
        _search = null;
        final number = search.number;
        if (number != null) {
          _found(number);
        }
      }
    };
    return true;
  }

  void _found(int number) {
    _match = number;
    _ask(_ToLine(number));
  }

  void _ask(_Move move) {
    _move = move;
    _moves++;
    notifyListeners();
  }

  /// What the view tells it of its window: whether it shows the end.
  void _shownEnd({required bool atEnd}) {
    if (atEnd == _following) {
      return;
    }
    _following = atEnd;
    if (!atEnd) {
      _unseenFrom = _store.next;
    }
    notifyListeners();
  }
}

/// A move a [LogController] asks its view for.
sealed class _Move {
  const _Move();
}

/// To the end, following it.
final class _ToEnd extends _Move {
  const _ToEnd();
}

/// To show the line of [number].
final class _ToLine extends _Move {
  const _ToLine(this.number);

  final int number;
}

/// The lines of a [LogController] in a window that scrolls, the newest at
/// the bottom: `tail -f` for an app.
///
/// While it shows the end it follows
/// the lines added ([LogController.following]); scrolled away from it, it
/// stays on the lines it shows, as lines are added, dropped past the cap
/// or filtered, and an indicator at its bottom right counts the lines
/// shown that came since ([LogController.newLines]); End, or a click on
/// the indicator, goes back to the end and follows it.
///
/// A line is its time (`09:05:07.042`, when it has one and [showTime]) in
/// [ThemeData.muted], its level (when [showLevel]) in the level's color
/// ([ThemeData.muted] for debug, [ThemeData.info], [ThemeData.warning],
/// [ThemeData.error]), and its text in [ThemeData.text], a debug line's in
/// [ThemeData.muted]. What the controller's [LogController.query] finds
/// is drawn in [matchStyle] (reverse video) merged onto it; on the line of
/// the current match, in [currentMatchStyle] ([ThemeData.accent] in
/// reverse video and bold). `n` and `N` go to the next and the previous
/// match while there is a query.
///
/// With [wrap] a line too long for the window goes on on the rows below,
/// its text broken at words in a column of its own right of its time and
/// level, which stay alone at its left; where they would take more than
/// half the width, the text starts on the row below them, the whole width
/// its. Without, each line is a row, and Left and Right scroll the lines
/// across, a few columns at a time, as far as the widest line kept; going
/// to a match scrolls across to show it. A [Scrollbar] at its right shows
/// where the window is among the lines shown, as [scrollbar] says.
///
/// With [selectable] the lines can be selected with the mouse and copied
/// ([SelectionArea]), each as it reads, its time and level too, and the
/// lines a selection covers stay selected scrolled out of view, as lines
/// are added, dropped past the cap or filtered: what is copied is what was
/// selected. A drag past the top or bottom of the window scrolls it on,
/// selecting the lines it scrolls through, down as far as the end and up
/// as far as [selectReach] lines above the window it was pressed in.
///
/// It is a [ListView] of the lines shown, built as they come into view: a
/// million lines cost what the window does; what a selection holds is the
/// numbers of its lines and offsets in them, so a press costs the window
/// too, and a copy what the lines it writes cost. A line added while it
/// follows moves the rows on the screen up by one and paints the new one
/// (a hardware scroll: with the scrollbar beside the rows, on a terminal
/// with left and right margins, DECSLRM, and else by rewriting the cells
/// that changed); one added while it does not paints nothing. It takes all
/// the room it is given, which must be bounded.
///
/// A log under a field that filters it, the view taking the rest of the
/// room:
///
/// ```dart
/// final log = LogController();
/// final screen = Column(
///   children: [
///     TextField(onChanged: (text) => log.filter = text),
///     Expanded(child: LogView(controller: log, wrap: true)),
///   ],
/// );
/// ```
///
/// See also:
///
///  * [ListView], what it shows its lines in, for a list of one's own.
final class LogView extends StatefulWidget {
  /// Shows the lines of [controller], each with its time and level,
  /// wrapped unless [wrap] is false, selectable with the mouse, with a
  /// scrollbar always shown.
  const LogView({
    required this.controller,
    super.key,
    this.wrap = true,
    this.showTime = true,
    this.showLevel = true,
    this.selectable = true,
    this.style,
    this.matchStyle,
    this.currentMatchStyle,
    this.focusNode,
    this.autofocus = false,
    this.scrollbar = ScrollbarVisibility.always,
  });

  /// The lines, and what is done to them.
  final LogController controller;

  /// Whether a line too long for the window goes on below, as it does by
  /// default; without, Left and Right scroll the lines across. `w` turns
  /// it over in the view (`w wrap` in a `KeyHintsBar`), until the widget
  /// is built with another [wrap].
  final bool wrap;

  /// Whether a line shows its time, when it has one.
  final bool showTime;

  /// Whether a line shows its level.
  final bool showLevel;

  /// Whether the lines can be selected with the mouse and copied.
  final bool selectable;

  /// What fills the window under the lines; see [ListView.style].
  final Style? style;

  /// Merged onto what the query finds; reverse video when null.
  final Style? matchStyle;

  /// Merged onto what the query finds on the line of the current match;
  /// [ThemeData.accent] in reverse video and bold when null.
  final Style? currentMatchStyle;

  /// See [ListView.focusNode].
  final FocusNode? focusNode;

  /// See [ListView.autofocus].
  final bool autofocus;

  /// When the [Scrollbar] at its right shows its thumb;
  /// [ScrollbarVisibility.never] for none, the lines taking its column.
  final ScrollbarVisibility scrollbar;

  /// The columns Left and Right scroll the lines across.
  static const sideStep = 4;

  /// The most lines above the window a press was in that a drag from it
  /// selects, scrolling up.
  static const selectReach = 5000;

  /// How many render objects the [LogView]s looked at to find their list
  /// and the lines in their windows.
  @visibleForTesting
  static var renderVisits = 0;

  /// How many lines the [LogView]s wrote out as the text of a selection
  /// (a copy).
  @visibleForTesting
  static var selectionLines = 0;

  @override
  State<LogView> createState() => _LogViewState();
}

/// What a line of a [LogView] is drawn with: when it changes, every line
/// is built anew.
typedef _Look = ({
  Style time,
  List<Style> levels,
  Style text,
  Style debug,
  Style match,
  Style current,
  Smartcase query,
  int shift,
  bool wrap,
  bool showTime,
  bool showLevel,
});

final class _LogViewState extends State<LogView> {
  final _list = ListController();

  // what the controller had changed as of the last notification taken
  var _reshaped = 0;
  var _filled = 0;
  var _moves = 0;

  // the columns the lines are scrolled across
  var _shift = 0;

  // whether the lines wrap: LogView.wrap, until `w` turns it over
  late bool _wrap = widget.wrap;

  // the lines built, by number, as of _look; and the current match then
  final _built = <int, Widget>{};
  _Look? _look;
  int? _builtMatch;

  // the number of the first line a drag that selects may scroll up to: the
  // one LogView.selectReach lines above the window it started in; null
  // while none does
  int? _reachFloor;

  @override
  void initState() {
    super.initState();
    _attach(widget.controller);
    _list.addListener(_scrolled);
  }

  @override
  void didUpdateWidget(LogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.wrap != oldWidget.wrap) {
      _wrap = widget.wrap;
    }
    if (!identical(oldWidget.controller, widget.controller)) {
      _detach(oldWidget.controller);
      _attach(widget.controller);
      _built.clear();
    }
  }

  @override
  void dispose() {
    _detach(widget.controller);
    _list
      ..removeListener(_scrolled)
      ..dispose();
    super.dispose();
  }

  void _attach(LogController c) {
    c
      ..addListener(_changed)
      .._hosts.attach(this);
    _reshaped = c._reshaped;
    _filled = c._filled;
    _moves = c._moves;
  }

  void _detach(LogController c) {
    c
      ..removeListener(_changed)
      .._hosts.detach(this);
  }

  /// The controller changed: lines added, dropped, filtered, a move asked
  /// for.
  void _changed() {
    final c = widget.controller;
    if (c._filled != _filled) {
      // lines that were blank are read: built again
      _filled = c._filled;
      _built.clear();
    }
    if (c._reshaped != _reshaped) {
      _reshaped = c._reshaped;
      // the lines across no further than the widest kept now: cleared, the
      // new ones from their start
      final most = max(0, _widest - (_render?.width ?? 0));
      if (_shift > most) {
        _shift = most;
      }
      // scrolled away from the end, it stays on the line at its top, the
      // list keeping that line's row as the lines before it come and go;
      // on the first shown after it when that one is not shown now
      final top = c._following ? null : _windowTop();
      if (top case (final number, final rows)?) {
        final at = c._shownIndexOf(number);
        // the rows of it above the window too, where it is still shown: a
        // wrapped line part way into it stays as it was
        final shown = at < c.shownLength && c.shownAt(at).number == number;
        _list.jumpToIndex(at, rows: shown ? rows : 0);
      }
    }
    if (c._moves != _moves) {
      _moves = c._moves;
      switch (c._move) {
        case _ToEnd():
          if (_list.hasClients) {
            _list.jumpTo(_list.position.maxScrollExtent);
          }
        case _ToLine(:final number):
          _list.ensureIndexVisible(c._shownIndexOf(number));
          _showAcross(number);
        case null:
      }
    }
    setState(() {});
  }

  /// The position moved, or the list settled: whether it shows the end is
  /// whether it follows.
  void _scrolled() {
    if (!_list.hasClients) {
      return;
    }
    final p = _list.position;
    if (p.hasExtents) {
      widget.controller._shownEnd(atEnd: p.pixels >= p.maxScrollExtent);
    }
  }

  // the list, as last found: kept while it is in the tree
  RenderList? _listFound;

  /// The list, as it was last laid out: found in the tree below the view
  /// once, and again only once it is out of it (built anew).
  RenderList? get _render {
    final kept = _listFound;
    if (kept != null && kept.owner != null && kept.parent != null) {
      return kept;
    }
    return _listFound = _findList();
  }

  // apart from _render: the context of what its search captures is made
  // as the function is entered, the kept list's way out too
  RenderList? _findList() {
    RenderList? found;
    void visit(RenderObject o) {
      if (found != null) {
        return;
      }
      LogView.renderVisits++;
      if (o is RenderList) {
        found = o;
        return;
      }
      o.visitChildren(visit);
    }

    final root = context.findRenderObject();
    if (root != null) {
      visit(root);
    }
    return found;
  }

  /// The number of the first line in the window, as it was last laid out,
  /// and how many of its rows are above the window; null with none.
  (int, int)? _windowTop() => _windowAt(top: true);

  /// The number of the first line in the window, as it was last laid out,
  /// or with [top] false of the last; null with none.
  int? _windowEdge({required bool top}) => _windowAt(top: top)?.$1;

  /// The number of the first line in the window, as it was last laid out,
  /// or with [top] false of the last, and how many of its rows are past
  /// that edge of the window; null with none. The items are in the order
  /// of their rows: those laid out past the edge are looked at, not the
  /// window.
  (int, int)? _windowAt({required bool top}) {
    final list = mounted ? _render : null;
    if (list == null) {
      return null;
    }
    for (var c = top ? list.firstChild : list.lastChild; c != null;) {
      LogView.renderVisits++;
      final at = c.parentData as ListParentData;
      if (at.dy + c.height > 0 && at.dy < list.height) {
        if (_lineIn(c) case final line?) {
          final past = top ? -at.dy : at.dy + c.height - list.height;
          return (line.number, past > 0 ? past : 0);
        }
      }
      c = top ? at.nextSibling : at.previousSibling;
    }
    return null;
  }

  static _RenderLine? _lineIn(RenderObject o) {
    LogView.renderVisits++;
    return o is _RenderLine ? o : _lineBelow(o);
  }

  // apart from _lineIn, as _findList is from _render
  static _RenderLine? _lineBelow(RenderObject o) {
    _RenderLine? found;
    o.visitChildren((c) => found ??= _lineIn(c));
    return found;
  }

  /// [line] as it reads: its time, level and text.
  String _textOf(LogLine line) {
    final time = line.time;
    final shown = widget.showTime && time != null
        ? '${LogRecord.formatTime(time)} '
        : '';
    return '$shown${widget.showLevel ? _tags[line.level.index] : ''}'
        '${line.text}';
  }

  /// The line [number] as a selection takes it, where it is kept; null
  /// where it is not (dropped past the cap).
  LogLine? _lineOf(int number) {
    final c = widget.controller;
    return c._kept(number) ? c._line(number) : null;
  }

  /// The place after the line [number] of [length] code units: where the
  /// next line shown starts, or the end of this one when it is the last.
  void _setAfter(SurfaceHitBuffer into, int number, int length) {
    final c = widget.controller;
    final next = c._shownIndexOf(number) + 1;
    if (next < c.shownLength) {
      into.set(0, 0, index: c.shownAt(next).number);
    } else {
      into.set(length, length, index: number);
    }
  }

  /// What the cell [x], [y] of [view] (what holds the list) stands for: in
  /// a line, as its paragraph gives it; right of its text, where the line
  /// shown after it starts; above the lines laid out, where the first of
  /// them starts; below them, after the last one.
  bool _hit(
    RenderObject view,
    int x,
    int y,
    SurfaceHitBuffer into,
    SelectionGranularity granularity,
    WordRange? words,
  ) {
    final list = _render;
    if (list == null || widget.controller.shownLength == 0) {
      return false;
    }
    final (_, top) = _offsetIn(list, view);
    final row = y - top;
    RenderObject? hit;
    RenderObject? first;
    RenderObject? last;
    list.visitChildren((c) {
      final at = c.parentData as ListParentData;
      if (first == null || at.dy < (first!.parentData as ListParentData).dy) {
        first = c;
      }
      if (last == null || at.dy > (last!.parentData as ListParentData).dy) {
        last = c;
      }
      if (row >= at.dy && row < at.dy + c.height) {
        hit = c;
      }
    });
    final above = hit == null && first != null && row < _topOf(first!);
    final item = hit ?? (above ? first : last);
    final line = item == null ? null : _lineIn(item);
    final kept = line == null ? null : _lineOf(line.number);
    if (line == null || kept == null) {
      return false;
    }
    final number = line.number;
    final text = _textOf(kept);
    if (hit == null) {
      if (above) {
        into.set(0, 0, index: number);
      } else {
        _setAfter(into, number, text.length);
      }
      return true;
    }
    if (granularity == SelectionGranularity.line) {
      into.set(0, text.length, index: number);
      return true;
    }
    final (px, py) = _offsetIn(line, view);
    line.locateText(x - px, y - py);
    final s = line.locatedStart;
    if (s >= text.length) {
      _setAfter(into, number, text.length);
      return true;
    }
    into.set(s, min(line.locatedEnd, text.length), index: number);
    if (granularity == SelectionGranularity.word &&
        words != null &&
        s < into.to) {
      words(text, into);
    }
    return true;
  }

  static int _topOf(RenderObject item) =>
      (item.parentData as ListParentData).dy;

  /// Writes the text of [selection] to [out]: the lines shown from its
  /// start to its end, each as it reads, ended by line breaks between them.
  /// A line dropped or filtered out since is not written; none is made into
  /// a text first.
  void _writeSelected(
    SurfaceSelection selection,
    StringSink out, {
    required bool trim,
    int? maxBytes,
  }) {
    final c = widget.controller;
    final from = selection.start as _LineAnchor;
    final to = selection.end as _LineAnchor;
    final sink = CountingSink(out);
    var written = false;
    for (var i = c._shownIndexOf(from.number); i < c.shownLength; i++) {
      final line = c.shownAt(i);
      if (line.number > to.number) {
        break;
      }
      if (written) {
        sink.write('\n');
      }
      written = true;
      final remaining = maxBytes == null ? null : maxBytes - sink.bytes;
      if (remaining != null && remaining <= 0) {
        return;
      }
      final text = _textOf(line);
      final hi = line.number == to.number
          ? min(to.offset, text.length)
          : text.length;
      final lo = line.number == from.number ? min(from.offset, hi) : 0;
      writeSelectedTextRange(
        text,
        lo,
        hi,
        sink,
        trim: trim,
        maxBytes: remaining,
      );
      assert(() {
        LogView.selectionLines++;
        return true;
      }(), 'counts the lines of a selection, for a test');
    }
  }

  /// Scrolls the list by [rows] for a drag past its edge that selects; up
  /// no further than [_reachFloor]. Whether it moved.
  bool _scrollToSelect(int rows) {
    if (!_list.hasClients || rows == 0) {
      return false;
    }
    if (rows < 0) {
      final top = _windowEdge(top: true);
      if (top == null || top <= (_reachFloor ?? _floorOfWindow() ?? top)) {
        return false;
      }
    }
    final p = _list.position;
    final from = p.pixels;
    p.jumpTo(from + rows);
    return p.pixels != from;
  }

  /// The number of the line [LogView.selectReach] lines above the window,
  /// the first shown at the least; null with no window.
  int? _floorOfWindow() {
    final top = _windowEdge(top: true);
    if (top == null) {
      return null;
    }
    final c = widget.controller;
    return c.shownAt(max(0, c._shownIndexOf(top) - LogView.selectReach)).number;
  }

  void _dragging({required bool active}) =>
      _reachFloor = active ? _floorOfWindow() : null;

  /// Wraps the lines, or stops wrapping them: `w`. The view stays on the
  /// line at its top, from its first row: the rows of it above the window
  /// are others once it is wrapped otherwise.
  void _toggleWrap() {
    final top = _windowEdge(top: true);
    setState(() => _wrap = !_wrap);
    if (top != null && !widget.controller.following) {
      _list.jumpToIndex(widget.controller._shownIndexOf(top));
    }
  }

  /// The widest a line is, in columns.
  int get _widest =>
      widget.controller._store.widest +
      (widget.showLevel ? 6 : 0) +
      (widget.showTime ? 13 : 0);

  /// Scrolls across by [delta] columns, as far as the widest line.
  void _scrollAcross(int delta) {
    final width = _render?.width ?? 0;
    final max = _widest - width > 0 ? _widest - width : 0;
    final to = (_shift + delta).clamp(0, max);
    if (to != _shift) {
      setState(() => _shift = to);
    }
  }

  /// Scrolls across the least that shows the first match on the line of
  /// [number], lines not wrapped.
  void _showAcross(int number) {
    final c = widget.controller;
    final width = _render?.width ?? 0;
    if (_wrap || width <= 0 || !c._kept(number)) {
      return;
    }
    final line = c._line(number);
    final at = c._queryCase.indexIn(line.text);
    if (at < 0) {
      return;
    }
    final start = _prefixWidth(line) + stringWidth(line.text.substring(0, at));
    final end = start + stringWidth(c.query);
    if (start < _shift) {
      _shift = start;
    } else if (end > _shift + width) {
      _shift = end - width;
    }
  }

  int _prefixWidth(LogLine line) =>
      (widget.showTime && line.time != null ? 13 : 0) +
      (widget.showLevel ? 6 : 0);

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final theme = Theme.of(context);
    final look = (
      time: theme.muted,
      levels: [theme.muted, theme.info, theme.warning, theme.error],
      text: theme.text,
      debug: theme.muted,
      match: widget.matchStyle ?? const Style(attrs: Attr.reverse),
      current:
          widget.currentMatchStyle ??
          theme.fill(theme.accent.fg).merge(const Style(attrs: Attr.bold)),
      query: c._queryCase,
      shift: _wrap ? 0 : _shift,
      wrap: _wrap,
      showTime: widget.showTime,
      showLevel: widget.showLevel,
    );
    if (!_sameLook(look, _look)) {
      _look = look;
      _built.clear();
    }
    final match = c._match;
    if (match != _builtMatch) {
      _built
        ..remove(_builtMatch)
        ..remove(match);
      _builtMatch = match;
    }
    // the lines out of view are let go of now and then
    if (_built.length > 1024) {
      _built.clear();
    }
    Widget view = ListView.builder(
      itemCount: c.shownLength,
      itemExtent: _wrap ? null : 1,
      maxKept: 0,
      // a file's lines are read from the top, and followed once asked
      stickToBottom: !c._fromFile || c.following,
      controller: _list,
      style: widget.style,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      itemBuilder: (context, index) {
        final line = c.shownAt(index);
        return _built[line.number] ??= _lineWidget(line, look);
      },
    );
    if (widget.selectable) {
      view = SelectionArea(
        child: _Selected(state: this, child: view),
      );
    }
    final fresh = c.newLines;
    // as of the last layout: none before it
    final room = _render?.width;
    final keysFor = (
      c,
      c.query.isNotEmpty,
      _wrap,
      _shift > 0,
      room == null || _shift < _widest - room,
    );
    if (keysFor != _keysFor) {
      _keysFor = keysFor;
      final (_, matches, wrap, left, right) = keysFor;
      _keys = {
        'w': _toggleWrap,
        if (matches) ...{'n': c.nextMatch, 'N': c.previousMatch},
        if (!wrap) ...{
          'left': left ? () => _scrollAcross(-LogView.sideStep) : null,
          'right': right ? () => _scrollAcross(LogView.sideStep) : null,
        },
      };
      _keyHints = matches
          ? const {'w': 'wrap', 'n': 'next match', 'N': 'previous match'}
          : const {'w': 'wrap'};
    }
    final scanned = c.scanProgress;
    final arrow = fresh > 0
        ? ThemeMarks.of(context).text(Marks.arrowDown, theme.glyphs)
        : '';
    return KeyBindings(
      _keys,
      hints: _keyHints,
      child: Scrollbar(
        visibility: widget.scrollbar,
        child: Stack(
          fit: StackFit.expand,
          children: [
            view,
            if (fresh > 0)
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  onTap: c.follow,
                  child: Text(
                    ' $arrow $fresh new '
                    "${fresh == 1 ? 'line' : 'lines'} ",
                    style: theme.surface.merge(theme.primary),
                    wrap: TextWrap.none,
                  ),
                ),
              )
            else if (scanned < 1)
              Positioned(
                right: 0,
                bottom: 0,
                child: Text(
                  ' scanning ${(scanned * 100).floor()} % ',
                  style: theme.surface.merge(theme.muted),
                  wrap: TextWrap.none,
                ),
              ),
          ],
        ),
      ),
    );
  }

  // the keys and their hints as last made, and what they were made of: the
  // same maps while that is the same, which the bindings parse once
  (LogController, bool, bool, bool, bool)? _keysFor;
  var _keys = const <String, VoidCallback?>{};
  var _keyHints = const <String, String>{};

  static bool _sameLook(_Look a, _Look? b) =>
      b != null &&
      a.time == b.time &&
      a.text == b.text &&
      a.debug == b.debug &&
      a.match == b.match &&
      a.current == b.current &&
      a.query.pattern == b.query.pattern &&
      a.shift == b.shift &&
      a.wrap == b.wrap &&
      a.showTime == b.showTime &&
      a.showLevel == b.showLevel &&
      _sameStyles(a.levels, b.levels);

  static bool _sameStyles(List<Style> a, List<Style> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  Widget _lineWidget(LogLine line, _Look look) {
    final time = line.time;
    final text = line.text;
    final base = line.level == LogLevel.debug ? look.debug : look.text;
    final head = <(String, Style)>[
      if (look.showTime && time != null)
        ('${LogRecord.formatTime(time)} ', look.time),
      if (look.showLevel)
        (_tags[line.level.index], look.levels[line.level.index]),
    ];
    final spans = <(String, Style)>[];
    final query = look.query;
    final current = line.number == widget.controller._match;
    final found = current ? look.current : look.match;
    final pieces = switch (line.spans) {
      final spans? => [for (final s in spans) (s.text, base.merge(s.style))],
      null => [(text, base)],
    };
    if (query.pattern.isEmpty) {
      spans.addAll(pieces);
    } else {
      final matches = <(int, int)>[];
      for (var i = query.indexIn(text); i >= 0;) {
        final end = i + query.pattern.length;
        matches.add((i, end));
        i = query.indexIn(text, end);
      }
      spans.addAll(_marked(pieces, matches, found));
    }
    if (spans.isEmpty) {
      spans.add(('', base));
    }
    return _Line(
      key: ValueKey(line.number),
      number: line.number,
      shift: look.wrap ? null : look.shift,
      head: head,
      spans: spans,
      current: current,
    );
  }
}

/// [pieces], text and its style one after another, with the text of
/// [matches] (start and end in the text of all of them, in order, apart)
/// in [mark] over its style; no empty piece.
List<(String, Style)> _marked(
  List<(String, Style)> pieces,
  List<(int, int)> matches,
  Style mark,
) {
  final out = <(String, Style)>[];
  var offset = 0;
  var m = 0;
  for (final (text, style) in pieces) {
    final end = offset + text.length;
    var at = offset;
    while (at < end) {
      while (m < matches.length && matches[m].$2 <= at) {
        m++;
      }
      if (m == matches.length || matches[m].$1 >= end) {
        out.add((text.substring(at - offset), style));
        break;
      }
      final (start, stop) = matches[m];
      if (start > at) {
        out.add((text.substring(at - offset, start - offset), style));
        at = start;
      }
      final to = stop < end ? stop : end;
      out.add((text.substring(at - offset, to - offset), style.merge(mark)));
      at = to;
    }
    offset = end;
  }
  return out;
}

const _tags = ['DEBUG ', 'INFO  ', 'WARN  ', 'ERROR '];

/// Where [o] is in [ancestor], as last laid out.
(int, int) _offsetIn(RenderObject o, RenderObject ancestor) {
  var x = 0;
  var y = 0;
  for (
    RenderObject? p = o;
    p != null && !identical(p, ancestor);
    p = p.parent
  ) {
    x += p.parentData.dx;
    y += p.parentData.dy;
  }
  return (x, y);
}

/// The place of an offset into a line of a [LogView]: the line's number and
/// the offset into the line as it reads, in UTF-16 code units. Lines are
/// ordered by number, which the filter and the cap do not change.
final class _LineAnchor implements SelectionAnchor {
  const _LineAnchor(this.number, this.offset);

  final int number;
  final int offset;

  @override
  int compareTo(SelectionAnchor other) {
    final o = other is _LineAnchor ? other : throw ArgumentError.value(other);
    return number != o.number
        ? number.compareTo(o.number)
        : offset.compareTo(o.offset);
  }

  @override
  bool operator ==(Object other) =>
      other is _LineAnchor && other.number == number && other.offset == offset;

  @override
  int get hashCode => Object.hash(number, offset);

  @override
  String toString() => 'LineAnchor($number, $offset)';
}

/// The list of a [LogView] as a [SelectionArea] selects in it: one
/// [SelectableSurface] for all the lines shown, those out of view too, by
/// their numbers: the places are lines and offsets, so what it costs is the
/// window's and the lines a copy writes, never a text of the lines around
/// the window, and a selection stays on its lines as lines come and go.
final class _Selected extends SingleChildRenderObjectWidget {
  const _Selected({required this.state, required Widget super.child});

  final _LogViewState state;

  @override
  SingleChildRenderObjectElement createElement() => OneChildElement(this);

  @override
  _RenderSelected createRenderObject(BuildContext context) =>
      _RenderSelected(state);

  @override
  void updateRenderObject(BuildContext context, _RenderSelected renderObject) =>
      renderObject.state = state;
}

/// What a [_Selected] lays out and paints: its child, as large as it; what
/// is selected of it is painted by the lines, each told when it changes.
final class _RenderSelected extends RenderObject
    with RenderObjectWithChildMixin, SelectableSurface {
  _RenderSelected(this.state);

  _LogViewState state;

  SurfaceSelection? _selection;

  /// What the selection is drawn in, merged onto the lines' own.
  Style get selectionStyle => _style;
  var _style = const Style();

  @override
  bool get hasSelectableContent => state.widget.controller.shownLength > 0;

  @override
  SelectionAnchor? get firstSelectionAnchor {
    final c = state.widget.controller;
    return c.shownLength == 0 ? null : _LineAnchor(c.shownAt(0).number, 0);
  }

  @override
  SelectionAnchor? get lastSelectionAnchor {
    final c = state.widget.controller;
    if (c.shownLength == 0) {
      return null;
    }
    final line = c.shownAt(c.shownLength - 1);
    return _LineAnchor(line.number, state._textOf(line).length);
  }

  @override
  SelectionAnchor anchorAtOffset(int offset) {
    final c = state.widget.controller;
    var left = offset;
    for (var i = 0; i < c.shownLength; i++) {
      final line = c.shownAt(i);
      final length = state._textOf(line).length;
      if (left <= length) {
        return _LineAnchor(line.number, left < 0 ? 0 : left);
      }
      left -= length + 1;
    }
    return lastSelectionAnchor ?? const _LineAnchor(0, 0);
  }

  @override
  int offsetOfAnchor(SelectionAnchor anchor) {
    final c = state.widget.controller;
    final at = anchor as _LineAnchor;
    var offset = at.offset;
    final end = min(c._shownIndexOf(at.number), c.shownLength);
    for (var i = 0; i < end; i++) {
      offset += state._textOf(c.shownAt(i)).length + 1;
    }
    return offset;
  }

  @override
  bool hitTestSelection(
    int x,
    int y,
    SurfaceHitBuffer into, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  }) => state._hit(this, x, y, into, granularity, words);

  @override
  SelectionAnchor anchorOf(SurfaceHitBuffer hit, int offset) =>
      _LineAnchor(hit.index, offset);

  @override
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  }) => state._writeSelected(
    selection,
    out,
    trim: trimTrailingBlanks,
    maxBytes: maxBytes,
  );

  @override
  bool scrollSelectionBy(int rows, int columns) => state._scrollToSelect(rows);

  @override
  void onSelectionDragChanged(bool active) => state._dragging(active: active);

  /// The part of the line of [number] selected, offsets in it.
  (int, int)? selectedOf(int number) {
    final selection = _selection;
    if (selection == null) {
      return null;
    }
    final from = selection.start as _LineAnchor;
    final to = selection.end as _LineAnchor;
    if (number < from.number || number > to.number) {
      return null;
    }
    final s = number == from.number ? from.offset : 0;
    // the lines between are selected whole: as far as any of them goes
    final e = number == to.number ? to.offset : 0x3fffffff;
    return s < e ? (s, e) : null;
  }

  /// What is selected changed: the lines are told, which paint it.
  @override
  void applySelection(SurfaceSelection? selection, Pen pen) {
    final style = selection == null ? _style : styleOfSelectionPen(pen);
    if (selection == _selection && style == _style) {
      return;
    }
    _selection = selection;
    _style = style;
    markNeedsPaint();
    void visit(RenderObject o) {
      if (o is _RenderLine) {
        o.reselect();
        return;
      }
      o.visitChildren(visit);
    }

    visitChildren(visit);
  }

  @override
  void performLayout(BoxConstraints c) {
    final child = this.child;
    if (child == null) {
      width = c.minWidth;
      height = c.minHeight;
      return;
    }
    child.layout(c, parentUsesSize: true);
    child.parentData
      ..dx = 0
      ..dy = 0;
    width = child.width;
    height = child.height;
  }

  @override
  void paint(PaintContext ctx) {
    if (child case final child?) {
      paintChild(ctx, child);
    }
  }
}

/// A line of a [LogView]: its [number], its [head] (the time and the
/// level) and its text's [spans], scrolled [shift] columns across, or
/// wrapped when [shift] is null; [current] the line of the current match.
final class _Line extends LeafRenderObjectWidget {
  const _Line({
    required this.number,
    required this.shift,
    required this.head,
    required this.spans,
    required this.current,
    super.key,
  });

  final int number;
  final int? shift;
  final List<(String, Style)> head;
  final List<(String, Style)> spans;
  final bool current;

  /// [spans], their styles merged onto the [DefaultTextStyle] above.
  static List<(String, Style)> _in(
    BuildContext context,
    List<(String, Style)> spans,
  ) {
    final style = DefaultTextStyle.of(context);
    return [for (final (text, s) in spans) (text, style.merge(s))];
  }

  @override
  _RenderLine createRenderObject(BuildContext context) =>
      _RenderLine(number, shift, _in(context, head), _in(context, spans))
        ..current = current;

  @override
  void updateRenderObject(BuildContext context, _RenderLine renderObject) =>
      renderObject
        ..number = number
        ..shift = shift
        ..head = _in(context, head)
        ..spans = _in(context, spans)
        ..current = current;
}

/// What a [_Line] lays out and paints: a paragraph of its head (the time
/// and the level) and one of its text, what is selected of them in the
/// selection's style. Wrapped (no [shift]), the text goes on its own
/// column right of the head, its rows under one another, as wide as the
/// line may be; where the head would take more than half the width, the
/// text starts on the row below it, the whole width its; with a [shift],
/// the two are one row as wide as they like, [shift] columns of it off to
/// the left and what does not fit cut off.
/// The paragraphs are its own, no [Text]'s: a [SelectionArea] selects in
/// the line through the [_RenderSelected] above, by [locateText]. The line
/// of the current match puts the hidden cursor on its first cell
/// (`restCursor`), as an `ActiveItem` would, the list's items left lines.
final class _RenderLine extends RenderObject {
  _RenderLine(this._number, this._shift, this._headSpans, this._spans)
    : _headLength = _lengthOf(_headSpans) {
    _head = RenderParagraph(_pens(_headSpans, 0), wrap: TextWrap.none);
    _body = RenderParagraph(_pens(_spans, _headLength), wrap: _bodyWrap);
    adopt(_head);
    adopt(_body);
  }

  late final RenderParagraph _head;
  late final RenderParagraph _body;

  // the code units of the head's text: where the text's offsets start in
  // the line's
  int _headLength;

  /// The number of the line.
  int get number => _number;
  int _number;
  set number(int n) {
    if (n != _number) {
      _number = n;
      reselect();
    }
  }

  List<(String, Style)> get head => _headSpans;
  List<(String, Style)> _headSpans;
  set head(List<(String, Style)> s) {
    if (!_same(s, _headSpans)) {
      _headSpans = s;
      _headLength = _lengthOf(s);
      _head.spans = _pens(s, 0);
      // the text's offsets in the line moved
      _body.spans = _pens(_spans, _headLength);
    }
  }

  List<(String, Style)> get spans => _spans;
  List<(String, Style)> _spans;
  set spans(List<(String, Style)> s) {
    if (!_same(s, _spans)) {
      _spans = s;
      _body.spans = _pens(s, _headLength);
    }
  }

  static bool _same(List<(String, Style)> a, List<(String, Style)> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  static int _lengthOf(List<(String, Style)> spans) {
    var n = 0;
    for (final (text, _) in spans) {
      n += text.length;
    }
    return n;
  }

  int? _shift;
  int? get shift => _shift;
  set shift(int? s) {
    if (s == _shift) {
      return;
    }
    final wrapped = (s == null) != (_shift == null);
    _shift = s;
    if (wrapped) {
      _body.wrap = _bodyWrap;
      markNeedsLayout();
    } else {
      markNeedsPaint();
      _place();
    }
  }

  TextWrap get _bodyWrap => _shift == null ? TextWrap.word : TextWrap.none;

  /// Whether it is the line of the current match.
  bool get current => _current;
  var _current = false;
  set current(bool c) {
    if (c != _current) {
      _current = c;
      markNeedsPaint();
    }
  }

  // what is selected of it, offsets in its text, and in what style
  (int, int)? _selected;
  Style? _selectedStyle;

  /// Asks the [_RenderSelected] above what is selected of the line, and
  /// paints it so when that changed.
  void reselect() {
    _RenderSelected? view;
    for (var p = parent; p != null; p = p.parent) {
      if (p is _RenderSelected) {
        view = p;
        break;
      }
    }
    final selected = view?.selectedOf(_number);
    final style = selected == null ? null : view!.selectionStyle;
    if (selected == _selected && style == _selectedStyle) {
      return;
    }
    _selected = selected;
    _selectedStyle = style;
    _head.spans = _pens(_headSpans, 0);
    _body.spans = _pens(_spans, _headLength);
  }

  /// [spans], which start at offset [from] of the line's text, as (text,
  /// pen), each split where the selection starts and ends, the part
  /// selected in its style merged onto theirs.
  List<(String, Pen)> _pens(List<(String, Style)> spans, int from) {
    final selected = _selected;
    final style = _selectedStyle;
    if (selected == null || style == null) {
      return [for (final (text, s) in spans) (text, s.pen)];
    }
    final (start, end) = selected;
    final out = <(String, Pen)>[];
    var at = from;
    for (final (text, s) in spans) {
      final a = (start - at).clamp(0, text.length);
      final b = (end - at).clamp(a, text.length);
      if (a > 0) {
        out.add((text.substring(0, a), s.pen));
      }
      if (b > a) {
        out.add((text.substring(a, b), s.merge(style).pen));
      }
      if (b < text.length) {
        out.add((text.substring(b), s.pen));
      }
      at += text.length;
    }
    return out;
  }

  /// Finds the range of the line's text the cell [x], [y] of it stands for,
  /// as its paragraphs give it: a cell of the head's row left of the text,
  /// of the head; one of the text's column, or left of it on a row below
  /// the first, of the text. It is left in [locatedStart] and
  /// [locatedEnd].
  void locateText(int x, int y) {
    final head = _head.parentData;
    final body = _body.parentData;
    if (_headLength > 0 && (y < body.dy || y == 0 && x < body.dx)) {
      _head.locateText(x - head.dx, y - head.dy);
      _located = _head;
      _locatedShift = 0;
      return;
    }
    _body.locateText(max(x - body.dx, 0), y - body.dy);
    _located = _body;
    _locatedShift = _headLength;
  }

  late RenderParagraph _located;
  var _locatedShift = 0;

  /// The start of the range [locateText] found last.
  int get locatedStart => _located.locatedStart + _locatedShift;

  /// The end of the range [locateText] found last.
  int get locatedEnd => _located.locatedEnd + _locatedShift;

  @override
  void visitChildren(void Function(RenderObject child) visit) {
    visit(_head);
    visit(_body);
  }

  @override
  HitTestBehavior get hitTestBehavior => HitTestBehavior.deferToChild;

  @override
  bool hitTestChildren(HitTestResult result, int x, int y) {
    final body = _body.parentData;
    if (_body.hitTest(result, x - body.dx, y - body.dy)) {
      return true;
    }
    final head = _head.parentData;
    return _head.hitTest(result, x - head.dx, y - head.dy);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add('number', _number)
      ..add('shift', _shift, defaultValue: null)
      ..add('current', _current, defaultValue: false)
      ..add('selected', _selected, defaultValue: null);
  }

  // the columns the head takes: none without one; where the text starts,
  // right of the head or on the row below it
  var _headWidth = 0;
  var _bodyAt = (0, 0);

  @override
  void performLayout(BoxConstraints c) {
    reselect();
    final row = BoxConstraints(minHeight: c.minHeight, maxHeight: c.maxHeight);
    _head.layout(row, parentUsesSize: true);
    _headWidth = _headLength == 0 ? 0 : _head.width;
    if (_shift == null) {
      // the text on its own column, or below a head wider than the room
      // it would leave
      final room = c.maxWidth - _headWidth;
      final below = _headWidth > 0 && room < _headWidth;
      _bodyAt = below ? (0, _head.height) : (_headWidth, 0);
      _body.layout(
        BoxConstraints(
          maxWidth: below ? c.maxWidth : room,
          maxHeight: c.maxHeight,
        ),
        parentUsesSize: true,
      );
      width = c.constrainWidth(
        below ? max(_headWidth, _body.width) : _headWidth + _body.width,
      );
      height = c.constrainHeight(
        below ? _head.height + _body.height : max(_head.height, _body.height),
      );
    } else {
      _bodyAt = (_headWidth, 0);
      _body.layout(row, parentUsesSize: true);
      width = c.maxWidth;
      height = c.constrainHeight(max(_head.height, _body.height));
    }
    _place();
  }

  void _place() {
    final shift = _shift ?? 0;
    _head.parentData
      ..dx = -shift
      ..dy = 0;
    _body.parentData
      ..dx = _bodyAt.$1 - shift
      ..dy = _bodyAt.$2;
  }

  @override
  void paint(PaintContext ctx) {
    // the hidden cursor on the current match's line
    if (_current) {
      restCursor(ctx, this, 0, 0);
    } else {
      clearRestCursor(ctx, this);
    }
    ctx.canvas
      ..save()
      ..clipRect(0, 0, width, height);
    if (_headLength > 0) {
      paintChild(ctx, _head);
    }
    paintChild(ctx, _body);
    ctx.canvas.restore();
  }
}

/// Lines a [LogController] takes from a stream or a file
/// ([LogController.addOutput], [LogController.followFile]): [cancel] it when
/// they are not wanted, await [done] for the end of them.
final class LogSource {
  LogSource._();

  StreamSubscription<void>? _subscription;
  void Function()? _onCancel;
  final _done = Completer<void>();

  /// Stops the lines and frees the source; the line not ended is not added.
  /// Cancelling again, or one already done, does nothing more.
  Future<void> cancel() {
    _onCancel?.call();
    final cancelled = _subscription?.cancel() ?? Future<void>.value();
    if (!_done.isCompleted) {
      _done.complete();
    }
    return cancelled;
  }

  /// Completes when the output ends (its last unended line added) or the
  /// source is cancelled; with the error of the output where it failed.
  Future<void> get done => _done.future;

  void _finish(Object? error, StackTrace? stack) {
    if (_done.isCompleted) {
      return;
    }
    if (error == null) {
      _done.complete();
    } else {
      // an error nobody awaits is not an uncaught one
      _done.future.ignore();
      _done.completeError(error, stack);
    }
  }
}

/// The [Style] that draws what the [Pen] [pen] does, for a style the area
/// gives as a pen and a line merges onto its own.
Style styleOfSelectionPen(Pen pen) => Style(
  fg: pen.fg,
  bg: pen.bg,
  fgAlpha: pen.fgAlpha,
  bgAlpha: pen.bgAlpha,
  attrs: pen.attrs,
  underlineColor: pen.underlineColor == Color.defaultColor
      ? null
      : pen.underlineColor,
  link: pen.link,
);
