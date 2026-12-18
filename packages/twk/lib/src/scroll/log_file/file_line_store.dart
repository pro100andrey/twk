/// The lines of a file, read by windows: [FileLineStore].
library;

import 'dart:async';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:twk_core/twk_core.dart' show stringWidth;

import '../../../log.dart' show LogLevel;
import '../../ansi/stream.dart' show AnsiStream;
import '../../style/style.dart' show Span, Style;
import '../../text/smartcase.dart' show Smartcase;
import '../line_store.dart';
import '../log_file_source.dart';
import '../log_view.dart' show LogLine;
import 'byte_query.dart';
import 'line_index.dart';
import 'line_list.dart';

/// A [LineStore] over a [LogFileSource]: the lines are the file's, numbered
/// from 0 as they stand in it, none dropped, every one shown.
///
/// A scan in the background counts the lines, a slice of the file at a turn
/// of the event loop ([scanSlice] bytes at most; one of 4 MiB stalled the
/// isolate 50 to 72 ms, one of 256 KiB takes about 3 ms), the first at
/// once; [length] grows as it goes, and [changed] tells it. A line is read
/// when it is asked for: its block of [LineIndex.stride] lines is decoded
/// from the file at the offset the index has for it, as [AnsiStream] reads
/// output, from the style the file's colors have left on there, and kept
/// among the last [cacheBlocks] decoded; a source that cannot answer at
/// once gives blank lines meanwhile, and [changed] tells when they are
/// filled.
///
/// A line feed ends a line; a vertical tab or form feed is a space. A block
/// reads at most [maxBlockBytes] bytes: the lines past them are blank, so
/// a file of lines of gigabytes does not fill the memory.
final class FileLineStore implements LineStore {
  /// Scans [_source], which the store closes with [dispose], reading its
  /// lines with tabs to the next multiple of [tabWidth] columns, at
  /// [level], or at what [levelOf] gives from the spans of each.
  FileLineStore(
    this._source, {
    this.tabWidth = 8,
    this.level = LogLevel.info,
    this.levelOf,
    this.scanSlice = defaultScanSlice,
    this.cacheBlocks = 64,
    this.maxBlockBytes = 8 << 20,
  }) : _buffer = Uint8List(scanSlice) {
    _size = _source.length;
    _changes = _source.changes.listen(_onChange);
    _step();
  }

  /// The bytes a scan reads at a turn.
  static const int defaultScanSlice = 256 * 1024;

  final LogFileSource _source;

  /// Columns between tab stops.
  final int tabWidth;

  /// The level of a line [levelOf] gives none.
  final LogLevel level;

  /// A line's level from its spans; null for [level] for all.
  final LogLevel Function(List<Span> spans)? levelOf;

  /// The most bytes a scan reads at a turn.
  final int scanSlice;

  /// The most decoded blocks kept.
  final int cacheBlocks;

  /// The most bytes a block is read from.
  final int maxBlockBytes;

  /// Told when [length] grew, or (with `filled`) when lines that were blank
  /// are read.
  ///
  /// `reset` when the file started over: the lines are those of another
  /// file, counted again from its first.
  void Function({required bool filled, bool reset})? changed;

  /// The bytes a search reads before it first gives control back (the rest
  /// of it goes on at [scanSlice] a turn of the event loop).
  @visibleForTesting
  static int searchSlice = 2 << 20;

  final _index = LineIndex();
  // replaced when the file starts over, as a fetch of the old one may still
  // fill it
  Uint8List _buffer;
  var _size = 0;
  var _complete = false;
  var _disposed = false;
  // whether the first scan reached the end: only that one is shown as a
  // progress, the catching up with a file that grows is not
  var _first = true;
  // bumped when the file starts over: reads begun before it are dropped
  var _generation = 0;
  var _resetTold = false;
  // told nobody while a filter is set: its caller tells
  var _quiet = false;
  // the lines shown, when not all are; null for the identity
  _Filter? _filter;
  // bumped when the file grows: a chunk cut before it ends in a line that
  // may have more
  var _growths = 0;
  // whether the line with no line feed was read before a growth
  var _tailDropped = false;
  late final StreamSubscription<LogFileChange> _changes;
  Timer? _timer;
  var _widest = 0;

  // the blocks decoded, the one used last last
  final _cache = <int, _Block>{};
  // the blocks asked of the source and not yet there
  final _fetching = <int>{};

  /// Whether every byte has been counted.
  bool get complete => _complete;

  void _onChange(LogFileChange change) {
    if (_disposed) {
      return;
    }
    switch (change) {
      case LogFileChange.grown:
        // the line that had no line feed is read again when it is whole
        _cache.remove(_index.lineCount ~/ LineIndex.stride);
        // the line that had no line feed is another text now: a view draws
        // it again
        _tailDropped = _tailDropped || _index.end > _index.lineStart;
        _growths++;
        _filter?.dropTentative(_index.lineStart);
        if (_complete) {
          _complete = false;
          _step();
        }
      case LogFileChange.reset:
        _generation++;
        _timer?.cancel();
        _timer = null;
        _index.reset();
        _buffer = Uint8List(scanSlice);
        _cache.clear();
        _fetching.clear();
        _widest = 0;
        _complete = false;
        _first = true;
        _resetTold = true;
        _size = _source.length;
        _filter?.restart();
        _step();
        if (_resetTold) {
          _notify(filled: false);
        }
    }
  }

  // one turn of the scan
  void _step() {
    _timer = null;
    if (_disposed || _complete) {
      return;
    }
    _size = _source.length;
    final at = _index.end;
    if (at >= _size) {
      _complete = true;
      _first = false;
      _kickFilter();
      _notify(filled: false);
      return;
    }
    final generation = _generation;
    final want = min(scanSlice, _size - at);
    final into = Uint8List.sublistView(_buffer, 0, want);
    final n = _source.peekInto(into, at);
    if (n == null) {
      unawaited(
        _source
            .fetchInto(into, at)
            .then(
              (n) {
                if (!_disposed && generation == _generation) {
                  _counted(n, at);
                }
              },
              onError: (Object error, StackTrace stack) {
                if (!_disposed && generation == _generation) {
                  // not the end of the file: the scan stops where it is, and
                  // the error is told as an unawaited one is
                  _complete = true;
                  _first = false;
                  _notify(filled: false);
                  Zone.current.handleUncaughtError(error, stack);
                }
              },
            ),
      );
      return;
    }
    _counted(n, at);
  }

  void _counted(int n, int at) {
    if (n <= 0) {
      _complete = true;
    } else {
      _index.feed(_buffer, n, at);
    }
    if (!_complete && _index.end >= _size) {
      _size = _source.length;
      _complete = _index.end >= _size;
    }
    if (_complete) {
      _first = false;
    }
    if (!_complete) {
      // a turn of the real event loop, whatever clock the caller's zone has
      _timer = Zone.root.createTimer(Duration.zero, _step);
    }
    _kickFilter();
    _notify(filled: false);
  }

  void _notify({required bool filled}) {
    if (_quiet) {
      return;
    }
    final reread = filled || _tailDropped;
    _tailDropped = false;
    final reset = _resetTold;
    _resetTold = false;
    changed?.call(filled: reread, reset: reset);
  }

  @override
  double get scanProgress {
    var counted = 1.0;
    if (_first && _size > 0) {
      counted = min(1, _index.end / _size);
    }
    final f = _filter;
    if (f == null || !f.first || f.none || _size == 0) {
      return counted;
    }
    return min(counted, min(1, f.pos / _size));
  }

  @override
  int get length =>
      _index.lineCount + (_complete && _index.end > _index.lineStart ? 1 : 0);

  @override
  int get next => length;

  @override
  int get widest => _widest;

  @override
  int get shownLength => _filter?.matches.length ?? length;

  @override
  bool kept(int number) => number >= 0 && number < length;

  @override
  LogLine at(int index) => line(index);

  @override
  LogLine line(int number) {
    assert(kept(number), 'a line of the file');
    final block = number ~/ LineIndex.stride;
    return _blockOf(block).lines[number - block * LineIndex.stride];
  }

  @override
  int shownNumberAt(int index) => _filter?.matches[index] ?? index;

  @override
  int shownIndexOf(int number) {
    final f = _filter;
    if (f != null) {
      return f.matches.lowerBound(number);
    }
    return number < 0 ? 0 : min(number, length);
  }

  _Block _blockOf(int block) {
    final count = min(LineIndex.stride, length - block * LineIndex.stride);
    final hit = _cache.remove(block);
    if (hit != null && hit.count == count) {
      return _cache[block] = hit;
    }
    final start = _index.offsetOfBlock(block);
    final end = block + 1 < _index.blockCount
        ? _index.offsetOfBlock(block + 1)
        : (_complete ? _index.end : _index.lineStart);
    final bytes = Uint8List(min(end - start, maxBlockBytes));
    final n = _source.peekInto(bytes, start);
    if (n == null) {
      if (_fetching.add(block)) {
        // the last block of a file whose last line has no line feed ends in
        // a line that may grow while it is fetched
        final tail = _complete && end == _index.end && end > _index.lineStart;
        unawaited(
          _fill(block, count, start, bytes, _generation, tail ? _growths : -1),
        );
      }
      return _Block.blank(block * LineIndex.stride, count, level);
    }
    return _keep(block, _decode(block, bytes, n, count));
  }

  Future<void> _fill(
    int block,
    int count,
    int start,
    Uint8List bytes,
    int generation,
    int tailGrowths,
  ) async {
    try {
      final n = await _source.fetchInto(bytes, start);
      if (!_disposed && generation == _generation) {
        // a file that grew meanwhile has more of its last line than the
        // bytes read: that block is read again when asked for
        if (tailGrowths < 0 || tailGrowths == _growths) {
          _keep(block, _decode(block, bytes, n, count));
        }
        _notify(filled: true);
      }
    } on Object {
      // the lines stay blank
    } finally {
      if (generation == _generation) {
        _fetching.remove(block);
      }
    }
  }

  _Block _keep(int block, _Block decoded) {
    _cache[block] = decoded;
    if (_cache.length > cacheBlocks) {
      _cache.remove(_cache.keys.first);
    }
    return decoded;
  }

  /// The [count] lines of [block], in the first [n] bytes of [bytes].
  _Block _decode(int block, Uint8List bytes, int n, int count) {
    for (var i = 0; i < n; i++) {
      final b = bytes[i];
      if (b == 0x0B || b == 0x0C) {
        bytes[i] = 0x20;
      }
    }
    final stream =
        AnsiStream(
            tabWidth: tabWidth,
            style: _index.styleOfBlock(block),
          )
          ..addBytes(Uint8List.sublistView(bytes, 0, n))
          ..close();
    final read = stream.takeSettled();
    final first = block * LineIndex.stride;
    var widest = 0;
    final lines = List<LogLine>.generate(count, (i) {
      final spans = i < read.length ? read[i] : const <Span>[];
      final text = switch (spans) {
        [] => '',
        [final one] => one.text,
        _ => spans.map((s) => s.text).join(),
      };
      widest = max(widest, stringWidth(text));
      return LogLine(
        first + i,
        text,
        levelOf?.call(spans) ?? level,
        null,
        _plain(spans) ? null : spans,
      );
    }, growable: false);
    if (widest > _widest) {
      _widest = widest;
    }
    return _Block(count, lines);
  }

  static bool _plain(List<Span> spans) =>
      spans.isEmpty ||
      (spans.length == 1 && spans.first.style == const Style());

  // --- the lines shown ---

  /// Shows the lines [test] returns true for, those of the whole file: a
  /// scan in the background looks through the lines counted so far, a slice
  /// of the file at a turn, and again as the file grows; [shownLength] grows
  /// as it goes, and [changed] tells it. The first slice is looked through
  /// before it returns, and what [test] throws there leaves the lines shown
  /// as they were. A scan already under way is ended; what [test] throws in
  /// a later turn ends this one and is told as an error of the zone.
  ///
  /// With [query], whose search [test] is just as true of any line (no level
  /// or other test comes in), the lines are not decoded: their bytes are
  /// searched ([ByteQuery]), and only a line that has something the query
  /// does not follow is.
  void showWhere(bool Function(LogLine line) test, {ByteQuery? query}) =>
      _begin(_Filter(test, query));

  /// Shows no line, with no scan.
  void showNone() => _begin(_Filter((_) => false, null, none: true));

  /// Shows every line, as the store does at first.
  void showAll() {
    _filter?.cancel();
    _filter = null;
  }

  void _begin(_Filter f) {
    final old = _filter;
    _filter = f;
    if (!f.none) {
      _quiet = true;
      try {
        f.idle = false;
        _filterTurn(f);
      } catch (_) {
        f.cancel();
        _filter = old;
        rethrow;
      } finally {
        _quiet = false;
      }
    }
    old?.cancel();
  }

  void _kickFilter() {
    final f = _filter;
    if (f != null && !f.none && f.idle && f.timer == null) {
      f.idle = false;
      f.timer = _later(() => _guarded(f));
    }
  }

  // a turn that the clock brought: what it throws is the zone's
  void _guarded(_Filter f) {
    try {
      _filterTurn(f);
    } on Object catch (error, stack) {
      f.idle = true;
      Zone.current.handleUncaughtError(error, stack);
    }
  }

  bool _live(_Filter f, int generation) =>
      !_disposed && generation == _generation && identical(f, _filter);

  // one turn of a filter's scan: a chunk of whole blocks of lines, read and
  // looked through
  void _filterTurn(_Filter f) {
    f.timer = null;
    if (_disposed || !identical(f, _filter) || f.cancelled) {
      return;
    }
    final c = _chunkFor(f);
    if (c == null) {
      f
        ..idle = true
        // not kept while nothing is read: the next turn makes its own
        ..buf = Uint8List(0);
      if (!_first && f.first) {
        f.first = false;
        _notify(filled: false);
      }
      return;
    }
    final len = min(c.endPos - c.startPos, maxBlockBytes);
    // the buffer is the filter's own, and what a fetch fills is passed on:
    // a fetch of a filter that was replaced fills nothing of another's
    if (f.buf.length < len) {
      f.buf = Uint8List(len);
    }
    final into = Uint8List.sublistView(f.buf, 0, len);
    final generation = _generation;
    final n = _source.peekInto(into, c.startPos);
    if (n != null) {
      _filtered(f, c, into, n);
      return;
    }
    unawaited(
      _source
          .fetchInto(into, c.startPos)
          .then(
            (n) {
              if (_live(f, generation)) {
                _guardedFiltered(f, c, into, n);
              }
            },
            onError: (Object error, StackTrace stack) {
              if (_live(f, generation)) {
                f.idle = true;
                Zone.current.handleUncaughtError(error, stack);
              }
            },
          ),
    );
  }

  void _guardedFiltered(_Filter f, _Chunk c, Uint8List bytes, int n) {
    try {
      _filtered(f, c, bytes, n);
    } on Object catch (error, stack) {
      f.idle = true;
      Zone.current.handleUncaughtError(error, stack);
    }
  }

  void _filtered(_Filter f, _Chunk c, Uint8List bytes, int n) {
    if (f.query case final q?) {
      _eachLine(bytes, n, c.endLine - c.startLine, q, (k) {
        f.matches.add(c.startLine + k);
      });
    } else {
      _decodeEach(f, c, bytes, n);
    }
    f
      ..line = c.endLine
      ..pos = c.endPos
      ..tentative = c.partial && c.endLine == c.total;
    if (f.tentative && c.growths != _growths) {
      // the file grew while the bytes were read: the last line was cut short
      f
        ..dropTentative(c.lineStart)
        ..idle = false;
    }
    _notify(filled: false);
    f.timer = _later(() => _guarded(f));
  }

  bool get _partial => _complete && _index.end > _index.lineStart;

  // the blocks of lines a turn looks through, from the next line to test
  _Chunk? _chunkFor(_Filter f) {
    final partial = _partial;
    final total = _index.lineCount + (partial ? 1 : 0);
    if (f.line >= total) {
      return null;
    }
    final limit = partial ? _index.end : _index.lineStart;
    final bs = f.line ~/ LineIndex.stride;
    final startPos = f.query != null ? f.pos : _index.offsetOfBlock(bs);
    var b = bs + 1;
    int endPos;
    int endLine;
    while (true) {
      if (b >= _index.blockCount) {
        endPos = limit;
        endLine = total;
        break;
      }
      endPos = _index.offsetOfBlock(b);
      endLine = b * LineIndex.stride;
      if (endPos - startPos >= scanSlice) {
        break;
      }
      // a chunk is what a read holds: it ends before the block that would
      // take it past [maxBlockBytes], unless it is one block (whose lines
      // past the bytes are blank, as in [line])
      final after = b + 1 < _index.blockCount
          ? _index.offsetOfBlock(b + 1)
          : limit;
      if (after - startPos > maxBlockBytes) {
        break;
      }
      b++;
    }
    return _Chunk(
      partial: partial,
      total: total,
      growths: _growths,
      lineStart: _index.lineStart,
      startPos: startPos,
      endPos: endPos,
      startLine: f.query != null ? f.line : bs * LineIndex.stride,
      endLine: endLine,
      firstBlock: bs,
    );
  }

  // the lines of the blocks in the chunk, decoded and tested
  void _decodeEach(_Filter f, _Chunk c, Uint8List bytes, int n) {
    for (
      var block = c.firstBlock;
      block * LineIndex.stride < c.endLine;
      block++
    ) {
      final first = block * LineIndex.stride;
      final from = _index.offsetOfBlock(block) - c.startPos;
      final next = first + LineIndex.stride;
      final to = next < c.endLine
          ? _index.offsetOfBlock(block + 1) - c.startPos
          : c.endPos - c.startPos;
      if (from >= n) {
        break;
      }
      final count = min(LineIndex.stride, c.endLine - first);
      final end = min(to, n);
      final decoded = _decode(
        block,
        Uint8List.sublistView(bytes, from, end),
        end - from,
        count,
      );
      for (var i = 0; i < count; i++) {
        final number = first + i;
        if (number >= f.line && f.test(decoded.lines[i])) {
          f.matches.add(number);
        }
      }
    }
  }

  /// Calls [hit] with the index of each of the first [count] lines in the
  /// first [n] bytes of [bytes] that [query] finds.
  void _eachLine(
    Uint8List bytes,
    int n,
    int count,
    ByteQuery query,
    void Function(int line) hit,
  ) {
    var s = 0;
    for (var k = 0; k < count && s < n; k++) {
      var e = s;
      while (e < n && bytes[e] != 0x0A) {
        e++;
      }
      final found = switch (query.scan(bytes, s, e)) {
        ByteVerdict.found => true,
        ByteVerdict.absent => false,
        ByteVerdict.unknown => query.search.isIn(_textOf(bytes, s, e)),
      };
      if (found) {
        hit(k);
      }
      s = e + 1;
    }
  }

  // the text of one line, as it is read when its block is
  String _textOf(Uint8List bytes, int s, int e) {
    final line = Uint8List(e - s);
    for (var i = 0; i < line.length; i++) {
      final b = bytes[s + i];
      line[i] = b == 0x0B || b == 0x0C ? 0x20 : b;
    }
    final stream = AnsiStream(tabWidth: tabWidth)
      ..addBytes(line)
      ..close();
    final read = stream.takeSettled();
    return read.isEmpty ? '' : read.first.map((s) => s.text).join();
  }

  // --- search ---

  /// Looks through the lines shown for the first that contains [query],
  /// from the one at [start] going [forward] or back, round the end: the
  /// lines shown from [start] on, those from the other end up to it, and
  /// [start] again last when [current]; with [current] the line at [start]
  /// is the last looked at, else the first.
  ///
  /// It reads the file by blocks of lines and looks through at least a few
  /// at once (up to [searchSlice] bytes), then goes on in slices of the event
  /// loop, [LineSearch.done] telling when it has ended. Its lines are read
  /// as a filter reads them: the bytes of a plain ASCII query, decoded
  /// otherwise.
  LineSearch search({
    required int start,
    required bool forward,
    required bool current,
    required Smartcase query,
  }) {
    final search = LineSearch._();
    unawaited(
      _search(search, start, forward, current, query).onError<Object>((
        error,
        stack,
      ) {
        search._end(null);
        Zone.current.handleUncaughtError(error, stack);
      }),
    );
    return search;
  }

  int _shownNumber(int index) => _filter?.matches[index] ?? index;

  Future<void> _search(
    LineSearch search,
    int start,
    bool forward,
    bool current,
    Smartcase query,
  ) async {
    final bytesQuery = ByteQuery.of(query);
    final generation = _generation;
    final n = shownLength;
    final step = forward ? 1 : -1;
    final last = current ? n : n - 1;
    var spent = 0;
    var budget = searchSlice;
    var k = current ? 1 : 0;
    bool stale() => search._cancelled || _disposed || generation != _generation;
    while (k <= last) {
      final i = ((start + step * k) % n + n) % n;
      if (i >= shownLength) {
        k++;
        continue;
      }
      final block = _shownNumber(i) ~/ LineIndex.stride;
      // the lines shown that are in the block, in the order they are looked
      // at: no further than the end
      var end = i;
      var kk = k;
      while (kk < last) {
        final next = end + step;
        if (next < 0 ||
            next >= n ||
            next >= shownLength ||
            _shownNumber(next) ~/ LineIndex.stride != block) {
          break;
        }
        end = next;
        kk++;
      }
      final span = _span(block);
      var read = _peekBlock(span);
      read ??= await _fetchBlock(span);
      if (stale()) {
        search._end(null);
        return;
      }
      spent += span.len;
      final flags = Uint8List(LineIndex.stride);
      if (bytesQuery != null) {
        _eachLine(read.bytes, read.n, span.count, bytesQuery, (j) {
          flags[j] = 1;
        });
      } else {
        final decoded = _decode(block, read.bytes, read.n, span.count);
        for (var j = 0; j < span.count; j++) {
          if (query.isIn(decoded.lines[j].text)) {
            flags[j] = 1;
          }
        }
      }
      final base = block * LineIndex.stride;
      var index = i;
      for (var t = k; t <= kk; t++, index += step) {
        final number = _shownNumber(index);
        if (flags[number - base] == 1) {
          search._end(number);
          return;
        }
      }
      k = kk + 1;
      if (k <= last && spent >= budget) {
        await _turn();
        if (stale()) {
          search._end(null);
          return;
        }
        spent = 0;
        budget = scanSlice;
      }
    }
    search._end(null);
  }

  Future<void> _turn() {
    final done = Completer<void>();
    _later(done.complete);
    return done.future;
  }

  // a turn of the real event loop, whatever clock the caller's zone has
  static Timer _later(void Function() run) =>
      Zone.root.createTimer(Duration.zero, run);

  // where the bytes of a block are, and how many of its lines
  _Span _span(int block) {
    final count = min(LineIndex.stride, length - block * LineIndex.stride);
    final start = _index.offsetOfBlock(block);
    final end = block + 1 < _index.blockCount
        ? _index.offsetOfBlock(block + 1)
        : (_complete ? _index.end : _index.lineStart);
    return _Span(start, min(end - start, maxBlockBytes), count);
  }

  _Read? _peekBlock(_Span span) {
    final bytes = Uint8List(span.len);
    final n = _source.peekInto(bytes, span.start);
    return n == null ? null : _Read(bytes, n);
  }

  Future<_Read> _fetchBlock(_Span span) async {
    final bytes = Uint8List(span.len);
    return _Read(bytes, await _source.fetchInto(bytes, span.start));
  }

  @override
  void add(LogLine line, {required bool shown}) =>
      throw UnsupportedError('the lines of a file are read, not added');

  @override
  bool trim(int max) => false;

  @override
  void clear() => throw UnsupportedError('the lines of a file are not cleared');

  @override
  void refilter(bool Function(LogLine line) test, {required bool narrower}) =>
      showWhere(test);

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _timer?.cancel();
    _filter?.cancel();
    unawaited(_changes.cancel());
    _cache.clear();
    _source.close();
  }
}

/// The lines of a block.
final class _Block {
  const _Block(this.count, this.lines);

  /// A block of [count] blank lines from number [first], for what is not
  /// read yet.
  _Block.blank(int first, this.count, LogLevel level)
    : lines = List.unmodifiable([
        for (var i = 0; i < count; i++)
          LogLine(first + i, '', level, null, null),
      ]);

  final int count;
  final List<LogLine> lines;
}

/// The lines of a file that are shown, and how far the scan for them is.
final class _Filter {
  _Filter(this.test, this.query, {this.none = false});

  /// Whether a line is shown.
  final bool Function(LogLine line) test;

  /// The search that is all of [test], to be read off the bytes; null for
  /// none.
  final ByteQuery? query;

  /// Shows no line, nothing to scan.
  final bool none;

  /// The numbers of the lines shown that are found so far.
  final matches = LineList();

  /// The next line to test, and where it starts.
  var line = 0;
  var pos = 0;

  /// Whether the last line tested has no line feed yet: it is tested again
  /// when the file grows.
  var tentative = false;

  /// The bytes of the chunk being read: the filter's own, so that a fetch
  /// that outlives it fills no other's.
  var buf = Uint8List(0);

  /// Whether the first scan to the end of the file is not done.
  var first = true;

  /// Whether nothing is to do until the file has more lines.
  var idle = false;

  Timer? timer;
  var cancelled = false;

  void cancel() {
    cancelled = true;
    timer?.cancel();
    timer = null;
  }

  /// Starts over, for a file that did.
  void restart() {
    matches.clear();
    line = 0;
    pos = 0;
    tentative = false;
    buf = Uint8List(0);
    first = true;
    idle = true;
    timer?.cancel();
    timer = null;
  }

  /// The file grew: the last line, tested with no line feed, is tested
  /// again when it has one; it starts at [lineStart].
  void dropTentative(int lineStart) {
    if (!tentative) {
      return;
    }
    tentative = false;
    line--;
    pos = lineStart;
    if (matches.length > 0 && matches.last == line) {
      matches.removeLast();
    }
    idle = true;
  }
}

/// The lines a turn of a filter's scan looks through: the bytes from
/// [startPos] to [endPos], the lines from [startLine] to [endLine], of the
/// blocks from [firstBlock].
final class _Chunk {
  const _Chunk({
    required this.partial,
    required this.total,
    required this.growths,
    required this.lineStart,
    required this.startPos,
    required this.endPos,
    required this.startLine,
    required this.endLine,
    required this.firstBlock,
  });

  /// Whether the file ended in a line with no line feed when the chunk was
  /// cut, the number of lines then, how often the file had grown, and where
  /// that last line starts.
  final bool partial;
  final int total;
  final int growths;
  final int lineStart;

  final int startPos;
  final int endPos;
  final int startLine;
  final int endLine;
  final int firstBlock;
}

final class _Span {
  const _Span(this.start, this.len, this.count);

  final int start;
  final int len;
  final int count;
}

final class _Read {
  const _Read(this.bytes, this.n);

  final Uint8List bytes;
  final int n;
}

/// A search for a line among the lines shown ([FileLineStore.search]): done
/// when it has found one or looked through them all.
final class LineSearch {
  LineSearch._();

  var _done = false;
  var _cancelled = false;
  int? _number;

  /// Called when the search ends, if it did not at once.
  void Function()? whenDone;

  /// Whether the search has ended.
  bool get done => _done;

  /// The number of the line found; null while it is not done, and when
  /// there is none.
  int? get number => _number;

  /// Ends the search; no line is found by it after.
  void cancel() {
    _cancelled = true;
    _done = true;
    _number = null;
  }

  void _end(int? number) {
    if (_done) {
      return;
    }
    _done = true;
    _number = number;
    whenDone?.call();
  }
}
