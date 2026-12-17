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
///
/// Unchecked: the caller guarantees `0 <= i < end <= data.length` (every
/// caller is a loop under that bound; the bytes after the first are read
/// only below [end]).
@pragma('vm:prefer-inline')
@pragma('vm:unsafe:no-bounds-checks')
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

/// True where the program is compiled by dart2wasm: a compile-time constant
/// there (the other branch is not in the module) and `false` everywhere else.
// The compiler's own constant, as twk's kReleaseMode reads dart.vm.product.
// ignore: do_not_use_environment
const _wasm = bool.fromEnvironment('dart.tool.dart2wasm');

/// Copies printable ASCII from `data[i]` into [words], each in the pen's
/// word [hi] (its style id shifted, [cellWord]), from column [x0] on, each
/// character once the next is known to be printable too, up to [stop];
/// returns the index of the last character, which it
/// leaves unwritten (what follows it may join it). A function of its own
/// so that its loop keeps its values in registers.
///
/// The guarantee, which the emulator's `_printAscii` keeps and a test of
/// this function holds it to: `0 <= i < stop <= data.length`, `x >= 0`,
/// `stop - i - 1 <= words.length - x` (so the characters written, at most
/// `stop - 1 - i`, end within the words).
@visibleForTesting
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int copyAscii(
  Uint8List data,
  int i,
  int stop,
  Uint64List words,
  int x0,
  int hi,
) {
  var x = x0;
  var k = i;
  var b = data[k];
  // Four at a time while four more are there: the one-character loop is 62
  // bytes, and on AOT its time moved by 17 % with where the build put it
  // (termcore-layout.md); this one is longer and does not. Not under
  // dart2wasm, where it is 0.2 to 5 % slower on 19 of 22 loads than the
  // one-character loop below (termcore-layout.md, "Under dart2wasm").
  while (!_wasm && k + 4 < stop) {
    final c1 = data[k + 1];
    final c2 = data[k + 2];
    final c3 = data[k + 3];
    final c4 = data[k + 4];
    if (c1 < 0x20 ||
        c1 >= 0x7F ||
        c2 < 0x20 ||
        c2 >= 0x7F ||
        c3 < 0x20 ||
        c3 >= 0x7F ||
        c4 < 0x20 ||
        c4 >= 0x7F) {
      break;
    }
    words[x] = b | hi;
    words[x + 1] = c1 | hi;
    words[x + 2] = c2 | hi;
    words[x + 3] = c3 | hi;
    x += 4;
    b = c4;
    k += 4;
  }
  while (k + 1 < stop) {
    final c = data[k + 1];
    if (c < 0x20 || c >= 0x7F) {
      break;
    }
    words[x] = b | hi;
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
/// segmentation tables); [words] is [width] long, `0 <= x`
/// and `x + width of cp < width` (the first fits before the last column);
/// [amb] is 1 or 2.
@visibleForTesting
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int fillRunOld(
  Uint8List data,
  int i0,
  int end,
  int cp0,
  int amb,
  int width,
  Uint8List wt,
  Uint8List st,
  Uint64List words,
  int x0,
  int hi,
  RunEnd out,
) {
  var i = i0;
  var cp = cp0;
  var x = x0;
  var last = -1;
  var lastW = 1;
  var uncertain = false;
  if (x > 0 && (words[x] & kCont) != 0) {
    // the right half of a wide glyph: its left half goes too
    words[x - 1] = kBlank | hi;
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
      words[x] = glyph | kWide | hi;
      words[x + 1] = kCont | hi;
    } else {
      words[x] = glyph | hi;
    }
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

/// The run table: for each code point below [directLimit], 0 where a
/// character cannot be written by [fillRun] (no width, not a cluster of
/// its own: a mark, a control, a surrogate, a Regional Indicator, jamo),
/// else its width property in bits 0..3 (as [widthProperty]) and in bit 4
/// whether it is uncertain of its width (an emoji beyond Latin-1).
final Uint8List runTable1 = _buildRunTable(1);

/// [runTable1] with ambiguous characters two columns wide.
final Uint8List runTable2 = _buildRunTable(2);

Uint8List _buildRunTable(int amb) {
  final wt = widthTableDirect;
  final st = segmentationTableDirect;
  final t = Uint8List(directLimit);
  for (var cp = 0; cp < directLimit; cp++) {
    final wp = wt[cp];
    if ((wp & 3) == 0 || (st[cp] & 0x0F) != gcbOther) {
      continue;
    }
    if (cp >= 0xD800 && cp <= 0xDFFF) {
      continue;
    }
    final c = wp & 3;
    t[cp] =
        (c == 3 ? amb : c) |
        (wp & 0x0C) |
        (cp > 0xFF && (wp & 0x0C) != 0 ? 0x10 : 0);
  }
  return t;
}

/// The general loop of [fillRun]: any run of characters beyond ASCII (and
/// single ASCII ones between them), the guarantees of [fillRun].
@visibleForTesting
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int fillGeneral(
  Uint8List data,
  int i0,
  int end,
  int cp0,
  int width,
  Uint8List rt,
  Uint64List words,
  int x0,
  int hi,
  RunEnd out,
) {
  var i = i0;
  var cp = cp0;
  var x = x0;
  var unc = 0;
  var wp = rt[cp];
  var len = cp < 0x80 ? 1 : (cp < 0x800 ? 2 : (cp < 0x10000 ? 3 : 4));
  while (true) {
    final w = wp & 3;
    final n = i + len;
    if (x + w >= width || n >= end) {
      break;
    }
    final b = data[n];
    int next;
    int nlen;
    if (b < 0x80) {
      // one ASCII character between others; a run of them is
      // [copyAscii]'s
      if (b < 0x20 || b >= 0x7F || n + 1 >= end || data[n + 1] < 0x80) {
        break;
      }
      next = b;
      nlen = 1;
    } else if (b < 0xE0) {
      if (b < 0xC2 || n + 1 >= end) {
        break;
      }
      final c1 = data[n + 1];
      if (c1 & 0xC0 != 0x80) {
        break;
      }
      next = (b & 0x1F) << 6 | c1 & 0x3F;
      nlen = 2;
    } else if (b < 0xF0) {
      if (n + 2 >= end) {
        break;
      }
      final c1 = data[n + 1];
      final c2 = data[n + 2];
      if ((c1 << 8 | c2) & 0xC0C0 != 0x8080 || (b == 0xE0 && c1 < 0xA0)) {
        break;
      }
      next = (b & 0x0F) << 12 | (c1 & 0x3F) << 6 | c2 & 0x3F;
      nlen = 3;
    } else {
      // four bytes: only below 0x20000 (the tables' limit), U+10000..1FFFF
      if (b != 0xF0 || n + 3 >= end) {
        break;
      }
      final c1 = data[n + 1];
      final c2 = data[n + 2];
      final c3 = data[n + 3];
      if (c1 < 0x90 || c1 >= 0xA0 || (c2 << 8 | c3) & 0xC0C0 != 0x8080) {
        break;
      }
      next = (c1 & 0x3F) << 12 | (c2 & 0x3F) << 6 | c3 & 0x3F;
      nlen = 4;
    }
    final nwp = rt[next];
    if (nwp == 0) {
      break; // a mark, a control, a Regional Indicator, Hangul jamo...
    }
    // cp is a cluster of its own: written; an emoji beyond Latin-1 is
    // uncertain of its width (the rule for one code point of `_printUtf8`)
    final glyph = cp | (wp & 0x10) << 22; // kUncertain is 1 << 26
    unc |= wp;
    final cell = glyph | hi;
    if (w == 2) {
      words[x] = cell | kWide;
      words[x + 1] = kCont | hi;
    } else {
      words[x] = cell;
    }
    x += w;
    i = n;
    cp = next;
    wp = nwp;
    len = nlen;
  }
  out
    ..x = x
    ..cp = cp
    ..uncertain = unc & 0x10 != 0;
  return i;
}

/// The run of three-byte wide plain characters ([fillRun]'s common case in
/// CJK text) from `data[i0]` ([cp0], whose class is 2): each written once
/// the next is known to be one too, the cursor never past the last column.
/// Returns the index of the first left unwritten, [out]'s x and cp saying
/// where it goes and what it is. Guarantee: that of [fillGeneral].
@pragma('vm:never-inline')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int wide3(
  Uint8List data,
  int i0,
  int end,
  int cp0,
  int width,
  Uint8List rt,
  Uint64List words,
  int x0,
  int hi,
  RunEnd out,
) {
  var i = i0;
  var cp = cp0;
  var x = x0;
  while (x + 2 < width) {
    final n = i + 3;
    if (n + 3 > end) {
      break;
    }
    final b = data[n];
    if (b < 0xE1 || b >= 0xF0) {
      break;
    }
    final c1 = data[n + 1];
    final c2 = data[n + 2];
    if ((c1 << 8 | c2) & 0xC0C0 != 0x8080) {
      break;
    }
    final next = (b & 0x0F) << 12 | (c1 & 0x3F) << 6 | c2 & 0x3F;
    if (rt[next] != 2) {
      break;
    }
    words[x] = cp | kWide | hi;
    words[x + 1] = kCont | hi;
    x += 2;
    i = n;
    cp = next;
  }
  out
    ..x = x
    ..cp = cp;
  return i;
}

/// Writes the run of characters from `data[i0]` ([cp0] decoded) on: the
/// left half of a wide glyph whose right half is under the first goes with
/// it, then the three-byte wide ones through [wide3], the rest through
/// [fillGeneral]; [out]'s `last` and `lastWidth` say the last glyph written.
@visibleForTesting
@pragma('vm:prefer-inline')
@pragma('vm:unsafe:no-bounds-checks')
int fillRun(
  Uint8List data,
  int i0,
  int end,
  int cp0,
  int width,
  Uint8List rt,
  Uint64List words,
  int x0,
  int hi,
  RunEnd out,
) {
  if (x0 > 0 && (words[x0] & kCont) != 0) {
    // the right half of a wide glyph: its left half goes too
    words[x0 - 1] = kBlank | hi;
  }
  var i = i0;
  out
    ..x = x0
    ..cp = cp0
    ..last = -1
    ..lastWidth = 1;
  if (cp0 >= 0x800 && cp0 < 0x10000 && rt[cp0] == 2) {
    i = wide3(data, i, end, cp0, width, rt, words, x0, hi, out);
  }
  i = fillGeneral(data, i, end, out.cp, width, rt, words, out.x, hi, out);
  if (i > i0) {
    // the last glyph written: the character before the one it stopped at
    var j = i - 1;
    while (data[j] & 0xC0 == 0x80) {
      j--;
    }
    final lc = data[j] < 0x80 ? data[j] : utf8At(data, j, end);
    final lp = rt[lc];
    out
      ..last = lc | (lp & 0x10) << 22
      ..lastWidth = lp & 3;
  }
  return i;
}
