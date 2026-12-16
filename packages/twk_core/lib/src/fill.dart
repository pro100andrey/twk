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
void fillU32(Uint32List a, int start, int end, int value) {
  final n = end - start;
  if (n <= 2 * _seed) {
    for (var i = start; i < end; i++) {
      a[i] = value;
    }
    return;
  }
  _fillU32Long(a, start, n, value);
}

void _fillU32Long(Uint32List a, int start, int n, int value) {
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

/// 64-bit view over a Uint32List (two cells per word) for pairwise scans.
/// An odd trailing element is not covered; callers handle the tail. [a]
/// must start at an 8-byte aligned offset (true for any list allocated on
/// its own); otherwise `asUint64List` throws.
Uint64List view64(Uint32List a) =>
    a.buffer.asUint64List(a.offsetInBytes, a.length >> 1);

/// First index in [start, end) whose value differs from [value] ([end] if
/// none), comparing two elements per step through [a64] (see [view64]).
/// A word holding (value, value) is the same in either byte order.
@pragma('vm:prefer-inline')
int runEndU32(Uint32List a, Uint64List a64, int start, int end, int value) {
  var i = start;
  if ((i & 1) == 1) {
    if (i >= end || a[i] != value) {
      return i;
    }
    i++;
  }
  final pair = value | (value << 32);
  final lim = end & ~1;
  while (i < lim && a64[i >> 1] == pair) {
    i += 2;
  }
  while (i < end && a[i] == value) {
    i++;
  }
  return i;
}

/// First index in [start, end) where [a] and [b] differ ([end] if none),
/// two elements per step through the 64-bit views.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int firstDiffU32(
  Uint32List a,
  Uint64List a64,
  Uint32List b,
  Uint64List b64,
  int start,
  int end,
) {
  var i = start;
  if ((i & 1) == 1 && i < end) {
    if (a[i] != b[i]) {
      return i;
    }
    i++;
  }
  final lim = end & ~1;
  while (i < lim && a64[i >> 1] == b64[i >> 1]) {
    i += 2;
  }
  while (i < end && a[i] == b[i]) {
    i++;
  }
  return i;
}

/// One past the last index in [start, end) where [a] and [b] differ
/// ([start] if none), two elements per step through the 64-bit views.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int lastDiffU32(
  Uint32List a,
  Uint64List a64,
  Uint32List b,
  Uint64List b64,
  int start,
  int end,
) {
  var i = end;
  if ((i & 1) == 1 && i > start) {
    if (a[i - 1] != b[i - 1]) {
      return i;
    }
    i--;
  }
  while (i - 2 >= start && a64[(i >> 1) - 1] == b64[(i >> 1) - 1]) {
    i -= 2;
  }
  while (i > start && a[i - 1] == b[i - 1]) {
    i--;
  }
  return i;
}

/// Whether a[start, end) == b[start, end), two elements per step through
/// the 64-bit views.
@pragma('vm:prefer-inline')
bool equalRangeU32(
  Uint32List a,
  Uint64List a64,
  Uint32List b,
  Uint64List b64,
  int start,
  int end,
) {
  var i = start;
  if ((i & 1) == 1 && i < end) {
    if (a[i] != b[i]) {
      return false;
    }
    i++;
  }
  final lim = end & ~1;
  while (i < lim) {
    if (a64[i >> 1] != b64[i >> 1]) {
      return false;
    }
    i += 2;
  }
  return i >= end || a[i] == b[i];
}

/// Whether a[start, end) == c[start, end) and b[start, end) == d[start, end),
/// two elements per step through the 64-bit views.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
bool equalCellsU32(
  Uint32List a,
  Uint64List a64,
  Uint32List b,
  Uint64List b64,
  Uint32List c,
  Uint64List c64,
  Uint32List d,
  Uint64List d64,
  int start,
  int end,
) {
  var i = start;
  if ((i & 1) == 1 && i < end) {
    if (a[i] != c[i] || b[i] != d[i]) {
      return false;
    }
    i++;
  }
  final lim = end & ~1;
  while (i < lim) {
    if (a64[i >> 1] != c64[i >> 1] || b64[i >> 1] != d64[i >> 1]) {
      return false;
    }
    i += 2;
  }
  return i >= end || (a[i] == c[i] && b[i] == d[i]);
}

/// First index in [start, end) where [a] differs from [c] or [b] from [d]
/// ([end] if none), two elements per step through the 64-bit views.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): the
/// callers pass whole-surface buffers of one length, the 64-bit views cover
/// the same elements, and `0 <= start <= end <= a.length`.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int firstDiffCellsU32(
  Uint32List a,
  Uint64List a64,
  Uint32List b,
  Uint64List b64,
  Uint32List c,
  Uint64List c64,
  Uint32List d,
  Uint64List d64,
  int start,
  int end,
) {
  var i = start;
  if ((i & 1) == 1 && i < end) {
    if (a[i] != c[i] || b[i] != d[i]) {
      return i;
    }
    i++;
  }
  final lim = end & ~1;
  while (i < lim && a64[i >> 1] == c64[i >> 1] && b64[i >> 1] == d64[i >> 1]) {
    i += 2;
  }
  while (i < end && a[i] == c[i] && b[i] == d[i]) {
    i++;
  }
  return i;
}

/// First index in [start, end) where the cells are not both blank over
/// [s] in [b] and blank over [f] in [d] ([end] if none), that is where
/// `a[i] != kBlank || c[i] != kBlank || b[i] != s || d[i] != f`, two
/// elements per step through the 64-bit views.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): the
/// callers pass whole-surface buffers of one length, the 64-bit views cover
/// the same elements, and `0 <= start <= end <= a.length`.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int blankRunEndU32(
  Uint32List a,
  Uint64List a64,
  Uint32List b,
  Uint64List b64,
  Uint32List c,
  Uint64List c64,
  Uint32List d,
  Uint64List d64,
  int start,
  int end,
  int blank,
  int s,
  int f,
) {
  var j = start;
  if ((j & 1) == 1 && j < end) {
    if (a[j] != blank || c[j] != blank || b[j] != s || d[j] != f) {
      return j;
    }
    j++;
  }
  final blanks = blank | (blank << 32);
  final ss = s | (s << 32);
  final ff = f | (f << 32);
  final lim = end & ~1;
  while (j < lim &&
      a64[j >> 1] == blanks &&
      c64[j >> 1] == blanks &&
      b64[j >> 1] == ss &&
      d64[j >> 1] == ff) {
    j += 2;
  }
  return j;
}

/// Counts, from [start] while `cost < bestCost` and [end] is not reached,
/// the cells `a[i]`, `b[i]` that differ from the cells `c[i + delta]`,
/// `d[i + delta]` the way a shift of a row compares them, and returns the
/// index it stopped at; the cost reached is in `out[0]`.
///
/// A cell whose glyph is the same and whose style differs costs as a glyph
/// that differs if that glyph is not a blank. A blank there looks the same
/// or not by the style table, which this loop does not hold: it stops there,
/// at that cell, for
/// the caller to count and resume after. A glyph that differs costs one,
/// or [bestCost] at once where [exact] and the cell it would be shifted
/// from is not blank.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): all
/// four lists are whole-surface buffers of one length, `out.length >= 1`,
/// `0 <= start <= end <= a.length`, and `0 <= start + delta` and `end +
/// delta <= a.length`, which the callers hold by shifting within one row.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int shiftCostU32(
  Uint32List a,
  Uint32List b,
  Uint32List c,
  Uint32List d,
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
    final cell = a[i];
    final from = c[i + delta];
    if (cell != from) {
      cost = exact && from != kBlank ? bestCost : cost + 1;
    } else {
      final st = b[i];
      final fst = d[i + delta];
      if (st != fst) {
        if (cell == kBlank) {
          out[0] = cost;
          return i;
        }
        cost = exact ? bestCost : cost + 1;
      }
    }
    i++;
  }
  out[0] = cost;
  return i;
}

/// Sets `cells[start, end)` to [glyph] and `styles[start, end)` to [style]:
/// a short run in one pass over both, a long one by [fillU32] of each.
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"): `0 <=
/// start <= end <= cells.length` and `styles.length == cells.length`, held
/// by `Canvas.fill`'s clip, which lies within the surface.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void fillCellsU32(
  Uint32List cells,
  Uint32List styles,
  int start,
  int end,
  int glyph,
  int style,
) {
  if (end - start > 2 * _seed) {
    fillU32(cells, start, end, glyph);
    fillU32(styles, start, end, style);
    return;
  }
  for (var i = start; i < end; i++) {
    cells[i] = glyph;
    styles[i] = style;
  }
}

/// Stores the two cells of a wide glyph at [i] and [i + 1]: [glyph] with the
/// wide flag and the continuation, both in [style].
///
/// Unchecked ([doc/internals/quality/README.md], "Unchecked loops"):
/// `0 <= i` and `i + 1 < cells.length`, `styles.length == cells.length`,
/// which `Canvas._putWide` keeps: its callers place a wide glyph only
/// where both columns lie within the clip, which lies within the surface.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void storeWideU32(
  Uint32List cells,
  Uint32List styles,
  int i,
  int glyph,
  int cont,
  int style,
) {
  styles[i] = style;
  styles[i + 1] = style;
  cells[i] = glyph;
  cells[i + 1] = cont;
}
