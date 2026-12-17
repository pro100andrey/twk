/// Unicode support for the terminal core: property lookup, extended grapheme
/// cluster segmentation (UAX #29, [TextSegmenter], [graphemeBoundaries])
/// and terminal column widths ([stringWidth], [TextSegmenter.width],
/// [codePointWidth], [fitText]); the
/// bidirectional algorithm (UAX #9) is in bidi.dart.
///
/// No allocation on the hot path: properties come from byte tables
/// (two stages below U+20000: a block number, then the byte in the block;
/// binary search above), and segmentation works
/// on UTF-16 indices of the caller's string.
///
/// @docImport '../canvas.dart';
library;

import 'dart:typed_data';

import 'tables.g.dart';
import 'text_layout.dart';

export 'tables.g.dart' show unicodeVersion;

/// Grapheme_Cluster_Break=Other: a code point of none of the classes
/// below. The values are the low 4 bits of [segmentationProperty].
const gcbOther = 0;

/// Grapheme_Cluster_Break=CR, carriage return.
const gcbCR = 1;

/// Grapheme_Cluster_Break=LF, line feed.
const gcbLF = 2;

/// Grapheme_Cluster_Break=Control: other controls, separators and lone
/// surrogates.
const gcbControl = 3;

/// Grapheme_Cluster_Break=Extend: combining marks, variation selectors,
/// emoji modifiers, which join the cluster before them.
const gcbExtend = 4;

/// Grapheme_Cluster_Break=ZWJ, the zero width joiner of emoji sequences.
const gcbZWJ = 5;

/// Grapheme_Cluster_Break=Regional_Indicator: flag letters, joined in
/// pairs.
const gcbRegionalIndicator = 6;

/// Grapheme_Cluster_Break=Prepend, which joins the cluster after it.
const gcbPrepend = 7;

/// Grapheme_Cluster_Break=SpacingMark, which joins the cluster before it.
const gcbSpacingMark = 8;

/// Grapheme_Cluster_Break=L, a Hangul leading consonant jamo.
const gcbL = 9;

/// Grapheme_Cluster_Break=V, a Hangul vowel jamo.
const gcbV = 10;

/// Grapheme_Cluster_Break=T, a Hangul trailing consonant jamo.
const gcbT = 11;

/// Grapheme_Cluster_Break=LV, a Hangul syllable of a leading consonant
/// and a vowel.
const gcbLV = 12;

/// Grapheme_Cluster_Break=LVT, a Hangul syllable of a leading consonant,
/// a vowel and a trailing consonant.
const gcbLVT = 13;

const _segExtPict = 0x10;
const _incbShift = 5;
const _incbLinker = 1;
const _incbConsonant = 2;
const _incbExtend = 3;

// Width byte layout.
const _wClassMask = 0x03; // 0 zero, 1 narrow, 2 wide, 3 ambiguous
const _wEmojiPresentation = 0x04;
const _wEmoji = 0x08;

/// The code points below which [widthTableDirect] and
/// [segmentationTableDirect] hold every one.
const directLimit = 0x20000;

/// [widthProperty] of each code point below [directLimit], for a loop that
/// reads many and keeps the table in a local (a top-level final is checked
/// for its initialization at each read). Shared: never written. Made on
/// the first call, 128 KB: the property functions and the segmenter do not
/// use it (they read a table of some 20 KB), only a caller that needs the
/// direct index pays for it.
Uint8List get widthTableDirect => _widthDirect;

/// [segmentationProperty] of each code point below [directLimit] (see
/// [widthTableDirect]). Shared: never written.
Uint8List get segmentationTableDirect => _segDirect;

/// The properties of the code points below U+20000 in two lists, one per
/// stage. The first, [_segLow] (or [_widthLow]), holds the byte of each
/// code point below [_lowLimit] (Latin to the Indic scripts, punctuation,
/// arrows, box drawing, blocks, Braille: what a user interface draws), read
/// directly, without a range check (one mask test says the code point is
/// in it, [_byte]), so a lookup of a code unit costs what a flat table's
/// did. The second
/// ([_segBlocks]) is [_indexLength] bytes of block numbers, one per
/// [_blockSize] code points from 0 (those below [_lowLimit] unused), then
/// the distinct blocks of [_blockSize] bytes each. Most of the rest of the
/// table (ideographs, Hangul, emoji, the Private Use Area) is runs of one
/// value, so the blocks are some 20 KB where the direct table was 128 KB.
/// Made on first use from the ranges.
final Uint8List _segLow = _expand(segmentationRanges, _lowLimit);
final Uint8List _widthLow = _expand(widthRanges, _lowLimit);
final Uint8List _segBlocks = _trie(segmentationRanges);
final Uint8List _widthBlocks = _trie(widthRanges);
final Int32List _segHigh = _high(segmentationRanges);
final Int32List _widthHigh = _high(widthRanges);

const _lowLimit = 0x4000;
const _blockBits = 7;
const int _blockSize = 1 << _blockBits;
const int _highBlocks = (directLimit - _lowLimit) >> _blockBits;
const int _indexLength = directLimit >> _blockBits;

/// `cp & _notLow` is 0 for exactly the code points from 0 to [_lowLimit]
/// less one: one test tells a direct read from the rest, and for a negative
/// `cp` too.
const int _notLow = ~(_lowLimit - 1);

/// `cp & _notDirect` is 0 for exactly those from 0 to [directLimit] less one.
const int _notDirect = ~(directLimit - 1);

/// The byte [i] of [t], without the range check. Guarantee: every caller
/// below has tested `i & _notLow == 0` for the list of [_lowLimit] bytes,
/// or has `i` a block's start and offset in a stage-two list, where the
/// index is of `cp >> 7` below 1024 and each of its bytes is the number of
/// a block the list holds (made by [_trie], and checked by
/// property_tables_test).
@pragma('vm:prefer-inline')
@pragma('vm:unsafe:no-bounds-checks')
int _byte(Uint8List t, int i) => t[i];

/// The property of [cp], at least [_lowLimit], from the stage-two list
/// [blocks] (below U+20000) or the ranges [high]. A [cp] that is negative
/// is a [RangeError], as it was where the table was flat.
@pragma('vm:prefer-inline')
int _above(Uint8List blocks, Int32List high, int cp) => cp & _notDirect == 0
    ? _byte(
        blocks,
        (_byte(blocks, cp >> _blockBits) << _blockBits) +
            _indexLength +
            (cp & (_blockSize - 1)),
      )
    : _outside(high, cp);

@pragma('vm:never-inline')
int _outside(Int32List high, int cp) {
  RangeError.checkNotNegative(cp, 'cp');
  return _lookupHigh(high, cp);
}

/// The stage-two list of [ranges] (see [_segLow]). A block inside one range (or
/// in none) is of one value and made once per value; only the blocks a
/// range ends in are filled code point by code point and looked up among
/// those made by a hash of their bytes, so the table is made in a few
/// hundred thousand instructions, not in a million and a half.
Uint8List _trie(List<int> ranges) {
  final block = Uint8List(_blockSize);
  final distinct = <Uint8List>[];
  final hashes = <int>[];
  final index = Uint8List(_highBlocks);
  // the block number + 1 of the block of one value, 0 where none is made
  final uniform = Uint16List(256);
  var r = 0;
  for (var b = 0; b < _highBlocks; b++) {
    final start = _lowLimit + (b << _blockBits);
    final end = start + _blockSize - 1;
    while (r < ranges.length && ranges[r + 1] < start) {
      r += 3;
    }
    final inside =
        r < ranges.length && ranges[r] <= start && ranges[r + 1] >= end;
    final outside = r >= ranges.length || ranges[r] > end;
    if (inside || outside) {
      final v = inside ? ranges[r + 2] : 0;
      if (uniform[v] == 0) {
        for (var k = 0; k < _blockSize; k++) {
          block[k] = v;
        }
        uniform[v] = distinct.length + 1;
        hashes.add(_hash(block));
        distinct.add(Uint8List.fromList(block));
      }
      index[b] = uniform[v] - 1;
      continue;
    }
    for (var k = 0; k < _blockSize; k++) {
      block[k] = 0;
    }
    for (var i = r; i < ranges.length && ranges[i] <= end; i += 3) {
      final lo = ranges[i] > start ? ranges[i] : start;
      final hi = ranges[i + 1] < end ? ranges[i + 1] : end;
      final v = ranges[i + 2];
      for (var cp = lo; cp <= hi; cp++) {
        block[cp - start] = v;
      }
    }
    final h = _hash(block);
    var found = -1;
    for (var j = 0; j < distinct.length && found < 0; j++) {
      if (hashes[j] != h) {
        continue;
      }
      final d = distinct[j];
      var k = 0;
      while (k < _blockSize && d[k] == block[k]) {
        k++;
      }
      if (k == _blockSize) {
        found = j;
      }
    }
    if (found < 0) {
      found = distinct.length;
      hashes.add(h);
      distinct.add(Uint8List.fromList(block));
    }
    index[b] = found;
  }
  if (distinct.length > 256) {
    throw StateError('more than 256 distinct blocks of properties');
  }
  final t = Uint8List(_indexLength + distinct.length * _blockSize)
    ..setRange(_lowLimit >> _blockBits, _indexLength, index);
  for (var j = 0; j < distinct.length; j++) {
    final at = _indexLength + j * _blockSize;
    t.setRange(at, at + _blockSize, distinct[j]);
  }
  return t;
}

int _hash(Uint8List block) {
  var h = 0;
  for (var k = 0; k < _blockSize; k++) {
    h = (h * 31 + block[k]) & 0xFFFFFFF;
  }
  return h;
}

/// [widthTableDirect] and [segmentationTableDirect], made when asked for.
final Uint8List _widthDirect = _expand(widthRanges, directLimit);
final Uint8List _segDirect = _expand(segmentationRanges, directLimit);

/// The ranges as one byte a code point below [limit].
Uint8List _expand(List<int> ranges, int limit) {
  final t = Uint8List(limit);
  for (var i = 0; i < ranges.length; i += 3) {
    final lo = ranges[i];
    if (lo >= limit) {
      break;
    }
    final hi = ranges[i + 1] < limit ? ranges[i + 1] : limit - 1;
    // fillRange is an element loop; long ranges double with setRange (memmove)
    final v = ranges[i + 2];
    final n = hi + 1 - lo;
    if (n <= 64) {
      for (var k = lo; k <= hi; k++) {
        t[k] = v;
      }
    } else {
      for (var k = lo; k < lo + 32; k++) {
        t[k] = v;
      }
      for (var done = 32; done < n;) {
        final c = done < n - done ? done : n - done;
        t.setRange(lo + done, lo + done + c, t, lo);
        done += c;
      }
    }
  }
  return t;
}

/// Ranges at or above U+20000, as a flat Int32List for binary search.
Int32List _high(List<int> ranges) {
  final out = <int>[];
  for (var i = 0; i < ranges.length; i += 3) {
    if (ranges[i + 1] < directLimit) {
      continue;
    }
    out
      ..add(ranges[i] < directLimit ? directLimit : ranges[i])
      ..add(ranges[i + 1])
      ..add(ranges[i + 2]);
  }
  return Int32List.fromList(out);
}

int _lookupHigh(Int32List t, int cp) {
  var lo = 0;
  var hi = t.length ~/ 3 - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final i = mid * 3;
    if (cp < t[i]) {
      hi = mid - 1;
    } else if (cp > t[i + 1]) {
      lo = mid + 1;
    } else {
      return t[i + 2];
    }
  }
  return 0;
}

/// A byte-sized property of every code point, from flat [start, end, value]
/// triples (inclusive, sorted; code points left out are 0), looked up as
/// [segmentationProperty] and [widthProperty] are.
final class CodePointTable {
  /// A table of the values [ranges] gives: `start, end, value` triples,
  /// inclusive and sorted by start.
  CodePointTable(List<int> ranges)
    : _low = _expand(ranges, _lowLimit),
      _blocks = _trie(ranges),
      _highRanges = _high(ranges);

  final Uint8List _low;
  final Uint8List _blocks;
  final Int32List _highRanges;

  /// The value of [cp].
  @pragma('vm:prefer-inline')
  int operator [](int cp) {
    final low = _low;
    return cp & _notLow == 0
        ? _byte(low, cp)
        : _above(_blocks, _highRanges, cp);
  }
}

/// The segmentation byte of [cp]: its Grapheme_Cluster_Break in the low 4
/// bits (one of [gcbOther] to [gcbLVT]), Extended_Pictographic in bit 4
/// and Indic_Conjunct_Break above.
@pragma('vm:prefer-inline')
int segmentationProperty(int cp) {
  final low = _segLow;
  return cp & _notLow == 0 ? _byte(low, cp) : _above(_segBlocks, _segHigh, cp);
}

/// The width byte of [cp]: its width class in the low 2 bits (0 zero,
/// 1 narrow, 2 wide, 3 East Asian Ambiguous), Emoji_Presentation in bit
/// 2 and Emoji in bit 3.
///
/// [codePointWidth] reads the width it makes.
@pragma('vm:prefer-inline')
int widthProperty(int cp) {
  final low = _widthLow;
  return cp & _notLow == 0
      ? _byte(low, cp)
      : _above(_widthBlocks, _widthHigh, cp);
}

/// Column width of a single code point (0, 1 or 2; ambiguous resolved by
/// [ambiguousWidth]).
@pragma('vm:prefer-inline')
int codePointWidth(int cp, [int ambiguousWidth = 1]) {
  final c = widthProperty(cp) & _wClassMask;
  return c == 3 ? ambiguousWidth : c;
}

/// Whether terminals disagree about the width of [cp] drawn on its own.
@pragma('vm:prefer-inline')
bool codePointUncertain(int cp) =>
    cp > 0xFF && (widthProperty(cp) & (_wEmoji | _wEmojiPresentation)) != 0;

/// The widest a terminal may render the code points of a cluster when it
/// does not join them (sum of per-code-point widths, emoji counted as 2).
int maxRenderWidth(String s, int start, int end) {
  var w = 0;
  for (var i = start; i < end;) {
    final cp = _cpAt(s, i);
    i += cp > 0xFFFF ? 2 : 1;
    final p = widthProperty(cp);
    final c = p & _wClassMask;
    if ((p & (_wEmoji | _wEmojiPresentation)) != 0 && cp > 0xFF) {
      w += 2;
    } else if (c == 3) {
      w += 2;
    } else {
      w += c;
    }
  }
  return w;
}

/// How text is split into terminal cells.
enum TextMode {
  /// UAX #29 extended grapheme clusters; emoji sequences (ZWJ, flags, VS16,
  /// skin tones) occupy one 2-column cell. Matches terminals that implement
  /// grapheme clustering (DEC mode 2027: Ghostty, WezTerm, Contour, foot,
  /// Windows Terminal >= 1.22, kitty's own rules are close to this).
  graphemes,

  /// wcwidth-style: every code point with a non-zero width starts a new cell,
  /// zero-width code points attach to the previous one. Matches xterm, VTE,
  /// Konsole, Alacritty, Terminal.app, conhost.
  legacy,
}

/// Result of scanning one cluster; reused to avoid allocation.
final class ClusterScan {
  /// A scan with nothing found yet, for [TextSegmenter.scan] to fill.
  ClusterScan();

  /// UTF-16 index one past the cluster.
  var end = 0;

  /// First code point of the cluster. A lone surrogate is reported as itself
  /// (it is a zero-width control and never drawn).
  var first = 0;

  /// Number of code points in the cluster.
  var length = 0;

  /// Terminal columns (0, 1 or 2). 0 means the cluster should not be drawn
  /// (a control character, or a zero-width mark without a base); see
  /// [isLeadingMark] for the marks with a width the canvas drops too.
  var width = 0;

  /// Whether terminals are known to disagree about this cluster's width
  /// (emoji, multi-code-point clusters with several spacing characters,
  /// presentation selectors; not ambiguous width, which is configured). The
  /// encoder re-synchronises the cursor after such a cluster so a
  /// disagreement can't shift the row.
  var uncertain = false;

  /// Grapheme_Cluster_Break of [first] (control detection).
  var firstGcb = 0;

  /// Grapheme mode: a code point printed right after this cluster could be
  /// joined to it by a terminal that clusters graphemes (the cluster ends
  /// with a virama/linker, an emoji ZWJ, a Prepend, a Hangul L jamo, or is a
  /// lone regional indicator). The next cell must not be printed
  /// contiguously.
  var joinsNext = false;
}

/// Segments text into terminal cells and computes their widths.
///
/// [scan] reads one cluster at a time into a [ClusterScan] the caller
/// keeps, so walking a string allocates nothing. A canvas draws text with
/// one, and layout measures it with the same, so the two agree on every
/// width.
///
/// The clusters of a string and their widths:
///
/// ```dart
/// final segmenter = TextSegmenter();
/// final scan = ClusterScan();
/// const text = 'e\u0301🇺🇦';
/// for (var i = 0; i < text.length; i = scan.end) {
///   segmenter.scan(text, i, scan);
///   print('${text.substring(i, scan.end)}: ${scan.width}'); // é: 1, 🇺🇦: 2
/// }
/// ```
///
/// See also:
///
///  * [width] and [stringWidth], the columns of a whole string.
///  * [fitText], a string cut off with `…` to a number of columns.
///  * [graphemeBoundaries], the clusters of a string as pairs of indices.
final class TextSegmenter {
  /// A segmenter in [mode], graphemes by default, that takes East Asian
  /// Ambiguous characters as [ambiguousWidth] columns, 1 or 2.
  TextSegmenter({this.mode = TextMode.graphemes, this.ambiguousWidth = 1})
    : assert(
        ambiguousWidth == 1 || ambiguousWidth == 2,
        'ambiguousWidth is 1 or 2 columns',
      );

  /// How text is split into cells: as the terminal does.
  TextMode mode;

  /// Width used for East Asian Ambiguous characters (2 in CJK locales).
  int ambiguousWidth;

  /// Columns [s] takes when drawn ([Canvas.text]) with this segmenter: as
  /// [stringWidth] measures it in [mode], East Asian Ambiguous characters
  /// [ambiguousWidth] columns each. Layout that measures with the
  /// segmenter of the canvas (`PipelineOwner.segmenter`) gets the columns
  /// the terminal draws, `│` and `…` two of them where it takes those as
  /// wide.
  ///
  /// ```dart
  /// print(TextSegmenter().width('a │ b')); // 5
  /// print(TextSegmenter(ambiguousWidth: 2).width('a │ b')); // 6
  /// ```
  int width(String s) => _columns(this, s);

  /// Scans the cluster that starts at [start] (which must be < s.length).
  @pragma('vm:prefer-inline')
  void scan(String s, int start, ClusterScan out) {
    final n = start + 1;
    if (scanSingle(
      s.codeUnitAt(start),
      n == s.length ? -1 : s.codeUnitAt(n),
      out,
    )) {
      out.end = n;
      return;
    }
    if (mode == TextMode.graphemes) {
      _scanGrapheme(s, start, out);
    } else {
      _scanLegacy(s, start, out);
    }
  }

  /// Whether the code unit [c0], followed by the code unit [c1] (-1 for
  /// none), is a cluster of its own by [scan]'s fast paths: then [out]
  /// holds it, all but its end. False where the full scan is needed, [out]
  /// as it was.
  @pragma('vm:prefer-inline')
  bool scanSingle(int c0, int c1, ClusterScan out) {
    // ASCII: printable ASCII is its own cluster unless the next code unit
    // could extend it (every Extend/SpacingMark/ZWJ is >= U+0300)
    if (c0 >= 0x20 && c0 < 0x7F) {
      if (c1 < 0x300) {
        out
          ..first = c0
          ..length = 1
          ..width = 1
          ..uncertain = false
          ..firstGcb = gcbOther
          ..joinsNext = false;
        return true;
      }
    }
    if (c0 < 0x80 || (c0 >= 0xD800 && c0 <= 0xDFFF)) {
      return false;
    }
    final sp = segmentationProperty(c0);
    final int wp;
    final bool alone;
    if (mode == TextMode.graphemes) {
      // a letter or an ideograph that is Other, with no
      // Extended_Pictographic or Indic_Conjunct_Break, is its own cluster
      // unless the code unit after it extends it (Extend, ZWJ,
      // SpacingMark) or is a surrogate, which the full scan looks at
      if (sp != 0) {
        return false;
      }
      wp = widthProperty(c0);
      if (c1 < 0) {
        alone = true;
      } else if (c1 < 0xD800 || c1 > 0xDFFF) {
        final g = segmentationProperty(c1) & 0x0F;
        alone = g != gcbExtend && g != gcbZWJ && g != gcbSpacingMark;
      } else {
        alone = false;
      }
    } else {
      // a spacing character followed by another spacing one (or nothing)
      // is its own cell; a control is not (U+00AD has a width, but as a
      // control takes none)
      wp = widthProperty(c0);
      if ((wp & _wClassMask) == 0 || (sp & 0x0F) == gcbControl) {
        return false;
      }
      alone =
          c1 < 0 ||
          ((c1 < 0xD800 || c1 > 0xDFFF) &&
              (widthProperty(c1) & _wClassMask) != 0);
    }
    if (!alone) {
      return false;
    }
    final cls = wp & _wClassMask;
    out
      ..first = c0
      ..length = 1
      ..width = cls == 3 ? ambiguousWidth : cls
      ..uncertain = c0 > 0xFF && (wp & (_wEmoji | _wEmojiPresentation)) != 0
      ..firstGcb = mode == TextMode.graphemes ? gcbOther : sp & 0x0F
      ..joinsNext = false;
    return true;
  }

  /// [scan] over UTF-16 code units, `u[start, end)` (which must be
  /// non-empty): true with [out] set where it can tell without a String
  /// (always in legacy mode, a cluster of one code unit in graphemes
  /// mode), false otherwise.
  bool scanUnits(Uint16List u, int start, int end, ClusterScan out) {
    final n = start + 1;
    if (scanSingle(u[start], n == end ? -1 : u[n], out)) {
      out.end = n;
      return true;
    }
    if (mode == TextMode.graphemes) {
      return false;
    }
    var i = start;
    final first = _cpAtUnits(u, i, end);
    i += first > 0xFFFF ? 2 : 1;
    final firstGcb = segmentationProperty(first) & 0x0F;
    var count = 1;
    final isControl =
        firstGcb == gcbControl || firstGcb == gcbCR || firstGcb == gcbLF;
    if (!isControl) {
      // attach following zero-width, non-control code points
      while (i < end) {
        final cp = _cpAtUnits(u, i, end);
        if ((widthProperty(cp) & _wClassMask) != 0) {
          break;
        }
        final g = segmentationProperty(cp) & 0x0F;
        if (g == gcbControl || g == gcbCR || g == gcbLF) {
          break;
        }
        i += cp > 0xFFFF ? 2 : 1;
        count++;
      }
    }
    final wp = widthProperty(first);
    var cls = isControl ? 0 : wp & _wClassMask;
    final uncertain =
        ((wp & (_wEmoji | _wEmojiPresentation)) != 0 && first > 0xFF) ||
        count > 1 && (wp & _wEmoji) != 0;
    if (cls == 3) {
      cls = ambiguousWidth;
    }
    out
      ..end = i
      ..first = first
      ..length = count
      ..width = cls
      ..uncertain = uncertain
      ..firstGcb = firstGcb
      ..joinsNext = false;
    return true;
  }

  void _scanGrapheme(String s, int start, ClusterScan out) {
    final len = s.length;
    var i = start;
    var cp = s.codeUnitAt(i++);
    if (cp >= 0xD800 && cp <= 0xDBFF && i < len) {
      final lo = s.codeUnitAt(i);
      if (lo >= 0xDC00 && lo <= 0xDFFF) {
        cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
        i++;
      }
    }
    final first = cp;
    final prop = segmentationProperty(cp);
    var prev = prop & 0x0F;
    final firstGcb = prev;
    var count = 1;

    // GB11 state: 0 none, 1 after ExtPict Extend*, 2 after ExtPict Extend* ZWJ
    var emoji = (prop & _segExtPict) != 0 ? 1 : 0;
    // GB9c state: after InCB=Linker InCB=Extend*
    var linker = ((prop >> _incbShift) & 3) == _incbLinker;
    var riCount = prev == gcbRegionalIndicator ? 1 : 0;

    // width accumulation
    var spacing = (widthProperty(cp) & _wClassMask) != 0 ? 1 : 0;
    var hasVS16 = false;
    var hasVS15 = false;
    var hasZWJ = false;

    while (i < len) {
      var next = s.codeUnitAt(i);
      var step = 1;
      if (next >= 0xD800 && next <= 0xDBFF && i + 1 < len) {
        final lo = s.codeUnitAt(i + 1);
        if (lo >= 0xDC00 && lo <= 0xDFFF) {
          next = 0x10000 + ((next - 0xD800) << 10) + (lo - 0xDC00);
          step = 2;
        }
      }
      final p = segmentationProperty(next);
      final g = p & 0x0F;

      // ---- UAX #29 rules, in order ----
      bool join;
      if (prev == gcbCR && g == gcbLF) {
        join = true; // GB3
      } else if (prev == gcbControl || prev == gcbCR || prev == gcbLF) {
        join = false; // GB4
      } else if (g == gcbControl || g == gcbCR || g == gcbLF) {
        join = false; // GB5
      } else if (prev == gcbL &&
          (g == gcbL || g == gcbV || g == gcbLV || g == gcbLVT)) {
        join = true; // GB6
      } else if ((prev == gcbLV || prev == gcbV) && (g == gcbV || g == gcbT)) {
        join = true; // GB7
      } else if ((prev == gcbLVT || prev == gcbT) && g == gcbT) {
        join = true; // GB8
      } else if (g == gcbExtend || g == gcbZWJ) {
        join = true; // GB9
      } else if (g == gcbSpacingMark) {
        join = true; // GB9a
      } else if (prev == gcbPrepend) {
        join = true; // GB9b
      } else if (linker && ((p >> _incbShift) & 3) == _incbConsonant) {
        join = true; // GB9c
      } else if (emoji == 2 && (p & _segExtPict) != 0) {
        join = true; // GB11
      } else if (prev == gcbRegionalIndicator &&
          g == gcbRegionalIndicator &&
          riCount.isOdd) {
        join = true; // GB12, GB13
      } else {
        join = false; // GB999
      }
      if (!join) {
        break;
      }

      // ---- state update ----
      if ((p & _segExtPict) != 0) {
        emoji = 1;
      } else if (g == gcbExtend && emoji == 1) {
        emoji = 1;
      } else if (g == gcbZWJ && emoji == 1) {
        emoji = 2;
      } else {
        emoji = 0;
      }
      final incb = (p >> _incbShift) & 3;
      if (incb == _incbLinker) {
        linker = true;
      } else if (incb != _incbExtend) {
        linker = false;
      }
      riCount = g == gcbRegionalIndicator ? riCount + 1 : 0;
      if (next == 0xFE0F) {
        hasVS16 = true;
      } else if (next == 0xFE0E) {
        hasVS15 = true;
      } else if (g == gcbZWJ) {
        hasZWJ = true;
      }
      if ((widthProperty(next) & _wClassMask) != 0) {
        spacing++;
      }

      prev = g;
      count++;
      i += step;
    }

    out
      ..end = i
      ..first = first
      ..length = count
      ..firstGcb = firstGcb
      ..joinsNext =
          linker ||
          emoji == 2 ||
          prev == gcbPrepend ||
          prev == gcbL ||
          riCount.isOdd;
    _clusterWidth(s, start, i, out, spacing, hasVS16, hasVS15, hasZWJ);
  }

  void _clusterWidth(
    String s,
    int start,
    int end,
    ClusterScan out,
    int spacing,
    bool vs16,
    bool vs15,
    bool zwj,
  ) {
    final first = out.first;
    final g = out.firstGcb;
    if (g == gcbControl || g == gcbCR || g == gcbLF) {
      out
        ..width = 0
        ..uncertain = false;
      return;
    }
    final wp = widthProperty(first);
    var cls = wp & _wClassMask;
    // Ambiguous width is resolved by configuration ([ambiguousWidth]), so it
    // is not treated as uncertain; emoji widths genuinely vary by terminal.
    var uncertain = (wp & (_wEmoji | _wEmojiPresentation)) != 0;
    if (cls == 3) {
      cls = ambiguousWidth;
    }
    if (out.length == 1) {
      out
        ..width = cls
        ..uncertain = uncertain && first > 0xFF; // (c), (r) are safe
      return;
    }
    int w;
    if (vs16 && (wp & _wEmoji) != 0) {
      w = 2;
      uncertain = true;
    } else if (g == gcbRegionalIndicator) {
      w = 2; // a flag (or a lone RI followed by marks)
      uncertain = true;
    } else if (zwj && (segmentationProperty(first) & _segExtPict) != 0) {
      w = 2;
      uncertain = true;
    } else {
      // Width of the first spacing code point (Prepend + base, Hangul L V T,
      // base + combining marks, Indic conjuncts).
      w = cls;
      if (w == 0) {
        for (var i = start; i < end;) {
          final cp = _cpAt(s, i);
          i += cp > 0xFFFF ? 2 : 1;
          final c = widthProperty(cp) & _wClassMask;
          if (c != 0) {
            w = c == 3 ? ambiguousWidth : c;
            break;
          }
        }
      }
      if (spacing > 1 || vs15 || vs16) {
        uncertain = true;
      }
    }
    out
      ..width = w
      ..uncertain = uncertain;
  }

  void _scanLegacy(String s, int start, ClusterScan out) {
    final len = s.length;
    var i = start;
    final first = _cpAt(s, i);
    i += first > 0xFFFF ? 2 : 1;
    final firstGcb = segmentationProperty(first) & 0x0F;
    var count = 1;
    final isControl =
        firstGcb == gcbControl || firstGcb == gcbCR || firstGcb == gcbLF;
    if (!isControl) {
      // attach following zero-width, non-control code points
      while (i < len) {
        final cp = _cpAt(s, i);
        if ((widthProperty(cp) & _wClassMask) != 0) {
          break;
        }
        final g = segmentationProperty(cp) & 0x0F;
        if (g == gcbControl || g == gcbCR || g == gcbLF) {
          break;
        }
        i += cp > 0xFFFF ? 2 : 1;
        count++;
      }
    }
    final wp = widthProperty(first);
    var cls = isControl ? 0 : wp & _wClassMask;
    final uncertain =
        ((wp & (_wEmoji | _wEmojiPresentation)) != 0 && first > 0xFF) ||
        count > 1 && (wp & _wEmoji) != 0;
    if (cls == 3) {
      cls = ambiguousWidth;
    }
    out
      ..end = i
      ..first = first
      ..length = count
      ..width = cls
      ..uncertain = uncertain
      ..firstGcb = firstGcb
      ..joinsNext = false;
  }
}

/// Code point at UTF-16 index [i]; a lone surrogate is returned as is.
@pragma('vm:prefer-inline')
int _cpAt(String s, int i) {
  final c = s.codeUnitAt(i);
  if (c < 0xD800 || c > 0xDFFF) {
    return c;
  }
  if (c <= 0xDBFF && i + 1 < s.length) {
    final lo = s.codeUnitAt(i + 1);
    if (lo >= 0xDC00 && lo <= 0xDFFF) {
      return 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00);
    }
  }
  return c;
}

/// [_cpAt] over code units `u[.., end)`.
@pragma('vm:prefer-inline')
int _cpAtUnits(Uint16List u, int i, int end) {
  final c = u[i];
  if (c < 0xD800 || c > 0xDFFF) {
    return c;
  }
  if (c <= 0xDBFF && i + 1 < end) {
    final lo = u[i + 1];
    if (lo >= 0xDC00 && lo <= 0xDFFF) {
      return 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00);
    }
  }
  return c;
}

/// Iterates the extended grapheme clusters of [s] as (start, end) pairs.
/// Convenience API for tests and non-hot paths.
Iterable<(int, int)> graphemeBoundaries(String s) sync* {
  final seg = TextSegmenter();
  final scan = ClusterScan();
  var i = 0;
  while (i < s.length) {
    seg._scanGrapheme(s, i, scan);
    yield (i, scan.end);
    i = scan.end;
  }
}

/// Grapheme mode: a cluster that *starts* with a mark (Extend, ZWJ,
/// SpacingMark) or a zero-width code point has no base - e.g. its base
/// character was deleted. Such leading code points are not drawn: a
/// grapheme-clustering terminal would join them to the cell on the left,
/// damaging a neighbour that no cursor re-sync can protect. (In legacy
/// mode a spacing mark is an ordinary cell and zero-width code points
/// always belong to the cluster before them.)
@pragma('vm:prefer-inline')
bool isLeadingMark(int cp) {
  final g = segmentationProperty(cp) & 0x0F;
  return g == gcbExtend ||
      g == gcbZWJ ||
      g == gcbSpacingMark ||
      codePointWidth(cp) == 0;
}

final _widthSegmenter = TextSegmenter();
final _widthScan = ClusterScan();

/// Columns [s] takes when drawn ([Canvas.text]) under [mode]: a tab is one
/// blank, other controls take none, and in grapheme mode a mark without a
/// base is dropped.
///
/// [ambiguousWidth] is the width of East Asian Ambiguous characters, 1 or
/// 2.
///
/// ```dart
/// print(stringWidth('héllo')); // 5
/// print(stringWidth('你好')); // 4
/// print(stringWidth('👍🏽')); // 2: an emoji and its skin tone, one cluster
/// ```
///
/// See also:
///
///  * [TextSegmenter.width], the same with a segmenter's mode and
///    ambiguous width: those of the terminal, where it is the canvas's.
int stringWidth(
  String s, {
  TextMode mode = TextMode.graphemes,
  int ambiguousWidth = 1,
}) {
  assert(
    ambiguousWidth == 1 || ambiguousWidth == 2,
    'ambiguousWidth is 1 or 2 columns',
  );
  // stringWidth calls nothing that could call it again, so one segmenter
  // serves every call: asserted, so that a change that makes it do so
  // fails here rather than measuring with another call's settings
  assert(!_measuring, 'stringWidth called within itself');
  assert(() {
    _measuring = true;
    return true;
  }(), 'stringWidth begins');
  final seg = _widthSegmenter
    ..mode = mode
    ..ambiguousWidth = ambiguousWidth;
  final columns = _columns(seg, s);
  assert(() {
    _measuring = false;
    return true;
  }(), 'stringWidth ends');
  return columns;
}

// whether stringWidth runs, with asserts
var _measuring = false;

/// The columns [s] takes when drawn with [seg], as [stringWidth] says.
@pragma('vm:prefer-inline')
int _columns(TextSegmenter seg, String s) {
  // ASCII: a printable character and a tab take a column, other controls
  // none, in either mode (nothing below U+0300 extends a cluster)
  var w = 0;
  var last = 0; // w before the last character
  var i = 0;
  for (; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    if (c >= 0x80) {
      break;
    }
    last = w;
    if ((c >= 0x20 && c < 0x7F) || c == 0x09) {
      w++;
    }
  }
  if (i == s.length) {
    return w;
  }
  // a cluster starts at the last ASCII character, which the character
  // after it may extend (but for the LF of a CR LF: no columns either way)
  if (i > 0) {
    i--;
    w = last;
  }
  final scan = _widthScan;
  final graphemes = seg.mode == TextMode.graphemes;
  for (; i < s.length;) {
    final start = i;
    seg.scan(s, i, scan);
    i = scan.end;
    if (scan.width == 0) {
      if (scan.first == 0x09) {
        w++;
      }
    } else if (graphemes && isLeadingMark(scan.first)) {
      // re-segment what follows the dropped mark
      i = start + (scan.first > 0xFFFF ? 2 : 1);
    } else {
      w += scan.width;
    }
  }
  return w;
}

/// [text] cut off to fit [width] columns as [segmenter] measures them
/// ([TextSegmenter.width]), `…` in place of what is cut: [text] itself
/// where it fits; else the clusters that fit and the ellipsis, which takes
/// the columns of an East Asian Ambiguous character
/// ([TextSegmenter.ambiguousWidth]), as on a line that `RenderParagraph`
/// cuts with the same [overflow]; where the ellipsis does not fit either,
/// the clusters that fit, with none, as there; and nothing at all for a
/// [width] of 0 or less. No cluster is split, and no blank is left next to
/// the ellipsis, as the paragraph trims them ([TextOverflow.clip] keeps them).
///
/// [overflow] says what is cut: the end ([TextOverflow.ellipsis], as
/// `Text` has it by default here), the start, keeping the end
/// ([TextOverflow.ellipsisStart]), or the middle, keeping both ends, the
/// start half the room or more ([TextOverflow.ellipsisMiddle]; a path, a
/// name). [TextOverflow.clip] cuts the end with no ellipsis.
///
/// [ellipsis] is the mark put in place of what is cut, `…` by default; one
/// of several columns (`...`) takes them from the room, whatever it is made
/// of, and is left out where it does not fit.
///
/// ```dart
/// final narrow = TextSegmenter();
/// print(fitText(narrow, 'Warnings (12)', 8)); // Warning…
/// print(fitText(narrow, '/usr/local/bin', 8,
///     overflow: TextOverflow.ellipsisStart)); // …cal/bin
/// print(fitText(narrow, '/usr/local/bin', 8,
///     overflow: TextOverflow.ellipsisMiddle)); // /usr…bin
/// final cjk = TextSegmenter(ambiguousWidth: 2);
/// print(fitText(cjk, 'Warnings (12)', 8)); // Warnin…
/// print(fitText(cjk, 'Warnings (12)', 1)); // W
/// print(fitText(narrow, 'Warnings (12)', 8, ellipsis: '...')); // Warni...
/// ```
String fitText(
  TextSegmenter segmenter,
  String text,
  int width, {
  TextOverflow overflow = TextOverflow.ellipsis,
  String ellipsis = '\u2026',
}) {
  final total = _columns(segmenter, text);
  if (total <= width) {
    return text;
  }
  if (width <= 0) {
    return '';
  }
  final ellipsisWidth = _columns(segmenter, ellipsis);
  final clip = overflow == TextOverflow.clip;
  final room = clip || width < ellipsisWidth ? width : width - ellipsisWidth;
  final mark = clip || width < ellipsisWidth ? '' : ellipsis;
  final cut = _Cut();
  switch (overflow) {
    case TextOverflow.ellipsisStart:
      var t = _tail(segmenter, text, cut, room, 0, total);
      if (mark.isNotEmpty) {
        t = _skipBlanks(segmenter, text, cut, t);
      }
      return '$mark${text.substring(t)}';
    case TextOverflow.ellipsisMiddle when !clip && width >= ellipsisWidth:
      final first = _head(
        segmenter,
        text,
        cut,
        (room + 1) >> 1,
        text.length,
        true,
      );
      final used = cut.cells;
      final t = _skipBlanks(
        segmenter,
        text,
        cut,
        _tail(segmenter, text, cut, room - used, first, total - used),
      );
      final h = _head(segmenter, text, cut, room - cut.cells, t, true);
      return '${text.substring(0, h)}$ellipsis${text.substring(t)}';
    case TextOverflow.clip:
    case TextOverflow.ellipsis:
    case TextOverflow.ellipsisMiddle:
      final h = _head(
        segmenter,
        text,
        cut,
        room,
        text.length,
        mark.isNotEmpty,
      );
      return '${text.substring(0, h)}$mark';
  }
}

// What the helpers below report besides the index they return: the
// columns of the cluster [_cluster] last read and whether it ended on a
// grapheme boundary, and the columns [_head] took, or [_tail] left after
// the start it returns (less the blanks [_skipBlanks] then passes).
// [fitText] makes one of its own for a call and passes it down: a record
// of the two would be allocated on every return, a cluster a time.
final class _Cut {
  var cluster = 0;
  var cells = 0;

  /// Whether the end of the cluster [_cluster] last read is a grapheme
  /// boundary: always, in the grapheme mode; in the legacy one, where a
  /// cluster may be part of a grapheme, as the grapheme segmenter says.
  var boundary = true;

  // the end of the grapheme the walk is in, and where the walk last ended
  var _grapheme = 0;
  var _at = 0;
}

final _cutGraphemes = TextSegmenter();
final _cutGraphemeScan = ClusterScan();
final _cutScratch = _Cut();

/// Whether [cp], alone in its cluster, is a blank: a cut with an ellipsis
/// does not leave one beside the mark. The one rule of [fitText], of a
/// box's title and of a paragraph's `TextOverflow.ellipsis`: the tab (drawn
/// as a space), the space, and the Unicode spaces but the no-break ones.
@pragma('vm:prefer-inline')
bool isCutBlank(int cp) =>
    cp == 0x20 ||
    cp == 0x09 ||
    cp == 0x1680 ||
    (cp >= 0x2000 && cp <= 0x200A && cp != 0x2007) ||
    cp == 0x205F ||
    cp == 0x3000;

/// The columns of the clusters of [text] that fit [room] columns from its
/// start, cut as [fitText] cuts before an ellipsis: whole graphemes only,
/// and with [trim] without the blanks before the cut.
int cutHeadCells(TextSegmenter seg, String text, int room, {bool trim = true}) {
  final cut = _cutScratch;
  _head(seg, text, cut, room, text.length, trim);
  return cut.cells;
}

// The cluster of [text] at [i] ([fitText] cuts between them, in the columns
// [_columns] counts): its end, its columns left in [cut]. Walks the text
// without materialising its clusters. The one step every cut takes; where
// the clusters are smaller than graphemes (the legacy mode) [_Cut.boundary]
// says whether its end splits none.
int _cluster(TextSegmenter seg, String text, _Cut cut, int i) {
  final scan = _widthScan;
  seg.scan(text, i, scan);
  var end = scan.end;
  var cells = scan.width;
  if (cells == 0) {
    cells = scan.first == 0x09 ? 1 : 0;
  } else if (seg.mode == TextMode.graphemes && isLeadingMark(scan.first)) {
    end = i + (scan.first > 0xFFFF ? 2 : 1);
    cells = 0;
  }
  cut.cluster = cells;
  if (seg.mode == TextMode.graphemes) {
    cut.boundary = true;
  } else {
    // a walk that does not go on from where it ended starts on a boundary
    if (cut._at != i || cut._grapheme < i) {
      cut._grapheme = i;
    }
    cut._at = end;
    while (cut._grapheme < end) {
      _cutGraphemes.scan(text, cut._grapheme, _cutGraphemeScan);
      cut._grapheme = _cutGraphemeScan.end;
    }
    cut.boundary = cut._grapheme == end;
  }
  return end;
}

// whether the cluster [start, end) of [text] is a blank: a space of its
// own, which a line is not cut at the ellipsis beside (as RenderParagraph
// trims it)
bool _isBlank(String text, int start, int end) =>
    end - start == 1 && isCutBlank(text.codeUnitAt(start));

// the end of the most clusters from the start, not past [to], that fit [r]
// columns and end on a grapheme boundary; with [trim], moved back over the
// blanks before it
int _head(
  TextSegmenter seg,
  String text,
  _Cut cut,
  int r,
  int to,
  bool trim,
) {
  var w = 0;
  var i = 0;
  cut
    .._at = 0
    .._grapheme = 0;
  var whole = 0; // the end of the last cluster that ends a grapheme
  var wholeCells = 0;
  var kept = 0; // the end of the last such that is not a blank
  var keptCells = 0;
  while (i < to) {
    final end = _cluster(seg, text, cut, i);
    final cells = cut.cluster;
    if (w + cells > r) {
      break;
    }
    w += cells;
    if (cut.boundary) {
      whole = end;
      wholeCells = w;
      if (!_isBlank(text, i, end)) {
        kept = end;
        keptCells = w;
      }
    }
    i = end;
  }
  cut.cells = trim ? keptCells : wholeCells;
  return trim ? kept : whole;
}

// the start of the most clusters up to the end that fit [r] columns, not
// before [from] (a grapheme boundary), and itself on one; [rest] is the
// columns from [from] to the end
int _tail(
  TextSegmenter seg,
  String text,
  _Cut cut,
  int r,
  int from,
  int rest,
) {
  var left = rest;
  var i = from;
  cut
    .._at = from
    .._grapheme = from
    ..boundary = true;
  while ((left > r || !cut.boundary) && i < text.length) {
    i = _cluster(seg, text, cut, i);
    left -= cut.cluster;
  }
  cut.cells = left;
  return i;
}

// [i] moved on over the blank clusters after it, [_Cut.cells] less theirs
int _skipBlanks(TextSegmenter seg, String text, _Cut cut, int i) {
  var at = i;
  cut
    .._at = i
    .._grapheme = i;
  while (at < text.length) {
    final end = _cluster(seg, text, cut, at);
    if (!_isBlank(text, at, end)) {
      break;
    }
    cut.cells -= cut.cluster;
    at = end;
  }
  return at;
}

/// [text] padded with blanks to [width] columns as [segmenter] measures
/// them ([TextSegmenter.width]), placed by [alignment]: [TextAlign.left]
/// (and [TextAlign.justify] and [TextAlign.start], which a string has no
/// direction for) first, with the blanks after it; [TextAlign.right] (and
/// [TextAlign.end]) with the blanks before it; [TextAlign.center] between
/// them, the odd one after. [text] itself where it takes [width] columns or
/// more: a longer one is not cut (cut it with [fitText] first).
///
/// ```dart
/// final cells = TextSegmenter();
/// print('[${padCells(cells, 'ab', 5)}]'); // [ab   ]
/// print('[${padCells(cells, 'ab', 5, alignment: TextAlign.right)}]');
/// // [   ab]
/// print('[${padCells(cells, '日本', 6, alignment: TextAlign.center)}]');
/// // [ 日本  ]
/// ```
String padCells(
  TextSegmenter segmenter,
  String text,
  int width, {
  TextAlign alignment = TextAlign.left,
}) {
  final lack = width - _columns(segmenter, text);
  if (lack <= 0) {
    return text;
  }
  switch (alignment) {
    case TextAlign.right:
    case TextAlign.end:
      return '${' ' * lack}$text';
    case TextAlign.center:
      final before = lack >> 1;
      return '${' ' * before}$text${' ' * (lack - before)}';
    case TextAlign.left:
    case TextAlign.justify:
    case TextAlign.start:
      return '$text${' ' * lack}';
  }
}
