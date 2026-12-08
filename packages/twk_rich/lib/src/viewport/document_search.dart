import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart'
    show Attr, Clock, Color, Pen, TextStyleOverlay, graphemeBoundaries;

import '../document/document.dart';
import 'overlays.dart';
import 'regex_worker.dart';

/// Why a search found nothing it was asked for.
enum SearchProblem {
  /// The regular expression does not parse.
  invalidPattern,

  /// The regular expression is one the search will not run where it cannot
  /// stop a scan that does not end (the web): it nests a repetition in a
  /// repetition.
  unsafePattern,

  /// The scan of a chunk of text took longer than the search's timeout: the
  /// worker was killed, and what was found before is kept.
  tooSlow,
}

/// What the search needs of the viewport it searches in, and does to it.
abstract interface class SearchHost {
  /// What is searched.
  RichDocument get document;

  /// Where the slices of the scan are queued; null for none: the scan then
  /// is done at once.
  FrameWorkScheduler? get scheduler;

  /// The clock the timeout of a regular-expression scan runs on.
  Clock? get clock;

  /// The items in view, as the last layout placed them.
  ({int firstItem, int lastItem})? get visibleItems;

  /// Scrolls to show [position].
  void reveal(DocPosition position);
}

class _Segment {
  _Segment(this.from, this.to, this.head);

  int from;
  int to;

  /// Whether its matches go to the part of the list before the one the
  /// scan started from.
  final bool head;
}

class _Chunk {
  _Chunk(this.id, this.run, this.head, this.meta, this.text);

  final int id;
  final int run;
  final bool head;
  final Int32List meta;
  final Uint16List text;
}

/// The search of one document: the matches found so far, the slices that
/// find the rest, and the layers that draw them over the text.
///
/// The matches are kept in two lists in the order of the document: those of
/// the items from the first one in view on ([_a]) and, after the scan has
/// been through to the end, those before it ([_b]), so that what is in view
/// is found first. Items are scanned in slices of the host's scheduler; a
/// change of the document drops the matches of the items from the first
/// changed on and scans those again.
final class DocumentSearch extends ChangeNotifier implements PaneOverlaySource {
  /// A search whose regular-expression scans give up after [regexTimeout].
  /// With [useWorker] false (it is true where isolates exist) they run in
  /// the app's isolate, a line of a bounded length at a time.
  DocumentSearch({
    this.regexTimeout = const Duration(seconds: 2),
    bool? useWorker,
  }) : _useWorker = useWorker ?? RegexWorker.supported;

  /// How long a chunk of a regular-expression scan may take.
  final Duration regexTimeout;
  final bool _useWorker;

  /// The longest text, in code units, a regular expression is matched
  /// against in the app's isolate: the rest of a longer one is not searched.
  static const inlineLineLimit = 2048;

  /// The items of a chunk sent to the worker.
  static const chunkItems = 256;

  /// The code units of text of a chunk sent to the worker.
  static const int chunkUnits = 64 * 1024;

  /// The units of work an item costs at least.
  static const itemCost = 64;

  /// What a match is drawn with.
  Pen get matchPen => _matchPen;
  var _matchPen = const Pen(fg: Color.black, bg: Color.yellow);

  /// What the current match is drawn with.
  Pen get currentPen => _currentPen;
  var _currentPen = const Pen(
    fg: Color.black,
    bg: Color.rgb(255, 150, 0),
    attrs: Attr.bold,
  );

  /// Changes the pens the matches are drawn with.
  void setPens({Pen? match, Pen? current}) {
    _matchPen = match ?? _matchPen;
    _currentPen = current ?? _currentPen;
    _cache.clear();
    _changed();
  }

  DocSearchQuery _query = DocSearchQuery.empty;
  DocSearchMatcher? _matcher;
  RegExp? _regex;
  SearchHost? _host;
  _Widener? _widener;
  final _a = MatchBuffer();
  final _b = MatchBuffer();
  final _segments = <_Segment>[];
  var _anchor = 0;
  var _version = 0;
  var _count = 0;
  WorkHandle? _handle;
  var _scanning = false;
  var _disposed = false;
  SearchProblem? _problem;
  var _curHead = false;
  var _curI = -1;
  var _reveal = false;
  final _cache = <(int, int), List<TextStyleOverlay>>{};

  // the regular-expression scan in a worker
  RegexWorker? _worker;
  String? _workerPattern;
  var _run = 0;
  var _chunkSeq = 0;
  _Chunk? _inflight;
  _Chunk? _ready;
  Timer? _timer;
  final _meta = <int>[];
  final _texts = <String>[];
  var _textUnits = 0;
  var _textHead = false;

  /// The worker, while there is one: for tests, to see it end.
  RegexWorker? get worker => _worker;

  /// What is searched for.
  DocSearchQuery get query => _query;

  /// Whether the scan has more to do.
  bool get isScanning => _scanning;

  /// Why nothing was found, where the pattern or its scan failed.
  SearchProblem? get problem => _problem;

  /// How many matches are found so far.
  int get matchCount => _a.length + _b.length;

  /// The current match, as its place among [matchCount]; null for none.
  int? get currentIndex =>
      _curI < 0 ? null : (_curHead ? 0 : _b.length) + _curI;

  /// Searches for [query] from the items in view.
  void setQuery(DocSearchQuery q, {bool reveal = false}) {
    _reveal = reveal;
    if (q == _query) {
      return;
    }
    _query = q;
    _restart();
    _changed();
  }

  /// Takes the host the search runs in: it scans again from its view.
  void bind(SearchHost host) {
    _host = host;
    _widener = _Widener(host.document);
    _restart();
    _changed();
  }

  /// Lets go of the host: the scan is stopped, the matches are dropped, the
  /// worker is ended; the query stays.
  void unbind() {
    _stop();
    _killWorker();
    _host = null;
    _widener = null;
    _a.clear();
    _b.clear();
    _curI = -1;
    _cache.clear();
    _scanning = false;
  }

  /// The document the host shows changed since the scan began: what it
  /// changed is scanned again.
  void documentChanged() {
    final host = _host;
    if (host == null || _query.isEmpty || _problem != null) {
      return;
    }
    final doc = host.document;
    final changes = doc.changesSince(_version);
    var from = 0;
    if (changes != null) {
      from = _count;
      for (final c in changes) {
        from = math.min(from, c.fromIndex ?? 0);
      }
    }
    _version = doc.version;
    if (from == 0) {
      _restart();
    } else {
      _rescanFrom(from, doc);
    }
    _changed();
  }

  /// Stops scanning; what is found stays.
  void cancel() {
    _stop();
    if (_scanning) {
      _scanning = false;
      _changed();
    }
  }

  /// Ends the search for good.
  @override
  void dispose() {
    _disposed = true;
    _stop();
    _killWorker();
    super.dispose();
  }

  // ------------------------------------------------------- the matches --

  /// The match [i] of the whole list, in the order of the document.
  ({int item, int pane, int start, int length}) matchAt(int i) {
    final head = i < _b.length;
    final buffer = head ? _b : _a;
    final k = head ? i : i - _b.length;
    return (
      item: buffer.itemAt(k),
      pane: buffer.paneAt(k),
      start: buffer.startAt(k),
      length: buffer.lengthAt(k),
    );
  }

  /// Makes the match [i] the current one and shows it.
  void moveTo(int i) {
    final head = i < _b.length;
    _curHead = head;
    _curI = head ? i : i - _b.length;
    _showCurrent();
    _touch();
    notifyListeners();
  }

  /// Shows the current match, if there is one.
  bool revealCurrent() {
    if (_curI < 0) {
      _reveal = true;
      return false;
    }
    _showCurrent();
    return true;
  }

  void _showCurrent() {
    _reveal = false;
    final host = _host;
    final i = currentIndex;
    if (host == null || i == null) {
      return;
    }
    final m = matchAt(i);
    host.reveal(
      DocPosition(host.document.keyAt(m.item), m.item, m.pane, m.start),
    );
  }

  void _ensureCurrent() {
    if (_curI >= 0 && _curI < (_curHead ? _b : _a).length) {
      return;
    }
    _curI = -1;
    if (_a.length > 0) {
      _curHead = false;
      _curI = 0;
    } else if (_b.length > 0) {
      _curHead = true;
      _curI = 0;
    }
    if (_curI >= 0 && _reveal) {
      _showCurrent();
    }
  }

  // ----------------------------------------------------------- start --

  void _restart() {
    _stop();
    _a.clear();
    _b.clear();
    _curI = -1;
    _problem = null;
    _matcher = null;
    _regex = null;
    _cache.clear();
    _scanning = false;
    final host = _host;
    if (host == null || _query.isEmpty) {
      return;
    }
    final doc = host.document;
    _widener = _Widener(doc);
    if (_query.mode == SearchMode.regex) {
      if (!_prepareRegex(host)) {
        return;
      }
    } else {
      _matcher = DocSearchMatcher(_query);
    }
    _version = doc.version;
    _count = doc.itemCount;
    final visible = host.visibleItems;
    var anchor = visible?.firstItem ?? 0;
    anchor = anchor.clamp(0, _count);
    _anchor = anchor;
    if (_matcher != null && visible != null && _count > 0) {
      final last = math.min(visible.lastItem, _count - 1);
      for (var i = anchor; i <= last; i++) {
        _scanItem(i, _a);
      }
      _segments.add(_Segment(last + 1, _count, false));
    } else {
      _segments.add(_Segment(anchor, _count, false));
    }
    if (anchor > 0) {
      _segments.add(_Segment(0, anchor, true));
    }
    _ensureCurrent();
    _start();
  }

  bool _prepareRegex(SearchHost host) {
    final pattern = _query.pattern;
    final worker = _useWorker && host.scheduler != null && host.clock != null;
    if (!worker && _isUnsafe(pattern)) {
      _problem = SearchProblem.unsafePattern;
      return false;
    }
    try {
      _regex = RegExp(pattern, multiLine: true);
    } on FormatException {
      _problem = SearchProblem.invalidPattern;
      return false;
    }
    return true;
  }

  // The items from [from] on are scanned again: what was found there is
  // dropped.
  void _rescanFrom(int from, RichDocument doc) {
    // a scan of the worker is only told apart by the run it is of
    final regexInFlight = _regex != null && _inflight != null;
    _handle?.cancel();
    _handle = null;
    if (_regex != null) {
      _run++;
      _timer?.cancel();
      _timer = null;
      _ready = null;
      _meta.clear();
      _texts.clear();
      _textUnits = 0;
      if (regexInFlight) {
        _killWorker();
      }
    }
    _truncate(_a, from);
    _truncate(_b, from);
    final pending = <_Segment>[];
    for (final s in _segments) {
      s.to = math.min(s.to, from);
      if (s.from < s.to) {
        pending.add(s);
      }
    }
    _segments
      ..clear()
      ..addAll(pending);
    final count = doc.itemCount;
    _count = count;
    _anchor = math.min(_anchor, count);
    _widener = _Widener(doc);
    final aFrom = math.max(from, _anchor);
    if (aFrom < count) {
      final at = _segments.lastIndexWhere((s) => !s.head) + 1;
      _segments.insert(at, _Segment(aFrom, count, false));
    }
    if (from < _anchor) {
      _segments.add(_Segment(from, _anchor, true));
    }
    _cache.clear();
    _touch();
    _ensureCurrent();
    _start();
  }

  void _truncate(MatchBuffer b, int from) {
    var lo = 0;
    var hi = b.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (b.itemAt(mid) < from) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    b.truncate(lo);
  }

  void _start() {
    if (_segments.isEmpty) {
      _scanning = false;
      return;
    }
    final host = _host!;
    _scanning = true;
    final scheduler = host.scheduler;
    if (scheduler == null) {
      // nothing to slice the scan by: all at once
      final job = _regex != null ? _inlineJob : _plainJob;
      while (!job.isDone) {
        job.step(1 << 30);
      }
      return;
    }
    _schedule(scheduler);
  }

  void _schedule(FrameWorkScheduler scheduler) {
    final FrameJob job;
    if (_regex == null) {
      job = _plainJob;
    } else if (_useWorker && _host?.clock != null) {
      job = _workerJob;
    } else {
      job = _inlineJob;
    }
    _handle = scheduler.schedule(job, priority: 10);
  }

  void _stop() {
    _handle?.cancel();
    _handle = null;
    _timer?.cancel();
    _timer = null;
    _segments.clear();
    _run++;
    _meta.clear();
    _texts.clear();
    _textUnits = 0;
    _ready = null;
    if (_inflight != null) {
      // the worker is at a chunk nobody wants: it may never end
      _inflight = null;
      _killWorker();
    }
  }

  void _killWorker() {
    _worker?.kill();
    _worker = null;
    _inflight = null;
  }

  // ------------------------------------------------------------ jobs --

  late final _plainJob = _PlainJob(this);
  late final _inlineJob = _InlineJob(this);
  late final _workerJob = _WorkerJob(this);

  int _scanItem(int i, MatchBuffer into) {
    final doc = _host!.document;
    _widener!.target = into;
    _widener!.reset();
    doc.searchItem(i, _matcher!, _widener!);
    return math.max(itemCost, doc.estimateHeight(i, 80) * 80);
  }

  // the item's text, matched with the regular expression a line at a time
  int _scanItemRegex(int i, MatchBuffer into) {
    final doc = _host!.document;
    final item = doc.buildItem(i, const DocBuildContext(width: 80));
    var cost = itemCost;
    if (item is TextDocItem) {
      final w = _widener!
        ..target = into
        ..reset();
      for (final pane in item.panes) {
        var text = pane.rawText;
        if (text.length > inlineLineLimit) {
          text = text.substring(0, inlineLineLimit);
        }
        cost += text.length;
        for (final m in _regex!.allMatches(text)) {
          if (m.end > m.start) {
            w.add(i, pane.id, m.start, m.end - m.start);
          }
        }
      }
    }
    return cost;
  }

  void _afterStep(int before) {
    _ensureCurrent();
    if (matchCount != before) {
      _touch();
    }
    if (_segments.isEmpty && _inflight == null && _meta.isEmpty) {
      _scanning = false;
    }
    _changed();
  }

  // ------------------------------------------------- worker scanning --

  int _stepWorker(int units) {
    final before = matchCount;
    var spent = 0;
    final doc = _host!.document;
    while (spent < units && _ready == null && _segments.isNotEmpty) {
      final s = _segments.first;
      if (s.from >= s.to) {
        _segments.removeAt(0);
        continue;
      }
      if (_meta.isNotEmpty && _textHead != s.head) {
        _completeChunk();
        continue;
      }
      final i = s.from++;
      _textHead = s.head;
      spent += itemCost;
      final item = doc.buildItem(i, const DocBuildContext(width: 80));
      if (item is TextDocItem) {
        for (final pane in item.panes) {
          final text = pane.rawText;
          if (text.isEmpty) {
            continue;
          }
          _meta
            ..add(i)
            ..add(pane.id)
            ..add(_textUnits)
            ..add(text.length);
          _texts.add(text);
          _textUnits += text.length;
          spent += text.length;
        }
      }
      if (_meta.length ~/ 4 >= chunkItems || _textUnits >= chunkUnits) {
        _completeChunk();
      }
    }
    if (_ready == null && _segments.isEmpty && _meta.isNotEmpty) {
      _completeChunk();
    }
    _afterStep(before);
    return spent;
  }

  void _completeChunk() {
    final meta = Int32List.fromList(_meta);
    final text = Uint16List(_textUnits);
    var at = 0;
    for (final s in _texts) {
      for (var k = 0; k < s.length; k++) {
        text[at++] = s.codeUnitAt(k);
      }
    }
    final chunk = _Chunk(_chunkSeq++, _run, _textHead, meta, text);
    _meta.clear();
    _texts.clear();
    _textUnits = 0;
    if (_inflight == null) {
      _send(chunk);
    } else {
      _ready = chunk;
    }
  }

  void _send(_Chunk chunk) {
    final host = _host!;
    var worker = _worker;
    if (worker == null) {
      worker = _worker = RegexWorker.spawn(_onReply);
      _workerPattern = null;
    }
    if (_workerPattern != _query.pattern) {
      worker.setPattern(_query.pattern);
      _workerPattern = _query.pattern;
    }
    _inflight = chunk;
    worker.send(chunk.id, chunk.meta, chunk.text);
    _timer = host.clock!.timer(regexTimeout, _onTimeout);
  }

  void _onTimeout() {
    _timer = null;
    if (_disposed || _inflight == null) {
      return;
    }
    _stop();
    _problem = SearchProblem.tooSlow;
    _scanning = false;
    _touch();
    _changed();
  }

  void _onReply(int id, Uint32List? matches, String? error) {
    final chunk = _inflight;
    if (_disposed || chunk == null || chunk.id != id || chunk.run != _run) {
      return;
    }
    _timer?.cancel();
    _timer = null;
    _inflight = null;
    final before = matchCount;
    if (error != null || matches == null) {
      _stop();
      _problem = SearchProblem.invalidPattern;
      _scanning = false;
      _changed();
      return;
    }
    final w = _widener!
      ..target = chunk.head ? _b : _a
      ..reset();
    for (var k = 0; k + 3 < matches.length; k += 4) {
      w.add(matches[k], matches[k + 1], matches[k + 2], matches[k + 3]);
    }
    final ready = _ready;
    _ready = null;
    if (ready != null) {
      _send(ready);
    }
    final host = _host;
    if (host != null &&
        (_segments.isNotEmpty || _meta.isNotEmpty) &&
        (_handle == null || !_handle!.isActive) &&
        host.scheduler != null) {
      _schedule(host.scheduler!);
    }
    _afterStep(before);
  }

  // ------------------------------------------------------------ paint --

  void _touch() => _cache.clear();

  var _notifying = false;

  void _changed() {
    if (_disposed || _notifying) {
      return;
    }
    _notifying = true;
    try {
      notifyListeners();
    } finally {
      _notifying = false;
    }
  }

  @override
  List<TextStyleOverlay> overlaysFor(
    int index,
    TextDocItem item,
    DocPane pane,
  ) {
    if (_query.isEmpty || matchCount == 0) {
      return const [];
    }
    final key = (index, pane.id);
    final cached = _cache[key];
    if (cached != null) {
      return cached;
    }
    if (_cache.length > 1024) {
      _cache.clear();
    }
    List<TextStyleOverlay>? out;
    for (final b in [_b, _a]) {
      for (var i = _lowerBound(b, index); i < b.length; i++) {
        if (b.itemAt(i) != index) {
          break;
        }
        if (b.paneAt(i) != pane.id) {
          continue;
        }
        final s = b.startAt(i);
        (out ??= []).add(
          TextStyleOverlay(
            s,
            s + b.lengthAt(i),
            matchPen,
            priority: OverlayLayer.searchMatches,
          ),
        );
      }
    }
    if (out != null && _curI >= 0) {
      final b = _curHead ? _b : _a;
      if (_curI < b.length &&
          b.itemAt(_curI) == index &&
          b.paneAt(_curI) == pane.id) {
        final s = b.startAt(_curI);
        out.add(
          TextStyleOverlay(
            s,
            s + b.lengthAt(_curI),
            currentPen,
            priority: OverlayLayer.currentMatch,
          ),
        );
      }
    }
    return _cache[key] = out ?? const [];
  }

  static int _lowerBound(MatchBuffer b, int item) {
    var lo = 0;
    var hi = b.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (b.itemAt(mid) < item) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Whether a regular expression nests a repetition in a repetition, as
  /// `(a+)+` or `(a*)*`, the shape of the ones that take time exponential
  /// in the text. Not a proof of anything: the web's only defense.
  static bool _isUnsafe(String pattern) {
    // for each open group: whether a repetition has been seen in it
    final groups = <bool>[];
    var i = 0;
    while (i < pattern.length) {
      final c = pattern[i];
      if (c == r'\') {
        i += 2;
        continue;
      }
      if (c == '[') {
        i++;
        while (i < pattern.length && pattern[i] != ']') {
          i += pattern[i] == r'\' ? 2 : 1;
        }
        i++;
        continue;
      }
      if (c == '(') {
        groups.add(false);
      } else if (c == ')') {
        final inner = groups.isNotEmpty && groups.removeLast();
        final next = i + 1 < pattern.length ? pattern[i + 1] : '';
        final repeats =
            next == '+' ||
            next == '*' ||
            (next == '{' && _openBrace(pattern, i + 1));
        if (inner && repeats) {
          return true;
        }
        if (repeats && groups.isNotEmpty) {
          groups[groups.length - 1] = true;
        }
      } else if (c == '+' || c == '*' || (c == '{' && _openBrace(pattern, i))) {
        if (groups.isNotEmpty) {
          groups[groups.length - 1] = true;
        }
      }
      i++;
    }
    return false;
  }

  // `{n,}` or `{n,m}` with m large: a repetition that can repeat much
  static bool _openBrace(String p, int at) {
    final end = p.indexOf('}', at);
    return end > at &&
        RegExp(r'^\{\d+,\d*\}$').hasMatch(p.substring(at, end + 1));
  }
}

final class _PlainJob implements FrameJob {
  _PlainJob(this._s);

  final DocumentSearch _s;

  @override
  bool get isDone => _s._segments.isEmpty;

  @override
  int step(int units) {
    final before = _s.matchCount;
    var spent = 0;
    while (spent < units && _s._segments.isNotEmpty) {
      final seg = _s._segments.first;
      if (seg.from >= seg.to) {
        _s._segments.removeAt(0);
        continue;
      }
      spent += _s._scanItem(seg.from++, seg.head ? _s._b : _s._a);
    }
    _s._afterStep(before);
    return spent;
  }
}

final class _InlineJob implements FrameJob {
  _InlineJob(this._s);

  final DocumentSearch _s;

  @override
  bool get isDone => _s._segments.isEmpty;

  // one item to a step: what costs the app's isolate is bounded by the
  // line's limit, and the rest of the frame is left to the others
  @override
  int step(int units) {
    final before = _s.matchCount;
    while (_s._segments.isNotEmpty &&
        _s._segments.first.from >= _s._segments.first.to) {
      _s._segments.removeAt(0);
    }
    if (_s._segments.isNotEmpty) {
      final seg = _s._segments.first;
      _s._scanItemRegex(seg.from++, seg.head ? _s._b : _s._a);
    }
    _s._afterStep(before);
    return units;
  }
}

final class _WorkerJob implements FrameJob {
  _WorkerJob(this._s);

  final DocumentSearch _s;

  // done while it waits for the worker: the answer schedules it again
  @override
  bool get isDone => _s._ready != null || _s._segments.isEmpty;

  @override
  int step(int units) => _s._stepWorker(units);
}

/// A [MatchSink] that moves what it is given to whole grapheme clusters,
/// drops what that makes overlap the match before, and writes to [target].
final class _Widener implements MatchSink {
  _Widener(this._doc);

  final RichDocument _doc;
  late MatchBuffer target;
  var _item = -1;
  var _pane = -1;
  var _text = '';
  var _lastEnd = 0;

  void reset() {
    _item = -1;
    _pane = -1;
  }

  @override
  void add(int itemIndex, int paneId, int utf16Start, int utf16Length) {
    if (itemIndex != _item || paneId != _pane) {
      _item = itemIndex;
      _pane = paneId;
      _lastEnd = 0;
      final out = StringBuffer();
      _doc.writePlainText(itemIndex, 0, 1 << 30, out, paneId: paneId);
      _text = out.toString();
    }
    var s = utf16Start;
    var e = utf16Start + utf16Length;
    if (e > _text.length) {
      e = _text.length;
    }
    if (s >= e) {
      return;
    }
    final s2 = DocPosition.snapToCluster(_text, s);
    var e2 = e;
    final start = DocPosition.snapToCluster(_text, e);
    if (start != e) {
      e2 = e;
      for (final (from, to) in graphemeBoundaries(_text)) {
        if (from == start) {
          e2 = to;
          break;
        }
      }
    }
    s = s2;
    e = e2;
    if (s < _lastEnd) {
      return;
    }
    target.add(itemIndex, paneId, s, e - s);
    _lastEnd = e;
  }
}
