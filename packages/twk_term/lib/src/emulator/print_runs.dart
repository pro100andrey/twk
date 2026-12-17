// The two unchecked loops of the emulator's text path, Ghostty's batched
// print: [copyAscii] for a run of printable ASCII and [fillRun] for a run
// of characters beyond it, each a cluster of its own. They are public in
// this library for the tests that hold them to a checked version, and
// are not exported; the emulator keeps their guarantees (the repository's
// convention for `vm:unsafe` code is in `doc/internals/quality/README.md`,
// "Unchecked loops").

part of 'emulator.dart';

/// The code point UTF-8 encodes at [i], or -1 where the bytes there are
/// not a whole well-formed character beyond ASCII. Reads no byte at or
/// past [end], which is at most `data.length`.
@pragma('vm:prefer-inline')
int utf8At(Uint8List data, int i, int end) {
  final b = data[i];
  if (b < 0xC2) {
    return -1;
  }
  if (b < 0xE0) {
    if (i + 1 >= end) {
      return -1;
    }
    final c1 = data[i + 1];
    return c1 & 0xC0 == 0x80 ? (b & 0x1F) << 6 | c1 & 0x3F : -1;
  }
  if (b < 0xF0) {
    if (i + 2 >= end) {
      return -1;
    }
    final c1 = data[i + 1];
    final c2 = data[i + 2];
    if (c1 & 0xC0 != 0x80 || c2 & 0xC0 != 0x80) {
      return -1;
    }
    final cp = (b & 0x0F) << 12 | (c1 & 0x3F) << 6 | c2 & 0x3F;
    return cp < 0x800 || (cp >= 0xD800 && cp <= 0xDFFF) ? -1 : cp;
  }
  if (b < 0xF5) {
    if (i + 3 >= end) {
      return -1;
    }
    final c1 = data[i + 1];
    final c2 = data[i + 2];
    final c3 = data[i + 3];
    if (c1 & 0xC0 != 0x80 || c2 & 0xC0 != 0x80 || c3 & 0xC0 != 0x80) {
      return -1;
    }
    final cp =
        (b & 0x07) << 18 | (c1 & 0x3F) << 12 | (c2 & 0x3F) << 6 | c3 & 0x3F;
    return cp < 0x10000 || cp > 0x10FFFF ? -1 : cp;
  }
  return -1;
}

/// Copies printable ASCII from `data[i]` into [cells] and [styles] from
/// column [x0] on, each character once the next is known to be printable
/// too, up to [stop]; returns the index of the last character, which it
/// leaves unwritten (what follows it may join it). A function of its own
/// so that its loop keeps its values in registers.
///
/// The guarantee, which the emulator's `_printAscii` keeps and a test of
/// this function holds it to: `0 <= i < stop <= data.length`, `x >= 0`,
/// `stop - i - 1 <= cells.length - x` (so the characters written, at most
/// `stop - 1 - i`, end within the cells) and [styles] at least as long as
/// [cells].
@visibleForTesting
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int copyAscii(
  Uint8List data,
  int i,
  int stop,
  Uint32List cells,
  Uint32List styles,
  int x0,
  int sv,
) {
  var x = x0;
  var k = i;
  var b = data[k];
  while (k + 1 < stop) {
    final c = data[k + 1];
    if (c < 0x20 || c >= 0x7F) {
      break;
    }
    cells[x] = b;
    styles[x] = sv;
    x++;
    b = c;
    k++;
  }
  return k;
}

/// Where [fillRun] left the cursor and the last glyph it wrote: kept in
/// one object, made once, so that the function returns the index alone.
final class RunEnd {
  /// The column after the last glyph written.
  var x = 0;

  /// The last glyph written (with its flags), -1 where none.
  var last = -1;

  /// Its width.
  var lastWidth = 1;

  /// The first character left unwritten, below the tables' direct limit.
  var cp = 0;

  /// Whether a glyph written may join what follows (an emoji: uncertain).
  var uncertain = false;
}

/// Writes the run of characters from `data[i]` ([cp0], decoded) on, each
/// where the next is one of them too: a cluster of its own (not followed
/// by a character of no width), of no emoji (sure of its width), narrow
/// or wide (ambiguous ones [amb] wide), as Ghostty's batched print. From
/// column [x0] on, never to the last column (no wrap). Returns the index
/// of the first character it left unwritten; [out] says the rest.
///
/// The guarantee, which the emulator's `_printUtf8` keeps and a test of
/// this function holds it to: `0 <= i < end <= data.length`; [cp0] is the
/// character at `data[i]`, below 0x20000 and a cluster base of width
/// 1, 2 or 3 (ambiguous); [wt] and [st] are 0x20000 long (the width and
/// segmentation tables); [cells] and [styles] are [width] long, `0 <= x`
/// and `x + width of cp < width` (the first fits before the last column);
/// [amb] is 1 or 2.
@visibleForTesting
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int fillRun(
  Uint8List data,
  int i0,
  int end,
  int cp0,
  int amb,
  int width,
  Uint8List wt,
  Uint8List st,
  Uint32List cells,
  Uint32List styles,
  int x0,
  int sv,
  RunEnd out,
) {
  var i = i0;
  var cp = cp0;
  var x = x0;
  var last = -1;
  var lastW = 1;
  var uncertain = false;
  if (x > 0 && (cells[x] & kCont) != 0) {
    // the right half of a wide glyph: its left half goes too
    cells[x - 1] = kBlank;
    styles[x - 1] = sv;
  }
  var wp = wt[cp];
  var c = wp & 3;
  var w = c == 3 ? amb : c;
  while (x + w < width) {
    final n = i + (cp < 0x80 ? 1 : (cp < 0x800 ? 2 : (cp < 0x10000 ? 3 : 4)));
    if (n >= end) {
      break;
    }
    final b = data[n];
    int next;
    if (b < 0x80) {
      // one ASCII character between others; a run of them is
      // [copyAscii]'s
      if (b < 0x20 || b >= 0x7F || n + 1 >= end || data[n + 1] < 0x80) {
        break;
      }
      next = b;
    } else {
      next = utf8At(data, n, end);
      if (next < 0 || next >= 0x20000) {
        break;
      }
    }
    final nwp = wt[next];
    if ((nwp & 3) == 0 || (st[next] & 0x0F) != gcbOther) {
      break; // a mark, a control, a Regional Indicator, Hangul jamo...
    }
    // cp is a cluster of its own: written; an emoji beyond Latin-1 is
    // uncertain of its width (the rule for one code point of `_printUtf8`)
    var glyph = cp;
    if (cp > 0xFF && (wp & 0x0C) != 0) {
      glyph |= kUncertain;
      uncertain = true;
    }
    if (w == 2) {
      cells[x] = glyph | kWide;
      cells[x + 1] = kCont;
      styles[x + 1] = sv;
    } else {
      cells[x] = glyph;
    }
    styles[x] = sv;
    last = glyph;
    lastW = w;
    x += w;
    i = n;
    cp = next;
    wp = nwp;
    c = nwp & 3;
    w = c == 3 ? amb : c;
  }
  out
    ..x = x
    ..last = last
    ..lastWidth = lastW
    ..cp = cp
    ..uncertain = uncertain;
  return i;
}
