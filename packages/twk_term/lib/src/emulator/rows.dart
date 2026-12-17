/// The ring of a screen's rows and the history before them, which the
/// emulator moves lines in as ints.
library;

import 'dart:collection';
import 'dart:typed_data';

import 'buffer.dart';

/// The rows of a screen and the lines scrolled off its top (the history,
/// the primary screen's scrollback) in one ring, Alacritty's storage: the
/// history is the history's length lines before row 0. Scrolling the whole
/// screen up moves where row 0 is; with the history full, its oldest line
/// is then the new bottom row, and no line moves.
///
/// Reads and writes of a row are unchecked in a release build (the caller
/// keeps `0 <= i < length`); a debug run asserts each, and [debugCheck]
/// walks the whole structure.
final class Rows extends ListBase<TerminalLine> {
  /// Rows [rows], the history keeping [limit] lines.
  Rows(List<TerminalLine> rows, {int limit = 0})
    : _limit = limit < 0 ? 0 : limit,
      _ring = Int32List(rows.length),
      _pool = List<TerminalLine>.filled(rows.length, _none),
      _len = rows.length {
    for (var i = 0; i < rows.length; i++) {
      _ring[i] = _put(rows[i]);
    }
  }

  /// The history's lines, then the rows, from ring index
  /// `_zero - _hist`, and spare slots (-1) after them: each an index into
  /// [_pool], so that a region moving is a move of ints (a memmove, with
  /// no write barrier per row), as Ghostty moves its rows.
  Int32List _ring;

  /// The lines, where the ring points; [_none] in a free slot.
  List<TerminalLine> _pool;

  /// The free slots of [_pool].
  final _free = <int>[];
  var _poolUsed = 0;

  var _zero = 0;
  int _len;
  var _hist = 0;
  int _limit;

  /// What a free slot of the pool holds.
  static final _none = TerminalLine(0);

  /// A slot of the pool for [line].
  int _put(TerminalLine line) {
    if (_free.isNotEmpty) {
      final i = _free.removeLast();
      _pool[i] = line;
      return i;
    }
    if (_poolUsed == _pool.length) {
      final n = _pool.length;
      final pool = List<TerminalLine>.filled(n < 32 ? 64 : n * 2, _none);
      for (var i = 0; i < n; i++) {
        pool[i] = _pool[i];
      }
      _pool = pool;
    }
    _pool[_poolUsed] = line;
    return _poolUsed++;
  }

  /// Ring slot [p] spare, its line let go.
  void _drop(int p) {
    final i = _ring[p];
    if (i >= 0) {
      _pool[i] = _none;
      _free.add(i);
      _ring[p] = -1;
    }
  }

  /// The view of the history the emulator calls its scrollback.
  late final history = RowsHistory._(this);

  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  int _wrap(int p) {
    final n = _ring.length;
    return p >= n ? p - n : (p < 0 ? p + n : p);
  }

  @override
  int get length => _len;

  @override
  set length(int n) {
    if (n > _len) {
      throw UnsupportedError('rows grow by add');
    }
    for (var i = n; i < _len; i++) {
      _drop(_wrap(_zero + i));
    }
    _len = n;
  }

  @override
  void add(TerminalLine element) {
    _spare(row: true);
    _ring[_wrap(_zero + _len++)] = _put(element);
  }

  /// Row [i], unchecked in a release build: the caller keeps
  /// `0 <= i < length` (`TerminalEmulator.line` checks it), and a row's slot
  /// holds a line.
  @override
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  TerminalLine operator [](int i) {
    assert(_debugRow(i), 'row $i');
    final p = _zero + i;
    final n = _ring.length;
    return _pool[_ring[p < n ? p : p - n]];
  }

  @override
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  void operator []=(int i, TerminalLine v) {
    assert(i >= 0 && i < _len, 'row $i of $_len');
    final p = _wrap(_zero + i);
    final k = _ring[p];
    if (k >= 0) {
      _pool[k] = v;
    } else {
      _ring[p] = _put(v);
    }
  }

  /// Row [i] is in range and holds a line (for `assert`).
  bool _debugRow(int i) {
    assert(i >= 0 && i < _len, 'row $i of $_len');
    final k = _ring[_wrap(_zero + i)];
    assert(k >= 0, 'row $i is a spare slot');
    assert(!identical(_pool[k], _none), 'row $i holds no line');
    return true;
  }

  /// Ring slot [p] is in range (for `assert`); with [live] it holds a line.
  bool _debugSlot(int p, {required bool live}) {
    assert(p >= 0 && p < _ring.length, 'ring slot $p of ${_ring.length}');
    assert(!live || _ring[p] >= 0, 'ring slot $p is spare');
    return true;
  }

  /// The line of ring slot [p], null where it is spare.
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  TerminalLine? _at(int p) {
    assert(_debugSlot(p, live: false), 'slot $p');
    final k = _ring[p];
    return k < 0 ? null : _pool[k];
  }

  /// Rows `[from, from + k)` to the bottom of `[from, to)`, the rows
  /// after them up [k].
  void rotateUp(int from, int to, int k) {
    assert(from >= 0 && from <= to && to <= _len, 'rows [$from, $to) of $_len');
    if (k <= 0 || k >= to - from) {
      return;
    }
    _rotate(from, to, k);
  }

  /// Rows `[to - k, to)` to the top of `[from, to)`, the rows before them
  /// down [k].
  void rotateDown(int from, int to, int k) {
    assert(from >= 0 && from <= to && to <= _len, 'rows [$from, $to) of $_len');
    if (k <= 0 || k >= to - from) {
      return;
    }
    _rotate(from, to, to - from - k);
  }

  static var _held = Int32List(16);

  /// Rows `[from, to)` turned left by [k]: row `from + k` first.
  void _rotate(int from, int to, int k) {
    final r = _ring;
    final n = to - from;
    final a = _zero + from;
    final piece = a + n <= r.length;
    if (piece && n < 16 && k == 1) {
      // one row round a few: a loop of ints (a block move's call costs
      // more there)
      final t = r[a];
      final e = a + n - 1;
      for (var i = a; i < e; i++) {
        r[i] = r[i + 1];
      }
      r[e] = t;
    } else if (piece && n < 16 && k == n - 1) {
      final e = a + n - 1;
      final t = r[e];
      for (var i = e; i > a; i--) {
        r[i] = r[i - 1];
      }
      r[a] = t;
    } else if (piece && k == 1) {
      // one row to the end: one block move, the first int put back after it
      final t = r[a];
      r.setRange(a, a + n - 1, r, a + 1);
      r[a + n - 1] = t;
    } else if (piece && k == n - 1) {
      final e = a + n - 1;
      final t = r[e];
      r.setRange(a + 1, a + n, r, a);
      r[a] = t;
    } else if (piece) {
      // the rows in one piece of the ring: block moves of ints
      var held = _held;
      if (held.length < k) {
        _held = held = Int32List(k * 2);
      }
      held.setRange(0, k, r, a);
      r
        ..setRange(a, a + n - k, r, a + k)
        ..setRange(a + n - k, a + n, held);
    } else {
      // round the end of the ring: through [_held], turned on the way back
      var held = _held;
      if (held.length < n) {
        _held = held = Int32List(n * 2);
      }
      for (var i = 0; i < n; i++) {
        held[i] = r[_wrap(a + i)];
      }
      for (var i = 0; i < n; i++) {
        final j = i + k;
        r[_wrap(a + i)] = held[j < n ? j : j - n];
      }
    }
  }

  /// The whole screen up a row, row 0 into the history where [keep] and
  /// the history keeps any; returns the new bottom row, to be blanked, or
  /// null where it is to be made (the history growing).
  TerminalLine? scrollUp({required bool keep}) {
    final n = _ring.length;
    final hist = _hist;
    if (hist + _len == n && hist == (keep ? _limit : 0)) {
      // the steady state, the ring full: its oldest line (or row 0, where
      // nothing is kept) is the slot after the rows
      var z = _zero + 1;
      if (z >= n) {
        z -= n;
      }
      _zero = z;
      var p = z + _len - 1;
      if (p >= n) {
        p -= n;
      }
      return _lineAt(p);
    }
    if (keep && _limit > 0) {
      if (_hist < _limit) {
        _spare();
        _hist++;
        _zero = _wrap(_zero + 1);
        return _at(_wrap(_zero + _len - 1));
      }
      final oldest = _wrap(_zero - _hist);
      if (_hist + _len == _ring.length) {
        // the ring full: the oldest line is the slot after the rows
        _zero = _wrap(_zero + 1);
        return _at(_wrap(_zero + _len - 1));
      }
      final line = _ring[oldest];
      _ring[oldest] = -1;
      _zero = _wrap(_zero + 1);
      _ring[_wrap(_zero + _len - 1)] = line;
      return _pool[line];
    }
    if (_hist == 0 && _len == _ring.length) {
      // row 0 round to the bottom
      _zero = _wrap(_zero + 1);
      return _at(_wrap(_zero + _len - 1));
    }
    rotateUp(0, _len, 1);
    return this[_len - 1];
  }

  /// The line of ring slot [p], which holds one: unchecked in a release
  /// build, as [] is.
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  @pragma('vm:unsafe:no-bounds-checks')
  TerminalLine _lineAt(int p) {
    assert(_debugSlot(p, live: true), 'slot $p');
    return _pool[_ring[p]];
  }

  /// A spare slot after the rows, the ring grown where it has none.
  void _spare({bool row = false}) {
    if (_hist + _len < _ring.length) {
      return;
    }
    final n = _ring.length;
    var size = n * 2 < n + 64 ? n + 64 : n * 2;
    // the history full, the ring has no spare: its oldest line is reused
    final most = _limit + _len + (row ? 1 : 0);
    if (size > most) {
      size = most;
    }
    if (size <= n) {
      size = n + 1;
    }
    final ring = Int32List(size)..fillRange(0, size, -1);
    final from = _zero - _hist;
    for (var i = 0; i < _hist + _len; i++) {
      ring[i] = _ring[_wrap(from + i)];
    }
    _ring = ring;
    _zero = _hist;
  }

  /// History line [i], 0 the oldest.
  TerminalLine historyAt(int i) {
    assert(i >= 0 && i < _hist, 'history line $i of $_hist');
    return _pool[_ring[_wrap(_zero - _hist + i)]];
  }

  /// How many lines the history holds.
  int get historyLength => _hist;

  /// The most history lines kept; set lower, the oldest go.
  int get limit => _limit;
  set limit(int value) {
    final v = value < 0 ? 0 : value;
    while (_hist > v) {
      _drop(_wrap(_zero - _hist));
      _hist--;
    }
    _limit = v;
  }

  /// The history [history] (the newest [limit] of it), the rows [rows].
  void reset(List<TerminalLine> history, List<TerminalLine> rows) {
    final skip = history.length > _limit ? history.length - _limit : 0;
    final h = history.length - skip;
    _ring = Int32List(h + rows.length);
    _pool = List<TerminalLine>.filled(h + rows.length, _none);
    _poolUsed = 0;
    _free.clear();
    for (var i = 0; i < h; i++) {
      _ring[i] = _put(history[skip + i]);
    }
    for (var i = 0; i < rows.length; i++) {
      _ring[h + i] = _put(rows[i]);
    }
    _hist = h;
    _zero = h;
    _len = rows.length;
  }

  /// No history.
  void clearHistory() {
    while (_hist > 0) {
      _drop(_wrap(_zero - _hist));
      _hist--;
    }
  }

  /// Asserts the ring is sound, and returns true (for
  /// `assert(rows.debugCheck())`): the history within its limit, history
  /// and rows within the ring, `_zero` in it, each row's slot holding a
  /// line.
  ///
  /// With [full] it also checks every history line's slot, that no slot
  /// outside the window points at a line, that no line is pointed at twice,
  /// that the free slots of the pool hold nothing, and that the free and the
  /// pointed-at slots are the pool's used ones, all of them: O(history).
  bool debugCheck({bool full = true}) {
    final n = _ring.length;
    assert(_hist >= 0 && _hist <= _limit, 'history $_hist over limit $_limit');
    assert(_len >= 0 && _hist + _len <= n, 'history $_hist + rows $_len > $n');
    assert(n == 0 || (_zero >= 0 && _zero < n), 'start $_zero of ring $n');
    assert(
      _poolUsed <= _pool.length,
      'pool used $_poolUsed of ${_pool.length}',
    );
    for (var i = 0; i < _len; i++) {
      final k = _ring[_wrap(_zero + i)];
      assert(k >= 0 && k < _poolUsed, 'row $i points at $k');
      assert(!identical(_pool[k], _none), 'row $i holds no line');
    }
    if (!full) {
      return true;
    }
    final seen = List<bool>.filled(_poolUsed, false);
    var live = 0;
    for (var p = 0; p < n; p++) {
      final k = _ring[p];
      // the window, from `_zero - _hist` for history + rows slots
      final i = (p - (_zero - _hist)) % n;
      final inside = i < _hist + _len;
      if (!inside) {
        assert(k == -1, 'ring slot $p outside the window holds $k');
        continue;
      }
      assert(k >= 0 && k < _poolUsed, 'ring slot $p points at $k');
      assert(!seen[k], 'pool slot $k is in the ring twice');
      assert(!identical(_pool[k], _none), 'ring slot $p holds no line');
      seen[k] = true;
      live++;
    }
    for (final k in _free) {
      assert(k >= 0 && k < _poolUsed, 'free slot $k of $_poolUsed');
      assert(!seen[k], 'free pool slot $k is also in the ring');
      assert(identical(_pool[k], _none), 'free pool slot $k holds a line');
    }
    assert(
      _free.length + live == _poolUsed,
      '${_free.length} free + $live live != $_poolUsed pool slots used',
    );
    return true;
  }

  /// Breaks one thing [debugCheck] holds, to show it bites: a row's slot
  /// spare, a line pointed at from a slot outside the window, one line
  /// pointed at by two rows, a live line in the free list. In a debug run
  /// only; each needs the rows to be as many as it says.
  void debugCorrupt({
    bool deadRow = false,
    bool strayRingSlot = false,
    bool sharedLine = false,
    bool leakedFree = false,
  }) {
    assert(() {
      if (deadRow) {
        _ring[_wrap(_zero)] = -1;
      }
      if (strayRingSlot) {
        _spare(row: true);
        _ring[_wrap(_zero + _len)] = _put(TerminalLine(1));
      }
      if (sharedLine) {
        _ring[_wrap(_zero + 1)] = _ring[_wrap(_zero)];
      }
      if (leakedFree) {
        _free.add(_ring[_wrap(_zero)]);
      }
      return true;
    }(), 'corrupting');
  }
}

/// The lines scrolled off the top of the primary screen, oldest first, at
/// most [limit] of them: the history of its rows.
final class RowsHistory {
  RowsHistory._(this._rows);

  final Rows _rows;

  /// How many lines it holds.
  int get length => _rows._hist;

  /// Line [i], 0 the oldest.
  TerminalLine operator [](int i) {
    assert(i >= 0 && i < _rows._hist, 'history line $i of ${_rows._hist}');
    return _rows.historyAt(i);
  }

  /// The most lines it keeps; set lower, the oldest go.
  int get limit => _rows.limit;
  set limit(int value) => _rows.limit = value;

  /// The lines, oldest first.
  List<TerminalLine> toList() => [
    for (var i = 0; i < length; i++) this[i],
  ];

  /// Drops every line.
  void clear() => _rows.clearHistory();
}
