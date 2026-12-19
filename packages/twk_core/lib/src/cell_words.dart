/// The cell word: one 64-bit integer a cell, and the loops over lists of them.
///
/// ```text
/// word bits 0..31  = glyph id (bits 0..23) | flags (bits 24..28)
/// word bits 32..63 = interned style id
/// ```
///
/// A leaf library: it imports nothing of this package, so that the surface,
/// the fills and the presenter all read cells through it without a cycle.
library;

import 'dart:typed_data';

/// The bits of a cell that hold its glyph id: `cell & kGlyphMask`; the
/// bits above it are flags (`kWide`, `kCont`, `kUncertain`, `kSkip`).
const kGlyphMask = 0x00FFFFFF;

/// The low half of a cell word: glyph id and flags, `word & kGlyphHalf`.
const kGlyphHalf = 0xFFFFFFFF;

/// The high half of a cell word: the style id, `word & kStyleHalf`.
const int kStyleHalf = ~kGlyphHalf;

/// A blank cell (space).
const kBlank = 0x20;

/// A cell's word: [glyph] in the low 32 bits, [style] in the high 32.
@pragma('vm:prefer-inline')
@pragma('wasm:prefer-inline')
int packCell(int glyph, int style) => glyph | (style << 32);

/// The two halves of a cell word ([packCell]) in a list of them.
extension CellWords on Uint64List {
  /// The glyph and flags of cell [i].
  @pragma('vm:prefer-inline')
  int g(int i) => this[i] & kGlyphHalf;

  /// The style id of cell [i].
  @pragma('vm:prefer-inline')
  int s(int i) => this[i] >>> 32;

  /// Sets the glyph and flags of cell [i], keeping its style.
  @pragma('vm:prefer-inline')
  void setG(int i, int glyph) => this[i] = (this[i] & kStyleHalf) | glyph;

  /// Sets the style of cell [i], keeping its glyph.
  @pragma('vm:prefer-inline')
  void setS(int i, int style) =>
      this[i] = (this[i] & kGlyphHalf) | (style << 32);

  /// Sets the style of the cells `[start, end)`, keeping their glyphs.
  ///
  /// Throws a [RangeError] where `[start, end)` is not within the list.
  void fillS(int start, int end, int style) {
    RangeError.checkValidRange(start, end, length);
    fillStylesW(this, start, end, style);
  }
}

/// Sets the style (the high half) of `a[start, end)` to [style], keeping the
/// glyphs; the one loop of [CellWords.fillS] and the canvas's. Unchecked
/// ([doc/internals/quality/README.md], "Unchecked loops"): `0 <= start <= end
/// <= a.length`.
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
void fillStylesW(Uint64List a, int start, int end, int style) {
  final hi = style << 32;
  for (var i = start; i < end; i++) {
    a[i] = (a[i] & kGlyphHalf) | hi;
  }
}
