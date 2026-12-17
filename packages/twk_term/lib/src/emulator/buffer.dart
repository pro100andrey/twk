/// Rows of cells (screen and scrollback), the scrollback's ring and the
/// rewrapping of rows for a new width.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart'
    show GlyphTable, StyleId, kBlank, kCont, kWide;

/// The low half of a cell's word: its glyph word.
const kGlyphWord = 0xFFFFFFFF;

/// The high half of a cell's word: its style id, shifted.
const int kStyleWord = ~kGlyphWord;

/// The word of a cell of [glyph] (a glyph word, flags and all) in style
/// id [style].
@pragma('vm:prefer-inline')
@pragma('wasm:prefer-inline')
int cellWord(int glyph, int style) => glyph | style << 32;

/// [list]'s `[from, to)` set to [value]: a loop of stores, as fillRange on
/// the VM, but under dart2wasm fillRange boxes [value] per element.
@pragma('vm:prefer-inline')
@pragma('wasm:prefer-inline')
void fillWords(Uint64List list, int from, int to, int value) {
  for (var i = from; i < to; i++) {
    list[i] = value;
  }
}

/// One row of the screen or of the scrollback: per column one word, its
/// low half the glyph word (a glyph id with `kWide` on the leading half of
/// a two-column glyph, `kCont` on its trailing half and `kUncertain` where
/// terminals disagree about its width) and its high half the style id
/// ([cellWord]), so that a printed cell is one store, as in Ghostty.
final class TerminalLine {
  /// A line of [width] blank cells in [style], [StyleId.base] by default.
  TerminalLine(int width, [StyleId style = StyleId.base])
    : _w = Uint64List(width),
      used = width {
    if (style == StyleId.base) {
      used = 0;
      if (width <= lazyMin) {
        _clearAll(width);
      } else {
        stale = width; // the zeros of a new list, blanks once written
      }
    } else {
      fillWords(_w, 0, width, cellWord(kBlank, style.value));
    }
  }

  Uint64List _w;

  /// Columns `[0, stale)` of the storage hold what was written before the
  /// line was cleared and are blanks in the default style, not yet written
  /// as such: a line fed through the print loop overwrites them, and
  /// [words] writes them out. Non-zero only where [used] is 0.
  var stale = 0;

  /// The lines [clear] blanks lazily from this many written columns on.
  static const lazyMin = 16;

  /// The word of each column ([cellWord]): the blanks of a cleared line
  /// written out first.
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  Uint64List get words {
    if (stale != 0) {
      _settle();
    }
    return _w;
  }

  set words(Uint64List value) {
    stale = 0;
    _w = value;
  }

  void _settle() {
    final s = stale;
    stale = 0;
    _clearAll(s);
  }

  /// [words] for text written from column [from] on: where that is 0 the
  /// stale blanks are left for [wrote] to settle past the text, else all
  /// are written out now.
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  Uint64List wordsFrom(int from) {
    if (stale != 0 && from != 0) {
      _settle();
    }
    return _w;
  }

  /// Text was written up to column [end] ([wordsFrom] was 0): [touch], and
  /// the stale blanks the text did not overwrite written out.
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  void wrote(int end) {
    if (end > used) {
      used = end;
      // stale blanks mean [used] was 0 (any write raises it past 0)
      final s = stale;
      if (s != 0) {
        stale = 0;
        if (s > end) {
          _clearFrom(end, s);
        }
      }
    }
  }

  void _clearFrom(int from, int to) {
    if (to - from <= 16) {
      for (var x = from; x < to; x++) {
        _w[x] = kBlank;
      }
    } else {
      if (_blanks.length < to - from) {
        _blanks = _blankWords(to - from);
      }
      _w.setRange(from, to, _blanks);
    }
  }

  /// The glyph word of column [x].
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  int glyphAt(int x) => words[x] & kGlyphWord;

  /// The style id of column [x].
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  int styleAt(int x) => words[x] >>> 32;

  /// Column [x]'s glyph word [glyph], its style kept.
  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  void setGlyph(int x, int glyph) {
    words[x] = (words[x] & kStyleWord) | glyph;
  }

  /// The text runs on into the next line: the line was wrapped here, not
  /// ended.
  var wrapped = false;

  /// How many columns the line has.
  int get width => _w.length;

  /// Every column from here on is a blank in the default style: an upper
  /// bound of the columns written, which [clear] alone has to blank. A
  /// writer of [words] past it raises it ([touch]).
  int used;

  /// Whether every column from [used] on is a blank in the default style.
  bool get debugUsedHolds {
    for (var x = used; x < words.length; x++) {
      if (words[x] != kBlank) {
        return false;
      }
    }
    return used >= 0 && used <= words.length;
  }

  /// [used] at least [end].
  void touch(int end) {
    if (end > used) {
      used = end;
    }
  }

  /// Every cell blank in [style], not wrapped.
  void clear(StyleId style) {
    if (style == StyleId.base) {
      // only what was written: a recycled line of one character costs one
      final u = used;
      if (u <= lazyMin) {
        for (var x = 0; x < u; x++) {
          _w[x] = kBlank;
        }
      } else {
        // written out by whoever needs the cells (a line of text feeding
        // through the print loop overwrites them)
        stale = u;
      }
      used = 0;
    } else {
      stale = 0;
      fillWords(_w, 0, _w.length, cellWord(kBlank, style.value));
      used = _w.length;
    }
    wrapped = false;
  }

  void _clearAll(int n) {
    if (_blanks.length < n) {
      _blanks = _blankWords(n);
    }
    // a block copy: fillWords is a loop of stores
    _w.setRange(0, n, _blanks);
  }

  static var _blanks = Uint64List(0);

  /// [n] blank words (kept out of line: inlined into the clearing paths,
  /// the loop costs them instructions).
  @pragma('vm:never-inline')
  @pragma('wasm:never-inline')
  static Uint64List _blankWords(int n) {
    final words = Uint64List(n);
    fillWords(words, 0, n, kBlank);
    return words;
  }

  /// Cells [from, to) blank in [style]; a two-column glyph cut by either
  /// end is blanked whole.
  void erase(int from, int to, StyleId style) {
    final w = words.length;
    var a = from < 0 ? 0 : from;
    var b = to > w ? w : to;
    if (a >= b) {
      return;
    }
    if (a > 0 && (words[a] & kCont) != 0) {
      a--;
    }
    if (b < w && (words[b] & kCont) != 0) {
      b++;
    }
    fillWords(words, a, b, cellWord(kBlank, style.value));
    if (style != StyleId.base) {
      touch(b);
    } else if (b >= used && a < used) {
      used = a;
    }
  }

  /// Blanks whatever two-column glyph column [x] is a half of.
  void breakWide(int x) {
    final c = words[x];
    if ((c & kCont) != 0) {
      if (x > 0) {
        setGlyph(x - 1, kBlank);
      }
      setGlyph(x, kBlank);
    } else if ((c & kWide) != 0) {
      setGlyph(x, kBlank);
      if (x + 1 < words.length) {
        setGlyph(x + 1, kBlank);
      }
    }
  }

  /// Cut or padded with blanks in [style] to [width] columns; a two-column
  /// glyph cut by the new edge is blanked.
  void resize(int width, StyleId style) {
    final old = words.length;
    if (width == old) {
      return;
    }
    final c = Uint64List(width);
    final keep = width < old ? width : old;
    c.setRange(0, keep, words);
    words = c;
    if (width > old) {
      fillWords(c, old, width, cellWord(kBlank, style.value));
      if (style != StyleId.base) {
        used = width;
      }
    } else {
      if (width > 0 && (c[width - 1] & kWide) != 0) {
        setGlyph(width - 1, kBlank);
      }
      if (used > width) {
        used = width;
      }
    }
  }

  /// Columns up to the last cell that isn't a blank in the default style.
  int get contentWidth {
    var n = words.length;
    while (n > 0 && words[n - 1] == kBlank) {
      n--;
    }
    return n;
  }

  /// The line as text, a two-column glyph once, the blanks at its end
  /// left out.
  String text(GlyphTable glyphs) {
    final sb = StringBuffer();
    var n = words.length;
    while (n > 0 && (words[n - 1] & kGlyphWord) == kBlank) {
      n--;
    }
    for (var x = 0; x < n; x++) {
      final c = words[x] & kGlyphWord;
      if ((c & kCont) == 0) {
        sb.write(glyphs.stringOf(c));
      }
    }
    return sb.toString();
  }
}

/// [lines] rewrapped to [width] columns: each run of lines that ended
/// wrapped is joined with the line after it and split again where [width]
/// ends it, a two-column glyph that would be cut going to the next line
/// whole. The blanks a wrapped line ends with before a two-column glyph
/// (it didn't fit) are dropped, and so are those in the default style at
/// the end of each run. The position ([cursorLine], [cursorCol]) is
/// followed: it comes back with the new lines, its column [width] when it
/// is past the last column of a full line (a wrap pending there).
(List<TerminalLine>, int, int) reflow(
  List<TerminalLine> lines,
  int width,
  int cursorLine,
  int cursorCol,
) {
  final out = <TerminalLine>[];
  var newLine = 0;
  var newCol = 0;
  var words = Uint64List(256);
  for (var i = 0; i < lines.length;) {
    var j = i;
    while (j < lines.length - 1 && lines[j].wrapped) {
      j++;
    }
    // the run's cells, joined
    var n = 0;
    var cursorAt = -1;
    for (var k = i; k <= j; k++) {
      final line = lines[k];
      var len = k < j ? line.width : line.contentWidth;
      if (k < j &&
          len > 0 &&
          line.glyphAt(len - 1) == kBlank &&
          (lines[k + 1].words.isNotEmpty &&
              (lines[k + 1].words[0] & kWide) != 0)) {
        len--; // the blank a glyph too wide for the end left
      }
      if (k == cursorLine) {
        cursorAt = n + cursorCol;
      }
      if (n + len > words.length) {
        words = Uint64List((n + len) * 2)..setRange(0, n, words);
      }
      words.setRange(n, n + len, line.words);
      n += len;
    }
    // split again
    var line = TerminalLine(width);
    var col = 0;
    var found = cursorAt < 0;
    for (var s = 0; s < n; s++) {
      final word = words[s];
      final c = word & kGlyphWord;
      if ((c & kCont) != 0) {
        continue;
      }
      final w = (c & kWide) != 0 && width > 1 ? 2 : 1;
      if (col + w > width) {
        line
          ..wrapped = true
          ..used = col;
        out.add(line);
        line = TerminalLine(width);
        col = 0;
      }
      if (!found && s >= cursorAt) {
        found = true;
        newLine = out.length;
        newCol = col;
      }
      final style = word & kStyleWord;
      if (w == 2) {
        line.words[col] = word;
        line.words[col + 1] = kCont | style;
      } else {
        line.words[col] = (c & kWide) != 0 ? kBlank | style : word;
      }
      col += w;
    }
    if (!found) {
      // past the text: as far past the end of its last line
      newLine = out.length;
      newCol = col + cursorAt - n;
      if (newCol > width) {
        newCol = width;
      }
    }
    out.add(line..used = col);
    i = j + 1;
  }
  return (out, newLine, newCol);
}
