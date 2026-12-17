/// The cell grid, [Surface], and the table of glyphs of more than one code
/// point, [GlyphTable].
///
/// A cell is one 64-bit word of a [Uint64List], [Surface.words]:
///
/// ```text
/// words[i] bits 0..31  = glyph id (bits 0..23) | flags (bits 24..28)
/// words[i] bits 32..63 = interned style id (see StyleTable)
/// ```
///
/// Glyph ids below 0x110000 *are* the Unicode scalar value of a
/// single-code-point cluster (no table lookup, no allocation); larger ids
/// index interned multi-code-point clusters (combining sequences, emoji ZWJ
/// sequences, flags, ...). All values stay below 2^29, so they are Smis on
/// every Dart VM configuration.
///
/// @docImport 'canvas.dart';
/// @docImport 'presenter.dart';
/// @docImport 'screen.dart';
/// @docImport 'style.dart';
library;

import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'fill.dart';
import 'graphics.dart';
import 'int_stack.dart';
import 'style.dart' show StyleId;
import 'unicode/unicode.dart';

/// The bits of a cell that hold its glyph id: `cell & kGlyphMask`; the
/// bits above it are flags ([kWide], [kCont], [kUncertain], [kSkip]).
const kGlyphMask = 0x00FFFFFF;

/// Leading cell of a two-column glyph.
const int kWide = 1 << 24;

/// Trailing (continuation) cell of a two-column glyph; glyph bits are 0.
const int kCont = 1 << 25;

/// Terminals disagree about this glyph's width, or a code point printed
/// right after it could join it into one cluster: the encoder positions the
/// cursor explicitly after it (see [Presenter]).
const int kUncertain = 1 << 26;

/// Owned by something drawn outside the cell model (inline images, ...):
/// never emitted and never compared.
const int kSkip = 1 << 27;

/// Front-buffer sentinel: "terminal content unknown", differs from anything.
const int kInvalid = 1 << 28;

/// A blank cell (space).
const kBlank = 0x20;

/// A cell's word: [glyph] in the low 32 bits, [style] in the high 32.
@pragma('vm:prefer-inline')
int packCell(int glyph, int style) => glyph | (style << 32);

/// The two halves of a cell word ([packCell]) in a list of them.
extension CellWords on Uint64List {
  /// The glyph and flags of cell [i].
  @pragma('vm:prefer-inline')
  int g(int i) => this[i] & 0xFFFFFFFF;

  /// The style id of cell [i].
  @pragma('vm:prefer-inline')
  int s(int i) => this[i] >>> 32;

  /// Sets the glyph and flags of cell [i], keeping its style.
  @pragma('vm:prefer-inline')
  void setG(int i, int glyph) => this[i] = (this[i] & -0x100000000) | glyph;

  /// Sets the style of cell [i], keeping its glyph.
  @pragma('vm:prefer-inline')
  void setS(int i, int style) =>
      this[i] = (this[i] & 0xFFFFFFFF) | (style << 32);

  /// Sets the style of the cells `[start, end)`, keeping their glyphs.
  void fillS(int start, int end, int style) {
    final hi = style << 32;
    for (var i = start; i < end; i++) {
      this[i] = (this[i] & 0xFFFFFFFF) | hi;
    }
  }
}

/// The first glyph id of an interned cluster ([GlyphTable.intern]): one
/// past the last Unicode code point, so an id below it is a code point.
const kFirstInterned = 0x110000;

/// Interned multi-code-point clusters with their UTF-8 bytes.
///
/// A glyph of one code point is that code point and needs no entry; a
/// cluster of more (a letter and its combining marks, an emoji sequence,
/// a flag) gets an id from [kFirstInterned] up, the same for the same text
/// until the table is swept ([sweep]): the clusters no cell has then are
/// freed and their ids given out again, so that a table of ever new
/// clusters (what a program writes in a terminal view, what a client
/// pastes) holds those in use, not every one there ever was. What keeps
/// glyph ids from one frame to the next, beyond the cells the sweep is
/// told of, makes them again when [sweeps] has changed. [stringOf] reads
/// any glyph id back.
///
/// ```dart
/// final glyphs = GlyphTable();
/// final family = glyphs.intern('👨‍👩‍👧', 0, 8);
/// print(glyphs.stringOf(family)); // 👨‍👩‍👧
/// print(glyphs.stringOf(0x41)); // A, a code point needs no entry
/// ```
final class GlyphTable {
  /// A table with no glyphs interned yet.
  GlyphTable();

  // by index (the id less kFirstInterned); a freed one's entries empty
  final _strings = <String>[];
  final _bytes = <Uint8List>[];
  final _maxWidth = <int>[];
  var _slots = Int32List(1024)..fillRange(0, 1024, -1);

  // the indices sweep freed, given out again before new ones
  final _free = IntStack();

  // with asserts: which indices are free now, so that an id kept past the
  // sweep that freed it fails where it is read
  Uint8List? _freeMarks;

  static final _noBytes = Uint8List(0);

  /// How many glyph ids there are, those [sweep] freed among them until
  /// given out again.
  int get length => _strings.length;

  /// How many clusters are in use: [length] less those [sweep] freed.
  int get live => _strings.length - _free.length;

  /// How many times [sweep] ran: an id kept from before it may be another
  /// cluster's now.
  int get sweeps => _sweeps;
  var _sweeps = 0;

  /// Frees the clusters [roots] marks none of (it is called with the mark,
  /// which takes a glyph word as a cell holds it, flags and all, and
  /// ignores a code point's): their ids are given out again, before new
  /// ones. The roots are everything that keeps glyph ids: a screen's
  /// surface and what its presenter knows the terminal shows
  /// ([Screen.sweepIfDue]).
  void sweep(void Function(void Function(int glyph) mark) roots) {
    final n = _strings.length;
    final marks = Uint8List(n);
    roots((glyph) {
      final i = (glyph & kGlyphMask) - kFirstInterned;
      if (i >= 0 && i < n) {
        marks[i] = 1;
      }
    });
    _sweepMarked(marks);
  }

  /// [sweep] with the roots given as rows of glyph words, each marked in
  /// one loop: no call per cell (under dart2wasm a closure's int argument
  /// is boxed).
  void sweepRows(void Function(void Function(Uint32List words) row) roots) {
    final n = _strings.length;
    final marks = Uint8List(n);
    roots((words) {
      for (var x = 0; x < words.length; x++) {
        final i = (words[x] & kGlyphMask) - kFirstInterned;
        if (i >= 0 && i < n) {
          marks[i] = 1;
        }
      }
    });
    _sweepMarked(marks);
  }

  /// [sweepRows] with the roots given as rows of 64-bit words, each a
  /// glyph word in its low half (a terminal line's cells, `twk_term`'s
  /// `cellWord`).
  void sweepWordRows(void Function(void Function(Uint64List words) row) roots) {
    final n = _strings.length;
    final marks = Uint8List(n);
    roots((words) {
      for (var x = 0; x < words.length; x++) {
        final i = (words[x] & kGlyphMask) - kFirstInterned;
        if (i >= 0 && i < n) {
          marks[i] = 1;
        }
      }
    });
    _sweepMarked(marks);
  }

  void _sweepMarked(Uint8List marks) {
    final n = marks.length;
    _free.clear();
    // the lowest last: given out first
    for (var i = n - 1; i >= 0; i--) {
      if (marks[i] == 0) {
        _free.add(i);
        // what it held goes now, not when the index is given out again
        _strings[i] = '';
        _bytes[i] = _noBytes;
        _maxWidth[i] = 0;
      }
    }
    _rehash(_slots.length);
    _sweeps++;
    assert(() {
      _freeMarks = Uint8List(n);
      for (final i in _free) {
        _freeMarks![i] = 1;
      }
      return true;
    }(), 'free marks');
  }

  static int _hash(String s, int start, int end) {
    var h = 0x811C9DC5;
    for (var i = start; i < end; i++) {
      h = ((h ^ s.codeUnitAt(i)) * 0x01000193) & 0x3FFFFFFF;
    }
    return h;
  }

  /// [_slots] made anew, [size] of them, of the clusters in use.
  void _rehash(int size) {
    _slots = Int32List(size);
    fillI32(_slots, 0, size, -1);
    final mask = size - 1;
    for (var i = 0; i < _strings.length; i++) {
      final t = _strings[i];
      if (t.isEmpty) {
        continue; // freed
      }
      var sl = _hash(t, 0, t.length) & mask;
      while (_slots[sl] >= 0) {
        sl = (sl + 1) & mask;
      }
      _slots[sl] = i;
    }
  }

  /// [glyph], asserted not to be an id a sweep freed and no cluster has
  /// again.
  @pragma('vm:prefer-inline')
  int _kept(int glyph) {
    assert(
      () {
        final marks = _freeMarks;
        final i = (glyph & kGlyphMask) - kFirstInterned;
        return marks == null || i < 0 || i >= marks.length || marks[i] == 0;
      }(),
      'glyph ${glyph & kGlyphMask} was freed by a sweep: a glyph id kept '
      'from one frame to the next is made again when GlyphTable.sweeps '
      'changes',
    );
    return glyph;
  }

  /// [intern] of the code units `u[start, end)`: a String made only for a
  /// cluster not interned yet.
  int internUnits(Uint16List u, int start, int end) {
    final mask = _slots.length - 1;
    var h = 0x811C9DC5;
    for (var i = start; i < end; i++) {
      h = ((h ^ u[i]) * 0x01000193) & 0x3FFFFFFF;
    }
    var slot = h & mask;
    final len = end - start;
    while (true) {
      final idx = _slots[slot];
      if (idx < 0) {
        break;
      }
      final cand = _strings[idx];
      if (cand.length == len) {
        var eq = true;
        for (var k = 0; k < len; k++) {
          if (cand.codeUnitAt(k) != u[start + k]) {
            eq = false;
            break;
          }
        }
        if (eq) {
          return kFirstInterned + idx;
        }
      }
      slot = (slot + 1) & mask;
    }
    return intern(String.fromCharCodes(u, start, end), 0, len);
  }

  /// The id of the cluster `s.substring(start, end)`, interned on its
  /// first sighting, which is the only one that allocates (the cluster's
  /// string and its UTF-8 bytes).
  ///
  /// In the rare table that holds more clusters in use than a cell has
  /// room for ids (15 million: the cells of no screen hold so many), the
  /// cluster is U+FFFD, the replacement character, rather than an error.
  int intern(String s, int start, int end) {
    final mask = _slots.length - 1;
    var slot = _hash(s, start, end) & mask;
    final len = end - start;
    while (true) {
      final idx = _slots[slot];
      if (idx < 0) {
        break;
      }
      final cand = _strings[idx];
      if (cand.length == len) {
        var eq = true;
        for (var k = 0; k < len; k++) {
          if (cand.codeUnitAt(k) != s.codeUnitAt(start + k)) {
            eq = false;
            break;
          }
        }
        if (eq) {
          return kFirstInterned + idx;
        }
      }
      slot = (slot + 1) & mask;
    }
    final int idx;
    final str = s.substring(start, end);
    if (_free.isNotEmpty) {
      idx = _free.removeLast();
      _strings[idx] = str;
      _bytes[idx] = utf8.encode(str);
      _maxWidth[idx] = maxRenderWidth(str, 0, str.length);
      assert(() {
        _freeMarks![idx] = 0;
        return true;
      }(), 'free marks');
    } else {
      idx = _strings.length;
      if (kFirstInterned + idx > kGlyphMask) {
        // the id would run into the flag bits
        return 0xFFFD;
      }
      _strings.add(str);
      _bytes.add(utf8.encode(str));
      _maxWidth.add(maxRenderWidth(str, 0, str.length));
    }
    if (live * 2 > _slots.length) {
      _rehash(_slots.length * 2);
    } else {
      _slots[slot] = idx;
    }
    return kFirstInterned + idx;
  }

  /// UTF-8 bytes of an interned glyph id (>= [kFirstInterned]).
  @pragma('vm:prefer-inline')
  Uint8List bytesOf(int glyph) => _bytes[_kept(glyph) - kFirstInterned];

  /// The widest any terminal may render [glyph] (an uncertain glyph can
  /// overflow its cells up to this many columns).
  int maxWidthOf(int glyph) {
    final g = glyph & kGlyphMask;
    if (g < kFirstInterned) {
      return 2;
    }
    return _maxWidth[_kept(g) - kFirstInterned];
  }

  /// The text of any glyph id.
  String stringOf(int glyph) {
    final g = glyph & kGlyphMask;
    if (g < kFirstInterned) {
      return String.fromCharCode(g);
    }
    return _strings[_kept(g) - kFirstInterned];
  }
}

/// A grid of cells plus per-row damage (the span of columns written since
/// the last present). Damage is recorded by the drawing primitives
/// themselves, so a frame is diffed in O(changed area) without the widget
/// layer having to compute dirty rectangles correctly.
///
/// What keeps cells of a [Surface] from one frame to the next beyond the
/// surface itself (an effect's cells under it, a cross-fade's of what was
/// there): kept by [Surface.keep], its glyphs and styles are marked in a
/// sweep ([GlyphTable.sweep], [StyleTable.sweep]) as the surface's are.
abstract interface class CellKeeper {
  /// Marks the glyph word ([glyph]) and the style ([style]) of every cell
  /// it keeps.
  void markCells(
    void Function(int glyph) glyph,
    void Function(StyleId style) style,
  );
}

/// A [Canvas] draws on it; the [Presenter] compares its damaged spans with
/// what the terminal shows, writes the difference, and clears the damage
/// ([clearDamage]). Cells are indexed `y * width + x`.
///
/// ```dart
/// final surface = Surface(10, 2);
/// final styles = StyleTable();
/// final pen = styles.pen(const Pen());
/// Canvas(surface, styles, GlyphTable()).text(0, 1, 'hi', pen);
/// print(surface.glyphAt(1 * surface.width + 0) & kGlyphMask); // 104, 'h'
/// print(surface.dirtyHi[1]); // 10: every cell is damaged when made
/// ```
final class Surface {
  /// A surface [width] x [height] cells, blank in style 0 and damaged
  /// whole.
  Surface(int width, int height)
    : _width = width,
      _height = height,
      _words = Uint64List(width * height),
      _dirtyLo = Int32List(height),
      _dirtyHi = Int32List(height) {
    fillU64(_words, 0, _words.length, kBlank);
    markAllDirty();
  }

  /// How many cells wide the surface is; [resize] changes it.
  int get width => _width;
  int _width;

  // what keeps cells of it beyond it
  final _keepers = <CellKeeper>{};

  /// Has a sweep mark what [keeper] keeps of the surface's cells, as it
  /// marks the surface's ([Screen.sweepIfDue]), until it is [release]d.
  void keep(CellKeeper keeper) => _keepers.add(keeper);

  /// Marks no more what [keeper] keeps ([keep]).
  void release(CellKeeper keeper) => _keepers.remove(keeper);

  /// Marks the glyph word and the style of every cell, its own and those
  /// its keepers keep ([keep]).
  void markCells(
    void Function(int glyph) glyph,
    void Function(StyleId style) style,
  ) {
    final c = _words;
    for (var i = 0; i < c.length; i++) {
      glyph(c.g(i));
      style(StyleId(c.s(i)));
    }
    markKept(glyph, style);
  }

  /// [markCells] of what the keepers keep ([keep]) only, not the cells of
  /// the surface itself (whose [words] a sweep reads as one row:
  /// [GlyphTable.sweepWordRows], [StyleTable.sweepWordRows]).
  void markKept(
    void Function(int glyph) glyph,
    void Function(StyleId style) style,
  ) {
    for (final keeper in _keepers) {
      keeper.markCells(glyph, style);
    }
  }

  /// How many rows tall the surface is; [resize] changes it.
  int get height => _height;
  int _height;

  /// One word per cell, row after row: the glyph and flags ([kGlyphMask],
  /// [kWide], [kCont], [kUncertain], [kSkip]) in the low 32 bits and the
  /// style id in the high 32 bits.
  Uint64List get words => _words;
  Uint64List _words;

  /// The glyph and flags of cell [i] (`y * width + x`): the glyph id
  /// (`& kGlyphMask`) with [kWide], [kCont], [kUncertain] or [kSkip].
  @pragma('vm:prefer-inline')
  int glyphAt(int i) => _words[i] & 0xFFFFFFFF;

  /// The style id of cell [i], in the [StyleTable] of the canvas.
  @pragma('vm:prefer-inline')
  int styleAt(int i) => _words[i] >>> 32;

  /// Sets the glyph and flags of cell [i], keeping its style. A wide glyph's
  /// halves are the caller's ([breakWideAt]), and the damage too
  /// ([markDirty]).
  @pragma('vm:prefer-inline')
  void setGlyphAt(int i, int glyph) {
    _words.setG(i, glyph);
  }

  /// Sets the style id of cell [i], keeping its glyph; the damage is the
  /// caller's ([markDirty]).
  @pragma('vm:prefer-inline')
  void setStyleAt(int i, int style) {
    _words.setS(i, style);
  }

  /// The first damaged column of each row: the damage is
  /// `[dirtyLo, dirtyHi)`, none when `dirtyLo >= dirtyHi`.
  Int32List get dirtyLo => _dirtyLo;
  Int32List _dirtyLo;

  /// The column after the last damaged one of each row (see [dirtyLo]).
  Int32List get dirtyHi => _dirtyHi;
  Int32List _dirtyHi;

  /// Moves recorded by [scrollRows] / [scrollRect] since the last present,
  /// as flat (top, bottom, n, x0, x1) tuples. The presenter replays them as
  /// hardware scrolls; if it can't, it re-diffs the moved rows instead.
  final List<int> pendingScrolls = _IntBuffer();

  /// The images shown in reserved cells ([Canvas.image]), oldest first.
  /// They move with [scrollRows] and [scrollRect] (one the move cuts
  /// through is dropped), and go with [resize] and [clear]; the presenter
  /// drops one whose cells were drawn over.
  final images = <ImagePlacement>[];

  /// Adds [p]: one of [images] of the same image in the same cells takes
  /// in the cells [p] shows (an image painted piece by piece, as a scroll
  /// view paints the rows a scroll exposed), others it is drawn over go.
  void place(ImagePlacement p) {
    for (var i = images.length - 1; i >= 0; i--) {
      final q = images[i];
      if (identical(q.image, p.image) &&
          q.x == p.x &&
          q.y == p.y &&
          q.cols == p.cols &&
          q.rows == p.rows) {
        p
          ..left = q.left < p.left ? q.left : p.left
          ..top = q.top < p.top ? q.top : p.top
          ..right = q.right > p.right ? q.right : p.right
          ..bottom = q.bottom > p.bottom ? q.bottom : p.bottom;
        images.removeAt(i);
      } else if (q.overlaps(p)) {
        images.removeAt(i);
      }
    }
    images.add(p);
  }

  /// Makes the surface [w] x [h] cells, blank and damaged whole, with no
  /// moves or images; does nothing when that is its size.
  void resize(int w, int h) {
    if (w == width && h == height) {
      return;
    }
    _width = w;
    _height = h;
    _words = Uint64List(w * h);
    fillU64(_words, 0, w * h, kBlank);
    _dirtyLo = Int32List(h);
    _dirtyHi = Int32List(h);
    pendingScrolls.clear();
    images.clear();
    markAllDirty();
  }

  /// Blank every cell with [style] and damage everything.
  void clear([StyleId style = StyleId.base]) {
    fillU64(_words, 0, _words.length, packCell(kBlank, style.value));
    pendingScrolls.clear();
    images.clear();
    markAllDirty();
  }

  /// Damages every cell, so the next present compares them all.
  void markAllDirty() {
    fillI32(dirtyLo, 0, height, 0);
    fillI32(dirtyHi, 0, height, width);
  }

  /// Damages columns [x0, x1) of row [y]: the row's damage grows to span
  /// them and what it had.
  @pragma('vm:prefer-inline')
  void markDirty(int y, int x0, int x1) {
    final lo = dirtyLo[y];
    final hi = dirtyHi[y];
    if (lo >= hi) {
      dirtyLo[y] = x0;
      dirtyHi[y] = x1;
      return;
    }
    if (x0 < lo) {
      dirtyLo[y] = x0;
    }
    if (x1 > hi) {
      dirtyHi[y] = x1;
    }
  }

  /// Clears the damage of every row and forgets the recorded moves, as
  /// the presenter does once a frame is written.
  void clearDamage() {
    // one copy of as many zeros each, where filling them (fillI32) takes
    // 16 stores and a copy per doubling: this runs for every frame
    final h = height;
    var zeros = _zeros;
    if (zeros.length < h) {
      zeros = _zeros = Int32List(h);
    }
    dirtyLo.setRange(0, h, zeros);
    dirtyHi.setRange(0, h, zeros);
    pendingScrolls.clear();
  }

  /// Zeros, as many as the tallest surface has rows, that [clearDamage]
  /// copies.
  static var _zeros = Int32List(0);

  /// Breaks the wide glyph that cell [x] (on the row starting at [rowBase])
  /// is a half of, by blanking the *other* half. Returns the column of the
  /// modified partner, or -1.
  @pragma('vm:prefer-inline')
  int breakWideAt(int rowBase, int x) {
    final i = rowBase + x;
    final c = _words.g(i);
    if ((c & kCont) != 0) {
      if (x > 0 && (_words.g(i - 1) & kWide) != 0) {
        _words.setG(i - 1, kBlank);
        return x - 1;
      }
    } else if ((c & kWide) != 0) {
      if (x + 1 < width && (_words.g(i + 1) & kCont) != 0) {
        _words.setG(i + 1, kBlank);
        return x + 1;
      }
    }
    return -1;
  }

  /// Debug check, for an `assert`: every two-column glyph in the damaged
  /// cells of the surface, and one column beside them, is whole, a [kWide]
  /// cell followed by a [kCont] cell, and no [kCont] cell stands without a
  /// [kWide] before it. A glyph cut by the surface edge or a clip is blanked
  /// by the canvas, so none is legal at the last column or at column 0.
  /// Each split half found is blanked, so that the presenter's diff stays in
  /// step with the terminal, and [report] is called with a message naming
  /// the row and column; returns true, for the `assert`.
  ///
  /// A painter that writes [Surface.words] itself, and splits a wide glyph,
  /// would show half of it in the terminal, and the presenter's diff would be
  /// out of step with the terminal until a full repaint.
  bool debugRepairWide(void Function(String message) report) {
    final w = width;
    final c = _words;
    for (var y = 0; y < height; y++) {
      final hi0 = dirtyHi[y];
      var lo = dirtyLo[y];
      if (lo >= hi0) {
        continue;
      }
      lo = lo > 0 ? lo - 1 : 0;
      final hi = hi0 < w ? hi0 + 1 : w;
      final row = y * w;
      for (var x = lo; x < hi; x++) {
        final cell = c.g(row + x);
        if ((cell & kWide) != 0 &&
            (x + 1 >= w || (c.g(row + x + 1) & kCont) == 0)) {
          report(
            'A wide glyph at column $x of row $y has no continuation cell '
            '${x + 1 >= w ? '(it is at the last column)' : 'after it'}: '
            'a painter that writes Surface.words directly split it. Use '
            'Surface.breakWideAt before overwriting either half of a wide '
            'glyph, or blank the glyph whole.',
          );
          c.setG(row + x, kBlank);
          markDirty(y, x, x + 1);
        } else if ((cell & kCont) != 0 &&
            (x == 0 || (c.g(row + x - 1) & kWide) == 0)) {
          report(
            'A continuation cell at column $x of row $y has no wide glyph '
            'before it: a painter that writes Surface.words directly '
            'overwrote the first half of a wide glyph. Use '
            'Surface.breakWideAt before overwriting either half of a wide '
            'glyph, or blank the glyph whole.',
          );
          c.setG(row + x, kBlank);
          markDirty(y, x, x + 1);
        }
      }
    }
    return true;
  }

  /// Moves the content of rows [rowTop, rowBottom) up by [n] rows (down
  /// when negative); exposed rows become blank with [style]. This is how a
  /// scrolling view avoids repainting content that only moved: the damage
  /// moves with the rows, only the exposed rows are damaged, and the move is
  /// recorded so the presenter scrolls the terminal in hardware too.
  void scrollRows(
    int rowTop,
    int rowBottom,
    int n, [
    StyleId style = StyleId.base,
  ]) {
    final top = rowTop < 0 ? 0 : rowTop;
    final bottom = rowBottom > height ? height : rowBottom;
    if (n == 0 || top >= bottom) {
      return;
    }
    final w = width;
    final k = n.abs();
    if (images.isNotEmpty) {
      _scrollImages(0, w, top, bottom, n);
    }
    if (k >= bottom - top) {
      fillU64(_words, top * w, bottom * w, packCell(kBlank, style.value));
      for (var y = top; y < bottom; y++) {
        markDirty(y, 0, w);
      }
      return; // nothing survives: a plain repaint, not a scroll
    }
    if (n > 0) {
      _words.setRange(top * w, (bottom - k) * w, _words, (top + k) * w);
      dirtyLo.setRange(top, bottom - k, dirtyLo, top + k);
      dirtyHi.setRange(top, bottom - k, dirtyHi, top + k);
      fillU64(
        _words,
        (bottom - k) * w,
        bottom * w,
        packCell(kBlank, style.value),
      );
      for (var y = bottom - k; y < bottom; y++) {
        dirtyLo[y] = 0;
        dirtyHi[y] = w;
      }
    } else {
      for (var y = bottom - 1; y >= top + k; y--) {
        _words.setRange(y * w, y * w + w, _words, (y - k) * w);
        dirtyLo[y] = dirtyLo[y - k];
        dirtyHi[y] = dirtyHi[y - k];
      }
      fillU64(_words, top * w, (top + k) * w, packCell(kBlank, style.value));
      for (var y = top; y < top + k; y++) {
        dirtyLo[y] = 0;
        dirtyHi[y] = w;
      }
    }
    pendingScrolls
      ..add(top)
      ..add(bottom)
      ..add(n)
      ..add(0)
      ..add(width);
  }

  /// Moves the content of the rectangle columns [left, right) x rows
  /// [rowTop, rowBottom) up by [n] rows (down when negative), like
  /// [scrollRows] but for a scroll view that doesn't span the whole width (a
  /// side panel, a list inside a border). Wide glyphs cut by the rectangle's
  /// left/right edges are broken (both halves blanked) first. The move is
  /// recorded; the presenter replays it with DECSLRM margins where the
  /// terminal has them.
  void scrollRect(
    int left,
    int right,
    int rowTop,
    int rowBottom,
    int n, [
    StyleId style = StyleId.base,
  ]) {
    final x0 = left < 0 ? 0 : left;
    final x1 = right > width ? width : right;
    final top = rowTop < 0 ? 0 : rowTop;
    final bottom = rowBottom > height ? height : rowBottom;
    if (x0 == 0 && x1 == width) {
      scrollRows(top, bottom, n, style);
      return;
    }
    if (n == 0 || top >= bottom || x0 >= x1) {
      return;
    }
    final w = width;
    final k = n.abs();
    if (images.isNotEmpty) {
      _scrollImages(x0, x1, top, bottom, n);
    }
    for (var y = top; y < bottom; y++) {
      _breakEdge(y, x0);
      _breakEdge(y, x1);
    }
    if (k >= bottom - top) {
      for (var y = top; y < bottom; y++) {
        fillU64(_words, y * w + x0, y * w + x1, packCell(kBlank, style.value));
        markDirty(y, x0, x1);
      }
      return;
    }
    // the damage inside the rectangle moves with its cells (each row's
    // read before it is written over: rows in the order they are
    // written), that beside it stays, and the exposed rows are damaged
    if (n > 0) {
      for (var y = top; y < bottom - k; y++) {
        _words.setRange(y * w + x0, y * w + x1, _words, (y + k) * w + x0);
        _moveDamage(y, y + k, x0, x1);
      }
      for (var y = bottom - k; y < bottom; y++) {
        fillU64(_words, y * w + x0, y * w + x1, packCell(kBlank, style.value));
        _moveDamage(y, -1, x0, x1);
      }
    } else {
      for (var y = bottom - 1; y >= top + k; y--) {
        _words.setRange(y * w + x0, y * w + x1, _words, (y - k) * w + x0);
        _moveDamage(y, y - k, x0, x1);
      }
      for (var y = top; y < top + k; y++) {
        fillU64(_words, y * w + x0, y * w + x1, packCell(kBlank, style.value));
        _moveDamage(y, -1, x0, x1);
      }
    }
    pendingScrolls
      ..add(top)
      ..add(bottom)
      ..add(n)
      ..add(x0)
      ..add(x1);
  }

  /// Row [y]'s damage after columns [x0, x1) of row [from] moved into it
  /// (-1: they were blanked, all damage): the span over what of its own
  /// lies beside the columns and what of [from]'s lies inside them.
  @pragma('vm:prefer-inline')
  void _moveDamage(int y, int from, int x0, int x1) {
    var lo = dirtyLo[y];
    var hi = dirtyHi[y];
    if (lo < hi && lo >= x0 && hi <= x1) {
      lo = hi = 0; // all of it inside: moved away
    }
    // beside: what of [lo, hi) is outside [x0, x1), as one span
    else if (lo < hi) {
      if (lo >= x0) {
        lo = lo > x1 ? lo : x1; // only the part right of it
      } else if (hi <= x1) {
        hi = hi < x0 ? hi : x0; // only the part left of it
      }
    }
    int a;
    int b;
    if (from < 0) {
      a = x0;
      b = x1;
    } else {
      a = dirtyLo[from];
      b = dirtyHi[from];
      if (a < x0) {
        a = x0;
      }
      if (b > x1) {
        b = x1;
      }
    }
    if (a < b) {
      if (lo >= hi) {
        lo = a;
        hi = b;
      } else {
        if (a < lo) {
          lo = a;
        }
        if (b > hi) {
          hi = b;
        }
      }
    }
    dirtyLo[y] = lo;
    dirtyHi[y] = hi;
  }

  /// Moves the images shown in columns [x0, x1) of rows [top, bottom) up
  /// by [n] rows (down when negative), as their cells move: what leaves the
  /// rows is no longer shown, and one shown across their edges goes.
  @pragma('vm:never-inline')
  void _scrollImages(int x0, int x1, int top, int bottom, int n) {
    for (var i = images.length - 1; i >= 0; i--) {
      final p = images[i];
      if (p.right <= x0 || p.left >= x1 || p.bottom <= top || p.top >= bottom) {
        continue;
      }
      if (p.left < x0 || p.right > x1 || p.top < top || p.bottom > bottom) {
        images.removeAt(i);
        continue;
      }
      p
        ..y -= n
        ..top = p.top - n < top ? top : p.top - n
        ..bottom = p.bottom - n > bottom ? bottom : p.bottom - n;
      if (p.top >= p.bottom) {
        images.removeAt(i);
      }
    }
  }

  /// A wide glyph whose halves are on both sides of the column boundary
  /// [x] (between x - 1 and x) is blanked entirely.
  void _breakEdge(int y, int x) {
    if (x <= 0 || x >= width) {
      return;
    }
    final i = y * width + x;
    if ((_words.g(i) & kCont) != 0) {
      _words
        ..setG(i - 1, kBlank)
        ..setG(i, kBlank);
      markDirty(y, x - 1, x + 1);
    }
  }

  /// Copies the rectangle of [src] at (sx, sy, w, h) to (dx, dy) of this
  /// surface (layer compositing). Wide glyphs cut by the rectangle edges are
  /// replaced by blanks. [src] may be this surface, rectangles overlapping:
  /// the source rectangle is then copied to a surface of its own first.
  void blit(Surface src, int sx, int sy, int w, int h, int dx, int dy) {
    if (identical(src, this)) {
      // rows are copied one by one and wide glyphs at the destination are
      // broken before the source is read: copy the source rectangle (the
      // part on the surface) first
      final sx0 = sx < 0 ? 0 : sx;
      final sy0 = sy < 0 ? 0 : sy;
      final sx1 = sx + w > width ? width : sx + w;
      final sy1 = sy + h > height ? height : sy + h;
      if (sx0 >= sx1 || sy0 >= sy1) {
        return;
      }
      final part = Surface(sx1 - sx0, sy1 - sy0)
        ..blit(this, sx0, sy0, sx1 - sx0, sy1 - sy0, 0, 0);
      blit(part, 0, 0, part.width, part.height, dx + sx0 - sx, dy + sy0 - sy);
      return;
    }
    for (var row = 0; row < h; row++) {
      final ty = dy + row;
      final syy = sy + row;
      if (ty < 0 || ty >= height || syy < 0 || syy >= src.height) {
        continue;
      }
      var x0 = 0;
      var x1 = w;
      if (dx + x0 < 0) {
        x0 = -dx;
      }
      if (dx + x1 > width) {
        x1 = width - dx;
      }
      if (sx + x0 < 0) {
        x0 = -sx;
      }
      if (sx + x1 > src.width) {
        x1 = src.width - sx;
      }
      if (x0 >= x1) {
        continue;
      }
      final tb = ty * width;
      final sb = syy * src.width;
      var lo = dx + x0;
      var hi = dx + x1;
      // a partner blanked at either edge may lie on either side
      for (var k = 0; k < 2; k++) {
        final p = breakWideAt(tb, k == 0 ? dx + x0 : dx + x1 - 1);
        if (p >= 0 && p < lo) {
          lo = p;
        }
        if (p >= hi) {
          hi = p + 1;
        }
      }
      _words.setRange(tb + dx + x0, tb + dx + x1, src._words, sb + sx + x0);
      // halves cut by the copy edges
      if ((_words.g(tb + dx + x0) & kCont) != 0) {
        _words.setG(tb + dx + x0, kBlank);
      }
      if ((_words.g(tb + dx + x1 - 1) & kWide) != 0) {
        _words.setG(tb + dx + x1 - 1, kBlank);
      }
      markDirty(ty, lo, hi);
    }
  }
}

/// A growable list of ints that keeps its storage when cleared (a growable
/// list's `clear` gives its backing array up, so a list cleared every frame
/// grows anew each).
final class _IntBuffer extends ListBase<int> {
  var _items = Int32List(32);
  var _length = 0;

  @override
  int get length => _length;

  @override
  set length(int n) {
    if (n > _items.length) {
      _items = Int32List(n)..setRange(0, _length, _items);
    } else if (n > _length) {
      _items.fillRange(_length, n, 0);
    }
    _length = n;
  }

  @override
  int operator [](int i) {
    RangeError.checkValidIndex(i, this);
    return _items[i];
  }

  @override
  void operator []=(int i, int v) {
    RangeError.checkValidIndex(i, this);
    _items[i] = v;
  }

  @override
  void add(int v) {
    if (_length == _items.length) {
      _items = Int32List(_length * 2)..setRange(0, _length, _items);
    }
    _items[_length++] = v;
  }

  @override
  void clear() {
    _length = 0;
  }
}
