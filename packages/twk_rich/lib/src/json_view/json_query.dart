/// What a `JsonView` asks of the tape of its document, as stages of a
/// [JsonQueryRun] that go on a slice a frame on a `FrameWorkScheduler`: a
/// text found in keys and values on the raw bytes, the keys a fuzzy filter
/// keeps, the nodes a JSONPath selects (its regular expressions run in a
/// worker that is killed when it does not end), and the rows a filter
/// leaves.
///
/// A stage spends units as the scheduler counts them (a byte of text is
/// one), at least a few for a node, so that what a step costs is the units
/// it was given and what one node costs: the tests read it off the counts.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:twk/twk.dart'
    show FrameJob, FrameWorkScheduler, WorkHandle, fuzzyMatch;
import 'package:twk_core/twk_core.dart' show Clock;

import '../document/search.dart';
import '../viewport/document_search.dart' show SearchProblem;
import '../viewport/regex_worker.dart';
import 'expansion.dart';
import 'json_path.dart';
import 'tape.dart';

const _big = 9007199254740991;

/// A bitset with a bit for each node of [doc].
Uint32List jsonBits(JsonTape doc) => Uint32List((doc.nodeCount + 31) >> 5);

/// Whether bit [i] of [bits] is set.
bool jsonBitHas(Uint32List bits, int i) => (bits[i >> 5] >> (i & 31)) & 1 == 1;

/// Sets bit [i] of [bits].
void jsonBitAdd(Uint32List bits, int i) => bits[i >> 5] |= 1 << (i & 31);

/// A step of a stage costs at least this for a node it visits.
const jsonNodeCost = 4;

/// One piece of a query, run in slices.
abstract class JsonStage {
  /// Whether all its work is done.
  bool get isDone;

  /// Whether it waits for something else than a slice (a worker's answer),
  /// and the run is to be woken when that comes.
  bool get isWaiting => false;

  /// Why it failed, if it did: the run ends.
  SearchProblem? get failure => null;

  /// Works for about [units] units, returns what it spent.
  int step(int units);

  /// Lets go of what it holds (a worker).
  void dispose() {}
}

// ------------------------------------------------------------- text --

final class _Found implements MatchSink {
  var found = false;

  @override
  void add(int itemIndex, int paneId, int utf16Start, int utf16Length) =>
      found = true;
}

/// A scan of the keys and the scalar values for a text, [DocSearchQuery]'s
/// way: compared on the bytes of the source where it can be (the text is
/// ASCII, or the case counts, and the node has no escapes), else on the
/// text decoded, which is done only for that node.
final class JsonTextScan extends JsonStage {
  /// A scan of [doc] for [query] in the keys when [keys], in the values
  /// when [values]; [hit] gets the value node of each entry or value that
  /// has it.
  JsonTextScan(
    this.doc,
    DocSearchQuery query, {
    required this.keys,
    required this.values,
    required this.hit,
  }) : _matcher = DocSearchMatcher(query) {
    final p = query.pattern;
    var ascii = true;
    for (var i = 0; i < p.length; i++) {
      if (p.codeUnitAt(i) >= 0x80) {
        ascii = false;
        break;
      }
    }
    _fast = doc.source != null && (_matcher.caseSensitive || ascii);
    if (_fast) {
      final raw = utf8.encode(p);
      _needle = Uint8List.fromList([
        for (final b in raw) _fold(b, _matcher.caseSensitive),
      ]);
    }
  }

  /// The document.
  final JsonTape doc;

  /// Whether the keys are looked in.
  final bool keys;

  /// Whether the values are.
  final bool values;

  /// Gets the node of a value whose entry matches.
  final void Function(int node) hit;
  final DocSearchMatcher _matcher;
  var _fast = false;
  var _needle = Uint8List(0);
  final _found = _Found();
  var _n = 0;

  /// How many nodes it has been through.
  int get visited => _n;

  /// How many texts it decoded to compare them (the rest were compared on
  /// the bytes).
  var decoded = 0;

  @override
  bool get isDone => _n >= doc.nodeCount;

  static int _fold(int b, bool exact) =>
      !exact && b >= 0x41 && b <= 0x5A ? b + 0x20 : b;

  @override
  int step(int units) {
    var spent = 0;
    final count = doc.nodeCount;
    if (_matcher.query.isEmpty) {
      _n = count;
      return 1;
    }
    while (spent < units && _n < count) {
      final n = _n++;
      if (doc.isKey(n)) {
        if (keys) {
          spent += _test(n, key: true);
        } else {
          spent += jsonNodeCost;
        }
      } else if (!doc.isContainer(n) && values) {
        spent += _test(n, key: false);
      } else {
        spent += jsonNodeCost;
      }
    }
    return spent;
  }

  // tests the text of the node [n]; returns its cost
  int _test(int n, {required bool key}) {
    final kind = doc.kind(n);
    final value = key ? n + 1 : n;
    if (_fast &&
        (key || kind == JsonKind.string || kind == JsonKind.number) &&
        !doc.hasEscapes(n)) {
      final b = doc.source!;
      final s = doc.textStart(n);
      final len = doc.textLength(n);
      if (_inBytes(b, s, len)) {
        hit(value);
      }
      return jsonNodeCost + len;
    }
    decoded++;
    final text = key
        ? doc.keyText(value)!
        : kind == JsonKind.string
        ? doc.stringText(n, null).$1
        : doc.scalarText(n);
    _found.found = false;
    _matcher.scan(text, 0, 0, _found);
    if (_found.found) {
      hit(value);
    }
    return jsonNodeCost + text.length * 2;
  }

  bool _inBytes(Uint8List b, int s, int len) {
    final m = _needle.length;
    final last = s + len - m;
    final first = _needle[0];
    final exact = _matcher.caseSensitive;
    for (var i = s; i <= last; i++) {
      final c = _fold(b[i], exact);
      if (c != first) {
        continue;
      }
      var k = 1;
      while (k < m && _fold(b[i + k], exact) == _needle[k]) {
        k++;
      }
      if (k == m) {
        return true;
      }
    }
    return false;
  }
}

// ------------------------------------------------------------ filter --

/// A scan of the keys for the fuzzy match of a query ([fuzzyMatch]): the
/// keys that are ASCII, with no escapes, are rejected on the bytes by the
/// characters of the query being in them in order; only a key that may
/// match is decoded and scored.
final class JsonKeyScan extends JsonStage {
  /// A scan of [doc]'s keys for [query]; [hit] gets the value node of each
  /// entry whose key matches, and its score.
  JsonKeyScan(this.doc, this.query, this.hit) {
    _ascii = true;
    final low = <int>[];
    for (var i = 0; i < query.length; i++) {
      final c = query.codeUnitAt(i);
      if (c >= 0x80) {
        _ascii = false;
        break;
      }
      low.add(c >= 0x41 && c <= 0x5A ? c + 0x20 : c);
    }
    _low = Uint8List.fromList(_ascii ? low : const []);
  }

  /// The document.
  final JsonTape doc;

  /// The text of the filter.
  final String query;

  /// Gets a value node and the score of its key.
  final void Function(int value, int score) hit;
  var _ascii = false;
  var _low = Uint8List(0);
  var _n = 0;

  /// How many keys it decoded to score them: the others were rejected on
  /// the bytes.
  var decoded = 0;

  @override
  bool get isDone => _n >= doc.nodeCount;

  @override
  int step(int units) {
    var spent = 0;
    final count = doc.nodeCount;
    while (spent < units && _n < count) {
      final n = _n++;
      spent += jsonNodeCost;
      if (!doc.isKey(n)) {
        continue;
      }
      final b = doc.source;
      if (_ascii && b != null && !doc.hasEscapes(n)) {
        final s = doc.textStart(n);
        final len = doc.textLength(n);
        spent += len;
        var qi = 0;
        var plain = true;
        for (var k = s; k < s + len; k++) {
          final c = b[k];
          if (c >= 0x80) {
            plain = false;
            break;
          }
          if (qi < _low.length &&
              (c >= 0x41 && c <= 0x5A ? c + 0x20 : c) == _low[qi]) {
            qi++;
          }
        }
        if (plain && qi < _low.length) {
          continue;
        }
      }
      decoded++;
      final text = doc.keyText(n + 1)!;
      // a fuzzy match is some 1 us for a short key
      spent += 256 + 16 * text.length;
      final match = fuzzyMatch(query, text);
      if (match != null) {
        hit(n + 1, match.score);
      }
    }
    return spent;
  }
}

/// What a filter of the keys collects: the values that match, those and
/// the ones above them, and those above only; the best match.
final class JsonFilterCollector {
  /// A collector for the nodes of [doc].
  JsonFilterCollector(JsonTape doc)
    : _doc = doc,
      matched = jsonBits(doc),
      keep = jsonBits(doc),
      above = jsonBits(doc);

  final JsonTape _doc;

  /// The value nodes that match.
  final Uint32List matched;

  /// Those, and the nodes above them.
  final Uint32List keep;

  /// The nodes above those that match.
  final Uint32List above;

  /// The best value node, -1 for none.
  var best = -1;

  /// Its score.
  var bestScore = -1;

  /// Whether anything matched.
  var any = false;

  /// Takes the value [node], whose key scored [score].
  void add(int node, int score) {
    any = true;
    jsonBitAdd(matched, node);
    if (score > bestScore) {
      bestScore = score;
      best = node;
    }
    for (var n = node; n >= 0 && !jsonBitHas(keep, n); n = _doc.parent(n)) {
      jsonBitAdd(keep, n);
    }
    for (
      var n = _doc.parent(node);
      n >= 0 && !jsonBitHas(above, n);
      n = _doc.parent(n)
    ) {
      jsonBitAdd(above, n);
    }
  }
}

/// The rows of a tape with some containers expanded that a filter keeps:
/// made a slice at a time, the stack of the walk kept in the object.
final class JsonRowsBuilder extends JsonStage {
  /// A builder of the rows of [doc] under [exp], keeping what [keep] has
  /// and, below a node of [matched], everything.
  JsonRowsBuilder(this.doc, this.exp, this.matched, this.keep) {
    _enter(0, false);
  }

  /// The document.
  final JsonTape doc;

  /// What is expanded.
  final ExpansionIndex exp;

  /// The values that match.
  final Uint32List matched;

  /// What is kept.
  final Uint32List keep;

  var _out = Int32List(64);
  var _length = 0;
  final _nextChild = Int32List(jsonMaxDepth + 2);
  final _left = Int32List(jsonMaxDepth + 2);
  final _node = Int32List(jsonMaxDepth + 2);
  final _below = Uint8List(jsonMaxDepth + 2);
  var _sp = 0;

  /// The keys of the rows, once it is done.
  Int32List get rows => Int32List.sublistView(_out, 0, _length);

  void _emit(int key) {
    if (_length == _out.length) {
      _out = Int32List(_length * 2)..setRange(0, _length, _out);
    }
    _out[_length++] = key;
  }

  void _enter(int n, bool isBelow) {
    _emit(n);
    if (exp.isExpanded(n)) {
      _node[_sp] = n;
      _nextChild[_sp] = doc.firstChild(n);
      _left[_sp] = doc.childCount(n);
      _below[_sp] = isBelow || jsonBitHas(matched, n) ? 1 : 0;
      _sp++;
    }
  }

  @override
  bool get isDone => _sp == 0;

  @override
  int step(int units) {
    var spent = 0;
    while (spent < units && _sp > 0) {
      spent += jsonNodeCost;
      final top = _sp - 1;
      if (_left[top] == 0) {
        _emit(~_node[top]);
        _sp--;
        continue;
      }
      final c = _nextChild[top];
      _nextChild[top] = doc.nextSibling(c);
      _left[top]--;
      if (_below[top] == 1 || jsonBitHas(keep, c)) {
        _enter(c, _below[top] == 1);
      }
    }
    return spent;
  }
}

/// A stage of one call: [run] once.
final class JsonCallStage extends JsonStage {
  /// A stage that calls [run].
  JsonCallStage(this.run);

  /// What it does.
  final void Function() run;
  var _done = false;

  @override
  bool get isDone => _done;

  @override
  int step(int units) {
    if (!_done) {
      _done = true;
      run();
    }
    return jsonNodeCost;
  }
}

// -------------------------------------------------------------- path --

/// The units an operation of a [JsonPathRun] (a node visited, a key
/// compared, a filter tested) is counted as: measured on s1 at some 60 to
/// 300 ns, where a unit is some 2 ns.
const jsonPathOpCost = 48;

/// A scan that runs a [JsonPath]: [hit] gets each node it selects.
final class JsonPathScan extends JsonStage {
  /// A scan of [doc] by [path], its regular expressions answered by
  /// [oracle].
  JsonPathScan(JsonPath path, JsonTape doc, this.hit, {JsonRegexOracle? oracle})
    : run = JsonPathRun(path, doc, oracle: oracle);

  /// The run, whose [JsonPathRun.ops] count what was spent.
  final JsonPathRun run;

  /// Gets a node found.
  final void Function(int node) hit;

  @override
  bool get isDone => run.isDone;

  @override
  int step(int units) {
    final before = run.ops;
    run.step(units ~/ jsonPathOpCost + 1, hit);
    return (run.ops - before) * jsonPathOpCost + 1;
  }
}

/// The answers of regular-expression passes, by regular expression and
/// node: an oracle for [JsonPathScan].
final class JsonRegexBits implements JsonRegexOracle {
  /// Answers for [count] expressions over [doc].
  JsonRegexBits(JsonTape doc, int count)
    : bits = [for (var i = 0; i < count; i++) jsonBits(doc)];

  /// The nodes that match, for each expression.
  final List<Uint32List> bits;

  @override
  bool matches(int regex, int node) => jsonBitHas(bits[regex], node);
}

final class _Chunk {
  _Chunk(this.id, this.meta, this.text);
  final int id;
  final Int32List meta;
  final Uint16List text;
}

/// The strings of the document that match a regular expression, found by
/// the search's guarded worker: the texts go to it in chunks, it is ended
/// when one takes longer than [timeout] on [clock], and where there are no
/// isolates (or no [clock] to time it) the strings are matched here, cut
/// at [inlineLimit] code units, a pattern that nests a repetition in a
/// repetition being refused.
final class JsonRegexPass extends JsonStage {
  /// A pass for [spec] over the strings of [doc], setting the bits of
  /// [bits] by node. [wake] is called when an answer of the worker makes
  /// more work, or ends the pass.
  JsonRegexPass({
    required this.doc,
    required this.spec,
    required this.bits,
    required this.clock,
    required this.timeout,
    required this.useWorker,
    required this.wake,
  }) {
    final p = spec.dartPattern;
    if (!useWorker && jsonRegexIsUnsafe(spec.pattern)) {
      _failure = SearchProblem.unsafePattern;
      return;
    }
    try {
      _regex = RegExp(p, multiLine: true);
    } on FormatException {
      _failure = SearchProblem.invalidPattern;
    }
  }

  /// The longest text matched in this isolate, in code units.
  static const inlineLimit = 2048;

  /// The strings in a chunk sent to the worker.
  static const chunkItems = 256;

  /// The code units in a chunk.
  static const int chunkUnits = 64 * 1024;

  /// The document.
  final JsonTape doc;

  /// The expression.
  final JsonRegexSpec spec;

  /// Where the nodes that match are set.
  final Uint32List bits;

  /// The clock the timeout runs on; null with [useWorker] false.
  final Clock? clock;

  /// How long a chunk may take.
  final Duration timeout;

  /// Whether the worker is used.
  final bool useWorker;

  /// Called when the run is to go on.
  final void Function() wake;

  late RegExp _regex;
  SearchProblem? _failure;
  var _n = 0;
  RegexWorker? _worker;
  var _seq = 0;
  _Chunk? _inflight;
  _Chunk? _ready;
  Timer? _timer;
  final _meta = <int>[];
  final _texts = <String>[];
  var _units = 0;
  var _disposed = false;

  @override
  SearchProblem? get failure => _failure;

  @override
  bool get isDone =>
      _failure != null ||
      (_n >= doc.nodeCount &&
          _meta.isEmpty &&
          _inflight == null &&
          _ready == null);

  @override
  bool get isWaiting =>
      !isDone &&
      useWorker &&
      (_ready != null || (_n >= doc.nodeCount && _inflight != null));

  @override
  int step(int units) {
    if (_failure != null) {
      return 1;
    }
    var spent = 0;
    final count = doc.nodeCount;
    while (spent < units && _ready == null && _n < count) {
      final n = _n++;
      spent += jsonNodeCost;
      if (doc.kind(n) != JsonKind.string || doc.isKey(n)) {
        continue;
      }
      if (!useWorker) {
        var text = doc.stringText(n, inlineLimit).$1;
        if (text.length > inlineLimit) {
          text = text.substring(0, inlineLimit);
        }
        spent += text.length;
        if (_regex.hasMatch(text)) {
          jsonBitAdd(bits, n);
        }
        continue;
      }
      final text = doc.stringText(n, null).$1;
      _meta
        ..add(n)
        ..add(0)
        ..add(_units)
        ..add(text.length);
      _texts.add(text);
      _units += text.length;
      spent += text.length;
      if (_meta.length ~/ 4 >= chunkItems || _units >= chunkUnits) {
        _complete();
      }
    }
    if (useWorker && _ready == null && _n >= count && _meta.isNotEmpty) {
      _complete();
    }
    return spent;
  }

  void _complete() {
    final meta = Int32List.fromList(_meta);
    final text = Uint16List(_units);
    var at = 0;
    for (final s in _texts) {
      for (var k = 0; k < s.length; k++) {
        text[at++] = s.codeUnitAt(k);
      }
    }
    final chunk = _Chunk(_seq++, meta, text);
    _meta.clear();
    _texts.clear();
    _units = 0;
    if (_inflight == null) {
      _send(chunk);
    } else {
      _ready = chunk;
    }
  }

  void _send(_Chunk chunk) {
    final worker = _worker ??= RegexWorker.spawn(_onReply)
      ..setPattern(spec.dartPattern);
    _inflight = chunk;
    worker.send(chunk.id, chunk.meta, chunk.text);
    _timer = clock!.timer(timeout, _onTimeout);
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _onTimeout() {
    _timer = null;
    if (_disposed || _inflight == null) {
      return;
    }
    _fail(SearchProblem.tooSlow);
  }

  void _fail(SearchProblem why) {
    _failure = why;
    dispose();
    wake();
  }

  void _onReply(int id, Uint32List? matches, String? error) {
    final chunk = _inflight;
    if (_disposed || chunk == null || chunk.id != id) {
      return;
    }
    _cancelTimer();
    _inflight = null;
    if (error != null || matches == null) {
      _fail(SearchProblem.invalidPattern);
      return;
    }
    for (var k = 0; k + 3 < matches.length; k += 4) {
      jsonBitAdd(bits, matches[k]);
    }
    final ready = _ready;
    _ready = null;
    if (ready != null) {
      _send(ready);
    }
    wake();
  }

  /// The worker, while there is one: for tests, to see it end.
  RegexWorker? get worker => _worker;

  @override
  void dispose() {
    _disposed = true;
    _cancelTimer();
    _worker?.kill();
    _worker = null;
    _inflight = null;
    _ready = null;
  }
}

/// Whether a regular expression nests a repetition in a repetition, as
/// `(a+)+` or `(a*)*`: the shape of the ones that take time exponential in
/// the text, refused where no worker can be ended. The same test the
/// search of the viewport makes.
bool jsonRegexIsUnsafe(String pattern) {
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

bool _openBrace(String p, int at) {
  final end = p.indexOf('}', at);
  return end > at &&
      RegExp(r'^\{\d+,\d*\}$').hasMatch(p.substring(at, end + 1));
}

// --------------------------------------------------------------- run --

/// Stages run one after the other, a slice a frame: the first slice at
/// once (so that what is small is answered in the call that asks), the
/// rest on [scheduler]; with none, all of it at once.
final class JsonQueryRun {
  /// A run of [stages]; [done] is called once, when the last is, or when
  /// one fails.
  JsonQueryRun({
    required this.stages,
    required this.scheduler,
    required this.done,
  }) {
    _job = _Job(this);
  }

  /// The stages, in order.
  final List<JsonStage> stages;

  /// Where the slices go; null for none.
  final FrameWorkScheduler? scheduler;

  /// Called when the run ends, with the problem, if there was one.
  final void Function(JsonQueryRun run) done;

  late final _Job _job;
  WorkHandle? _handle;
  var _at = 0;
  var _finished = false;
  var _cancelled = false;

  /// What went wrong, if anything.
  SearchProblem? problem;

  /// How many slices the stages were stepped in.
  var steps = 0;

  /// The most units one step spent.
  var mostSpent = 0;

  /// Whether the run has ended (done, failed or cancelled).
  bool get isFinished => _finished;

  /// Whether stages are still to run.
  bool get isRunning => !_finished;

  /// Starts it: the first slice here, the rest scheduled.
  void start() {
    _advance(scheduler?.unitsPerFrame ?? _big);
    _reschedule();
  }

  /// Ends it without calling [done]; stages let go of what they hold.
  void cancel() {
    if (_finished) {
      return;
    }
    _cancelled = true;
    _finish();
  }

  /// Fails the run with [why].
  void fail(SearchProblem why) {
    problem ??= why;
    _finish();
  }

  /// Goes on after a stage waited.
  void wake() {
    if (_finished) {
      return;
    }
    if (_checkFailure()) {
      return;
    }
    _reschedule();
  }

  bool _checkFailure() {
    if (_at < stages.length) {
      final why = stages[_at].failure;
      if (why != null) {
        fail(why);
        return true;
      }
    }
    return false;
  }

  void _reschedule() {
    if (_finished || (_handle?.isActive ?? false)) {
      return;
    }
    if (_stalled) {
      return;
    }
    final s = scheduler;
    if (s == null) {
      _advance(_big);
      return;
    }
    _handle = s.schedule(_job, priority: 10);
  }

  bool get _stalled => _at < stages.length && stages[_at].isWaiting;

  int _advance(int units) {
    var spent = 0;
    while (!_finished && spent < units && !_stalled) {
      if (_at >= stages.length) {
        _finish();
        break;
      }
      final stage = stages[_at];
      final used = stage.step(units - spent);
      steps++;
      if (used > mostSpent) {
        mostSpent = used;
      }
      spent += used < 1 ? 1 : used;
      if (_finished || _checkFailure()) {
        break;
      }
      if (stage.isDone) {
        stage.dispose();
        _at++;
      }
    }
    if (!_finished && _at >= stages.length) {
      _finish();
    }
    return spent;
  }

  void _finish() {
    if (_finished) {
      return;
    }
    _finished = true;
    _handle?.cancel();
    _handle = null;
    for (final s in stages) {
      s.dispose();
    }
    if (!_cancelled) {
      done(this);
    }
  }
}

final class _Job implements FrameJob {
  _Job(this._run);

  final JsonQueryRun _run;

  @override
  bool get isDone => _run._finished || _run._stalled;

  @override
  int step(int units) => _run._advance(units);
}

/// A stage made when it is reached, from what the stages before it left.
final class JsonDeferredStage extends JsonStage {
  /// A stage that [make] makes at its first step.
  JsonDeferredStage(this.make);

  /// Makes the stage.
  final JsonStage Function() make;
  JsonStage? _inner;

  @override
  bool get isDone => _inner?.isDone ?? false;

  @override
  int step(int units) => (_inner ??= make()).step(units);

  @override
  void dispose() => _inner?.dispose();
}
