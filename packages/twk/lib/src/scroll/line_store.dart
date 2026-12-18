/// Where a `LogController` keeps its lines: the seam between
/// the controller and view (filters, search, the window) and the lines
/// themselves, in memory today ([MemoryLineStore]).
library;

import 'package:twk_core/twk_core.dart' show stringWidth;

import 'log_view.dart' show LogLine;

/// The lines of a log and which of them are shown, read by line number.
///
/// A line's number is the one it was given when added, one after another
/// from 0; the lines kept are a run of numbers ending at [next] - 1. The
/// lines shown are those kept that a test passed, in order. A store is not
/// told what the test is: the controller gives it each line's verdict and a
/// test for [refilter].
abstract interface class LineStore {
  /// The lines kept.
  int get length;

  /// The number of the next line added; the lines added so far.
  int get next;

  /// The widest text added since the last [clear], in columns.
  int get widest;

  /// The lines shown.
  int get shownLength;

  /// Whether the line of [number] is kept.
  bool kept(int number);

  /// The line kept at [index], the oldest at 0.
  LogLine at(int index);

  /// The line of [number], which must be [kept].
  LogLine line(int number);

  /// How much of the log is read, 0 to 1: a log in memory is all there,
  /// 1; one in a file is counted line by line as the file is scanned.
  double get scanProgress;

  /// Lets go of what the store holds beyond its memory (a file, a scan under
  /// way); the store is not read after it.
  void dispose();

  /// The number of the line shown at [index].
  int shownNumberAt(int index);

  /// The index among the lines shown of the first whose number is [number]
  /// or more: [shownLength] when there is none.
  int shownIndexOf(int number);

  /// Keeps [line], whose number is [next], shown when [shown].
  void add(LogLine line, {required bool shown});

  /// Drops the oldest lines past [max]; returns whether it dropped any.
  bool trim(int max);

  /// Drops every line; the numbers go on from [next].
  void clear();

  /// Shows the lines [test] returns true for: of those shown now when
  /// [narrower] (the test passes none that is not shown), else of every one
  /// kept. What [test] throws leaves the store as it was.
  void refilter(bool Function(LogLine line) test, {required bool narrower});
}

/// A [LineStore] of lines in memory.
final class MemoryLineStore implements LineStore {
  // the lines kept, from _head on, their numbers one after another
  final _lines = <LogLine>[];
  var _head = 0;

  var _next = 0;

  // the numbers of the lines shown, from _shownHead on, in order
  var _shown = <int>[];
  var _shownHead = 0;

  var _widest = 0;

  @override
  int get length => _lines.length - _head;

  @override
  int get next => _next;

  @override
  int get widest => _widest;

  @override
  int get shownLength => _shown.length - _shownHead;

  @override
  bool kept(int number) =>
      length > 0 && number >= _lines[_head].number && number < _next;

  @override
  LogLine at(int index) => _lines[_head + index];

  @override
  LogLine line(int number) => _lines[_head + number - _lines[_head].number];

  @override
  double get scanProgress => 1;

  @override
  void dispose() {}

  @override
  int shownNumberAt(int index) => _shown[_shownHead + index];

  @override
  int shownIndexOf(int number) {
    var lo = _shownHead;
    var hi = _shown.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_shown[mid] < number) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - _shownHead;
  }

  @override
  void add(LogLine line, {required bool shown}) {
    assert(line.number == _next, 'the next number');
    _next++;
    _lines.add(line);
    final w = stringWidth(line.text);
    if (w > _widest) {
      _widest = w;
    }
    if (shown) {
      _shown.add(line.number);
    }
  }

  @override
  bool trim(int max) {
    final over = length - max;
    if (over <= 0) {
      return false;
    }
    final end = _head + over;
    final last = _lines[end - 1].number;
    while (_shownHead < _shown.length && _shown[_shownHead] <= last) {
      _shownHead++;
    }
    _head = end;
    // the room of what is dropped, once it is half of the lists
    if (_head > 64 && _head * 2 > _lines.length) {
      _lines.removeRange(0, _head);
      _head = 0;
    }
    if (_shownHead > 64 && _shownHead * 2 > _shown.length) {
      _shown.removeRange(0, _shownHead);
      _shownHead = 0;
    }
    return true;
  }

  @override
  void clear() {
    _lines.clear();
    _head = 0;
    _shown = [];
    _shownHead = 0;
    _widest = 0;
  }

  @override
  void refilter(bool Function(LogLine line) test, {required bool narrower}) {
    final from = narrower
        ? [for (var i = _shownHead; i < _shown.length; i++) line(_shown[i])]
        : _lines.skip(_head);
    final shown = [
      for (final line in from)
        if (test(line)) line.number,
    ];
    _shown = shown;
    _shownHead = 0;
  }
}
