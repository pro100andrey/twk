/// The selection over cells: what is selected is cells of the emulator's
/// lines, not pixels, so it is exact on wide glyphs, follows soft wraps and
/// survives scrolling and the scrollback's growth.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show kCont, kGlyphMask, kWide;
import 'package:twk_term/emulator.dart';

/// The characters that end a word, VS Code's default of
/// `terminal.integrated.wordSeparators`.
const defaultWordSeparators = ' ()[]{}\',"`─‘’“”|';

/// A run of cells in one row of the viewport: columns `x0` up to, not
/// including, `x1` of row `y`. What an overlay draws.
typedef CellSpan = ({int y, int x0, int x1});

/// How a selection grows with the pointer.
enum SelectionMode {
  /// Cell to cell, in reading order (a drag).
  cells,

  /// By words (a double click and drag).
  word,

  /// By lines, soft-wrapped ones whole (a triple click and drag).
  line,

  /// A rectangle of columns and rows (an Alt drag).
  rectangle,
}

/// A place in the lines: an absolute row and a column.
///
/// An absolute row counts the lines that have gone into the scrollback since
/// the emulator was made (`scrollbackAdded`) and then the screen's rows, so
/// a line keeps its row while others scroll in above it or the scrollback's
/// oldest are dropped.
typedef CellPos = ({int row, int col});

int _compare(CellPos a, CellPos b) =>
    a.row != b.row ? a.row.compareTo(b.row) : a.col.compareTo(b.col);

/// The lines of an emulator by absolute row (see [CellPos]).
extension AbsoluteRows on TerminalEmulator {
  /// The absolute row of the oldest line the scrollback holds.
  int get firstAbsoluteRow => scrollbackAdded - scrollbackLength;

  /// The absolute row of the screen's top row.
  int get screenAbsoluteRow => scrollbackAdded;

  /// The line at absolute row [row], null where there is none (dropped from
  /// the scrollback, or not yet; the scrollback is not shown on the
  /// alternate screen).
  TerminalLine? lineAtAbsolute(int row) {
    final y = row - scrollbackAdded;
    if (y >= 0) {
      return y < height ? line(y) : null;
    }
    if (alternateScreen) {
      return null;
    }
    final i = row - firstAbsoluteRow;
    return i >= 0 ? scrollbackLine(i) : null;
  }
}

bool _isBlank(int word) {
  final g = word & kGlyphMask;
  return g == 0 || g == 0x20;
}

/// The selected cells of an emulator, from an anchor to a head.
///
/// A drag, a double click, a triple click, an Alt drag (a rectangle) and a
/// Shift click that extends are [start] and [extend]; the text copied is
/// [text]; [spans] says what the viewport shows of it. Output that changes
/// a selected cell on the screen, a resize and a change of screen clear it
/// ([validate]), as xterm.js does.
final class CellSelection {
  /// A selection over [emulator]'s lines, words ended by [wordSeparators].
  CellSelection(this.emulator, {this.wordSeparators = defaultWordSeparators});

  /// The emulator selected in.
  final TerminalEmulator emulator;

  /// The characters that end a word (besides blanks).
  String wordSeparators;

  var _active = false;
  SelectionMode _mode = SelectionMode.cells;
  CellPos _anchor = (row: 0, col: 0);
  CellPos _head = (row: 0, col: 0);
  // the word or line the gesture began on, grown from as the head moves
  CellPos _anchorStart = (row: 0, col: 0);
  CellPos _anchorEnd = (row: 0, col: 0);
  var _alt = false;
  var _columns = 0;
  // what the selected screen rows held when they were selected
  final _hashes = <int, int>{};

  /// Whether anything is selected.
  bool get active => _active;

  /// How the selection grows.
  SelectionMode get mode => _mode;

  /// Selects at [row], [col] by [mode]: a cell (nothing selected until
  /// [extend] moves to another one), the word or the line there.
  void start(int row, int col, {SelectionMode mode = SelectionMode.cells}) {
    final pos = _clamp(row, col);
    _mode = mode;
    _alt = emulator.alternateScreen;
    _columns = emulator.width;
    _anchor = _head = pos;
    switch (mode) {
      case SelectionMode.cells || SelectionMode.rectangle:
        _anchorStart = _anchorEnd = pos;
        _active = false;
      case SelectionMode.word:
        final (a, b) = _wordAt(pos);
        _anchorStart = a;
        _anchorEnd = b;
        _active = true;
      case SelectionMode.line:
        final (a, b) = _lineAt(pos);
        _anchorStart = a;
        _anchorEnd = b;
        _active = true;
    }
    _snapshot();
  }

  /// Moves the head to [row], [col]: a drag, or a Shift click on a
  /// selection.
  void extend(int row, int col) {
    final pos = _clamp(row, col);
    if (pos == _head && _active) {
      return;
    }
    _head = pos;
    if (_mode == SelectionMode.cells || _mode == SelectionMode.rectangle) {
      _active = _head != _anchor;
    }
    _snapshot();
  }

  /// Selects everything: the scrollback and the screen.
  void selectAll() {
    final first = emulator.alternateScreen
        ? emulator.screenAbsoluteRow
        : emulator.firstAbsoluteRow;
    _mode = SelectionMode.cells;
    _alt = emulator.alternateScreen;
    _columns = emulator.width;
    _anchor = _anchorStart = _anchorEnd = (row: first, col: 0);
    _head = (
      row: emulator.screenAbsoluteRow + emulator.height - 1,
      col: emulator.width - 1,
    );
    _active = true;
    _snapshot();
  }

  /// Selects the text of the lines from [from] to [to] (inclusive
  /// positions): the result of a search, say.
  void select(CellPos from, CellPos to) {
    _mode = SelectionMode.cells;
    _alt = emulator.alternateScreen;
    _columns = emulator.width;
    _anchor = _anchorStart = _anchorEnd = _clamp(from.row, from.col);
    _head = _clamp(to.row, to.col);
    _active = true;
    _snapshot();
  }

  /// Drops the selection.
  void clear() {
    _active = false;
    _hashes.clear();
  }

  /// Clears the selection if it no longer is what was selected: the screen
  /// changed, or the grid was resized, or a selected cell was written to.
  /// Returns whether it did.
  bool validate() {
    if (!_active) {
      return false;
    }
    var ok =
        emulator.alternateScreen == _alt &&
        emulator.width == _columns &&
        _head.row >= _firstRow &&
        _anchor.row >= _firstRow;
    if (ok) {
      for (final entry in _hashes.entries) {
        final line = emulator.lineAtAbsolute(entry.key);
        if (line == null || _hash(line.words) != entry.value) {
          ok = false;
          break;
        }
      }
    }
    if (!ok) {
      clear();
    }
    return !ok;
  }

  int get _firstRow => emulator.alternateScreen
      ? emulator.screenAbsoluteRow
      : emulator.firstAbsoluteRow;

  void _snapshot() {
    _hashes.clear();
    if (!_active) {
      return;
    }
    final (from, to) = _bounds();
    // only the screen's rows can change under the selection; one that
    // scrolls into the scrollback keeps its row and its cells
    final top = from.row < emulator.screenAbsoluteRow
        ? emulator.screenAbsoluteRow
        : from.row;
    for (var r = top; r <= to.row; r++) {
      final line = emulator.lineAtAbsolute(r);
      if (line != null) {
        _hashes[r] = _hash(line.words);
      }
    }
  }

  static int _hash(Uint64List words) {
    var h = 2166136261;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      h = ((h ^ (w & 0xFFFFFFFF) ^ (w >>> 32)) * 16777619) & 0x7FFFFFFF;
    }
    return h;
  }

  CellPos _clamp(int row, int col) {
    final first = _firstRow;
    final last = emulator.screenAbsoluteRow + emulator.height - 1;
    final r = row < first ? first : (row > last ? last : row);
    final c = col < 0 ? 0 : (col >= emulator.width ? emulator.width - 1 : col);
    return (row: r, col: c);
  }

  // ----------------------------------------------------------- the range --

  /// The first and last selected cells in reading order, wide glyphs whole;
  /// for a rectangle its top left and bottom right.
  (CellPos, CellPos) _bounds() {
    if (_mode == SelectionMode.rectangle) {
      final top = _anchor.row < _head.row ? _anchor.row : _head.row;
      final bottom = _anchor.row < _head.row ? _head.row : _anchor.row;
      var left = _anchor.col < _head.col ? _anchor.col : _head.col;
      var right = _anchor.col < _head.col ? _head.col : _anchor.col;
      left = _snapLeft(top, left);
      right = _snapRight(bottom, right);
      return ((row: top, col: left), (row: bottom, col: right));
    }
    CellPos a;
    CellPos b;
    switch (_mode) {
      case SelectionMode.word:
        final (hs, he) = _wordAt(_head);
        a = _compare(_anchorStart, hs) <= 0 ? _anchorStart : hs;
        b = _compare(_anchorEnd, he) >= 0 ? _anchorEnd : he;
      case SelectionMode.line:
        final (hs, he) = _lineAt(_head);
        a = _compare(_anchorStart, hs) <= 0 ? _anchorStart : hs;
        b = _compare(_anchorEnd, he) >= 0 ? _anchorEnd : he;
      case SelectionMode.cells || SelectionMode.rectangle:
        if (_compare(_anchor, _head) <= 0) {
          a = _anchor;
          b = _head;
        } else {
          a = _head;
          b = _anchor;
        }
    }
    return (
      (row: a.row, col: _snapLeft(a.row, a.col)),
      (row: b.row, col: _snapRight(b.row, b.col)),
    );
  }

  // a column on the trailing half of a wide glyph is its leading half's
  int _snapLeft(int row, int col) {
    final line = emulator.lineAtAbsolute(row);
    if (line != null && col > 0 && (line.words[col] & kCont) != 0) {
      return col - 1;
    }
    return col;
  }

  // a wide glyph's leading half takes its trailing one too
  int _snapRight(int row, int col) {
    final line = emulator.lineAtAbsolute(row);
    if (line != null &&
        col + 1 < line.width &&
        (line.words[col] & kWide) != 0) {
      return col + 1;
    }
    return col;
  }

  // ----------------------------------------------------- words and lines --

  // 0 blank, 1 separator, 2 word
  int _classAt(TerminalLine line, int col) {
    var x = col;
    if (x > 0 && (line.words[x] & kCont) != 0) {
      x--;
    }
    final word = line.words[x];
    if (_isBlank(word)) {
      return 0;
    }
    final text = emulator.glyphs.stringOf(word);
    return wordSeparators.contains(text) ? 1 : 2;
  }

  (CellPos, CellPos) _wordAt(CellPos pos) {
    final line = emulator.lineAtAbsolute(pos.row);
    if (line == null) {
      return (pos, pos);
    }
    final kind = _classAt(line, pos.col);
    var start = pos;
    while (true) {
      final prev = _before(start);
      if (prev == null) {
        break;
      }
      final l = emulator.lineAtAbsolute(prev.row)!;
      if (_classAt(l, prev.col) != kind) {
        break;
      }
      start = prev;
    }
    var end = pos;
    while (true) {
      final next = _after(end);
      if (next == null) {
        break;
      }
      final l = emulator.lineAtAbsolute(next.row)!;
      if (_classAt(l, next.col) != kind) {
        break;
      }
      end = next;
    }
    return (start, end);
  }

  // the cell before [p], across a soft wrap, skipping the trailing half of a
  // wide glyph; null at the start of the text
  CellPos? _before(CellPos p) {
    var row = p.row;
    var col = p.col - 1;
    if (col < 0) {
      final prev = emulator.lineAtAbsolute(row - 1);
      if (prev == null || !prev.wrapped) {
        return null;
      }
      row--;
      col = prev.width - 1;
    }
    return (row: row, col: col);
  }

  CellPos? _after(CellPos p) {
    final line = emulator.lineAtAbsolute(p.row);
    if (line == null) {
      return null;
    }
    var row = p.row;
    var col = p.col + 1;
    if (col >= line.width) {
      if (!line.wrapped || emulator.lineAtAbsolute(row + 1) == null) {
        return null;
      }
      row++;
      col = 0;
    }
    return (row: row, col: col);
  }

  (CellPos, CellPos) _lineAt(CellPos pos) {
    var top = pos.row;
    while (emulator.lineAtAbsolute(top - 1)?.wrapped ?? false) {
      top--;
    }
    var bottom = pos.row;
    while ((emulator.lineAtAbsolute(bottom)?.wrapped ?? false) &&
        emulator.lineAtAbsolute(bottom + 1) != null) {
      bottom++;
    }
    return (
      (row: top, col: 0),
      (row: bottom, col: emulator.width - 1),
    );
  }

  // ----------------------------------------------------------- the text --

  /// The selected text: the cells' text, a wide glyph once, the blanks at
  /// the end of a line left out, soft-wrapped lines joined and the others
  /// broken by `\n`. A rectangle's lines are cut at its columns. Empty
  /// where nothing is selected.
  String text() {
    if (!_active) {
      return '';
    }
    final (from, to) = _bounds();
    final out = StringBuffer();
    final rect = _mode == SelectionMode.rectangle;
    for (var r = from.row; r <= to.row; r++) {
      final line = emulator.lineAtAbsolute(r);
      final first = rect || r == from.row ? from.col : 0;
      final last = rect || r == to.row ? to.col : emulator.width - 1;
      var segment = line == null ? '' : _cells(line, first, last);
      final toEnd = last >= emulator.width - 1;
      final joins = !rect && r < to.row && (line?.wrapped ?? false);
      if (joins) {
        // the blank a wrapped line ends with where a wide glyph did not
        // fit is not text
        final next = emulator.lineAtAbsolute(r + 1);
        if (next != null &&
            (next.words[0] & kWide) != 0 &&
            line!.width > 0 &&
            _isBlank(line.words[line.width - 1]) &&
            segment.endsWith(' ') &&
            toEnd) {
          segment = segment.substring(0, segment.length - 1);
        }
      } else if (toEnd || rect) {
        segment = _trimEnd(segment);
      }
      out.write(segment);
      if (r < to.row && !joins) {
        out.write('\n');
      }
    }
    return out.toString();
  }

  String _cells(TerminalLine line, int first, int last) {
    final b = StringBuffer();
    final end = last >= line.width ? line.width - 1 : last;
    for (var x = first; x <= end; x++) {
      final word = line.words[x];
      if ((word & kCont) != 0) {
        continue;
      }
      b.write(_isBlank(word) ? ' ' : emulator.glyphs.stringOf(word));
    }
    return b.toString();
  }

  static String _trimEnd(String s) {
    var n = s.length;
    while (n > 0 && s.codeUnitAt(n - 1) == 0x20) {
      n--;
    }
    return n == s.length ? s : s.substring(0, n);
  }

  // ------------------------------------------------------------- spans --

  /// The runs of selected cells in the viewport of [rows] rows whose top row
  /// is the absolute row [topRow], clipped to [columns]; empty where nothing
  /// is selected.
  List<CellSpan> spans(int topRow, int rows, int columns) {
    if (!_active) {
      return const [];
    }
    final (from, to) = _bounds();
    final out = <CellSpan>[];
    for (var y = 0; y < rows; y++) {
      final r = topRow + y;
      if (r < from.row || r > to.row) {
        continue;
      }
      int x0;
      int x1;
      if (_mode == SelectionMode.rectangle) {
        x0 = from.col;
        x1 = to.col + 1;
      } else {
        x0 = r == from.row ? from.col : 0;
        x1 = r == to.row ? to.col + 1 : columns;
      }
      x1 = x1 > columns ? columns : x1;
      if (x0 < x1) {
        out.add((y: y, x0: x0, x1: x1));
      }
    }
    return out;
  }
}
