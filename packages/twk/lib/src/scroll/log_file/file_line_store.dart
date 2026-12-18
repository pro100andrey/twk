/// The lines of a file, read by windows: [FileLineStore].
library;

import 'dart:async';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show stringWidth;

import '../../../log.dart' show LogLevel;
import '../../ansi/stream.dart' show AnsiStream;
import '../../style/style.dart' show Span, Style;
import '../line_store.dart';
import '../log_file_source.dart';
import '../log_view.dart' show LogLine;
import 'line_index.dart';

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
              onError: (Object _) {
                if (generation == _generation) {
                  _complete = true;
                  _notify(filled: false);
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
    _notify(filled: false);
  }

  void _notify({required bool filled}) {
    final reset = _resetTold;
    _resetTold = false;
    changed?.call(filled: filled, reset: reset);
  }

  @override
  double get scanProgress =>
      !_first || _size == 0 ? 1 : min(1, _index.end / _size);

  @override
  int get length =>
      _index.lineCount + (_complete && _index.end > _index.lineStart ? 1 : 0);

  @override
  int get next => length;

  @override
  int get widest => _widest;

  @override
  int get shownLength => length;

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
  int shownNumberAt(int index) => index;

  @override
  int shownIndexOf(int number) => number < 0 ? 0 : min(number, length);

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
        unawaited(_fill(block, count, start, bytes, _generation));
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
  ) async {
    try {
      final n = await _source.fetchInto(bytes, start);
      if (!_disposed && generation == _generation) {
        _keep(block, _decode(block, bytes, n, count));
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

  @override
  void add(LogLine line, {required bool shown}) =>
      throw UnsupportedError('the lines of a file are read, not added');

  @override
  bool trim(int max) => false;

  @override
  void clear() => throw UnsupportedError('the lines of a file are not cleared');

  @override
  void refilter(bool Function(LogLine line) test, {required bool narrower}) =>
      throw UnsupportedError('the lines of a file are not filtered yet');

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _timer?.cancel();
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
