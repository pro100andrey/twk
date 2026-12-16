/// The inner loops of the text painter's split and line break, as small
/// unchecked functions of their own so that their values stay in registers.
/// Not exported: a library of the render library's own, public for its
/// tests (`test/render/text_scan_helpers_test.dart`).
library;

import 'dart:typed_data';

import '../surface.dart' show kWide;

// what a cluster of a paragraph is, for breaking lines (bits); the painter
// has them as _space and so on
/// A blank.
const lineSpace = 1;

/// A hyphen.
const lineHyphen = 2;

/// A digit.
const lineDigit = 4;

/// An ideograph, kana, Hangul syllable or CJK punctuation.
const lineCjk = 8;

/// Closing punctuation, small kana: no line starts with it.
const lineCjkClose = 16;

/// An opening bracket: no line ends with it.
const lineCjkOpen = 32;

/// A line break of the text.
const lineNewline = 64;

/// The next cluster is part of the same grapheme.
const lineGlue = 128;

/// A zero width space follows.
const lineZwsp = 256;

/// A line may break after it, by word.
const lineBreak = 512;

/// The bit of a cluster's kind where the count of code units to the next
/// cluster of its span starts (4 bits).
const advShift = 12;

/// How many elements [breakPlain]'s result has: where what the line draws
/// ends, its columns, whether wrapping ended it (1), whether it is the
/// last (1) and the last cluster it read.
const lineOutLength = 5;

/// The line breaking of a text without tab stops: breaks the line that
/// starts at cluster [from] of the [n] clusters ([kinds], [glyphs]) to fit
/// [maxW] columns, [word] by word if it may, [wraps] at all. Returns where
/// the next line starts and leaves in [out] (as [lineOutLength] says) the
/// end of what the line draws, its columns, whether wrapping ended it,
/// whether it is the last and the last cluster it read.
///
/// The guarantee, which `TextPainter._breakLine` keeps and a test of this
/// function holds it to: [kinds] and [glyphs] have at least [n] elements,
/// `0 <= from`, and [out] has [lineOutLength].
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int breakPlain(
  Uint16List kinds,
  Uint32List glyphs,
  int from,
  int n,
  int maxW,
  bool word,
  bool wraps,
  Int32List out,
) {
  var w = 0;
  var end = from;
  var endW = 0;
  var brk = -1;
  var brkEnd = from;
  var brkW = 0;
  var j = from;
  // what ends a run of clusters that only add to the line, and the width
  // that ends it
  final stops = word ? lineNewline | lineSpace | lineBreak : lineNewline;
  final limit = wraps ? maxW : 1 << 40;
  while (j < n) {
    var r = j;
    var rw = w;
    while (r < n) {
      if ((kinds[r] & stops) != 0) {
        break;
      }
      final c = (glyphs[r] & kWide) != 0 ? 2 : 1;
      if (rw + c > limit) {
        break;
      }
      rw += c;
      r++;
    }
    if (r > j) {
      j = r;
      w = rw;
      end = r;
      endW = rw;
      if (j >= n) {
        break;
      }
    }
    final kind = kinds[j];
    if ((kind & lineNewline) != 0) {
      out[0] = end;
      out[1] = endW;
      out[2] = 0;
      out[3] = 0;
      out[4] = j;
      return j + 1;
    }
    final cells = (glyphs[j] & kWide) != 0 ? 2 : 1;
    if (word && (kind & lineSpace) != 0) {
      // spaces hang: they never take a line over
      w += cells;
    } else {
      if (wraps && w + cells > maxW && j > from) {
        out[2] = 1;
        out[3] = 0;
        out[4] = j;
        if (brk >= 0) {
          out[0] = brkEnd;
          out[1] = brkW;
          return brk;
        }
        // no break by word: between graphemes, unless one is wider than
        // the whole line
        var b = j;
        while (b > from && (kinds[b - 1] & lineGlue) != 0) {
          b--;
        }
        if (b == from) {
          b = j;
        }
        var back = 0;
        for (var i = b; i < j; i++) {
          back += (glyphs[i] & kWide) != 0 ? 2 : 1;
        }
        out[0] = b;
        out[1] = endW - back;
        return b;
      }
      w += cells;
      end = j + 1;
      endW = w;
    }
    j++;
    if (word && (kind & lineBreak) != 0) {
      brk = j;
      brkEnd = end;
      brkW = endW;
    }
  }
  out[0] = end;
  out[1] = endW;
  out[2] = 0;
  out[3] = 1;
  out[4] = n;
  return n;
}

/// How many elements [asciiRun]'s result has: where it stopped, and the
/// last cluster it wrote that is not a space (-1: none).
const asciiOutLength = 2;

/// Writes the clusters of the printable ASCII of [s] from [i] (offset [o]
/// in it) up to [until], the span being [len] units long, as the split
/// makes them where no mark follows: clusters [n] on of [glyphs] and
/// [kinds]. Stops before a character that is not one or a mark follows.
/// Returns the count of clusters there are then, and leaves in [out] where
/// the units end and the last cluster that is not a space.
///
/// The guarantee, which `TextPainter._scan` keeps and a test of this
/// function holds it to: `0 <= i`, `until <= len`, `o + len` at most the
/// length of [s], [out] has [asciiOutLength] elements, and [glyphs] and
/// [kinds] have at least `n + until - i` elements.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int asciiRun(
  String s,
  int o,
  int i,
  int until,
  int len,
  Uint32List glyphs,
  Uint16List kinds,
  int n,
  Int32List out,
) {
  var drawn = -1;
  var at = n;
  var x = i;
  if (x < until) {
    var c = s.codeUnitAt(o + x);
    while (c >= 0x20 && c < 0x7F) {
      // the next unit is the next cluster's first, unless the span ends
      final next = x + 1 < len ? s.codeUnitAt(o + x + 1) : 0;
      if (next >= 0x300) {
        break;
      }
      final int kind;
      if (c == 0x20) {
        kind = lineSpace;
      } else {
        drawn = at;
        kind = c == 0x2D
            ? lineHyphen
            : (c >= 0x30 && c <= 0x39 ? lineDigit : 0);
      }
      glyphs[at] = c;
      kinds[at] = kind | (1 << advShift);
      at++;
      x++;
      if (x >= until) {
        break;
      }
      c = next;
    }
  }
  out[0] = x;
  out[1] = drawn;
  return at;
}

/// Marks which of clusters [from, to) of the [n] ([kinds]) a line may break
/// after by word with [lineBreak], what they were marked before cleared.
///
/// The guarantee, which `TextPainter._breaksIn` keeps and a test of this
/// function holds it to: `0 <= from`, `to <= n`, and [kinds] has at least
/// [n] elements.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void breaksRun(Uint16List kinds, int n, int from, int to) {
  if (from >= to) {
    return;
  }
  // the kind of cluster i - 1 as it is now (its mark cleared), and of i as
  // it was
  var before = from > 0 ? kinds[from - 1] : 0;
  var at = kinds[from];
  for (var i = from; i < to; i++) {
    final a = at & ~lineBreak;
    if (i + 1 >= n) {
      kinds[i] = a;
      break;
    }
    final b = kinds[i + 1];
    at = b;
    var mark = a;
    if (((a | b) & lineNewline) == 0 && (a & lineGlue) == 0) {
      final bool breaks;
      if ((a & lineSpace) != 0) {
        breaks = (b & lineSpace) == 0;
      } else if ((b & lineSpace) != 0) {
        // after the spaces
        breaks = false;
      } else if ((a & lineZwsp) != 0) {
        breaks = true;
      } else if ((a & lineHyphen) != 0) {
        // inside a word, not before a number: "well-known", not "-v",
        // "--", "-1"
        breaks =
            i > 0 &&
            (before & (lineSpace | lineHyphen | lineNewline)) == 0 &&
            (b & (lineHyphen | lineDigit)) == 0;
      } else {
        breaks =
            (a & b & lineCjk) != 0 &&
            (a & lineCjkOpen) == 0 &&
            (b & lineCjkClose) == 0;
      }
      if (breaks) {
        mark = a | lineBreak;
      }
    }
    kinds[i] = mark;
    before = mark;
  }
}
