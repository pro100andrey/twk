/// Fast range fills for typed lists.
///
/// `fillRange` on a typed list is a plain element loop, while `setRange`
/// between ranges of the same typed list is a `memmove`. Filling a short
/// seed and doubling it with `setRange` is several times faster for a row
/// and tens of times faster for a whole screen.
library;

import 'dart:typed_data';

import 'surface.dart' show kBlank;

const _seed = 16;

/// Sets `a[start, end)` to [value].
@pragma('vm:prefer-inline')
void fillI32(Int32List a, int start, int end, int value) {
  final n = end - start;
  if (n <= 2 * _seed) {
    for (var i = start; i < end; i++) {
      a[i] = value;
    }
    return;
  }
  for (var i = start; i < start + _seed; i++) {
    a[i] = value;
  }
  var filled = _seed;
  while (filled < n) {
    final c = filled < n - filled ? filled : n - filled;
    a.setRange(start + filled, start + filled + c, a, start);
    filled += c;
  }
}

// ---------------------------------------------------------------- words --
// Cells as one 64-bit word each (see `packCell`): the glyph in the low half,
// the style in the high half.

/// Sets `a[start, end)` to [value].
@pragma('vm:prefer-inline')
void fillU64(Uint64List a, int start, int end, int value) {
  final n = end - start;
  if (n <= 2 * _seed) {
    for (var i = start; i < end; i++) {
      a[i] = value;
    }
    return;
  }
  _fillU64Long(a, start, n, value);
}

void _fillU64Long(Uint64List a, int start, int n, int value) {
  for (var i = start; i < start + _seed; i++) {
    a[i] = value;
  }
  var filled = _seed;
  while (filled < n) {
    final c = filled < n - filled ? filled : n - filled;
    a.setRange(start + filled, start + filled + c, a, start);
    filled += c;
  }
}

/// First index in [start, end) where [a] and [b] differ ([end] if none).
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): the
/// callers pass whole-surface buffers of one length and `0 <= start <= end
/// <= a.length`.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int firstDiffW(Uint64List a, Uint64List b, int start, int end) {
  var i = start;
  while (i < end && a[i] == b[i]) {
    i++;
  }
  return i;
}

/// One past the last index in [start, end) where [a] and [b] differ
/// ([start] if none). Unchecked as [firstDiffW] is.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int lastDiffW(Uint64List a, Uint64List b, int start, int end) {
  var i = end;
  while (i > start && a[i - 1] == b[i - 1]) {
    i--;
  }
  return i;
}

/// Whether a[start, end) == b[start, end), four cells a step (the XORs
/// of four words ORed, one branch). Unchecked as [firstDiffW] is.
///
/// Four a step, not one: the one-cell loop retired fewer instructions than
/// the two-cells-through-a-64-bit-view loop it replaced but starved the
/// front end (`wrap-ambig` and `ellip-ambig` x1.03 in time), see
/// `doc/internals/perf/surface-packed-cells.md`.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
bool equalRangeW(Uint64List a, Uint64List b, int start, int end) {
  var i = start;
  for (final lim = end - 3; i < lim; i += 4) {
    if (((a[i] ^ b[i]) |
            (a[i + 1] ^ b[i + 1]) |
            (a[i + 2] ^ b[i + 2]) |
            (a[i + 3] ^ b[i + 3])) !=
        0) {
      return false;
    }
  }
  for (; i < end; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

/// First index in `[start, end)` where `a[i] != wa` or `c[i] != wc`
/// ([end] if none). Unchecked as [firstDiffW] is.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int blankRunEndW(
  Uint64List a,
  Uint64List c,
  int start,
  int end,
  int wa,
  int wc,
) {
  var j = start;
  while (j < end && a[j] == wa && c[j] == wc) {
    j++;
  }
  return j;
}

/// Counts, from [start] while `cost < bestCost` and [end] is not reached,
/// the cells `a[i]` that differ from the cells `c[i + delta]` the way a shift
/// of a row compares them, and returns the index it stopped at; the cost
/// reached is in `out[0]`.
///
/// A cell whose glyph is the same and whose style differs costs as a glyph
/// that differs if that glyph is not a blank. A blank there looks the same
/// or not by the style table, which this loop does not hold: it stops there,
/// at that cell, for the caller to count and resume after. A glyph that
/// differs costs one, or [bestCost] at once where [exact] and the cell it
/// would be shifted from is not blank.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): both
/// lists are whole-surface buffers of one length, `out.length >= 1`,
/// `0 <= start <= end <= a.length`, and `0 <= start + delta` and `end +
/// delta <= a.length`, which the callers hold by shifting within one row.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int shiftCostW(
  Uint64List a,
  Uint64List c,
  int start,
  int end,
  int delta,
  int from,
  int bestCost,
  bool exact,
  Int32List out,
) {
  var i = start;
  var cost = from;
  while (i < end && cost < bestCost) {
    final wa = a[i];
    final wc = c[i + delta];
    if (wa != wc) {
      final cell = wa & 0xFFFFFFFF;
      final from = wc & 0xFFFFFFFF;
      if (cell != from) {
        cost = exact && from != kBlank ? bestCost : cost + 1;
      } else if (cell == kBlank) {
        out[0] = cost;
        return i;
      } else {
        cost = exact ? bestCost : cost + 1;
      }
    }
    i++;
  }
  out[0] = cost;
  return i;
}

/// Stores the two cells of a wide glyph at [i] and [i + 1]: [glyph] with the
/// wide flag and the continuation, both in [style].
///
/// Unchecked: `0 <= i` and `i + 1 < cells.length`, which `Canvas._putWide`
/// keeps.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void storeWideW(Uint64List cells, int i, int glyph, int cont, int style) {
  final hi = style << 32;
  cells[i] = glyph | hi;
  cells[i + 1] = cont | hi;
}

/// Sets the glyph of `a[start, end)` to [glyph], keeping the styles.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void fillGlyphW(Uint64List a, int start, int end, int glyph) {
  for (var i = start; i < end; i++) {
    a[i] = (a[i] & -0x100000000) | glyph;
  }
}

/// First index in `[start, end)` whose style (the high half of its word) is
/// not [style] ([end] if none), two cells a step.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"):
/// `0 <= start <= end <= a.length`, which `Canvas._composeRuns` holds by
/// running within one filled row of the surface.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int styleRunEndW(Uint64List a, int start, int end, int style) {
  final ref = style << 32;
  var i = start;
  while (i + 1 < end && ((a[i] ^ ref) | (a[i + 1] ^ ref)) >>> 32 == 0) {
    i += 2;
  }
  while (i < end && (a[i] ^ ref) >>> 32 == 0) {
    i++;
  }
  return i;
}

/// Sets the style (the high half) of `a[start, end)` to [style], keeping the
/// glyphs. Unchecked as [styleRunEndW] is.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void fillStylesW(Uint64List a, int start, int end, int style) {
  final hi = style << 32;
  for (var i = start; i < end; i++) {
    a[i] = (a[i] & 0xFFFFFFFF) | hi;
  }
}

/// Copies the styles of `words[from, from + n)` to `out[at, at + n)`.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): both
/// ranges lie within their lists, which the callers' clip holds.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void copyStylesOutW(Uint64List words, int from, Uint32List out, int at, int n) {
  for (var i = 0; i < n; i++) {
    out[at + i] = words[from + i] >>> 32;
  }
}

/// Sets the styles of `words[to, to + n)` from `src[at, at + n)`, keeping the
/// glyphs. Unchecked as [copyStylesOutW] is.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void copyStylesInW(Uint64List words, int to, Uint32List src, int at, int n) {
  for (var i = 0; i < n; i++) {
    words[to + i] = (words[to + i] & 0xFFFFFFFF) | (src[at + i] << 32);
  }
}

/// Copies `words[from, from + n)` out as glyphs to `glyphs[at, at + n)` and
/// styles to `styles[at, at + n)`, one load a cell. Unchecked as
/// [copyStylesOutW] is: `RenderEffect._keep` copies within its clip.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void splitWordsOutW(
  Uint64List words,
  int from,
  Uint32List glyphs,
  Uint32List styles,
  int at,
  int n,
) {
  for (var i = 0; i < n; i++) {
    final w = words[from + i];
    glyphs[at + i] = w;
    styles[at + i] = w >>> 32;
  }
}

/// Sets `words[to, to + n)` from the glyphs `glyphs[at, at + n)` and the
/// styles `styles[at, at + n)`. Unchecked as [copyStylesOutW] is:
/// `RenderEffect._keepUnder` writes within its clip.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void joinWordsInW(
  Uint64List words,
  int to,
  Uint32List glyphs,
  Uint32List styles,
  int at,
  int n,
) {
  for (var i = 0; i < n; i++) {
    words[to + i] = glyphs[at + i] | (styles[at + i] << 32);
  }
}
