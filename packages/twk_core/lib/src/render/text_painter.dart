part of 'render.dart';

// Examples can assume:
// import 'dart:typed_data';
// late TextSegmenter segmenter;

// ------------------------------------------------------- text painter --

// what a cluster of a paragraph is, for breaking lines (bits)
const int _space = lineSpace;
const int _hyphen = lineHyphen;
const int _digit = lineDigit;
// an ideograph, kana, Hangul syllable or CJK punctuation; no line starts
// with a _cjkClose one (closing punctuation, small kana, prolonged sound
// mark) and none ends with a _cjkOpen one (opening brackets)
const int _cjk = lineCjk;
const int _cjkClose = lineCjkClose;
const int _cjkOpen = lineCjkOpen;
// a line break of the text: no width, never drawn
const int _newline = lineNewline;
// legacy mode: the next cluster is part of the same grapheme
const int _glue = lineGlue;
// a zero width space (dropped) follows
const int _zwsp = lineZwsp;
// a line may break after it, by word
const int _break = lineBreak;
// of several code points: interned in the glyph table when painted
const _multi = 1024;
// code units the split dropped follow it in its span (see
// TextPainter._endOf): a zero width one, a mark without a base, the CR
// of a CR LF that legacy mode splits apart
const _trailed = 2048;
// bits 12 to 15: how many code units the next cluster of its span starts
// after it (0: it is the span's last), 15 for 15 or more, the number then
// kept aside (see TextPainter._startOf)
const int _advShift = advShift;
const _advBig = 15;
const int _advMask = _advBig << _advShift;
// a checkpoint every 2 to the power of _cpShift clusters split
const _cpShift = 5;
const int _cpMask = (1 << _cpShift) - 1;

// the Bidi_Class of a code unit as [BidiClass.index] gives it: L, R, AL,
// a paragraph separator, a segment separator, whitespace, other neutral;
// from LRE on the explicit embeddings, overrides and isolates, their
// terminators and PDF; X9 removes LRE, RLE, LRO, RLO, PDF and BN
const _bcL = 0;
const _bcR = 1;
const _bcAl = 2;
const _bcBn = 9;
const _bcB = 10;
const _bcS = 11;
const _bcWs = 12;
const _bcOn = 13;
const _bcLre = 14;

/// The classes rule L1 resets before a separator and at the end of a line:
/// whitespace, isolate formatting characters and what X9 removes.
const int _bcTrailing = 1 << _bcWs | 1 << _bcBn | 0x1FF << _bcLre;

/// The depth of the bracket stack of rule BD16.
const _maxBrackets = 63;

/// [cp] with the two brackets that have canonical equivalents replaced by
/// them (BD16).
int _canonicalBracket(int cp) => switch (cp) {
  0x2329 => 0x3008,
  0x232A => 0x3009,
  _ => cp,
};

bool _isHighSurrogate(int u) => u >= 0xD800 && u <= 0xDBFF;

bool _isLowSurrogate(int u) => u >= 0xDC00 && u <= 0xDFFF;

/// Whether [cp] is a small hiragana or katakana (ぁ, ッ, ょ), which no line
/// starts with.
bool _isSmallKana(int cp) {
  // katakana are the hiragana 0x60 on
  final h = cp >= 0x30A1 ? cp - 0x60 : cp;
  return (h >= 0x3041 && h <= 0x3049 && h.isOdd) ||
      h == 0x3063 ||
      h == 0x3083 ||
      h == 0x3085 ||
      h == 0x3087 ||
      h == 0x308E ||
      h == 0x3095 ||
      h == 0x3096;
}

/// What the cluster that starts with [cp] and has [length] code points is,
/// for breaking lines.
@pragma('vm:prefer-inline')
int _kindOf(int cp, int length) {
  if (cp < 0x80) {
    if (cp == 0x20) {
      return length == 1 ? _space : 0;
    }
    if (cp == 0x2D) {
      return _hyphen;
    }
    return cp >= 0x30 && cp <= 0x39 ? _digit : 0;
  }
  return _kindOfWide(cp, length);
}

/// [_kindOf] beyond ASCII.
int _kindOfWide(int cp, int length) {
  if (cp < 0x1680) {
    return 0;
  }
  // a space with a mark on it is a letter
  if (length == 1 && isCutBlank(cp)) {
    return _space;
  }
  if (cp >= 0x2010 && cp <= 0x2014 && cp != 0x2011) {
    return _hyphen;
  }
  if (cp >= 0x3001 && cp <= 0x30FF) {
    if (cp >= 0x3008 && cp <= 0x301B) {
      // brackets: opening at even code points, closing at odd ones
      return _cjk | (cp.isEven ? _cjkOpen : _cjkClose);
    }
    final close =
        cp <= 0x3002 ||
        cp == 0x3005 ||
        cp == 0x301C ||
        cp == 0x301E ||
        cp == 0x301F ||
        cp == 0x303B ||
        cp == 0x309D ||
        cp == 0x309E ||
        (cp >= 0x30FB && cp <= 0x30FE) ||
        _isSmallKana(cp);
    return _cjk | (close ? _cjkClose : (cp == 0x301D ? _cjkOpen : 0));
  }
  if (cp >= 0xFF01 && cp <= 0xFF60) {
    return switch (cp) {
      0xFF08 || 0xFF3B || 0xFF5B || 0xFF5F => _cjk | _cjkOpen,
      0xFF01 ||
      0xFF09 ||
      0xFF0C ||
      0xFF0E ||
      0xFF1A ||
      0xFF1B ||
      0xFF1F ||
      0xFF3D ||
      0xFF5D ||
      0xFF60 => _cjk | _cjkClose,
      _ => 0,
    };
  }
  if (cp >= 0x31F0 && cp <= 0x31FF) {
    // small katakana
    return _cjk | _cjkClose;
  }
  return (cp >= 0x2E80 && cp <= 0x2FDF) ||
          (cp >= 0x3400 && cp <= 0x4DBF) ||
          (cp >= 0x4E00 && cp <= 0x9FFF) ||
          (cp >= 0xAC00 && cp <= 0xD7A3) ||
          (cp >= 0xF900 && cp <= 0xFAFF) ||
          (cp >= 0x20000 && cp <= 0x3FFFF)
      ? _cjk
      : 0;
}

/// Whether [cp] breaks a line (LF, CR, VT, FF, NEL, LS, PS).
bool _isNewline(int cp) =>
    (cp >= 0x0A && cp <= 0x0D) || cp == 0x85 || cp == 0x2028 || cp == 0x2029;

final _clusterScan = ClusterScan();

// legacy mode: where the graphemes end, so that a line keeps the clusters
// of one together
final _graphemeSegmenter = TextSegmenter();
final _graphemeScan = ClusterScan();

// a line of a paragraph: the clusters before the ellipsis (start, end),
// those after it (start, end), the span whose pen draws the ellipsis (-1:
// none), the columns, whether wrapping ended it (1), and the first cluster
// it stands for (one an ellipsis at its start hides)
const _lineStride = 8;

// a line as broken, before maxLines and the ellipsis: start, end of what
// is drawn, columns, whether wrapping ended it (1) and whether it is the
// last (2), the last cluster _breakLine read for it, where the next starts
const _rawStride = 6;

/// Whether UTF-16 code unit [c] is a letter or an ideograph of a script
/// without marks of its own: a code point of Grapheme_Cluster_Break Other
/// that takes cells and that nothing before it joins to. Between two of
/// them a cluster ends, as either segmenter splits text and whatever comes
/// before or after, which is where an edited paragraph starts splitting
/// its text again and stops.
bool _plain(int c) =>
    (c >= 0x20 && c < 0x7F) ||
    (c >= 0x4E00 && c <= 0x9FEF) ||
    // Cyrillic А-я, Hebrew א-ת, Arabic ء-غ and ف-ي (the marks are 064B on)
    (c >= 0x0410 && c <= 0x044F) ||
    (c >= 0x05D0 && c <= 0x05EA) ||
    (c >= 0x0621 && c <= 0x063A) ||
    (c >= 0x0641 && c <= 0x064A);

// The empty typed lists a TextPainter starts with, one of each type
// for all of them: a paragraph made allocates none of its own before its
// first layout (a scrolling list makes paragraphs all the time). Nothing
// is written into a list of no elements, and a field that grows is given
// a list of its own.
final _noUint32s = Uint32List(0);
final _noUint16s = Uint16List(0);
final _noInt32s = Int32List(0);
final _noUint8s = Uint8List(0);

/// What a [TextPainter] splits and breaks an edit again with, shared
/// by all of them as one does it at a time: scratch for the clusters split
/// again before they go in their place and for the lines broken again,
/// what [TextPainter._scan] compares and what it found.
final class _Edit {
  var glyphs = Uint32List(0);
  var kinds = Uint16List(0);
  var lines = Int32List(0);
  // the start of the first cluster of each span the edit split again, and
  // the clusters of 15 code units or more to the next and those counts
  var spanLead = Int32List(0);
  final bigAt = <int>[];
  final bigBy = <int>[];
  // where in its span the clusters lined up again
  var syncAt = 0;
  // the first cluster of each span the edit split again (see
  // TextPainter._spanFirst), numbered as in the paragraph
  var spanFirst = Int32List(0);

  // the last span the edit changed; the span of the text as split it was
  // (-1: none), the offset in it past which its text is as it was, and
  // how much longer it is; how many more spans there are
  var lastChanged = 0;
  var pairedOld = -1;
  var suffixFrom = 0;
  var lengthChange = 0;
  var spanShift = 0;

  // where the clusters lined up again: the cluster of the text as split
  // they do from, the span (as numbered now) and whether inside it
  var syncOld = 0;
  var syncSpan = 0;
  var syncInside = false;

  // what the clusters scanned add up to: line breaks, columns, the last
  // drawn one (-1: none) and the columns up to it, whether any is of
  // several code points
  var newlines = 0;
  var cells = 0;
  var drawn = -1;
  var drawnCells = 0;
  var multi = false;

  // a head scan stopped before the end of the text: some of it is left
  var more = false;

  // ... and gave up, for the arrays of the head would not hold what is
  // left to split to the stop
  var gaveUp = false;

  // ... and where it ended (see TextPainter._headEnd): the span, -1 for
  // none, and the offset in it
  var stopSpan = -1;
  var stopAt = 0;
}

// How many columns more than its width a head scan reads for the first
// cluster it can stop at, which also bounds the room it needs.
const _headSlack = 24;

final _edit = _Edit();

/// The places in a text that rules BD16 and X1 to X10 look at, in order:
/// each paired bracket, keyed by the opening bracket it pairs with (as
/// [_canonicalBracket] gives it; negative for a closing one), and each
/// explicit embedding, override, isolate or terminator of them (key 0).
final class _Marks {
  var at = Int32List(16);
  var key = Int32List(16);
  var count = 0;

  void _add(int i, int k) {
    if (count == at.length) {
      at = Int32List(at.length * 2)..setRange(0, count, at);
      key = Int32List(at.length)..setRange(0, count, key);
    }
    at[count] = i;
    key[count++] = k;
  }

  /// The first mark at or after code unit [i], or the count.
  int firstFrom(int i) {
    var lo = 0;
    var hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (at[mid] < i) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Adds the marks of code units [from, to) of [text], whose classes are
  /// [classes], [by] code units on.
  void addFrom(_Joined text, Uint8List classes, int from, int to, int by) {
    for (var i = from; i < to; i++) {
      final c = classes[i];
      if (c >= _bcLre) {
        _add(i + by, 0);
      } else if (c == _bcOn) {
        // the paired brackets are all in the BMP
        final cp = text.codeUnitAt(i);
        final b = TextPainter._bracketIndex(cp);
        if (b >= 0) {
          _add(
            i + by,
            bidiBrackets[b + 2] == 1
                ? _canonicalBracket(cp)
                : -_canonicalBracket(bidiBrackets[b + 1]),
          );
        }
      }
    }
  }

  /// Adds marks [from, to) of [m], [by] code units on.
  void addRange(_Marks m, int from, int to, int by) {
    for (var i = from; i < to; i++) {
      _add(m.at[i] + by, m.key[i]);
    }
  }
}

/// Bracket pairs (open, close) one after another.
final class _Pairs {
  var v = Int32List(32);
  var count = 0;

  void add(int open, int close) {
    if (2 * count == v.length) {
      v = Int32List(v.length * 2)..setRange(0, 2 * count, v);
    }
    v[2 * count] = open;
    v[2 * count++ + 1] = close;
  }

  void reverse() {
    for (var a = 0, b = count - 1; a < b; a++, b--) {
      final o = v[2 * a];
      final c = v[2 * a + 1];
      v[2 * a] = v[2 * b];
      v[2 * a + 1] = v[2 * b + 1];
      v[2 * b] = o;
      v[2 * b + 1] = c;
    }
  }

  /// Whether one of these pairs, in order and apart, spans the place
  /// before code unit [x]: opens before it and closes at or after it.
  bool spans(int x) {
    var lo = 0;
    var hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (v[2 * mid] < x) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo > 0 && x <= v[2 * lo - 1];
  }
}

/// The texts of a paragraph's spans read as the one text they join into,
/// without joining them: [codeUnitAt] finds the span a code unit is in,
/// starting from the one it read last.
final class _Joined {
  var texts = List<String>.filled(4, '');
  var count = 0;
  var length = 0;
  // where each span ends in the text
  var _ends = Int32List(4);
  // the span read last, and where it starts and ends
  var _s = '';
  var _start = 0;
  var _end = 0;

  void setFrom(List<(String, Pen)> spans) {
    final m = spans.length;
    if (texts.length < m) {
      texts = List<String>.filled(_room(m, texts.length), '');
      _ends = Int32List(texts.length);
    }
    var n = 0;
    for (var k = 0; k < m; k++) {
      final s = spans[k].$1;
      texts[k] = s;
      _ends[k] = n += s.length;
    }
    // those after the count go, not to keep their strings alive
    for (var k = m; k < count; k++) {
      texts[k] = '';
    }
    count = m;
    length = n;
    _s = '';
    _start = 0;
    _end = 0;
  }

  /// One text, the whole of it as one span (packed runs: [setFrom] with
  /// no copy of a span's string).
  void setText(String text) {
    for (var k = 1; k < count; k++) {
      texts[k] = '';
    }
    texts[0] = text;
    _ends[0] = length = text.length;
    count = 1;
    _s = '';
    _start = 0;
    _end = 0;
  }

  int codeUnitAt(int i) {
    if (i < _start || i >= _end) {
      _seek(i);
    }
    return _s.codeUnitAt(i - _start);
  }

  /// The span code unit [i] is in made the one read.
  void _seek(int i) {
    var lo = 0;
    var hi = count - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_ends[mid] <= i) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    _s = texts[lo];
    _end = _ends[lo];
    _start = _end - _s.length;
  }

  /// Code units [from, to), after [lead]: a span's own string where they
  /// are all of one, else a new string; how many code units that copied
  /// goes to [copied].
  String substring(int from, int to, String lead) {
    if (from < to) {
      _seek(from);
      if (lead.isEmpty && to <= _end) {
        if (from == _start && to == _end) {
          return _s;
        }
        copied += to - from;
        return _s.substring(from - _start, to - _start);
      }
    }
    final n = lead.length + to - from;
    var units = _units;
    if (units.length < n) {
      units = _units = Uint16List(_room(n, units.length));
    }
    for (var i = 0; i < lead.length; i++) {
      units[i] = lead.codeUnitAt(i);
    }
    for (var i = from, j = lead.length; i < to; i++, j++) {
      units[j] = codeUnitAt(i);
    }
    copied += n;
    return String.fromCharCodes(units, 0, n);
  }

  /// All of it in one string: the span's own where it is one.
  String join() {
    if (count <= 1) {
      return count == 0 ? '' : texts[0];
    }
    final b = StringBuffer();
    for (var k = 0; k < count; k++) {
      b.write(texts[k]);
    }
    copied += length;
    return b.toString();
  }

  /// How many code units [substring] has copied.
  var copied = 0;
  static var _units = Uint16List(64);
}

/// Whether two texts are the same: the same string most often.
bool _same(String a, String b) => identical(a, b) || a == b;

// a piece of a line painted in one call: column, row, span, columns, where
// its glyphs are (one of the _from constants) and their range there
const _segmentStride = 7;

// the glyph of a tab in a painter with tab stops, never drawn: its columns
// are filled
const _tabGlyph = 0x09;

// where a segment's glyphs are: none, the blank cells of a gap a justified
// line stretches; among the clusters (_glyphs); among the lines ordered
// for drawing (_runGlyphs); the ellipsis
const _fromGap = 0;
const _fromClusters = 1;
const _fromOrdered = 2;
const _fromEllipsis = 3;

/// A length for an array that has [had] entries and needs [least], which
/// is more: half as long again at least, so one that keeps growing by a
/// little is not allocated again each time.
int _room(int least, int had) {
  final more = had + (had >> 1);
  return least > more ? least : more;
}

/// Whether two pens are one: the same object, as a span kept from the
/// spans before has, or equal.
@pragma('vm:prefer-inline')
bool _samePen(Pen a, Pen b) => identical(a, b) || a == b;

/// The glyphs of [ellipsis], [width] columns as the canvas's segmenter
/// measures them: the words themselves for one code point and for ASCII
/// text, which can be kept; anything else is shaped by [canvas] (its ids
/// may be others' after a sweep, so it is shaped again on each paint).
GlyphRun _ellipsisGlyphs(Canvas canvas, String ellipsis, int width) {
  if (!_keepsEllipsis(ellipsis)) {
    return canvas.shape(ellipsis);
  }
  if (ellipsis.length == 1) {
    final c = ellipsis.codeUnitAt(0);
    return GlyphRun(Uint32List(1)..[0] = width == 2 ? c | kWide : c, width);
  }
  return GlyphRun(Uint32List.fromList(ellipsis.codeUnits), width);
}

// whether the glyph words of [ellipsis] are its code units, so its run
// can be kept
bool _keepsEllipsis(String ellipsis) {
  if (ellipsis.length == 1) {
    // as the canvas's text paths take a code point: no control (its drop),
    // no surrogate, none whose width terminals disagree on (its flag)
    final c = ellipsis.codeUnitAt(0);
    return c >= 0x20 &&
        c != 0x7F &&
        !(c >= 0x80 && c <= 0x9F) &&
        !_isHighSurrogate(c) &&
        !_isLowSurrogate(c) &&
        !codePointUncertain(c);
  }
  for (var i = 0; i < ellipsis.length; i++) {
    final c = ellipsis.codeUnitAt(i);
    if (c < 0x20 || c >= 0x7F) {
      return false;
    }
  }
  return ellipsis.isNotEmpty;
}

// What a walk of a row of a paragraph looks for and what it found
// ([TextPainter._walkRow]): one for every paragraph, as a walk runs to
// its end before another starts, so that a paragraph carries none of it.
final class _RowWalk {
  // the column it looks for, and the range whose cells it gathers instead
  // where that is not empty
  var x = 0;
  var start = 0;
  var end = 0;

  // the cell at the column, as [TextPainter._cellAt] answers it
  var hitStart = 0;
  var hitEnd = 0;
  var hitEllipsis = false;

  // the columns of the cells drawing the range, -1 for none
  var hullFrom = -1;
  var hullTo = -1;

  // painting an overlay: the canvas the cells of the range are restyled on
  // with [pen], and where the row's first column and the row are on it
  // (null: a query, not a paint)
  Canvas? canvas;
  var canvasX = 0;
  var canvasY = 0;
  var pen = 0;
}

final _walk = _RowWalk();

/// A style laid over the text of a [TextPainter] between the UTF-16
/// offsets [start] and [end] of its spans' text joined, applied when the
/// text is painted and never when it is laid out: setting
/// [TextPainter.overlays] only repaints ([TextInvalidation.paint]), keeps
/// the clusters, the lines and the spans as they are, and the pens of
/// the spans (links, gradients, taps) as they were.
///
/// The [pen] is composed over what is drawn in the cells of the range
/// ([Canvas.composeStyleRange]), so a translucent background shows the one
/// under it, and a wide glyph keeps one style on both its cells. Overlays
/// are applied in the order of their [priority], the lowest first, those of
/// one priority in the order given.
final class TextStyleOverlay {
  /// [pen] over the text from [start] up to [end].
  const TextStyleOverlay(this.start, this.end, this.pen, {this.priority = 0});

  /// The first offset covered.
  final int start;

  /// The offset after the last covered.
  final int end;

  /// The pen composed over the cells of the range.
  final Pen pen;

  /// Which goes over which: a row highlight under a search match under the
  /// current match under the selection, by the numbers a caller gives.
  final int priority;
}

/// What a change to a [TextPainter] invalidated, which its owner redoes:
/// [TextPainter.takeInvalidation] returns it.
enum TextInvalidation {
  /// Nothing the owner has to redo.
  none,

  /// The text keeps its size and its lines, and only what is drawn differs
  /// (new pens, a new alignment): paint again.
  paint,

  /// The text must be laid out again.
  layout,
}

/// Text in spans, each drawn with its own pen, laid out into lines that fit
/// a width and painted onto a [Canvas] at any place, with no render tree: the
/// engine under [RenderParagraph], which owns one.
///
/// The spans are given as (text, pen) and split into clusters once per
/// change, as the [TextSegmenter] given to [layout] splits them (an owner's
/// is the canvas's): what a line holds is drawn exactly as wide as it was
/// measured. Lines break as [wrap] says, at most [maxLines] of them, each
/// placed as [align] says; where text is cut off, [overflow] says how it
/// shows. No line splits a grapheme: a wide glyph that doesn't fit at the
/// end of a line goes to the next. A line break in the text (`\n`, `\r\n`
/// and the like) ends a line; a tab is one blank, or with a [tabWidth] over
/// 1 the columns to the next tab stop; other controls take no room. The
/// pens are looked up in the style table it is painted with once per table.
/// Painting it again allocates nothing.
///
/// An edit of the spans is split again only about where the text changed,
/// from a place before it where the clusters are sure to split as they did
/// to one after it where they line up again, and the lines are broken
/// again from the first line that read what changed to one that starts
/// where a line did: the clusters and lines are those the spans give laid
/// out from scratch, at the cost of the lines the edit moved.
///
/// Its min intrinsic width is the widest piece no line break can split, its
/// max intrinsic width its widest line unbroken, and its intrinsic height
/// the lines it has at a width.
///
/// Head only. A text laid out as one line cut off at its end with an
/// ellipsis ([maxLines] 1 and [TextOverflow.ellipsis]) shows nothing but
/// its first columns, so the first layout splits and measures only those:
/// the clusters up to the first line break of the text, or up to the first
/// one that is not a space (and not the first) with more columns before
/// and in it than the width, which is where the line breaks or is cut. The
/// rest of the text is not split ([debugHeadOnly]); the ellipsis stands for
/// it, as the offset of the text's end is found from the lengths of the
/// spans. Everything a caller sees is as if all of it were split: a layout
/// is the same, so are the cells painted and the answers of [cellAt],
/// [textRangeAt] and [columnsOf]. One place decides when it applies,
/// `_headFits` and `_headW`: the width is at least the ellipsis's, and in
/// [TextOrder.visual] the text has nothing to reorder, as UAX #9 resolves
/// the levels of the head from the whole paragraph, which here is the
/// whole text, so text with a right-to-left character is split and resolved
/// whole. A head serves any narrower width and any [wrap] and [align]. The
/// rest is split (the head again, with it) by the first call that needs it:
/// a wider layout, [minIntrinsicWidth], [maxIntrinsicWidth],
/// [debugDiffFromFresh], another overflow or [maxLines], reordering text in
/// visual order; an edit of the text splits a head again at once (the head
/// is all it costs), and an edit of a text split whole is split again
/// about where it changed. A start or middle ellipsis, [TextOverflow.clip]
/// (its line is drawn whole, to the canvas's clip, and aligned by its
/// whole width) and several lines are laid out from all the clusters.
///
/// In [TextOrder.visual] text with right-to-left characters is broken into
/// lines as stored, then each line drawn in the order UAX #9 gives
/// ([BidiText]): its runs at odd levels reversed by grapheme, their
/// brackets mirrored, an ellipsis where it stands among them.
/// [TextAlign.start] and [TextAlign.end] follow the direction of each
/// line's paragraph. Text without such characters, and any in
/// [TextOrder.logical], is drawn as stored. An edit resolves the levels
/// again only about where the text changed, from a place before it where
/// the levels are sure to resolve as they did to one after it, within its
/// paragraph; the rows whose clusters and levels are as they were are drawn
/// as they were, and only the others ordered again.
///
/// The painter reads no owner and no zone: the segmenter and the text order
/// are given to [layout]. Changing a property records what it invalidated
/// ([takeInvalidation]); [layout] clears it.
///
/// A line laid out and painted onto a canvas, two columns in:
///
/// ```dart
/// final canvas = Canvas(Surface(20, 1), StyleTable(), GlyphTable());
/// final painter = TextPainter([
///   ('Error: ', const Pen(fg: Color.rgb(220, 60, 60))),
///   ('disk full', const Pen()),
/// ]);
/// painter.layout(
///   const BoxConstraints(maxWidth: 20, maxHeight: 1),
///   segmenter: segmenter,
/// );
/// print('${painter.width} x ${painter.height}'); // 16 x 1
/// painter.paint(canvas, 2, 0);
/// ```
///
/// See also:
///
///  * [RenderParagraph], the render object that owns one.
final class TextPainter {
  /// [spans] as (text, pen); replace the list to change them.
  TextPainter(
    this._spans, {
    this._wrap = TextWrap.word,
    this._overflow = TextOverflow.clip,
    this._maxLines,
    this._align = TextAlign.left,
    this._ellipsis = '\u2026',
    this._tabWidth = 1,
    this._tabOriginCol = 0,
  }) : assert((_maxLines ?? 1) > 0, 'one line or more'),
       assert(_tabWidth > 0, 'a tab is a column or more'),
       assert(_tabOriginCol >= 0, 'the origin is not before the text');

  List<(String, Pen)> _spans;

  // the state few texts use, made when first needed (see [_Cold]); null
  // is every field of it at its first value
  _Cold? _c;
  _Cold get _cold => _c ??= _Cold();

  /// For tests: whether this painter made its [_Cold] side object, which
  /// a text without bidi, selection, overlays or edits never does.
  bool get debugHasCold => _c != null;

  // the segmenter the last layout, intrinsic size or diff was given
  TextSegmenter _segmenter = _detachedSegmenter;

  // what the changes since the last layout invalidated
  TextInvalidation _invalidation = TextInvalidation.none;

  void _invalidate(TextInvalidation what) {
    if (what.index > _invalidation.index) {
      _invalidation = what;
    }
  }

  /// What the changes to the properties since the last [layout] or
  /// [takeInvalidation] invalidated, which this call returns and clears: the
  /// owner marks layout or paint by it. A change that alters nothing
  /// invalidates nothing.
  TextInvalidation takeInvalidation() {
    final what = _invalidation;
    _invalidation = TextInvalidation.none;
    return what;
  }

  /// The text as spans of (text, pen), in order; their texts joined are
  /// the text. A new list whose texts differ is split and laid out again
  /// about where they changed ([TextInvalidation.layout]); one with only new
  /// pens is only repainted ([TextInvalidation.paint]). Replace the list to
  /// change them: the painter does not see a change made to it in place.
  ///
  /// A painter given [setPackedRuns] builds the list from them, each time
  /// it is asked, and copies their texts.
  List<(String, Pen)> get spans => _packed ? _packedSpans() : _spans;
  set spans(List<(String, Pen)> s) {
    if (_packed) {
      // from runs over one text to spans: all of it is split again
      _packed = false;
      _ptext = '';
      _pCount = 0;
      _spans = s;
      _wholeSplit = true;
      _textStale = true;
      _reorders = null;
      _pensAllStale(s.length);
      _invalidate(TextInvalidation.layout);
      return;
    }
    final old = _spans;
    var sameText = s.length == old.length;
    var samePens = true;
    for (var k = 0; sameText && k < s.length; k++) {
      sameText = s[k].$1 == old[k].$1;
      samePens = samePens && s[k].$2 == old[k].$2;
    }
    _spans = s;
    if (!sameText) {
      // split again where it changed
      _textStale = true;
      _reorders = null;
      _carryPens(old, s);
      _invalidate(TextInvalidation.layout);
    } else if (!samePens) {
      _carryPens(old, s);
      _invalidate(TextInvalidation.paint);
    }
  }

  var _overlays = const <TextStyleOverlay>[];
  // the overlays in the order they are applied (null: those of [_overlays],
  // which are in order already)
  // (the first [_orderedCount] of [_orderedBuffer], which a change fills
  // again in place: a list a change makes is garbage a drag's every move;
  // what is past the count is stale, and kept)
  // the ranges of the overlays before and after a change not yet painted,
  // whose rows [changedRows] counts: pairs of start, end

  /// Styles laid over the text, applied as it is painted: replace the list
  /// to change them. A change only repaints ([TextInvalidation.paint]) and
  /// does not touch the lines or the clusters; the rows it changes are
  /// counted by [changedRows] while [tracksDamage], those of the old
  /// overlays and of the new. See [TextStyleOverlay].
  List<TextStyleOverlay> get overlays => _overlays;
  set overlays(List<TextStyleOverlay> value) {
    final old = _overlays;
    if (identical(old, value)) {
      return;
    }
    var same = old.length == value.length;
    for (var k = 0; same && k < old.length; k++) {
      final a = old[k];
      final b = value[k];
      same =
          a.start == b.start &&
          a.end == b.end &&
          a.priority == b.priority &&
          a.pen == b.pen;
    }
    if (same) {
      _overlays = value;
      _c?.overlaysOrdered = false;
      return;
    }
    if (tracksDamage) {
      for (final o in old) {
        _cold.overlayDirty
          ..add(o.start)
          ..add(o.end);
      }
      for (final o in value) {
        _cold.overlayDirty
          ..add(o.start)
          ..add(o.end);
      }
    }
    _overlays = value;
    _c?.overlaysOrdered = false;
    _invalidate(TextInvalidation.paint);
  }

  /// The priority a selection set by [setSelection] has by default: over
  /// the overlays of any priority a caller is likely to give.
  static const int selectionPriority = 1 << 30;

  /// Sets the selection: [pen] composed over the text from the offset
  /// [start] up to [end] (UTF-16, of the spans' text joined), as an
  /// overlay of [priority] is, after those of the same priority in
  /// [overlays]. It is one slot of the painter's own, so that a selection
  /// that follows a drag makes no [TextStyleOverlay] and no list for each
  /// change; an empty range clears it. A change only repaints
  /// ([TextInvalidation.paint]), the rows it changes counted by
  /// [changedRows] as those of overlays are.
  void setSelection(
    int start,
    int end,
    Pen pen, {
    int priority = selectionPriority,
  }) {
    if (start >= end) {
      clearSelection();
      return;
    }
    final c = _cold;
    if (c.selStart == start &&
        c.selEnd == end &&
        c.selPriority == priority &&
        c.selPen == pen) {
      return;
    }
    _markSelectionDirty(start, end);
    c
      ..selStart = start
      ..selEnd = end
      ..selPen = pen
      ..selPriority = priority;
    _invalidate(TextInvalidation.paint);
  }

  /// Takes the selection set by [setSelection] away.
  void clearSelection() {
    final c = _c;
    if (c == null || c.selStart >= c.selEnd) {
      return;
    }
    _markSelectionDirty(0, 0);
    c.selStart = c.selEnd = 0;
    c.selPen = const Pen();
    _invalidate(TextInvalidation.paint);
  }

  /// The range [setSelection] holds, as the offsets [selectionStart] to
  /// [selectionEnd]; both 0 for none.
  int get selectionStart => _c?.selStart ?? 0;

  /// The end of the range [setSelection] holds.
  int get selectionEnd => _c?.selEnd ?? 0;

  void _markSelectionDirty(int start, int end) {
    if (tracksDamage) {
      final c = _cold;
      c.overlayDirty
        ..add(c.selStart)
        ..add(c.selEnd)
        ..add(start)
        ..add(end);
    }
  }

  // packed runs ([setPackedRuns]): the text, where run k starts in it (and
  // at [_pCount] where the text ends), its pen; the next runs built there
  // while they are compared with these
  var _packed = false;
  var _ptext = '';
  var _pCount = 0;
  Int32List _pStart = _noInt32s;
  List<Pen> _pPens = _noPens;
  Int32List _qStart = _noInt32s;
  List<Pen> _qPens = _noPens;
  static final _noPens = List<Pen>.empty();
  static const _noPen = Pen();
  // whether the clusters are to be split whole, not about an edit: the text
  // is runs over one text, or was
  var _wholeSplit = false;

  /// The text as runs of one string, each styled by a pen of [palette]:
  /// [text] laid out, split and painted as the spans of the same texts and
  /// pens are ([spans]), with no object for a run and no `substring` of
  /// [text] (but for a cluster that crosses the end of a run, which the
  /// spans split in two; and bidi text, which the resolver copies pieces
  /// of). The runs are words of [arena], from [runOffset], [runCount] of
  /// them (to its end, null), copied here: the arena may be written to
  /// after.
  ///
  /// A word is `end << 8 | pen`: `end` the offset (UTF-16) in the source
  /// where its run ends, 24 bits (up to 16777215), and `pen` the 8 bits
  /// of the index of its pen in [palette], the run's start being the end
  /// of the one before it, 0 for the first. This is the layout of a
  /// token of a line's tokens: `PackedToken`. The ends do not decrease
  /// (a word whose end is not past the one before it is skipped, as is a
  /// run of no text) and what is past the last end, to the end of [text],
  /// has the pen `palette[0]`, as text the tokens leave is plain.
  ///
  /// [baseOffset] is where [text] starts in the source whose offsets the
  /// ends are, 0 by default: a window of a long line is given with it, and
  /// the runs before it or past its end are cut off by it. The text, its
  /// offsets in [lineTextRange], [textRangeAt] and the like are those of
  /// [text], not of the source.
  ///
  /// A call with the same [text] (the same string, or an equal one) and
  /// runs that end where they did only repaints, [TextInvalidation.paint],
  /// of the runs whose pens changed; any other lays out again. A painter
  /// given [spans] again leaves the runs.
  ///
  /// ```dart
  /// final palette = [const Pen(), const Pen(fg: Color.green)];
  /// final runs = Uint32List.fromList([(3 << 8) | 1, (5 << 8) | 0]);
  /// final painter = TextPainter(const [])
  ///   ..setPackedRuns('let x', runs, palette: palette);
  /// ```
  void setPackedRuns(
    String text,
    Uint32List arena, {
    required List<Pen> palette,
    int runOffset = 0,
    int? runCount,
    int baseOffset = 0,
  }) {
    final count = runCount ?? arena.length - runOffset;
    assert(
      runOffset >= 0 && count >= 0 && runOffset + count <= arena.length,
      'the runs are in the arena',
    );
    assert(baseOffset >= 0, 'the window is not before the source');
    assert(
      text.isEmpty || palette.isNotEmpty,
      'the text has a pen: that of index 0',
    );
    final len = text.length;
    if (_qStart.length < count + 2) {
      _qStart = Int32List(count + 2);
      _qPens = List<Pen>.filled(count + 2, _noPen);
    }
    final starts = _qStart;
    final pens = _qPens;
    var n = 0;
    var at = 0;
    for (var r = 0; r < count && at < len; r++) {
      final w = arena[runOffset + r];
      var end = (w >>> 8) - baseOffset;
      if (end <= at) {
        continue;
      }
      if (end > len) {
        end = len;
      }
      starts[n] = at;
      pens[n] = palette[w & 0xFF];
      n++;
      at = end;
    }
    if (at < len) {
      starts[n] = at;
      pens[n] = palette[0];
      n++;
      at = len;
    }
    starts[n] = at;
    var sameBounds = _packed && n == _pCount;
    for (var k = 0; sameBounds && k <= n; k++) {
      sameBounds = starts[k] == _pStart[k];
    }
    if (!(sameBounds && _same(_ptext, text))) {
      _packed = true;
      _spans = const <(String, Pen)>[];
      _ptext = text;
      _pCount = n;
      _swapRuns();
      _wholeSplit = true;
      _textStale = true;
      _reorders = null;
      _pensAllStale(n);
      _invalidate(TextInvalidation.layout);
      return;
    }
    // the same text in the same runs: the pens that changed
    final was = _pPens;
    var first = -1;
    var last = -1;
    for (var k = 0; k < n; k++) {
      if (!_samePen(pens[k], was[k])) {
        if (first < 0) {
          first = k;
        }
        last = k;
      }
    }
    if (first < 0) {
      return;
    }
    _swapRuns();
    _ptext = text;
    if (_pensIn != null) {
      if (_pensFrom >= _pensTo) {
        _pensFrom = first;
        _pensTo = last + 1;
      } else {
        _pensFrom = _pensFrom < first ? _pensFrom : first;
        _pensTo = _pensTo > last + 1 ? _pensTo : last + 1;
      }
    }
    _invalidate(TextInvalidation.paint);
  }

  void _swapRuns() {
    final starts = _pStart;
    final pens = _pPens;
    _pStart = _qStart;
    _pPens = _qPens;
    _qStart = starts;
    _qPens = pens;
  }

  /// All of [n] spans' pens are to be looked up again.
  void _pensAllStale(int n) {
    if (_pensIn == null) {
      return;
    }
    if (_penIds.length < n) {
      _penIds = Int32List(_room(n, _penIds.length));
    }
    _pensFrom = 0;
    _pensTo = n;
  }

  List<(String, Pen)> _packedSpans() => [
    for (var k = 0; k < _pCount; k++)
      (_ptext.substring(_pStart[k], _pStart[k + 1]), _pPens[k]),
  ];

  // the spans' or runs' count, and for span k its text, where it starts
  // in it, its length and its pen: the spans' own strings, or the one text
  @pragma('vm:prefer-inline')
  int get _spanCount => _packed ? _pCount : _spans.length;
  @pragma('vm:prefer-inline')
  String _textIn(int k) => _packed ? _ptext : _spans[k].$1;
  @pragma('vm:prefer-inline')
  int _baseIn(int k) => _packed ? _pStart[k] : 0;
  @pragma('vm:prefer-inline')
  int _lengthIn(int k) =>
      _packed ? _pStart[k + 1] - _pStart[k] : _spans[k].$1.length;
  @pragma('vm:prefer-inline')
  Pen _penIn(int k) => _packed ? _pPens[k] : _spans[k].$2;

  /// The code units of all the spans.
  int _unitCount() {
    if (_packed) {
      return _ptext.length;
    }
    var units = 0;
    for (var k = 0; k < _spans.length; k++) {
      units += _spans[k].$1.length;
    }
    return units;
  }

  /// [TextSegmenter.scan] of the cluster that starts at [i] of a span that
  /// is [len] code units of [s] from [o]; [out] is as for the span's own
  /// text: [ClusterScan.end] in the span, a cluster cut off at its end.
  @pragma('vm:prefer-inline')
  static void _scanIn(
    TextSegmenter seg,
    String s,
    int o,
    int len,
    int i,
    ClusterScan out,
  ) {
    seg.scan(s, o + i, out);
    if (out.end > o + len) {
      _scanCut(seg, s, o + i, o + len, out, i);
    } else if (o != 0) {
      out.end -= o;
    }
  }

  // a cluster of a run that goes past it: scanned as the run alone, as the
  // span of that text is
  @pragma('vm:never-inline')
  static void _scanCut(
    TextSegmenter seg,
    String s,
    int from,
    int to,
    ClusterScan out,
    int i,
  ) {
    seg.scan(s.substring(from, to), 0, out);
    out.end += i;
  }

  /// Carries the ids of the pens of the spans [old] over to the new spans
  /// [s] where their pens are as they were: those from the start and those
  /// from the end that are the same pen as in [old], counted from that end.
  /// Only the pens between, `[_pensFrom, _pensTo)`, are looked up when the
  /// painter is painted next.
  void _carryPens(List<(String, Pen)> old, List<(String, Pen)> s) {
    if (_pensIn == null) {
      return;
    }
    final n = s.length;
    final m = old.length;
    // the pens still to be looked up count as changed
    final most = n < m ? n : m;
    final prefixLimit = _pensFrom < most ? _pensFrom : most;
    var p = 0;
    while (p < prefixLimit && _samePen(s[p].$2, old[p].$2)) {
      p++;
    }
    final keptAtEnd = m - _pensTo;
    final suffixLimit = most - p < keptAtEnd ? most - p : keptAtEnd;
    var q = 0;
    while (q < suffixLimit && _samePen(s[n - 1 - q].$2, old[m - 1 - q].$2)) {
      q++;
    }
    var ids = _penIds;
    if (ids.length < n) {
      ids = Int32List(_room(n, ids.length))..setRange(0, p, _penIds);
    }
    // the copy is from the old ids as they were where the two overlap
    ids.setRange(n - q, n, _penIds, m - q);
    _penIds = ids;
    _pensFrom = p;
    _pensTo = n - q;
  }

  /// The part of one long line [text] that shows in the columns
  /// `[startCol, startCol + width)`, found without reading what lies past it:
  /// `start` and `end` are code unit offsets of cluster boundaries,
  /// `col` the column `start` is at (never past [startCol]: a wide
  /// character or a tab that the window cuts is in it whole, so the line
  /// is drawn `startCol - col` columns left of where the window's left
  /// edge is) and `cols` the columns of `text.substring(start, end)`.
  ///
  /// Give a painter the window as its text, its [tabOriginCol] `col` and
  /// the runs' [setPackedRuns] `baseOffset` `start`: it then splits and
  /// measures the clusters of the window, however long the line is, and
  /// draws what it would of the whole line in those columns. Scrolling
  /// sideways asks again with the last answer's `start` and `col` as
  /// [fromOffset] and [fromCol], so that only the columns between are
  /// read; given none, or ones past [startCol], the line is read from its
  /// start. A [fromOffset] must be a cluster boundary at [fromCol], as an
  /// earlier answer's `start` and `end` are. Plain ASCII is read without
  /// the segmenter, a code unit a column.
  ///
  /// ```dart
  /// final line = 'x' * 1000000;
  /// final w = TextPainter.columnWindow(line, 500000, 80);
  /// print((w.start, w.end, w.col, w.cols)); // (500000, 500080, 500000, 80)
  /// ```
  static ({int start, int end, int col, int cols}) columnWindow(
    String text,
    int startCol,
    int width, {
    TextSegmenter? segmenter,
    int tabWidth = 1,
    int fromOffset = 0,
    int fromCol = 0,
  }) {
    assert(startCol >= 0 && width >= 0, 'the window is in the line');
    assert(tabWidth > 0, 'a tab is a column or more');
    assert(fromOffset >= 0 && fromCol >= 0, 'the start is in the line');
    final seg = segmenter ?? _windowSegmenter;
    final graphemes = seg.mode == TextMode.graphemes;
    final scan = ClusterScan();
    final n = text.length;
    var i = fromOffset;
    var col = fromCol;
    if (fromCol > startCol || i > n) {
      i = 0;
      col = 0;
    }
    var start = -1;
    var startAt = 0;
    final stop = startCol + width;
    while (i < n) {
      if (start < 0 && col >= startCol) {
        start = i;
        startAt = col;
      }
      if (start >= 0 && col >= stop) {
        break;
      }
      final c0 = text.codeUnitAt(i);
      var cells = 1;
      var at = i + 1;
      if (!(graphemes &&
          c0 >= 0x20 &&
          c0 < 0x7F &&
          (at == n || text.codeUnitAt(at) < 0x300))) {
        seg.scan(text, i, scan);
        at = scan.end;
        final cp = scan.first;
        if (scan.width == 0) {
          cells = cp == 0x09 ? 1 : 0;
        } else if (graphemes && isLeadingMark(cp)) {
          at = i + (cp > 0xFFFF ? 2 : 1);
          cells = 0;
        } else {
          cells = scan.width == 2 ? 2 : 1;
        }
        if (cp == 0x09 && scan.width == 0) {
          cells = tabWidth - col % tabWidth;
        }
      }
      if (start < 0 && col + cells > startCol && cells > 0) {
        // the cluster that holds the column of the window's edge
        start = i;
        startAt = col;
      }
      i = at;
      col += cells;
    }
    if (start < 0) {
      start = n;
      startAt = col;
    }
    return (start: start, end: i, col: startAt, cols: col - startAt);
  }

  static final _windowSegmenter = TextSegmenter();

  TextWrap _wrap;

  /// Where a line too long may break, at words by default; a new one lays
  /// it out again.
  TextWrap get wrap => _wrap;
  set wrap(TextWrap w) {
    if (w != _wrap) {
      _wrap = w;
      _linesChanged();
    }
  }

  TextOverflow _overflow;

  /// How text cut off shows, a line too long or the lines beyond
  /// [maxLines]: cut off at the edge by default. A new one lays it out
  /// again.
  TextOverflow get overflow => _overflow;
  set overflow(TextOverflow o) {
    if (o != _overflow) {
      _overflow = o;
      _linesChanged();
    }
  }

  int? _maxLines;

  /// The most lines it shows, 1 or more; null, the default, for as many as
  /// the text has. A new one lays it out again.
  int? get maxLines => _maxLines;
  set maxLines(int? n) {
    assert((n ?? 1) > 0, 'one line or more');
    if (n != _maxLines) {
      _maxLines = n;
      _linesChanged();
    }
  }

  TextAlign _align;

  /// Where each line goes across the width, at the left by default; a new
  /// one only repaints it.
  TextAlign get align => _align;
  set align(TextAlign a) {
    if (a != _align) {
      _align = a;
      _segmentsStale = true;
      _rowsKept = false;
      _invalidate(TextInvalidation.paint);
    }
  }

  String _ellipsis;

  /// The mark that stands for text cut off, `…` by default; `...` is
  /// three columns, which the cut takes from the room as it does the
  /// columns of `…`. A new one lays it out again.
  String get ellipsis => _ellipsis;
  set ellipsis(String e) {
    if (e != _ellipsis) {
      _ellipsis = e;
      _ellipsisCache = null;
      // its width is measured as the spans are split
      _shapedMode = null;
      _linesChanged();
    }
  }

  int _tabWidth;

  /// The distance between tab stops: a tab takes the columns from its own
  /// to the next multiple of it, counted from the column [tabOriginCol]
  /// puts the row's first at. 1, the default, makes a tab a blank of one
  /// column, as it always was. A new one lays it out again.
  int get tabWidth => _tabWidth;
  set tabWidth(int w) {
    assert(w > 0, 'a tab is a column or more');
    if (w != _tabWidth) {
      _tabWidth = w;
      _tabsChanged();
    }
  }

  int _tabOriginCol;

  /// The column of the whole text the rows start at, 0 by default: text
  /// shown from a horizontal offset keeps its tab stops where they are in
  /// the text, so that a tab's width is the distance from `col +
  /// tabOriginCol` to the next multiple of [tabWidth]. A new one lays it
  /// out again.
  int get tabOriginCol => _tabOriginCol;
  set tabOriginCol(int c) {
    assert(c >= 0, 'the origin is not before the text');
    if (c != _tabOriginCol) {
      _tabOriginCol = c;
      _tabsChanged();
    }
  }

  void _tabsChanged() {
    // a tab is told from a blank as the spans are split
    _shapedMode = null;
    _rowsKept = false;
    _linesChanged();
  }

  /// The columns of a tab at column [col] of a row.
  int _tabAt(int col) => _tabWidth - (col + _tabOriginCol) % _tabWidth;

  /// Whether the clusters are measured by column: a tab has stops.
  bool get _tabbed => _tabWidth > 1;

  /// Columns of cluster [i] when it starts at column [col] of its row.
  int _cellsAt(int i, int col) =>
      _glyphs[i] == _tabGlyph ? _tabAt(col) : _cellsOf(i);

  /// Columns of cluster [i] at column [col] of its row: [_cellsAt] where
  /// tabs have stops, else [_cellsOf].
  int _cellsIn(int i, int col) => _tabbed ? _cellsAt(i, col) : _cellsOf(i);

  /// Columns of clusters [a, b) at column [col] of their row: [_widthAt]
  /// where tabs have stops, else [_widthOf].
  int _widthIn(int a, int b, int col) =>
      _tabbed ? _widthAt(a, b, col) : _widthOf(a, b);

  /// Columns of clusters [a, b) when [a] starts at column [col] of its
  /// row.
  int _widthAt(int a, int b, int col) {
    var c = col;
    for (var i = a; i < b; i++) {
      c += _cellsAt(i, c);
    }
    return c - col;
  }

  void _linesChanged() {
    _linesAt = -1;
    _rawAt = -1;
    _invalidate(TextInvalidation.layout);
  }

  /// Whether the text was split by a segmenter other than [segmenter]; if so
  /// it is split again by the next layout, and this says the owner's layout
  /// is stale.
  bool segmenterChanged(TextSegmenter segmenter) {
    if (_shapedMode != null &&
        (_shapedMode != segmenter.mode ||
            _shapedAmbiguous != segmenter.ambiguousWidth)) {
      _shapedMode = null;
      return true;
    }
    return false;
  }

  /// The width of the lines as the last [layout] placed them within its
  /// constraints: the widest line, at least the constraints' minimum.
  int get width => _width;
  var _width = 0;

  /// The height of the last [layout], the lines it kept, within its
  /// constraints.
  int get height => _height;
  var _height = 0;

  // the constraints of the last layout (null: none yet)
  BoxConstraints? _constraints;

  // the clusters of the spans in order, as split by the segmenter of
  // _shapedMode and _shapedAmbiguous (null: to be split again); each
  // with its glyph word as a GlyphRun holds it (0 for a line break, and
  // until it is interned for one of several code points), what it is for
  // breaking lines, and where it starts in its span's text (where it
  // ends is found, [_endOf])
  TextMode? _shapedMode;
  var _shapedAmbiguous = 0;
  // the segmenter the clusters were split by last, which finds where one
  // ends again ([_endOf])
  TextSegmenter _shapedBy = _detachedSegmenter;
  var _count = 0;
  Uint32List _glyphs = _noUint32s;
  Uint16List _kinds = _noUint16s;
  // where the clusters start in their spans' text ([_startOf]): what
  // _advMask of their kind says, the start of the first cluster of each
  // span, and checkpoints, [_cpCount] clusters in order (_cpAt) and where
  // each starts (_cpStart), at most 64 apart, found when a start is first
  // asked for after a split (-1: not yet, which a layout and a paint never
  // need): one every 32nd cluster, and after an edit those of the clusters
  // it split again, the others moved with their clusters; the counts of
  // 15 or more by cluster; the cluster _startOf found last and its start
  Int32List _spanLead = _noInt32s;
  Int32List _cpAt = _noInt32s;
  Int32List _cpStart = _noInt32s;
  var _cpCount = 0;
  Map<int, int>? _bigAdv;
  var _curC = -1;
  var _curS = 0;
  // the span of the clusters, as they come in order: the first cluster of
  // each span of the text as split, the count past the last one with any,
  // and at the spans' count, the count; one int a span, not a cluster
  // ([_spanAt] finds a cluster's), and an edit that adds or takes spans
  // moves O(spans) of them. The span [_spanAt] found last, where the
  // next one asked is mostly in.
  Int32List _spanFirst = _noInt32s;
  var _spanHint = 0;
  // how many spans the table is of: those of the text as split, which an
  // edit reads before it puts the new ones in place
  var _tableSpans = 0;
  // where each span starts in the spans' text joined, and at
  // [_spans.length] its length, of which [_offsetAt] finds where a
  // cluster starts; found when textRangeAt or the bidi levels first ask
  // after a split or an edit: O(spans), not O(clusters) moved at an edit
  Int32List _spanBase = _noInt32s;
  var _offsetsStale = true;
  var _offsetsFound = 0;
  var _hasMulti = false;
  // the line breaks among the clusters, their columns, and the end and
  // the columns of what is left without the spaces at the end
  var _newlines = 0;
  var _cells = 0;
  var _drawn = 0;
  var _drawnCells = 0;
  // the _break bits are set
  var _wordBreaks = false;
  // the clusters of several code points have their ids in _internedIn,
  // but for [_internFrom, _internTo), split again since
  GlyphTable? _internedIn;
  // _internedIn's sweeps then: since a sweep, the ids may be others'
  var _internedSweeps = 0;
  var _internFrom = 0;
  var _internTo = 0;
  var _ellipsisWidth = 1;
  GlyphRun? _ellipsisCache;
  // what [_ellipsisWidth] was measured for: the segmenter, its mode and
  // ambiguous width, the ellipsis
  TextSegmenter? _ellipsisSeg;
  TextMode? _ellipsisMode;
  var _ellipsisAmbiguous = 0;
  String? _ellipsisOf;

  // whether the clusters are a head of the text only (see the class doc):
  // [_count] is how many are split, the totals are theirs, and the width
  // they were split for
  var _partial = false;
  var _headLimit = 0;
  // whether the spans have a character that may reorder them (null: not
  // looked for since the text changed)
  bool? _reorders;

  /// For tests: lay out in full even where only the head of the text is
  /// needed, so that a test compares the two on the same input. Set it
  /// before the first layout, or the next call that needs the rest splits it.
  var debugForceFull = false;

  /// For tests: whether the clusters split are only the head of the text a
  /// one-line layout cut at its end needs, the rest not split yet.
  bool get debugHeadOnly => _partial;

  // the texts of the spans as split, and whether they changed since
  // (_resplit)
  var _shapedTexts = const <String>[];
  var _textStale = false;
  var _clustersSplit = 0;
  var _linesBroken = 0;

  // the ids in _pensIn of the pens of the spans (null: to be looked up),
  // but for those of [_pensFrom, _pensTo), new since (both the count of
  // spans when none is)
  StyleTable? _pensIn;
  Int32List _penIds = _noInt32s;
  var _pensFrom = 0;
  var _pensTo = 0;

  // the lines laid out at _linesAt columns (-1: to be laid out again)
  var _linesAt = -1;
  var _lineCount = 0;
  Int32List _lines = _noInt32s;
  // the lines as broken at _rawAt columns (-1: none), and with _edited
  // the edit of the clusters since: those before _editFrom are as they
  // were, those from _editOld on are those from _editNew on now
  var _rawAt = -1;
  var _rawCount = 0;
  Int32List _raw = _noInt32s;
  var _edited = false;

  // what painting draws, worked out on the first paint after a layout
  var _segmentsStale = true;
  var _segmentCount = 0;
  Int32List _segments = _noInt32s;

  // what _breakLine found: the end of what the line draws, its columns,
  // whether wrapping ended it, whether it is the last, the last cluster it
  // read (the count when it took the totals)
  var _end = 0;
  var _endWidth = 0;
  var _soft = false;
  var _last = false;
  var _stop = 0;

  // the owner's text order; in visual order, when the text has characters
  // that may reorder it, the levels UAX #9 resolves for it, brought up to
  // date when stale: for each code unit of the text of the spans joined
  // (_bidiWas, read as one without joining it) its level and Bidi_Class,
  // and where each of its
  // paragraphs starts and its level; how many levels are not 0 (when none
  // is, it is drawn as stored); the arrays an edit fills before they swap
  TextOrder _order = TextOrder.logical;
  var _bidiStale = true;
  var _bidiOn = false;
  var _bidiValid = false;
  // the text whose levels are resolved, and the spans' text now; made
  // when first read, as only a text that may reorder reads them
  // the levels of a line after rule L1

  // what the rows ordered for drawing were built from, for the next build
  // to take those it can (_buildSegments): whether they can be taken
  // (all are built again otherwise), the box's width then, the rows, the
  // lines then (_lineStride each) and where each row's segments and
  // glyphs start (two each, and at the end their counts), the segments
  // and glyphs as they were; how many rows were ordered for drawing
  var _rowsKept = false;
  // whether _buildStored built them, not _buildOrdered
  var _rowsStored = false;
  var _rowsWidth = 0;
  var _rowsWere = 0;
  Int32List _linesWere = _noInt32s;
  Int32List _rowAt = _noInt32s;
  Int32List _rowAtWere = _noInt32s;
  Int32List _segmentsWere = _noInt32s;
  Uint32List _runGlyphsWere = _noUint32s;
  var _linesOrdered = 0;
  // the clusters changed since the rows were built: those before
  // _changedFrom are as they were, those from _changedTo on are those
  // _changedShift before them then, in spans of the same index unless
  // _spansMoved

  // a line ordered for drawing (_orderLine): its items as drawn from left
  // to right, each a cluster or -1 for the ellipsis, and whether each is
  // at an odd level; scratch for the items in logical order, their levels
  // and where each goes
  // where tab stops are in the line ordered for drawing: the columns of the
  // tab drawn at each item, 0 for another (only filled where [_tabbed])
  // the glyphs of every line ordered for drawing, one after another, and
  // how many there are
  Uint32List _runGlyphs = _noUint32s;
  var _runGlyphCount = 0;

  /// Splits the spans into clusters unless they are split as the owner's
  /// segmenter splits them (an edit: where the text changed), and finds
  /// where lines may break by word if they do.
  ///
  /// With a [headW] (the columns of a layout, [_headW]) a text that is a
  /// one-line layout cut at its end is split as a head only; a head that
  /// does not serve [headW], or any call with none, splits the rest.
  void _shape([int headW = -1]) {
    final seg = _segmenter;
    if (_shapedMode != seg.mode || _shapedAmbiguous != seg.ambiguousWidth) {
      _split(seg, headW);
    } else if (_partial) {
      if (_textStale) {
        _split(seg, headW);
      } else if (!_headFits(headW)) {
        _split(seg);
      } else if (headW > _headLimit) {
        // a wider one line: a head at its width, not the whole text
        _split(seg, headW);
      }
    } else if (_textStale) {
      if (_wholeSplit || (!tracksDamage && _shortText())) {
        // a few clusters split again whole cost less than finding what
        // changed in them; a painter that tracks the rows an edit changed
        // finds them
        _split(seg, headW);
      } else {
        _resplit(seg);
      }
    }
    // where lines may break by word: found when a line does not fit, or
    // for the intrinsic widths (_wantWordBreaks)
    if (_bidiStale) {
      _findBidi();
    }
  }

  /// Finds where lines may break by word ([_findWordBreaks]) if they do and
  /// that is not known yet: a line that fits, the most common, never asks.
  void _wantWordBreaks() {
    if (_wrap == TextWrap.word && !_wordBreaks) {
      _findWordBreaks();
    }
  }

  /// The longest text, in code units, that an edit splits again whole
  /// ([_split]) rather than where it changed ([_resplit]).
  static const _shortUnits = 64;

  /// Whether the spans hold [_shortUnits] code units or fewer.
  bool _shortText() {
    if (_packed) {
      return _ptext.length <= _shortUnits;
    }
    final spans = _spans;
    var n = 0;
    for (var k = 0; k < spans.length; k++) {
      n += spans[k].$1.length;
      if (n > _shortUnits) {
        return false;
      }
    }
    return true;
  }

  /// In visual order, resolves the levels of the text when it has a
  /// character that may take it out of logical order, after an edit those
  /// it may have changed ([_resolveEdit]); text without one is drawn as
  /// stored.
  void _findBidi() {
    _bidiStale = false;
    _segmentsStale = true;
    final was = _bidiOn;
    _bidiOn = false;
    final reorders = _order == TextOrder.visual && _anyReorders();
    if (!reorders) {
      _bidiValid = false;
      _rowsKept = _rowsKept && !was;
      return;
    }
    final text = _packed
        ? (_cold.bidiNow..setText(_ptext))
        : (_cold.bidiNow..setFrom(_spans));
    var from = 0;
    var to = text.length;
    if (_bidiValid) {
      _resolveEdit(text);
      from = _windowFrom;
      to = _windowTo;
    } else {
      _resolveAll(text);
      _rowsKept = false;
    }
    _bidiOn = _cold.nonZero > 0;
    if (_bidiOn != was) {
      _rowsKept = false;
    }
    if (!_bidiOn) {
      return;
    }
    if (_offsetsStale) {
      _findOffsets();
    }
    if (from < to) {
      // the clusters whose levels the edit may have changed
      var lo = 0;
      var hi = _count;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (_offsetAt(mid + 1) <= from) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      final first = lo;
      hi = _count;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (_offsetAt(mid) < to) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      _changed(first, to >= text.length ? _count + 1 : lo);
    }
  }

  /// Counts the clusters [from, to) as changed since the rows were built.
  void _changed(int from, int to) {
    final cold = _cold;
    if (from < cold.changedFrom) {
      cold.changedFrom = from;
    }
    if (to > cold.changedTo) {
      cold.changedTo = to;
    }
  }

  /// The levels of [text] resolved from scratch.
  void _resolveAll(_Joined text) {
    final cold = _cold;
    final bidi = BidiText(text.join());
    final n = text.length;
    if (cold.levels.length < n) {
      cold.levels = Uint8List(_room(n, cold.levels.length));
      cold.classes = Uint8List(cold.levels.length);
    }
    cold.levels.setRange(0, n, bidi.levels);
    // the classes it resolved them from, as [_classesOf] finds them
    cold.classes.setRange(0, n, bidiClassesOf(bidi));
    final paragraphs = bidi.paragraphs;
    final m = paragraphs.length;
    if (cold.paraStarts.length < m) {
      cold.paraStarts = Int32List(_room(m, cold.paraStarts.length));
      cold.paraLevels = Uint8List(cold.paraStarts.length);
    }
    for (var p = 0; p < m; p++) {
      cold.paraStarts[p] = paragraphs[p].start;
      cold.paraLevels[p] = paragraphs[p].level;
    }
    cold.paraCount = m;
    cold.nonZero = _nonZeroIn(cold.levels, 0, n);
    cold.marks.count = 0;
    cold.marks.addFrom(text, cold.classes, 0, n, 0);
    _swapTexts();
    _bidiValid = true;
    cold.levelsResolved += n;
  }

  /// The spans' text now made the one whose levels are resolved, to tell
  /// what the next edit changes.
  void _swapTexts() {
    final cold = _cold;
    final was = cold.bidiWas;
    cold.bidiWas = cold.bidiNow;
    cold.bidiNow = was;
  }

  /// Puts the Bidi_Class of code units [from, to) of [text] into [out],
  /// both of a surrogate pair that of its code point.
  static void _classesOf(_Joined text, Uint8List out, int from, int to) {
    for (var i = from; i < to; i++) {
      var cp = text.codeUnitAt(i);
      if (cp >= 0xD800 && cp <= 0xDFFF) {
        if (cp <= 0xDBFF && i + 1 < text.length) {
          final lo = text.codeUnitAt(i + 1);
          if (lo >= 0xDC00 && lo <= 0xDFFF) {
            cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
          }
        } else if (cp >= 0xDC00 && i > 0) {
          final hi = text.codeUnitAt(i - 1);
          if (hi >= 0xD800 && hi <= 0xDBFF) {
            cp = 0x10000 + ((hi - 0xD800) << 10) + (cp - 0xDC00);
          }
        }
      }
      out[i] = bidiClassOf(cp).index;
    }
  }

  static int _nonZeroIn(Uint8List levels, int from, int to) {
    var n = 0;
    for (var i = from; i < to; i++) {
      if (levels[i] != 0) {
        n++;
      }
    }
    return n;
  }

  /// The paragraph code unit [unit] is in; the last for the end.
  int _paragraphAt(int unit) {
    final cold = _cold;
    var lo = 0;
    var hi = cold.paraCount - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (cold.paraStarts[mid] <= unit) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// Where paragraph [p] ends.
  int _paragraphEnd(int p) =>
      p + 1 < _cold.paraCount ? _cold.paraStarts[p + 1] : _cold.bidiWas.length;

  // the code units of the text whose levels _resolveEdit resolved again
  var _windowFrom = 0;
  var _windowTo = 0;

  /// Brings the levels of `_bidiWas` up to [text] by resolving again
  /// what the edit between them can have changed, and leaves those code
  /// units in [_windowFrom], [_windowTo].
  ///
  /// Paragraphs resolve apart (UAX #9 rule P1): only those the edit
  /// touched are resolved again. Within one, where no explicit embedding,
  /// override or isolate is and no more brackets are open at once than
  /// rule BD16 keeps, a place no bracket pair spans with a strong
  /// character (L, R or AL) just before it splits the paragraph in two
  /// whose levels don't depend on each other: no rule looks past that
  /// character, and the paragraph's level (P2) is found before it. So the
  /// levels from the last such place before the edit to the first after it
  /// in both texts are resolved, as a paragraph of the paragraph's level
  /// that starts with a strong character of that class; those before and
  /// after are as they were. A bracket the edit pairs with one far off
  /// spans what is between them, and an explicit formatting character
  /// makes its paragraph resolve all of it again.
  void _resolveEdit(_Joined text) {
    final cold = _cold;
    final old = cold.bidiWas;
    final n0 = old.length;
    final n = text.length;
    final most = n0 < n ? n0 : n;
    // what the two have in common at the start and at the end: the spans
    // that are as they were, and on from them
    final texts = old.texts;
    final spans = text.texts;
    final m0 = old.count;
    final m = text.count;
    var k = 0;
    var a = 0;
    while (k < m0 && k < m && _same(texts[k], spans[k])) {
      a += texts[k++].length;
    }
    while (a < most && old.codeUnitAt(a) == text.codeUnitAt(a)) {
      a++;
    }
    _windowFrom = 0;
    _windowTo = 0;
    if (a == n0 && a == n) {
      _swapTexts();
      return;
    }
    var j = 0;
    var c = 0;
    while (j < m0 - k &&
        j < m - k &&
        _same(texts[m0 - 1 - j], spans[m - 1 - j])) {
      c += texts[m0 - 1 - j++].length;
    }
    if (c > most - a) {
      c = most - a;
    }
    while (c < most - a &&
        old.codeUnitAt(n0 - 1 - c) == text.codeUnitAt(n - 1 - c)) {
      c++;
    }
    // a surrogate pair either side goes with what changed
    if (a > 0 && _isHighSurrogate(text.codeUnitAt(a - 1))) {
      a--;
    }
    if (c > 0 && _isLowSurrogate(text.codeUnitAt(n - c))) {
      c--;
    }
    final d = n - n0;
    // [a, e) of the text is what changed, [a, e - d) of the old text
    final e = n - c;
    if (cold.levelsNext.length < n) {
      cold.levelsNext = Uint8List(_room(n, cold.levelsNext.length));
      cold.classesNext = Uint8List(cold.levelsNext.length);
    }
    final levels = cold.levelsNext;
    final classes = cold.classesNext;
    levels
      ..setRange(0, a, cold.levels)
      ..setRange(e, n, cold.levels, e - d);
    classes
      ..setRange(0, a, cold.classes)
      ..setRange(e, n, cold.classes, e - d);
    _classesOf(text, classes, a, e);
    final marks = cold.marks;
    final next = cold.marksNext..count = 0;
    final i1 = marks.firstFrom(e - d);
    next
      ..addRange(marks, 0, marks.firstFrom(a), 0)
      ..addFrom(text, classes, a, e, 0)
      ..addRange(marks, i1, marks.count, d);
    // the paragraphs the edit touched: [p0, p1] of the old text, from
    // pStart to pEnd of the text
    final int p0;
    final int pStart;
    if (a > 0 &&
        classes[a - 1] == _bcB &&
        (old.codeUnitAt(a - 1) != 0x0D ||
            ((a >= n0 || old.codeUnitAt(a) != 0x0A) &&
                (a >= n || text.codeUnitAt(a) != 0x0A)))) {
      // the edit starts a paragraph in both
      p0 = _paragraphAt(a - 1) + 1;
      pStart = a;
    } else {
      p0 = a > 0 ? _paragraphAt(a - 1) : 0;
      pStart = cold.paraStarts[p0];
    }
    final p1 = c == 0 ? cold.paraCount - 1 : _paragraphAt(n0 - c);
    final pEnd = c == 0 ? n : _paragraphEnd(p1) + d;
    var from = pStart;
    var to = pEnd;
    var oldTo = pEnd - d;
    var level = -1;
    var found = false;
    if (p0 == p1 &&
        pStart < pEnd &&
        _oneParagraph(text, classes, a > pStart ? a - 1 : pStart, e, pEnd)) {
      found = _findWindow(text, classes, pStart, pEnd, a, e, d);
      if (found) {
        from = _windowFrom;
        to = _windowTo;
        oldTo = to - d;
        level = cold.paraLevels[p0];
        if (from == pStart) {
          // the paragraph's level is found in what is resolved
          level = -1;
        }
      }
    }
    var nonZero = cold.nonZero - _nonZeroIn(cold.levels, from, oldTo);
    if (from < to) {
      final ctx = level < 0 ? 0 : 1;
      final part = text.substring(
        from,
        to,
        ctx == 0 ? '' : _strongOf(classes[from - 1]),
      );
      final bidi = BidiText(
        part,
        direction: level < 0
            ? null
            : (level.isOdd ? TextDirection.rtl : TextDirection.ltr),
      );
      levels.setRange(from, to, bidi.levels, ctx);
      cold.levelsResolved += to - from;
      final paragraphs = bidi.paragraphs;
      if (found) {
        final l = paragraphs.first.level;
        if (level < 0 && to < pEnd && l != cold.paraLevels[p0]) {
          // a paragraph of another direction: all of it again
          _windowFrom = pStart;
          _windowTo = pEnd;
          final f = _resolveParagraphs(text, levels, pStart, pEnd, p0, p1, d);
          _swapLevels(f);
          return;
        }
        cold.paraLevels[p0] = l;
      } else {
        _setParagraphs(paragraphs, pStart, p0, p1, d);
      }
    } else if (!found) {
      _setParagraphs(const [], pStart, p0, p1, d);
    }
    if (found) {
      for (var p = p0 + 1; p < cold.paraCount; p++) {
        cold.paraStarts[p] += d;
      }
    }
    nonZero += _nonZeroIn(levels, from, to);
    _windowFrom = from;
    _windowTo = to;
    cold.nonZero = nonZero;
    _swapLevels(-1);
  }

  /// Resolves the paragraphs [pStart, pEnd) of [text] into [levels], in
  /// place of [p0, p1] of the old text, and returns how many of its
  /// levels are not 0 then.
  int _resolveParagraphs(
    _Joined text,
    Uint8List levels,
    int pStart,
    int pEnd,
    int p0,
    int p1,
    int d,
  ) {
    final cold = _cold;
    final nonZero = cold.nonZero - _nonZeroIn(cold.levels, pStart, pEnd - d);
    final bidi = BidiText(text.substring(pStart, pEnd, ''));
    levels.setRange(pStart, pEnd, bidi.levels);
    cold.levelsResolved += pEnd - pStart;
    _setParagraphs(bidi.paragraphs, pStart, p0, p1, d);
    return nonZero + _nonZeroIn(levels, pStart, pEnd);
  }

  /// The levels and classes filled in made the text's, the spans' text
  /// now the one they are of, and [nonZero] the levels not 0 unless it is
  /// -1.
  void _swapLevels(int nonZero) {
    final cold = _cold;
    final l = cold.levels;
    final c = cold.classes;
    final marks = cold.marks;
    cold
      ..levels = cold.levelsNext
      ..classes = cold.classesNext
      ..marks = cold.marksNext
      ..levelsNext = l
      ..classesNext = c
      ..marksNext = marks;
    _swapTexts();
    if (nonZero >= 0) {
      cold.nonZero = nonZero;
    }
  }

  /// Paragraphs [p0, p1] of the old text replaced by [paragraphs], found
  /// in the text from [pStart] on; those after them [d] code units on.
  void _setParagraphs(
    List<BidiParagraph> paragraphs,
    int pStart,
    int p0,
    int p1,
    int d,
  ) {
    final cold = _cold;
    final added = paragraphs.length;
    final kept = cold.paraCount - 1 - p1;
    final m = p0 + added + kept;
    var starts = cold.paraStarts;
    var lv = cold.paraLevels;
    if (starts.length < m) {
      starts = Int32List(_room(m, starts.length))
        ..setRange(0, p0, cold.paraStarts);
      lv = Uint8List(starts.length)..setRange(0, p0, cold.paraLevels);
    }
    // those after the edit move first, to where they go
    starts.setRange(p0 + added, m, cold.paraStarts, p1 + 1);
    lv.setRange(p0 + added, m, cold.paraLevels, p1 + 1);
    for (var p = p0 + added; p < m; p++) {
      starts[p] += d;
    }
    for (var k = 0; k < added; k++) {
      starts[p0 + k] = pStart + paragraphs[k].start;
      lv[p0 + k] = paragraphs[k].level;
    }
    cold
      ..paraStarts = starts
      ..paraLevels = lv
      ..paraCount = m;
  }

  /// Whether code units [from, to) of [text], with [classes], end no
  /// paragraph before [pEnd]: the edit that changed them, and the code
  /// unit before them, in a paragraph that ended nowhere else.
  static bool _oneParagraph(
    _Joined text,
    Uint8List classes,
    int from,
    int to,
    int pEnd,
  ) {
    final end = to < pEnd - 1 ? to : pEnd - 1;
    for (var i = from; i < end; i++) {
      if (classes[i] == _bcB &&
          (text.codeUnitAt(i) != 0x0D || text.codeUnitAt(i + 1) != 0x0A)) {
        return false;
      }
    }
    return true;
  }

  /// In the paragraph [pStart, pEnd) of [text] that the edit changed at
  /// [a, e) ([a, e - d) of the old text), finds the last place at or
  /// before [a] and the first after [e] in both texts where the paragraph
  /// splits in two that resolve apart ([_resolveEdit]), the start and the
  /// end of the paragraph when there is none, and leaves them in
  /// [_windowFrom], [_windowTo]. False where the paragraph, as it was or
  /// is, has an explicit embedding, override or isolate, or more brackets
  /// open at once than rule BD16 keeps.
  bool _findWindow(
    _Joined text,
    Uint8List classes,
    int pStart,
    int pEnd,
    int a,
    int e,
    int d,
  ) {
    final cold = _cold;
    final now = cold.spannedNow;
    final was = cold.spannedWas;
    if (!_pairsIn(cold.marksNext, pStart, pEnd, now) ||
        !_pairsIn(cold.marks, pStart, pEnd - d, was)) {
      return false;
    }
    var s = pStart;
    for (var x = a; x > pStart; x--) {
      if (classes[x - 1] <= _bcAl &&
          !now.spans(x) &&
          !was.spans(x) &&
          !_splitsPair(text, x)) {
        s = x;
        break;
      }
    }
    var q = pEnd;
    for (var x = e + 1; x < pEnd; x++) {
      if (classes[x - 1] <= _bcAl &&
          !now.spans(x) &&
          !was.spans(x - d) &&
          !_splitsPair(text, x)) {
        q = x;
        break;
      }
    }
    _windowFrom = s;
    _windowTo = q;
    return true;
  }

  // the brackets and explicit formatting characters of the text, and
  // those of the text after an edit; the outermost bracket pairs of a
  // paragraph of either, and all of them as they are found; made when
  // first read, as only a text that may reorder reads them

  /// Pairs the brackets of [marks] in the paragraph [from, to) as rule
  /// BD16 does, and puts the outermost pairs into [out]. False where the
  /// paragraph has an explicit embedding, override or isolate, or more
  /// brackets open at once than BD16 keeps.
  bool _pairsIn(_Marks marks, int from, int to, _Pairs out) {
    final cold = _cold;
    final keys = cold.openKeys;
    final opens = cold.openAt;
    final found = cold.found..count = 0;
    final at = marks.at;
    final key = marks.key;
    var depth = 0;
    for (var i = marks.firstFrom(from); i < marks.count && at[i] < to; i++) {
      final k = key[i];
      if (k == 0) {
        return false;
      }
      if (k > 0) {
        if (depth == _maxBrackets) {
          return false;
        }
        keys[depth] = k;
        opens[depth++] = at[i];
        continue;
      }
      for (var j = depth - 1; j >= 0; j--) {
        if (keys[j] == -k) {
          found.add(opens[j], at[i]);
          depth = j;
          break;
        }
      }
    }
    // found as they close, nested or one after the other: one is
    // outermost when it opens before every one found after it
    out.count = 0;
    var first = 1 << 30;
    for (var p = found.count - 1; p >= 0; p--) {
      final o = found.v[2 * p];
      if (o < first) {
        out.add(o, found.v[2 * p + 1]);
        first = o;
      }
    }
    out.reverse();
    return true;
  }

  /// The index of [cp]'s triple in [bidiBrackets], or -1.
  static int _bracketIndex(int cp) {
    if (cp < 0x28) {
      return -1;
    }
    var lo = 0;
    var hi = bidiBrackets.length ~/ 3 - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final v = bidiBrackets[mid * 3];
      if (cp < v) {
        hi = mid - 1;
      } else if (cp > v) {
        lo = mid + 1;
      } else {
        return mid * 3;
      }
    }
    return -1;
  }

  /// Whether a place before code unit [i] of [text] is inside a surrogate
  /// pair.
  static bool _splitsPair(_Joined text, int i) =>
      i > 0 &&
      i < text.length &&
      _isLowSurrogate(text.codeUnitAt(i)) &&
      _isHighSurrogate(text.codeUnitAt(i - 1));

  /// A strong character of Bidi_Class [k] (L, R or AL).
  static String _strongOf(int k) => switch (k) {
    _bcL => 'a',
    _bcR => '\u05D0',
    _ => '\u0627',
  };

  /// Splits the spans into clusters as [seg] splits them: all of them, or
  /// for a [headW] of 0 or more only as many as a one-line layout cut at its
  /// end at that width needs (see [TextPainter]'s doc, "Head only"), when
  /// [_headFits] says that serves.
  void _split(TextSegmenter seg, [int headW = -1]) {
    _wholeSplit = false;
    _bidiStale = true;
    _partial = false;
    _wordBreaks = false;
    _textStale = false;
    _shapedMode = seg.mode;
    _shapedAmbiguous = seg.ambiguousWidth;
    _shapedBy = seg;
    _linesAt = -1;
    _rawAt = -1;
    _edited = false;
    _segmentsStale = true;
    _rowsKept = false;
    _offsetsStale = true;
    _internedIn = null;
    _internFrom = 0;
    _internTo = 0;
    // the ellipsis measured again only by another segmenter or ellipsis
    if (!identical(seg, _ellipsisSeg) ||
        seg.mode != _ellipsisMode ||
        seg.ambiguousWidth != _ellipsisAmbiguous ||
        !identical(_ellipsis, _ellipsisOf)) {
      _ellipsisSeg = seg;
      _ellipsisMode = seg.mode;
      _ellipsisAmbiguous = seg.ambiguousWidth;
      _ellipsisOf = _ellipsis;
      final ellipsisWidth = seg.width(_ellipsis);
      if (ellipsisWidth != _ellipsisWidth) {
        _ellipsisCache = null;
        _ellipsisWidth = ellipsisWidth;
      }
    }
    final nSpans = _spanCount;
    final units = _unitCount();
    final head = _headFits(headW);
    // a head has room for the columns it reads and grows when it needs
    final want = head && headW + _headSlack + 8 < units
        ? headW + _headSlack + 8
        : units;
    if (_glyphs.length < want) {
      final n = _room(want, _glyphs.length);
      _glyphs = Uint32List(n);
      _kinds = Uint16List(n);
    }
    if (_spanFirst.length <= nSpans) {
      _spanFirst = Int32List(_room(nSpans + 1, _spanFirst.length));
      _spanLead = Int32List(_spanFirst.length);
    }
    _spanHint = 0;
    _tableSpans = nSpans;
    _curC = -1;
    _bigAdv = null;
    var more = false;
    var stopSpan = -1;
    var stopAt = 0;
    if (head) {
      _headEnd(seg, headW);
      final h = _edit;
      if (h.gaveUp) {
        // many spaces past the width: the head is no gain
        _split(seg);
        return;
      }
      more = h.more;
      stopSpan = h.stopSpan;
      stopAt = h.stopAt;
    }
    _count = _scan(
      seg,
      0,
      0,
      0,
      edit: false,
      stopSpan: stopSpan,
      stopAt: stopAt,
    );
    final e = _edit;
    _partial = more;
    // a head that stopped at the first line break holds the one line
    // whatever the width
    _headLimit = e.newlines > 0 ? 1 << 40 : headW;
    _hasMulti = e.multi;
    _newlines = e.newlines;
    _cells = e.cells;
    _drawn = e.drawn + 1;
    _drawnCells = e.drawnCells;
    _keepTexts();
  }

  /// Where a head scan for a layout at `headW` columns ends, found before
  /// the scan so that its loop carries no check for it: `_Edit.stopSpan`
  /// and `_Edit.stopAt`, the span and offset after the first cluster drawn
  /// past `headW` columns that is not a space (and not the first) or after
  /// the first line break, or -1 where the text ends first; `_Edit.more`
  /// whether text is left after it, and `_Edit.gaveUp` where it read
  /// `_headSlack` columns more than `headW`, all of them spaces or the
  /// first cluster. It steps as [_scan] does (one cluster for one the scan
  /// stores, none for one it drops), so the offset is a cluster boundary the
  /// scan reaches; a test holds the two together.
  void _headEnd(TextSegmenter seg, int headW) {
    final e = _edit
      ..stopSpan = -1
      ..stopAt = 0
      ..more = false
      ..gaveUp = false;
    final nSpans = _spanCount;
    final scan = _clusterScan;
    final graphemes = seg.mode == TextMode.graphemes;
    var n = 0;
    var cells = 0;
    for (var k = 0; k < nSpans; k++) {
      final s = _textIn(k);
      final o = _baseIn(k);
      final len = _lengthIn(k);
      var i = 0;
      while (i < len) {
        final start = i;
        final c0 = s.codeUnitAt(o + i);
        bool space;
        if (graphemes &&
            c0 >= 0x20 &&
            c0 < 0x7F &&
            (i + 1 == len || s.codeUnitAt(o + i + 1) < 0x300)) {
          i++;
          space = c0 == 0x20;
          cells++;
        } else {
          _scanIn(seg, s, o, len, i, scan);
          i = scan.end;
          final cp = scan.first;
          if (scan.width == 0) {
            if (_isNewline(cp)) {
              if (cp == 0x0D &&
                  i == start + 1 &&
                  i < len &&
                  s.codeUnitAt(o + i) == 0x0A) {
                continue;
              }
              e
                ..stopSpan = k
                ..stopAt = i
                ..more = _textAfter(k, i);
              return;
            } else if (cp == 0x09) {
              space = true;
              cells++;
            } else {
              continue;
            }
          } else if (graphemes && isLeadingMark(cp)) {
            i = start + (cp > 0xFFFF ? 2 : 1);
            continue;
          } else {
            space = (_kindOf(cp, scan.length) & _space) != 0;
            cells += scan.width == 2 ? 2 : 1;
          }
        }
        n++;
        if (cells > headW &&
            ((!space && n > 1) || cells > headW + _headSlack)) {
          e
            ..stopSpan = k
            ..stopAt = i
            ..gaveUp = space || n <= 1
            ..more = _textAfter(k, i);
          return;
        }
      }
    }
  }

  /// Whether the text may be split as a head for a layout at [headW]
  /// columns (0 or more; -1 for none): the ellipsis fits in the room, and
  /// text in visual order has nothing to reorder (the levels UAX #9 gives
  /// the head depend on the paragraph).
  bool _headFits(int headW) =>
      headW >= 0 &&
      _tabWidth == 1 &&
      headW >= _ellipsisWidth &&
      !(_order == TextOrder.visual && _anyReorders());

  /// Whether the spans have a character that may take the text out of
  /// logical order, found once for a text.
  bool _anyReorders() {
    final known = _reorders;
    if (known != null) {
      return known;
    }
    var found = false;
    if (_packed) {
      found = mayReorder(_ptext);
    } else {
      for (var k = 0; k < _spans.length && !found; k++) {
        found = mayReorder(_spans[k].$1);
      }
    }
    _reorders = found;
    return found;
  }

  /// Whether the spans have text after offset [at] of span [k].
  bool _textAfter(int k, int at) {
    if (at < _lengthIn(k)) {
      return true;
    }
    final m = _spanCount;
    for (var j = k + 1; j < m; j++) {
      if (_lengthIn(j) > 0) {
        return true;
      }
    }
    return false;
  }

  /// Keeps the texts of the spans as split, to tell what an edit changes.
  void _keepTexts() {
    if (_packed) {
      // packed runs are always split whole: nothing to tell an edit from
      _shapedTexts = const <String>[];
      return;
    }
    final m = _spans.length;
    if (_shapedTexts.length != m) {
      _shapedTexts = List<String>.filled(m, '');
    }
    final texts = _shapedTexts;
    for (var k = 0; k < m; k++) {
      texts[k] = _spans[k].$1;
    }
  }

  /// Splits the spans into clusters as [seg] splits them, from offset [at]
  /// of span [first] on (a place a cluster starts), numbering the first
  /// [base]: into the paragraph's arrays to the end, or for an [edit] into
  /// the scratch ones until the clusters line up with those of the text as
  /// split before (where [_edit] says). Returns how many it found, and
  /// leaves in [_edit] what they add up to.
  int _scan(
    TextSegmenter seg,
    int first,
    int at,
    int base, {
    required bool edit,
    int stopSpan = -1,
    int stopAt = 0,
  }) {
    final e = _edit;
    final glyphs = edit ? e.glyphs : _glyphs;
    final kinds = edit ? e.kinds : _kinds;
    final firsts = edit ? e.spanFirst : _spanFirst;
    final leads = edit ? e.spanLead : _spanLead;
    // a head scan ends at offset [stopAt] of span [stopSpan], which
    // [_headEnd] found, a place the clusters here start and end at too
    final nSpans = _spanCount;
    final limit = stopSpan < 0 ? nSpans : stopSpan + 1;
    final scan = _clusterScan;
    final graphemes = seg.mode == TextMode.graphemes;
    // an edit: the last span it changed, where that span's text is the
    // same to the end as it was, and how the spans after it moved
    final last = e.lastChanged;
    final suffixFrom = e.suffixFrom;
    final shift = e.spanShift;
    var n = 0;
    var multi = false;
    var newlines = 0;
    var cells = 0;
    var drawn = -1;
    var drawnCells = 0;
    e
      ..more = false
      ..gaveUp = false
      ..syncOld = _count
      ..syncSpan = nSpans
      ..syncInside = false;
    spans:
    for (var k = first; k < limit; k++) {
      final s = _textIn(k);
      final o = _baseIn(k);
      final len = _lengthIn(k);
      final end = k == stopSpan ? stopAt : len;
      var i = k == first ? at : 0;
      if (edit && i == 0 && k > last && _cleanStart(k - shift)) {
        // a span as it was, which adds nothing to the cluster before
        e
          ..syncOld = _firstOf(k - shift)
          ..syncSpan = k;
        break;
      }
      // the span's first cluster, unless it started before
      final kFirst = n;
      final kStarts = i == 0;
      if (kStarts) {
        firsts[k] = base + n;
        leads[k] = 0;
      }
      var grapheme = i;
      while (i < end) {
        final start = i;
        if (edit &&
            i > 0 &&
            (k > last || (k == last && i >= suffixFrom)) &&
            _plain(s.codeUnitAt(o + i - 1)) &&
            _plain(s.codeUnitAt(o + i))) {
          // what is from here on is as it was, and clusters end here
          final c = k > last
              ? _oldClusterAt(k - shift, i)
              : _oldClusterAt(e.pairedOld, i - e.lengthChange);
          assert(c >= 0, 'a cluster of the text as split starts at $i');
          if (c >= 0) {
            e
              ..syncOld = c
              ..syncSpan = k
              ..syncInside = true
              ..syncAt = i;
            break spans;
          }
        }
        final c0 = s.codeUnitAt(o + i);
        if (graphemes &&
            c0 >= 0x20 &&
            c0 < 0x7F &&
            (i + 1 == len || s.codeUnitAt(o + i + 1) < 0x300)) {
          // printable ASCII that no mark follows: a cluster of one cell,
          // as the scan below would make it, without the scan
          final until = !edit
              ? end
              : (k < last
                    ? end
                    : (k == last && suffixFrom < end ? suffixFrom : 0));
          if (until > i + 1 &&
              until <= len &&
              n + until - i <= glyphs.length &&
              n + until - i <= kinds.length) {
            // a run of them, in a function of its own
            final r = _asciiOut;
            final m = asciiRun(s, o, i, until, len, glyphs, kinds, n, r);
            final added = m - n;
            if (r[1] >= 0) {
              drawn = r[1];
              drawnCells = cells + r[1] - n + 1;
            }
            cells += added;
            n = m;
            i = r[0];
            continue;
          }
          i++;
          final kind = _kindOf(c0, 1);
          glyphs[n] = c0;
          // the next cluster of the span starts after it, unless the
          // split drops what follows or the span ends
          kinds[n] = kind | (1 << _advShift);
          n++;
          cells++;
          if ((kind & _space) == 0) {
            drawn = n - 1;
            drawnCells = cells;
          }
          continue;
        }
        _scanIn(seg, s, o, len, i, scan);
        i = scan.end;
        final cp = scan.first;
        var glyph = cp;
        int kind;
        if (scan.width == 0) {
          if (_isNewline(cp)) {
            // CR LF breaks once; legacy mode scans the two apart
            if (cp == 0x0D &&
                i == start + 1 &&
                i < len &&
                s.codeUnitAt(o + i) == 0x0A) {
              _dropped(edit, kinds, leads, n > kFirst, kStarts, n, k, start, i);
              continue;
            }
            glyph = 0;
            kind = _newline;
            newlines++;
          } else if (cp == 0x09) {
            // a tab with stops is told from a blank by its glyph
            glyph = _tabWidth > 1 ? _tabGlyph : kBlank;
            kind = _space;
          } else {
            if (cp == 0x200B) {
              if (n > 0) {
                kinds[n - 1] |= _zwsp;
              } else if (base > 0) {
                _kinds[base - 1] |= _zwsp;
              }
            }
            _dropped(edit, kinds, leads, n > kFirst, kStarts, n, k, start, i);
            continue;
          }
        } else if (graphemes && isLeadingMark(cp)) {
          // a mark without a base is dropped, as the canvas drops it
          i = start + (cp > 0xFFFF ? 2 : 1);
          _dropped(edit, kinds, leads, n > kFirst, kStarts, n, k, start, i);
          continue;
        } else {
          kind = _kindOf(cp, scan.length);
          if (scan.length > 1) {
            glyph = 0;
            kind |= _multi;
            multi = true;
          }
          if (scan.uncertain || scan.joinsNext) {
            glyph |= kUncertain;
          }
          if (scan.width == 2) {
            glyph |= kWide;
          }
        }
        if (!graphemes) {
          while (grapheme < start) {
            _scanIn(_graphemeSegmenter, s, o, len, grapheme, _graphemeScan);
            grapheme = _graphemeScan.end;
          }
          // where it starts a grapheme starts, or a span: the first
          // cluster it finds glues none before it to itself
          if (grapheme > start && n > kFirst) {
            kinds[n - 1] |= _glue;
          }
        }
        glyphs[n] = glyph;
        final d = i - start;
        if (d < _advBig) {
          kinds[n] = kind | (d << _advShift);
        } else {
          kinds[n] = kind;
          _keepBig(edit, kinds, n, d);
        }
        n++;
        if ((kind & _newline) == 0) {
          cells += (glyph & kWide) != 0 ? 2 : 1;
          if ((kind & _space) == 0) {
            drawn = n - 1;
            drawnCells = cells;
          }
        }
      }
      // the span's last cluster: none of it follows
      if (n > kFirst) {
        _setScanAdvance(edit, kinds, n - 1, 0);
      }
    }
    if (!edit) {
      // the spans past a head's end have none yet
      for (var k = limit; k <= nSpans; k++) {
        firsts[k] = n;
      }
      _cpCount = -1;
    }
    _clustersSplit += n;
    e
      ..multi = multi
      ..newlines = newlines
      ..cells = cells
      ..drawn = drawn
      ..drawnCells = drawnCells;
    return n;
  }

  /// The cluster of span [k] of the text as split that starts at offset
  /// [at] of it, or -1.
  int _oldClusterAt(int k, int at) {
    final c = _firstFrom(k, at);
    return c < _firstOf(k + 1) && _curS == at ? c : -1;
  }

  /// The first cluster of span [k] of the text as split that starts at
  /// offset [at] of it or after, or the first of the next span with one;
  /// one of span [k] is [_curC], its start [_curS]. The checkpoints within
  /// the span, then fewer than 64 steps.
  int _firstFrom(int k, int at) {
    final lo = _firstOf(k);
    final hi = _firstOf(k + 1);
    if (lo >= hi) {
      return hi;
    }
    var c = lo;
    var x = _spanLead[k];
    if (x < at) {
      // the checkpoints of clusters of the span: the last that starts
      // before at
      _ensureCheckpoints();
      final cpAt = _cpAt;
      final cpStart = _cpStart;
      var l = _cpAfter(lo - 1);
      var h = _cpAfter(hi - 1) - 1;
      while (l <= h) {
        final mid = (l + h) >> 1;
        if (cpStart[mid] < at) {
          c = cpAt[mid];
          x = cpStart[mid];
          l = mid + 1;
        } else {
          h = mid - 1;
        }
      }
    }
    while (x < at) {
      final d = _advanceOf(c);
      if (d == 0) {
        // the span's last cluster
        return hi;
      }
      x += d;
      c++;
    }
    _curC = c;
    _curS = x;
    return c;
  }

  /// How many code units after cluster [c] the next cluster of its span
  /// starts, 0 for the span's last.
  @pragma('vm:prefer-inline')
  int _advanceOf(int c) {
    final d = (_kinds[c] & _advMask) >> _advShift;
    return d < _advBig ? d : _bigAdv![c]!;
  }

  /// What the scan does where it drops code units [start, end) of span [k]
  /// after cluster [n] - 1 of [kinds] ([after]: of the span) or before the
  /// span's first ([starts]: the span starts in the scan): the next one
  /// of the span starts that much further on.
  void _dropped(
    bool edit,
    Uint16List kinds,
    Int32List leads,
    bool after,
    bool starts,
    int n,
    int k,
    int start,
    int end,
  ) {
    if (after) {
      kinds[n - 1] |= _trailed;
      _setScanAdvance(
        edit,
        kinds,
        n - 1,
        _scanAdvance(edit, kinds, n - 1) + end - start,
      );
    } else if (starts) {
      leads[k] = end;
    }
  }

  /// The count of code units to the next cluster the scan wrote for
  /// cluster [j] of [kinds], the last it wrote.
  int _scanAdvance(bool edit, Uint16List kinds, int j) {
    final f = (kinds[j] & _advMask) >> _advShift;
    if (f < _advBig) {
      return f;
    }
    return edit ? _edit.bigBy.last : _bigAdv![j]!;
  }

  /// Makes [d] the count of code units to the next cluster of cluster [j]
  /// of [kinds], the last the scan wrote.
  void _setScanAdvance(bool edit, Uint16List kinds, int j, int d) {
    if ((kinds[j] & _advMask) == _advMask) {
      if (edit) {
        _edit
          ..bigAt.removeLast()
          ..bigBy.removeLast();
      } else {
        _bigAdv!.remove(j);
      }
    }
    kinds[j] &= ~_advMask;
    if (d < _advBig) {
      kinds[j] |= d << _advShift;
    } else {
      _keepBig(edit, kinds, j, d);
    }
  }

  /// Keeps aside that the cluster after cluster [j] of [kinds] starts
  /// [d] code units after it, 15 or more: in the paragraph's, or for an
  /// [edit] in its scratch.
  void _keepBig(bool edit, Uint16List kinds, int j, int d) {
    kinds[j] |= _advMask;
    if (edit) {
      _edit
        ..bigAt.add(j)
        ..bigBy.add(d);
    } else {
      (_bigAdv ??= {})[j] = d;
    }
  }

  /// The first checkpoint past cluster [c]: those before it are of
  /// clusters at or before it.
  int _cpAfter(int c) {
    final cpAt = _cpAt;
    final n = _cpCount;
    // one every _cpEvery clusters as split, moved a little by edits: a few
    // steps from where that puts it, else a search
    var p = (c >> _cpShift) + 1;
    if (p > n) {
      p = n;
    }
    for (var step = 0; step < 4; step++) {
      if (p > 0 && cpAt[p - 1] > c) {
        p--;
      } else if (p < n && cpAt[p] <= c) {
        p++;
      } else {
        return p;
      }
    }
    var lo = 0;
    var hi = n;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (cpAt[mid] <= c) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// Where cluster [c] of the text as split starts in its span's text.
  @pragma('vm:prefer-inline')
  int _startOf(int c) => c == _curC ? _curS : _startIn(c, _spanOf(c));

  /// [_startOf] for cluster [c] of span [k]: from the nearest of what is
  /// known in the span, the one found last, the checkpoints either side
  /// of it and the span's first cluster, on or back by the counts between.
  int _startIn(int c, int k) {
    final cur = _curC;
    if (c == cur) {
      return _curS;
    }
    final f = _firstOf(k);
    // the next or the one before, as a walk of a row asks for them
    if (c == cur + 1 && cur >= f) {
      final d = _advanceOf(cur);
      if (d > 0) {
        _curC = c;
        return _curS += d;
      }
    } else if (c == cur - 1 && c >= f) {
      // the one before of the same span: not its last
      final d = _advanceOf(c);
      if (d > 0) {
        _curC = c;
        return _curS -= d;
      }
    }
    final end = _firstOf(k + 1);
    if (cur >= f && cur < end && cur - c <= 8 && c - cur <= 8) {
      // near the one found last, as a walk of a row asks: from it
      final x = cur < c ? _curS + _advances(cur, c) : _curS - _advances(c, cur);
      _curC = c;
      _curS = x;
      return x;
    }
    // the cluster to go from, and where it starts
    var j = f;
    var x = _spanLead[k];
    _ensureCheckpoints();
    final p = _cpAfter(c) - 1;
    if (p >= 0 && _cpAt[p] > j) {
      j = _cpAt[p];
      x = _cpStart[p];
    }
    if (cur >= f && cur < end && (cur - c).abs() < (c - j)) {
      j = cur;
      x = _curS;
    }
    final q = p + 1;
    if (q < _cpCount && _cpAt[q] < end && _cpAt[q] - c < (c - j).abs()) {
      j = _cpAt[q];
      x = _cpStart[q];
    }
    if (j <= c) {
      x += _advances(j, c);
    } else {
      x -= _advances(c, j);
    }
    _curC = c;
    _curS = x;
    return x;
  }

  /// The counts of code units to the next cluster of clusters [from, to)
  /// added up.
  int _advances(int from, int to) {
    final kinds = _kinds;
    var x = 0;
    var big = false;
    for (var j = from; j < to; j++) {
      // the count is the kind's top bits
      final d = kinds[j] >> _advShift;
      x += d;
      big = big || d == _advBig;
    }
    if (big) {
      final counts = _bigAdv!;
      for (var j = from; j < to; j++) {
        if (kinds[j] >> _advShift == _advBig) {
          x += counts[j]! - _advBig;
        }
      }
    }
    return x;
  }

  /// Whether the text as split from span [k] on added nothing to the
  /// cluster before it (a zero width space after it): its first cluster
  /// starts where the first of those spans with text starts, or there is
  /// none of them.
  bool _cleanStart(int k) {
    final texts = _shapedTexts;
    var j = k;
    while (j < texts.length && texts[j].isEmpty) {
      j++;
    }
    if (j == texts.length) {
      return true;
    }
    final c = _firstOf(j);
    return c < _firstOf(j + 1) && _spanLead[j] == 0;
  }

  /// The first cluster of span [k] of the text as split, or of the first
  /// span after it with one, or the count: the clusters are in the order
  /// of their spans.
  @pragma('vm:prefer-inline')
  int _firstOf(int k) => _spanFirst[k];

  /// The span of cluster [c] of the text as split: the span [_spanAt]
  /// found last or the one after it, as the clusters are mostly asked for
  /// in order, else the last span that starts at or before it.
  @pragma('vm:prefer-inline')
  int _spanOf(int c) {
    final firsts = _spanFirst;
    final k = _spanHint;
    if (firsts[k] <= c) {
      if (c < firsts[k + 1]) {
        return k;
      }
      if (k + 1 < _tableSpans && c < firsts[k + 2]) {
        return _spanHint = k + 1;
      }
    }
    return _spanHint = _findSpan(c);
  }

  /// The last span that starts at or before cluster [c], which is its span:
  /// one with no clusters starts where the next one does.
  int _findSpan(int c) {
    final firsts = _spanFirst;
    var lo = 0;
    var hi = _tableSpans - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (firsts[mid] <= c) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// Splits again what an edit of the spans changed: from a place the text
  /// as split and the text now split alike before the first change (where
  /// two plain characters meet, else the start of the span) up to the
  /// first such place after the last one where the clusters line up again,
  /// and moves the clusters after it into place. Splits all of it when it
  /// can't tell where to start.
  void _resplit(TextSegmenter seg) {
    _textStale = false;
    _shapedBy = seg;
    final old = _shapedTexts;
    final spans = _spans;
    final m = old.length;
    final m2 = spans.length;
    // spans [a, oldEnd) of the text as split are spans [a, newEnd) now
    var a = 0;
    while (a < m && a < m2 && _same(old[a], spans[a].$1)) {
      a++;
    }
    if (a == m && a == m2) {
      return;
    }
    var b = 0;
    while (b < m - a &&
        b < m2 - a &&
        _same(old[m - 1 - b], spans[m2 - 1 - b].$1)) {
      b++;
    }
    final oldEnd = m - b;
    final newEnd = m2 - b;
    final paired = oldEnd > a && newEnd > a;
    // split again from cluster from, at offset at of span a
    var from = _firstOf(a);
    var at = 0;
    var p = 0;
    if (paired) {
      final o = old[a];
      final s = spans[a].$1;
      final most = o.length < s.length ? o.length : s.length;
      p = _commonStart(o, s, most);
      // the last cluster that starts before p, and back from it
      final firstOfA = from;
      final lo = _firstFrom(a, p);
      var x = lo > firstOfA ? _startOf(lo - 1) : 0;
      for (var c = lo - 1; c >= firstOfA; c--) {
        if (x > 0 && _plain(s.codeUnitAt(x - 1)) && _plain(s.codeUnitAt(x))) {
          from = c;
          at = x;
          break;
        }
        if (c > firstOfA) {
          x -= _advanceOf(c - 1);
        }
      }
    }
    if (at == 0 && from > 0 && !_cleanStart(a)) {
      _split(seg);
      return;
    }
    // where the clusters may line up again: in the last span changed,
    // past what its text and that of the span it was have in common at
    // the end; in any span after it
    final e = _edit
      ..lastChanged = newEnd - 1
      ..spanShift = m2 - m
      ..pairedOld = -1
      ..suffixFrom = 1 << 30
      ..lengthChange = 0;
    if (paired) {
      final o = old[oldEnd - 1];
      final s = spans[newEnd - 1].$1;
      var most = o.length - (oldEnd - 1 == a ? p : 0);
      final room = s.length - (newEnd - 1 == a ? p : 0);
      if (room < most) {
        most = room;
      }
      final q = _commonEnd(o, s, most);
      e
        ..pairedOld = oldEnd - 1
        ..suffixFrom = s.length - q + 1
        ..lengthChange = s.length - o.length;
    }
    var units = -at;
    for (var k = a; k < m2; k++) {
      units += spans[k].$1.length;
    }
    if (e.glyphs.length < units) {
      final n = _room(units, e.glyphs.length);
      e
        ..glyphs = Uint32List(n)
        ..kinds = Uint16List(n);
    }
    if (e.spanFirst.length <= m2) {
      e
        ..spanFirst = Int32List(_room(m2 + 1, e.spanFirst.length))
        ..spanLead = Int32List(e.spanFirst.length);
    }
    e.bigAt.clear();
    e.bigBy.clear();
    final found = _scan(seg, a, at, from, edit: true);
    // clusters [from, os) were, [from, ns) are
    final os = e.syncOld;
    final ns = from + found;
    final delta = ns - os;
    final count = _count;
    final total = count + delta;
    var newlines = 0;
    var cells = 0;
    for (var i = from; i < os; i++) {
      if ((_kinds[i] & _newline) != 0) {
        newlines++;
      } else {
        cells += (_glyphs[i] & kWide) != 0 ? 2 : 1;
      }
    }
    final drawnKept = _drawn > os;
    if (_glyphs.length < total) {
      final n = _room(total, _glyphs.length);
      _glyphs = _move(_glyphs, Uint32List(n), from, os, ns, count);
      _kinds = _move(_kinds, Uint16List(n), from, os, ns, count);
    } else if (delta != 0) {
      _move(_glyphs, _glyphs, from, os, ns, count);
      _move(_kinds, _kinds, from, os, ns, count);
    }
    _placeBigAdvances(from, os, delta);
    // the checkpoints kept before the edit and moved after it, and where
    // the span the clusters lined up in ends, as they were
    final built = _cpCount >= 0;
    final cpKept = built ? _cpAfter(from - 1) : 0;
    final cpMoved = built ? _cpAfter(os - 1) : 0;
    final movedEnd = e.syncInside && e.syncSpan == e.lastChanged
        ? _firstOf(e.pairedOld + 1)
        : -1;
    _placeSpanFirsts(at > 0 ? a + 1 : a, m2, e.spanShift, delta);
    _glyphs.setRange(from, ns, e.glyphs);
    _kinds.setRange(from, ns, e.kinds);
    _curC = -1;
    if (built) {
      _placeCheckpoints(cpKept, cpMoved, from, ns, delta, movedEnd, at);
    }
    _count = total;
    _hasMulti = _hasMulti || e.multi;
    _newlines += e.newlines - newlines;
    _cells += e.cells - cells;
    if (drawnKept) {
      _drawn += delta;
      _drawnCells += e.cells - cells;
    } else {
      var d = total;
      while (d > 0 && (_kinds[d - 1] & (_space | _newline)) != 0) {
        d--;
      }
      _drawn = d;
      _drawnCells = _cells - _widthOf(d, total);
    }
    if (_wordBreaks) {
      _breaksIn(from > 0 ? from - 1 : 0, ns + 1 < total ? ns + 1 : total);
    }
    if (_internedIn != null) {
      var f = from;
      var t = ns;
      if (_internFrom < _internTo) {
        final f0 = _internFrom;
        final t0 = _internTo;
        final mf = f0 < from ? f0 : (f0 >= os ? f0 + delta : from);
        final mt = t0 <= from ? t0 : (t0 >= os ? t0 + delta : ns);
        f = mf < f ? mf : f;
        t = mt > t ? mt : t;
      }
      _internFrom = f;
      _internTo = t;
    }
    _keepTexts();
    _bidiStale = true;
    _offsetsStale = true;
    _segmentsStale = true;
    // the clusters the rows were built from that are as they were
    if (from < _cold.changedFrom) {
      _cold.changedFrom = from;
    }
    _cold.changedTo = _cold.changedTo + delta > ns
        ? _cold.changedTo + delta
        : ns;
    _cold.changedShift += delta;
    _cold.spansMoved = _cold.spansMoved || e.spanShift != 0;
    _linesAt = -1;
    if (_rawAt >= 0) {
      if (!_edited) {
        _edited = true;
        _cold
          ..editFrom = from
          ..editOld = os
          ..editNew = ns;
      } else {
        // the clusters as broken into lines are kept from the later of
        // the two places either edit kept them from
        final before = _cold.editNew - _cold.editOld;
        final kept = os - before > _cold.editOld ? os - before : _cold.editOld;
        _cold.editFrom = from < _cold.editFrom ? from : _cold.editFrom;
        _cold.editOld = kept;
        _cold.editNew = kept + before + delta;
      }
    }
  }

  /// [to] with clusters [0, from) of [l] where they are, and clusters
  /// [os, count) at [ns] on; [to] may be [l].
  static T _move<T extends List<int>>(
    T l,
    T to,
    int from,
    int os,
    int ns,
    int count,
  ) {
    if (!identical(l, to)) {
      to.setRange(0, from, l);
    }
    to.setRange(ns, ns + count - os, l, os);
    return to;
  }

  /// Puts the first clusters of the [spans] spans in place after an edit
  /// moved the clusters after the ones it split again by [delta] and
  /// those of the spans after the ones it changed by [shift] spans: of
  /// the spans before [from] they are as they were, of those the edit's
  /// scan began then on, where it found them, and of those from where the
  /// clusters lined up again, those of the span they were, moved.
  void _placeSpanFirsts(int from, int spans, int shift, int delta) {
    final e = _edit;
    final lined = e.syncInside ? e.syncSpan + 1 : e.syncSpan;
    var firsts = _spanFirst;
    var leads = _spanLead;
    if (firsts.length <= spans) {
      firsts = Int32List(_room(spans + 1, firsts.length))
        ..setRange(0, from, _spanFirst);
      leads = Int32List(firsts.length)..setRange(0, from, _spanLead);
    }
    firsts.setRange(lined, spans + 1, _spanFirst, lined - shift);
    leads.setRange(lined, spans + 1, _spanLead, lined - shift);
    for (var k = lined; k <= spans; k++) {
      firsts[k] += delta;
    }
    if (from < lined) {
      firsts.setRange(from, lined, e.spanFirst, from);
      leads.setRange(from, lined, e.spanLead, from);
    }
    _spanFirst = firsts;
    _spanLead = leads;
    _spanHint = 0;
    _tableSpans = spans;
  }

  /// Puts the checkpoints in place after an edit split clusters again as
  /// [from, ns), [delta] more than were: the first [kept] as they were,
  /// those of the clusters split again found by walking them from where
  /// the first starts ([at] in its span, or its span's first), and those
  /// from [moved] on moved by [delta] clusters, those before [movedEnd]
  /// (the end of the span the clusters lined up in, as it was) by what its
  /// text moved.
  void _placeCheckpoints(
    int kept,
    int moved,
    int from,
    int ns,
    int delta,
    int movedEnd,
    int at,
  ) {
    final fresh = ns > from ? ((ns - from - 1) >> _cpShift) + 1 : 0;
    final tail = _cpCount - moved;
    final n = kept + fresh + tail;
    var cpAt = _cpAt;
    var cpStart = _cpStart;
    if (cpAt.length < n) {
      cpAt = Int32List(_room(n, cpAt.length))..setRange(0, kept, _cpAt);
      cpStart = Int32List(cpAt.length)..setRange(0, kept, _cpStart);
    }
    final to = kept + fresh;
    cpAt.setRange(to, n, _cpAt, moved);
    cpStart.setRange(to, n, _cpStart, moved);
    final change = _edit.lengthChange;
    for (var p = to; p < n; p++) {
      if (cpAt[p] < movedEnd) {
        cpStart[p] += change;
      }
      cpAt[p] += delta;
    }
    _cpAt = cpAt;
    _cpStart = cpStart;
    if (fresh > 0) {
      _cpCount = kept;
      _walkCheckpoints(from, ns, at > 0 ? at : _spanLead[_spanOf(from)]);
    }
    _cpCount = n;
  }

  /// Finds the checkpoints if they are not yet: all of them, one every
  /// 32nd cluster, walking the clusters once.
  void _ensureCheckpoints() {
    if (_cpCount >= 0) {
      return;
    }
    final m = (_count >> _cpShift) + 2;
    if (_cpAt.length < m) {
      _cpAt = Int32List(m);
      _cpStart = Int32List(m);
    }
    _cpCount = 0;
    if (_count > 0) {
      _walkCheckpoints(0, _count, _spanLead[_spanOf(0)]);
    }
  }

  /// Adds the checkpoints of clusters [from, to), one every 32nd from
  /// [from], after the first [_cpCount], walking them from where cluster
  /// [from] starts, [start]: on by the count to the next in a span, from
  /// its first's start in the next span.
  void _walkCheckpoints(int from, int to, int start) {
    final cpAt = _cpAt;
    final cpStart = _cpStart;
    var p = _cpCount;
    var x = start;
    var k = _spanOf(from);
    var next = _firstOf(k + 1);
    for (var c = from; c < to; c++) {
      if (((c - from) & _cpMask) == 0) {
        cpAt[p] = c;
        cpStart[p++] = x;
      }
      if (c + 1 < next) {
        x += _advanceOf(c);
      } else if (c + 1 < to) {
        k = _spanOf(c + 1);
        next = _firstOf(k + 1);
        x = _spanLead[k];
      }
    }
    _cpCount = p;
  }

  /// Puts the counts of 15 code units or more to the next cluster in
  /// place after an edit split clusters [from, os) again as those the
  /// edit's scratch has, [delta] more: those before kept, those after
  /// moved, those split again from the scratch.
  void _placeBigAdvances(int from, int os, int delta) {
    final e = _edit;
    final old = _bigAdv;
    if (old == null && e.bigAt.isEmpty) {
      return;
    }
    Map<int, int>? kept;
    if (old != null) {
      for (final MapEntry(key: c, value: d) in old.entries) {
        if (c < from) {
          (kept ??= {})[c] = d;
        } else if (c >= os) {
          (kept ??= {})[c + delta] = d;
        }
      }
    }
    for (var j = 0; j < e.bigAt.length; j++) {
      (kept ??= {})[from + e.bigAt[j]] = e.bigBy[j];
    }
    _bigAdv = kept;
  }

  /// Finds where each span starts in the spans' text joined, and its
  /// length, which [_offsetAt] finds where each cluster starts from.
  void _findOffsets() {
    _offsetsStale = false;
    _offsetsFound++;
    final m = _spanCount;
    if (_spanBase.length <= m) {
      _spanBase = Int32List(_room(m + 1, _spanBase.length));
    }
    final base = _spanBase;
    var at = 0;
    for (var k = 0; k < m; k++) {
      base[k] = at;
      at += _lengthIn(k);
    }
    base[m] = at;
  }

  /// Where cluster [i] starts in the spans' text joined: where the one
  /// before it ends, as what takes no cell goes with the cluster after it;
  /// at [_count], the text's length.
  @pragma('vm:prefer-inline')
  int _offsetAt(int i) {
    assert(!_offsetsStale, 'offsets asked for before they are found');
    if (i >= _count) {
      return _spanBase[_spanCount];
    }
    if (i == 0) {
      return 0;
    }
    final c = i - 1;
    final k = _spanOf(c);
    return _spanBase[k] + _endIn(c, k);
  }

  /// Where cluster [c] ends in its span's text: where the next one of the
  /// span starts, else the span's end; for one that code units the split
  /// dropped follow ([_trailed]), and for the last of a head, whose span
  /// goes on unsplit, found again by one scan from its start, as the
  /// split found it.
  int _endOf(int c) => _endIn(c, _spanOf(c));

  /// [_endOf] for cluster [c] of span [k].
  @pragma('vm:prefer-inline')
  int _endIn(int c, int k) {
    final next = c + 1;
    if ((_kinds[c] & _trailed) == 0) {
      if (next < _spanFirst[k + 1]) {
        return _startIn(next, k);
      }
      if (!_partial || next < _count) {
        return _lengthIn(k);
      }
    }
    _scanIn(
      _shapedBy,
      _textIn(k),
      _baseIn(k),
      _lengthIn(k),
      _startIn(c, k),
      _clusterScan,
    );
    return _clusterScan.end;
  }

  /// Marks the clusters a line may break after by word.
  void _findWordBreaks() {
    _wordBreaks = true;
    _breaksIn(0, _count);
  }

  /// Marks which of clusters [from, to) a line may break after by word,
  /// what they were marked before cleared.
  void _breaksIn(int from, int to) {
    final n = _count;
    final kinds = _kinds;
    // what breaksRun's guarantee wants; a run past the clusters has none
    // of them to mark
    if (kinds.length < n) {
      throw StateError('the kinds are fewer than the clusters');
    }
    breaksRun(kinds, n, from, to < n ? to : n);
  }

  /// Columns of cluster [i].
  int _cellsOf(int i) =>
      (_glyphs[i] & kWide) != 0 ? 2 : ((_kinds[i] & _newline) != 0 ? 0 : 1);

  /// Columns of clusters [a, b).
  int _widthOf(int a, int b) {
    var w = 0;
    for (var i = a; i < b; i++) {
      w += _cellsOf(i);
    }
    return w;
  }

  /// Breaks the line that starts at cluster [from] to fit [maxW] columns;
  /// returns where the next one starts and leaves the end of what the line
  /// draws in [_end], its columns in [_endWidth], whether wrapping ended
  /// it in [_soft], whether it is the last in [_last] and in [_stop] the
  /// last cluster it read: clusters [from, _stop] decide the line, and
  /// for the first line of a text without line breaks the totals (then
  /// [_stop] is the count).
  int _breakLine(int from, int maxW) {
    final n = _count;
    final word = _wrap == TextWrap.word;
    final wraps = _wrap != TextWrap.none;
    final tabbed = _tabWidth > 1;
    if (from == 0 && _newlines == 0 && !tabbed) {
      // all of it on one line, if it fits
      final w = word ? _drawnCells : _cells;
      if (!wraps || w <= maxW) {
        _end = word ? _drawn : n;
        _endWidth = w;
        _soft = false;
        _last = true;
        _stop = n;
        return n;
      }
    }
    if (word && !_wordBreaks) {
      _findWordBreaks();
    }
    if (!tabbed) {
      final out = _lineOut;
      final next = breakPlain(
        _kinds,
        _glyphs,
        from,
        n,
        maxW,
        word,
        wraps,
        out,
      );
      _end = out[0];
      _endWidth = out[1];
      _soft = out[2] != 0;
      _last = out[3] != 0;
      _stop = out[4];
      return next;
    }
    // [from, j) is w columns; [from, end) is drawn, endW columns; a break
    // by word ends the line at brkEnd (brkW columns), the next starts at
    // brk
    var w = 0;
    var end = from;
    var endW = 0;
    var brk = -1;
    var brkEnd = from;
    var brkW = 0;
    for (var j = from; j < n;) {
      final kind = _kinds[j];
      if ((kind & _newline) != 0) {
        _end = end;
        _endWidth = endW;
        _soft = false;
        _last = false;
        _stop = j;
        return j + 1;
      }
      final cells = tabbed
          ? _cellsAt(j, w)
          : ((_glyphs[j] & kWide) != 0 ? 2 : 1);
      if (word && (kind & _space) != 0) {
        // spaces hang: they never take a line over
        w += cells;
      } else {
        if (wraps && w + cells > maxW && j > from) {
          _soft = true;
          _last = false;
          _stop = j;
          if (brk >= 0) {
            _end = brkEnd;
            _endWidth = brkW;
            return brk;
          }
          // no break by word: between graphemes, unless one is wider than
          // the whole line
          var b = j;
          while (b > from && (_kinds[b - 1] & _glue) != 0) {
            b--;
          }
          if (b == from) {
            b = j;
          }
          _end = b;
          _endWidth = !tabbed
              ? endW - _widthOf(b, j)
              : (b == j ? endW : _widthAt(from, b, 0));
          return b;
        }
        w += cells;
        end = j + 1;
        endW = w;
      }
      j++;
      if (word && (kind & _break) != 0) {
        brk = j;
        brkEnd = end;
        brkW = endW;
      }
    }
    _end = end;
    _endWidth = endW;
    _soft = false;
    _last = true;
    _stop = n;
    return n;
  }

  /// The lines at [maxW] columns, up to [maxLines].
  int _countLines(int maxW) {
    _shape(_headW(maxW));
    if (maxW == _rawAt) {
      // the lines laid out, kept up with the text
      _updateRaw(maxW);
      final limit = _maxLines;
      return limit != null && _rawCount > limit ? limit : _rawCount;
    }
    var lines = 0;
    for (var from = 0; ;) {
      from = _breakLine(from, maxW);
      lines++;
      if (_last || lines == _maxLines) {
        return lines;
      }
    }
  }

  /// Lays the lines out at [maxW] columns, unless they are.
  void _layoutLines(int maxW) {
    _shape(_headW(maxW));
    if (_linesAt == maxW) {
      return;
    }
    _linesAt = maxW;
    _segmentsStale = true;
    _updateRaw(maxW);
    final limit = _maxLines;
    final overflow = _overflow;
    final t = _rawCount;
    final n = limit != null && t > limit ? limit : t;
    if (n * _lineStride > _lines.length) {
      // exact for the first layout (one line, mostly), grown by half after
      _lines = Int32List(_room(n * _lineStride, _lines.length));
    }
    _lineCount = n;
    if (n == t || overflow == TextOverflow.clip) {
      for (var i = 0; i < n; i++) {
        _fromRaw(i, i, maxW);
      }
      return;
    }
    switch (overflow) {
      case TextOverflow.ellipsis:
        for (var i = 0; i < n - 1; i++) {
          _fromRaw(i, i, maxW);
        }
        // the last line runs on to the next line break of the text
        final s = _raw[(n - 1) * _rawStride];
        var e = _newlines == 0 ? _count : s;
        while (e < _count && (_kinds[e] & _newline) == 0) {
          e++;
        }
        _fitEnd(n - 1, s, e, maxW);
      case TextOverflow.ellipsisStart:
        // the first line shown runs back to the line break before it
        final f = t - n;
        var s = _newlines == 0 ? 0 : _raw[f * _rawStride];
        while (s > 0 && (_kinds[s - 1] & _newline) == 0) {
          s--;
        }
        _fitStart(0, s, _raw[f * _rawStride + 1], maxW);
        for (var i = 1; i < n; i++) {
          _fromRaw(i, f + i, maxW);
        }
      case TextOverflow.ellipsisMiddle:
        // the lines from the start and from the end around one with what
        // is between them
        final top = (n - 1) ~/ 2;
        final bottom = n - 1 - top;
        for (var i = 0; i < top; i++) {
          _fromRaw(i, i, maxW);
        }
        _fitMiddle(
          top,
          _raw[top * _rawStride],
          _raw[(t - 1 - bottom) * _rawStride + 1],
          maxW,
        );
        for (var i = 0; i < bottom; i++) {
          _fromRaw(top + 1 + i, t - bottom + i, maxW);
        }
      case TextOverflow.clip:
        break;
    }
  }

  /// The columns a layout at [maxW] reads the text for, as a head: [maxW]
  /// for a one-line layout cut at its end, else -1.
  int _headW(int maxW) =>
      !debugForceFull && _overflow == TextOverflow.ellipsis && _maxLines == 1
      ? maxW
      : -1;

  /// Brings the lines as broken up to [maxW] columns: breaks them all
  /// again at another width, and after an edit those it may have changed.
  void _updateRaw(int maxW) {
    if (maxW != _rawAt) {
      _rawAt = maxW;
      _edited = false;
      _breakFrom(0, 0, maxW);
    } else if (_edited) {
      _edited = false;
      _rebreak(maxW);
    }
  }

  /// Whether all the lines are broken, not only one past [maxLines] (one
  /// more tells that text is cut off): the start or the middle cut off
  /// needs the last lines too.
  bool get _allLines =>
      _maxLines == null ||
      _overflow == TextOverflow.ellipsisStart ||
      _overflow == TextOverflow.ellipsisMiddle;

  /// Breaks the lines from line [t] on, which starts at cluster [from], at
  /// [maxW] columns, to the last or one past [maxLines].
  void _breakFrom(int t, int from, int maxW) {
    final limit = _maxLines;
    final all = _allLines;
    var raw = _raw;
    if (raw.isEmpty) {
      // room for the lines the text is likely to break into, once
      // a text that fits one line, as most do, has room for that line only
      final fits = _newlines == 0 && _count <= maxW;
      raw = Int32List(
        (fits ? 1 : (_count ~/ (maxW < 1 ? 1 : maxW)) + _newlines + 2) *
            _rawStride,
      );
    }
    var line = t;
    for (var at = from; ;) {
      final next = _breakLine(at, maxW);
      raw = _putLine(raw, line++, at, next);
      if (_last || (!all && line > limit!)) {
        break;
      }
      at = next;
    }
    _linesBroken += line - t;
    _raw = raw;
    _rawCount = line;
  }

  /// Breaks again the lines an edit of the clusters may have changed: from
  /// the first that read a cluster at or after the one before the first
  /// that changed, up to one that starts where a line started before, past
  /// the changed clusters and the one after them (whose break by word
  /// depends on the cluster before); the lines from it on are those that
  /// were, moved with the clusters.
  void _rebreak(int maxW) {
    final cold = _cold;
    final raw = _raw;
    final count = _rawCount;
    final changed = cold.editFrom - 1;
    var keep = 0;
    while (keep < count && raw[keep * _rawStride + 4] < changed) {
      keep++;
    }
    if (keep == count) {
      // cut off at maxLines before the edit
      return;
    }
    final limit = _maxLines;
    final all = _allLines;
    final kept = cold.editNew;
    final delta = cold.editNew - cold.editOld;
    var fresh = _edit.lines;
    var made = 0;
    var old = keep;
    for (var from = raw[keep * _rawStride]; ;) {
      final next = _breakLine(from, maxW);
      fresh = _putLine(fresh, made++, from, next);
      if (_last || (!all && keep + made > limit!)) {
        break;
      }
      from = next;
      if (from <= kept) {
        continue;
      }
      final was = from - delta;
      while (old < count && raw[old * _rawStride] < was) {
        old++;
      }
      if (old == count || raw[old * _rawStride] != was) {
        continue;
      }
      // line old starts here: it and those after it are as they were
      final tail = count - old;
      var total = keep + made + tail;
      final cut = (raw[(count - 1) * _rawStride + 3] & 2) == 0;
      var lines = raw;
      if (total * _rawStride > lines.length) {
        lines = _grown(lines, total * _rawStride);
      }
      lines.setRange(
        (keep + made) * _rawStride,
        total * _rawStride,
        lines,
        old * _rawStride,
      );
      if (delta != 0) {
        for (var j = keep + made; j < total; j++) {
          final at = j * _rawStride;
          lines
            ..[at] += delta
            ..[at + 1] += delta
            ..[at + 4] += delta
            ..[at + 5] += delta;
        }
      }
      lines.setRange(keep * _rawStride, (keep + made) * _rawStride, fresh);
      _raw = lines;
      _edit.lines = fresh;
      _linesBroken += made;
      if (!all && total > limit! + 1) {
        total = limit + 1;
      }
      _rawCount = total;
      if (cut && total <= limit!) {
        // they were cut off at maxLines, which is further on now
        _breakFrom(total, lines[(total - 1) * _rawStride + 5], maxW);
      }
      return;
    }
    // no line lined up again
    var lines = raw;
    if ((keep + made) * _rawStride > lines.length) {
      lines = _grown(lines, (keep + made) * _rawStride);
    }
    lines.setRange(keep * _rawStride, (keep + made) * _rawStride, fresh);
    _raw = lines;
    _edit.lines = fresh;
    _linesBroken += made;
    _rawCount = keep + made;
  }

  /// [raw] with line [t] in it as [_breakLine] broke it from cluster
  /// [from], the next starting at [next]; grown when it has no room.
  Int32List _putLine(Int32List raw, int t, int from, int next) {
    final at = t * _rawStride;
    return (at + _rawStride > raw.length ? _grown(raw, at + _rawStride) : raw)
      ..[at] = from
      ..[at + 1] = _end
      ..[at + 2] = _endWidth
      ..[at + 3] = (_soft ? 1 : 0) | (_last ? 2 : 0)
      ..[at + 4] = _stop
      ..[at + 5] = next;
  }

  static Int32List _grown(Int32List l, int least) {
    var n = l.length < 16 ? 16 : l.length * 2;
    while (n < least) {
      n *= 2;
    }
    return Int32List(n)..setRange(0, l.length, l);
  }

  /// Line [i] is the line broken as [r], with an ellipsis if it is too long.
  void _fromRaw(int i, int r, int maxW) {
    final at = r * _rawStride;
    final s = _raw[at];
    final e = _raw[at + 1];
    final w = _raw[at + 2];
    if (w > maxW) {
      switch (_overflow) {
        case TextOverflow.clip:
          break;
        case TextOverflow.ellipsis:
          _fitEnd(i, s, e, maxW);
          return;
        case TextOverflow.ellipsisStart:
          _fitStart(i, s, e, maxW);
          return;
        case TextOverflow.ellipsisMiddle:
          _fitMiddle(i, s, e, maxW);
          return;
      }
    }
    _setLine(i, s, e, e, e, -1, w, soft: (_raw[at + 3] & 1) != 0);
  }

  void _setLine(
    int i,
    int headStart,
    int headEnd,
    int tailStart,
    int tailEnd,
    int ellipsis,
    int width, {
    bool soft = false,
    int? from,
  }) {
    final at = i * _lineStride;
    _lines
      ..[at] = headStart
      ..[at + 1] = headEnd
      ..[at + 2] = tailStart
      ..[at + 3] = tailEnd
      ..[at + 4] = ellipsis
      ..[at + 5] = width
      ..[at + 6] = soft ? 1 : 0
      ..[at + 7] = from ?? headStart;
  }

  /// [h] moved back so that it splits no grapheme and no space comes before
  /// the ellipsis; not before [s].
  int _trimBack(int s, int h) {
    var at = h;
    while (at > s && (_kinds[at - 1] & _glue) != 0) {
      at--;
    }
    while (at > s && (_kinds[at - 1] & _space) != 0) {
      at--;
    }
    return at;
  }

  /// [t] moved on so that it splits no grapheme and no space comes after
  /// the ellipsis; not past [e].
  int _trimFront(int t, int e) {
    var at = t;
    while (at < e && at > 0 && (_kinds[at - 1] & _glue) != 0) {
      at++;
    }
    while (at < e && (_kinds[at] & _space) != 0) {
      at++;
    }
    return at;
  }

  /// The span whose pen draws an ellipsis in place of cluster [i] (one of
  /// those it stands for, next to what is kept).
  int _spanAt(int i) => _spanOf(i < _count ? i : _count - 1);

  /// Line [i] as clusters [s, e) (no line break among them) to fit [maxW]
  /// columns, "…" in place of the end. With no room for it, cut off.
  void _fitEnd(int i, int s, int e, int maxW) {
    final room = maxW - _ellipsisWidth;
    if (room < 0) {
      _setLine(i, s, e, e, e, -1, _widthIn(s, e, 0));
      return;
    }
    var h = s;
    for (var w = 0; h < e; h++) {
      w += _cellsIn(h, w);
      if (w > room) {
        break;
      }
    }
    h = _trimBack(s, h);
    _setLine(i, s, h, h, h, _spanAt(h), _widthIn(s, h, 0) + _ellipsisWidth);
  }

  /// Line [i] as clusters [s, e) (no line break among them) to fit [maxW]
  /// columns, "…" in place of the start. With no room for it, cut off.
  void _fitStart(int i, int s, int e, int maxW) {
    final room = maxW - _ellipsisWidth;
    if (room < 0) {
      _setLine(i, s, e, e, e, -1, _widthIn(s, e, 0));
      return;
    }
    var t = e;
    if (_tabbed) {
      // a tab's columns depend on where the tail starts, after the mark:
      // the longest tail that fits there (longer is never narrower)
      while (t > s && _widthAt(t - 1, e, _ellipsisWidth) <= room) {
        t--;
      }
    } else {
      for (var w = 0; t > s; t--) {
        w += _cellsOf(t - 1);
        if (w > room) {
          break;
        }
      }
    }
    t = _trimFront(t, e);
    _setLine(
      i,
      t,
      t,
      t,
      e,
      _spanAt(t > 0 ? t - 1 : 0),
      _widthIn(t, e, _ellipsisWidth) + _ellipsisWidth,
      from: s,
    );
  }

  /// Line [i] as clusters [s, e) to fit [maxW] columns, "…" in place of the
  /// middle: what is before it from the start, up to a line break of the
  /// text, half the room or more; what is after it from the end, up to a
  /// line break, the rest. With no room for it, cut off.
  void _fitMiddle(int i, int s, int e, int maxW) {
    final room = maxW - _ellipsisWidth;
    if (room < 0) {
      var h = s;
      while (h < e && (_kinds[h] & _newline) == 0) {
        h++;
      }
      _setLine(i, s, h, h, h, -1, _widthIn(s, h, 0));
      return;
    }
    var h = _grow(s, e, (room + 1) >> 1);
    h = _trimBack(s, h);
    if (_tabbed) {
      _fitMiddleTabs(i, s, e, h, room);
      return;
    }
    var t = e;
    final tailRoom = room - _widthOf(s, h);
    for (var w = 0; t > h && (_kinds[t - 1] & _newline) == 0; t--) {
      w += _cellsOf(t - 1);
      if (w > tailRoom) {
        break;
      }
    }
    t = _trimFront(t, e);
    // the room the end left over
    h = _trimBack(s, _grow(s, t, room - _widthOf(t, e)));
    if (h >= t) {
      _setLine(i, s, e, e, e, -1, _widthOf(s, e));
      return;
    }
    _setLine(
      i,
      s,
      h,
      t,
      e,
      _spanAt(h),
      _widthOf(s, h) + _ellipsisWidth + _widthOf(t, e),
    );
  }

  /// [_fitMiddle] where tabs have stops, from the head [h0] it found for
  /// half the [room]: the tail's tabs go by the column it starts at, which
  /// is after the head, so what the tail leaves of the room is looked for
  /// again, and the head shortened while the line is too wide.
  void _fitMiddleTabs(int i, int s, int e, int h0, int room) {
    final mark = _ellipsisWidth;
    var t = e;
    final first = _widthAt(s, h0, 0);
    while (t > h0 &&
        (_kinds[t - 1] & _newline) == 0 &&
        _widthAt(t - 1, e, first + mark) <= room - first) {
      t--;
    }
    t = _trimFront(t, e);
    var h = _trimBack(
      s,
      _grow(s, t, room - _widthAt(t, e, first + mark)),
    );
    var head = _widthAt(s, h, 0);
    while (h > s && head + _widthAt(t, e, head + mark) > room) {
      h = _trimBack(s, h - 1);
      head = _widthAt(s, h, 0);
    }
    if (h >= t) {
      _setLine(i, s, e, e, e, -1, _widthAt(s, e, 0));
      return;
    }
    _setLine(
      i,
      s,
      h,
      t,
      e,
      _spanAt(h),
      head + mark + _widthAt(t, e, head + mark),
    );
  }

  /// The end of the most clusters from [s], before [e] and any line break,
  /// that fit [room] columns.
  int _grow(int s, int e, int room) {
    var h = s;
    for (var w = 0; h < e && (_kinds[h] & _newline) == 0; h++) {
      w += _cellsIn(h, w);
      if (w > room) {
        break;
      }
    }
    return h;
  }

  // the lines of the spans at [maxW] columns as (start, end) offsets into
  // their text, split by [segmenter] ([breakLines])
  List<(int, int)> _lineRanges(TextSegmenter segmenter, int maxW) {
    _segmenter = segmenter;
    _shape();
    _findOffsets();
    _layoutLines(maxW);
    return [
      for (var i = 0; i < _lineCount; i++)
        (
          _offsetAt(_lines[i * _lineStride]),
          _offsetAt(_lines[i * _lineStride + 1]),
        ),
    ];
  }

  /// Lays the text out within [constraints]: splits it into clusters as
  /// [segmenter] does, breaks it into lines at most [BoxConstraints.maxWidth]
  /// columns wide and sets [width] and [height], clearing what
  /// [takeInvalidation] holds. In [order] text with right-to-left
  /// characters is drawn as stored or as read. Lays out again only what
  /// changed since the last call.
  void layout(
    BoxConstraints constraints, {
    required TextSegmenter segmenter,
    TextOrder order = TextOrder.logical,
  }) {
    final c = constraints;
    _constraints = c;
    _segmenter = segmenter;
    if (order != _order) {
      _order = order;
      _bidiStale = true;
    }
    _invalidation = TextInvalidation.none;
    _layoutLines(c.maxWidth);
    var widest = 0;
    for (var i = 0; i < _lineCount; i++) {
      final w = _lines[i * _lineStride + 5];
      widest = w > widest ? w : widest;
    }
    _width = c.constrainWidth(widest);
    _height = c.constrainHeight(_lineCount);
    _segmentsStale = true;
  }

  /// The widest piece of text no line break can split, laid out by
  /// [segmenter].
  int minIntrinsicWidth(TextSegmenter segmenter) {
    _segmenter = segmenter;
    _shape();
    _wantWordBreaks();
    if (_wrap == TextWrap.none) {
      return _widestLine();
    }
    // the widest piece between two places a line may break
    final word = _wrap == TextWrap.word;
    var widest = 0;
    var w = 0;
    var drawn = 0;
    // the column in the line of the text, where a tab has its stops
    var col = 0;
    final tabbed = _tabbed;
    for (var i = 0; i < _count; i++) {
      final kind = _kinds[i];
      if ((kind & _newline) == 0) {
        final cells = tabbed ? _cellsAt(i, col) : _cellsOf(i);
        w += cells;
        col += cells;
        if (!word || (kind & _space) == 0) {
          drawn = w;
        }
        if (word ? (kind & _break) == 0 : (kind & _glue) != 0) {
          continue;
        }
      } else {
        col = 0;
      }
      widest = drawn > widest ? drawn : widest;
      w = 0;
      drawn = 0;
    }
    return drawn > widest ? drawn : widest;
  }

  /// The widest line of the text unbroken, laid out by [segmenter].
  int maxIntrinsicWidth(TextSegmenter segmenter) {
    _segmenter = segmenter;
    _shape();
    return _widestLine();
  }

  /// The widest line between line breaks of the text.
  int _widestLine() {
    final word = _wrap == TextWrap.word;
    final tabbed = _tabbed;
    var widest = 0;
    var w = 0;
    var drawn = 0;
    for (var i = 0; i < _count; i++) {
      final kind = _kinds[i];
      if ((kind & _newline) != 0) {
        widest = drawn > widest ? drawn : widest;
        w = 0;
        drawn = 0;
        continue;
      }
      w += tabbed ? _cellsAt(i, w) : _cellsOf(i);
      if (!word || (kind & _space) == 0) {
        drawn = w;
      }
    }
    return drawn > widest ? drawn : widest;
  }

  /// How many lines the text has at [width] columns, up to [maxLines]: its
  /// intrinsic height.
  int intrinsicHeight(int width, {required TextSegmenter segmenter}) {
    _segmenter = segmenter;
    return _countLines(width);
  }

  /// How many times this paragraph has found where its clusters start in
  /// its text, which [textRangeAt] does the first time it is asked after
  /// the text is split, and a layout in visual order of text it reorders.
  int get debugOffsetsFound => _offsetsFound;

  /// How many clusters this paragraph has split its text into, counting
  /// each split: all of them when it first splits it, about those an edit
  /// touched after; only the head of a text laid out as a head, and then
  /// the whole text again when something needs the rest.
  int get debugClustersSplit => _clustersSplit;

  /// How many lines this paragraph has broken its clusters into, counting
  /// each layout: all of them at a new width, about those an edit touched
  /// after; of a head, its one line, and the start of the next where a
  /// soft wrap cut it (how the cut is found), none past that.
  int get debugLinesBroken => _linesBroken;

  /// How many code units of its text this paragraph has resolved the
  /// bidirectional levels of in visual order, counting each time: all of
  /// it the first time, about what an edit can have changed after.
  int get debugLevelsResolved => _cold.levelsResolved;

  /// How many code units of its text this paragraph has copied into
  /// strings to resolve the bidirectional levels of in visual order,
  /// counting each time: the text of its spans joined the first time,
  /// about what an edit can have changed after.
  int get debugBidiUnitsCopied => _cold.bidiWas.copied + _cold.bidiNow.copied;

  /// How many rows this paragraph has ordered for drawing in visual order,
  /// counting each paint after a change: all of them the first time, those
  /// a change can have touched after.
  int get debugLinesOrdered => _linesOrdered;

  /// For tests: what differs between the clusters and lines this paragraph
  /// keeps up with its edits and those of its spans split and broken from
  /// scratch at the width it last broke them at; null when nothing does.
  /// It splits and breaks again what changed first, as a layout would.
  String? debugDiffFromFresh(TextSegmenter segmenter) {
    _segmenter = segmenter;
    final seg = segmenter;
    if (_shapedMode == null) {
      return null;
    }
    _shape();
    final fresh = TextPainter(
      _packed ? const <(String, Pen)>[] : _spans,
      wrap: _wrap,
      overflow: _overflow,
      maxLines: _maxLines,
      align: _align,
      ellipsis: _ellipsis,
      tabWidth: _tabWidth,
      tabOriginCol: _tabOriginCol,
    );
    if (_packed) {
      fresh
        .._packed = true
        .._ptext = _ptext
        .._pCount = _pCount
        .._pStart = _pStart
        .._pPens = _pPens;
    }
    fresh._split(seg);
    if (_wordBreaks) {
      fresh._findWordBreaks();
    }
    String? differ(String what, int a, int b) =>
        a == b ? null : '$what: $a, from scratch $b';
    final totals =
        differ('clusters', _count, fresh._count) ??
        differ('line breaks', _newlines, fresh._newlines) ??
        differ('columns', _cells, fresh._cells) ??
        differ('drawn', _drawn, fresh._drawn) ??
        differ('drawn columns', _drawnCells, fresh._drawnCells);
    if (totals != null) {
      return totals;
    }
    if (fresh._hasMulti && !_hasMulti) {
      return 'no clusters of several code points';
    }
    for (var i = 0; i < _count; i++) {
      final multi = (fresh._kinds[i] & _multi) != 0;
      final mask = multi ? ~kGlyphMask : -1;
      final d =
          differ('glyph $i', _glyphs[i] & mask, fresh._glyphs[i] & mask) ??
          differ('kind $i', _kinds[i], fresh._kinds[i]) ??
          differ('span of $i', _spanOf(i), fresh._spanOf(i)) ??
          differ('start of $i', _startOf(i), fresh._startOf(i)) ??
          differ('end of $i', _endOf(i), fresh._endOf(i));
      if (d != null) {
        return d;
      }
    }
    if (!_offsetsStale) {
      fresh._findOffsets();
      for (var i = 0; i <= _count; i++) {
        final d = differ('offset $i', _offsetAt(i), fresh._offsetAt(i));
        if (d != null) {
          return d;
        }
      }
    }
    final bidi = _bidiDiff();
    if (bidi != null) {
      return bidi;
    }
    if (_rawAt < 0) {
      return null;
    }
    _updateRaw(_rawAt);
    fresh._updateRaw(_rawAt);
    final lines = differ('lines', _rawCount, fresh._rawCount);
    if (lines != null) {
      return lines;
    }
    for (var j = 0; j < _rawCount * _rawStride; j++) {
      final d = differ(
        'line ${j ~/ _rawStride} field ${j % _rawStride}',
        _raw[j],
        fresh._raw[j],
      );
      if (d != null) {
        return d;
      }
    }
    return null;
  }

  /// What differs between the levels this paragraph keeps up with its
  /// edits and those its text resolves to from scratch; null when nothing
  /// does.
  String? _bidiDiff() {
    final cold = _cold;
    if (!_bidiValid) {
      return _bidiOn ? 'reordered without levels' : null;
    }
    final was = cold.bidiWas;
    final copied = was.copied;
    final text = was.join();
    was.copied = copied;
    final b = StringBuffer();
    if (_packed) {
      b.write(_ptext);
    } else {
      for (var k = 0; k < _spans.length; k++) {
        b.write(_spans[k].$1);
      }
    }
    if (b.toString() != text) {
      return 'levels of another text';
    }
    final fresh = BidiText(text);
    if (_bidiOn == fresh.isLeftToRight) {
      return 'reordered: $_bidiOn';
    }
    final classes = Uint8List(text.length);
    _classesOf(was, classes, 0, text.length);
    for (var i = 0; i < text.length; i++) {
      if (cold.levels[i] != fresh.levels[i]) {
        final c = _cold;
        return 'level at $i: ${c.levels[i]}, '
            'from scratch ${fresh.levels[i]}';
      }
      if (cold.classes[i] != classes[i]) {
        return 'class at $i: ${cold.classes[i]}, from scratch ${classes[i]}';
      }
    }
    final paragraphs = fresh.paragraphs;
    if (cold.paraCount != paragraphs.length) {
      return 'paragraphs: ${cold.paraCount}, '
          'from scratch ${paragraphs.length}';
    }
    for (var p = 0; p < cold.paraCount; p++) {
      if (cold.paraStarts[p] != paragraphs[p].start ||
          cold.paraLevels[p] != paragraphs[p].level) {
        return 'paragraph $p: ${cold.paraStarts[p]} '
            'at ${cold.paraLevels[p]}, '
            'from scratch ${paragraphs[p]}';
      }
    }
    if (cold.nonZero != _nonZeroIn(fresh.levels, 0, text.length)) {
      return 'levels not 0: ${cold.nonZero}';
    }
    return null;
  }

  // the cell at column x of row y: [textRangeAt]'s range, and whether it
  // is an ellipsis
  // (left in [_walk]: hitStart, hitEnd, hitEllipsis)
  void _cellAt(int x, int y) {
    if (y < 0 || _constraints == null) {
      _walk.hitStart = 0;
      _walk.hitEnd = 0;
      _walk.hitEllipsis = false;
      return;
    }
    _walkRow(y, x, 0, 0);
  }

  // The one walk of row [y] as the last layout placed it, left to right,
  // which both questions of a row ask, so that they read one model of it:
  // with [start, end) empty, the cell at column [x] ([_cellAt]); else the
  // whole row, gathering the first column and the one past the last of
  // the cells drawing text of [start, end) ([columnsOf]). What it found is
  // left in [_walk].
  void _walkRow(int y, int x, int start, int end) {
    _layoutLines(_constraints!.maxWidth);
    if (_offsetsStale) {
      _findOffsets();
    }
    _walk.x = x;
    _walk.start = start;
    _walk.end = end;
    _walk.hullFrom = -1;
    _walk.hullTo = -1;
    final rows = _lineCount < height ? _lineCount : height;
    if (y >= rows) {
      final end = _offsetAt(_count);
      _hit(end, end, false);
      return;
    }
    final at = y * _lineStride;
    final from = y == 0 ? 0 : _lines[at + 7];
    final next = y + 1 < _lineCount ? _lines[at + _lineStride + 7] : _count;
    final free = width - _lines[at + 5];
    final headStart = _lines[at];
    final headEnd = _lines[at + 1];
    final tailStart = _lines[at + 2];
    final tailEnd = _lines[at + 3];
    final ellipsis = _lines[at + 4];
    final stretch =
        _align == TextAlign.justify &&
        _lines[at + 6] != 0 &&
        ellipsis < 0 &&
        free > 0;
    final visual = _bidiOn;
    final n = visual ? _orderLine(y) : 0;
    final rtl = visual && _rtlLine(y);
    final gaps = !stretch
        ? 0
        : (visual ? _visualGaps(n, rtl) : _gapsIn(headStart, headEnd));
    var col = gaps > 0 ? 0 : _lineX(free, rtl);
    final gather = start < end;
    if (!gather && x < col) {
      _hit(_offsetAt(from), _offsetAt(from), false);
      return;
    }
    if (!gather && x >= width) {
      _hit(_offsetAt(next), _offsetAt(next), false);
      return;
    }
    // the column in the row's text, where a tab has its stops: the cells
    // a justified row's gaps add are not in it
    var lc = 0;
    // the clusters an ellipsis stands for
    final hidden = headStart < headEnd ? headEnd : from;
    final shown = tailStart < tailEnd ? tailStart : next;
    if (visual) {
      var gap = 0;
      for (var j = 0; j < n; j++) {
        final i = _cold.visual[j];
        final was = col;
        if (i < 0) {
          col += _ellipsisWidth;
          if (_cell(was, col, hidden, shown, true)) {
            return;
          }
          continue;
        }
        // a gap goes with its space
        final cells = _tabbed && _glyphs[i] == _tabGlyph
            ? _cold.visualTab[j]
            : _cellsOf(i);
        col += cells;
        if (gaps > 0 && _gapAt(j, i, rtl)) {
          col += _part(free, gaps, rtl ? gaps - 1 - gap : gap);
          gap++;
        }
        if (_cell(was, col, i, i + 1, false)) {
          return;
        }
      }
      _hit(_offsetAt(next), _offsetAt(next), false);
      return;
    }
    var gap = 0;
    var words = false;
    for (var i = headStart; i < headEnd; i++) {
      final was = col;
      final cells = _cellsIn(i, lc);
      col += cells;
      lc += cells;
      final space = (_kinds[i] & _space) != 0;
      if (gaps > 0 && space && words) {
        col += _part(free, gaps, gap++);
      }
      if (_cell(was, col, i, i + 1, false)) {
        return;
      }
      words = words || !space;
    }
    if (ellipsis >= 0) {
      final was = col;
      col += _ellipsisWidth;
      lc += _ellipsisWidth;
      if (_cell(was, col, hidden, shown, true)) {
        return;
      }
    }
    for (var i = tailStart; i < tailEnd; i++) {
      final was = col;
      final cells = _cellsIn(i, lc);
      col += cells;
      lc += cells;
      if (_cell(was, col, i, i + 1, false)) {
        return;
      }
    }
    _hit(_offsetAt(next), _offsetAt(next), false);
  }

  // A cell of the walk: columns [from, to) drawing clusters [first, last)
  // (an ellipsis: those it stands for). Whether the walk stops here, at
  // the column it looks for; else, a cell that draws text of the range
  // within the width, not an ellipsis, widens the columns gathered.
  bool _cell(int from, int to, int first, int last, bool isEllipsis) {
    if (_walk.start >= _walk.end) {
      if (_walk.x < to) {
        if (isEllipsis) {
          _hit(_offsetAt(first), _offsetAt(last), true);
        } else {
          _offsetsOf(first);
          _hit(_offFrom, _offTo, false);
        }
        return true;
      }
      return false;
    }
    // past the width a cluster is clipped, not drawn
    final drawn = to < width ? to : width;
    if (isEllipsis || from >= drawn) {
      return false;
    }
    _offsetsOf(first);
    if (_offFrom < _walk.end && _offTo > _walk.start) {
      final canvas = _walk.canvas;
      if (canvas != null) {
        canvas.composeStyleRange(
          _walk.canvasX + from,
          _walk.canvasY,
          drawn - from,
          _walk.pen,
        );
      }
      if (_walk.hullFrom < 0 || from < _walk.hullFrom) {
        _walk.hullFrom = from;
      }
      if (drawn > _walk.hullTo) {
        _walk.hullTo = drawn;
      }
    }
    return false;
  }

  /// Where cluster [i] starts and ends in the text joined, as
  /// `_offsetAt(i)` and `_offsetAt(i + 1)` give them, found together from
  /// one start: into [_offFrom] and [_offTo].
  void _offsetsOf(int i) {
    final k = _spanOf(i);
    final base = _spanBase[k];
    final x = _startIn(i, k);
    _offFrom = i > _firstOf(k) && (_kinds[i - 1] & _trailed) == 0
        ? base + x
        : _offsetAt(i);
    final next = i + 1;
    if (next >= _count) {
      _offTo = _offsetAt(_count);
    } else if ((_kinds[i] & _trailed) == 0 && next < _firstOf(k + 1)) {
      _offTo = base + x + _advanceOf(i);
    } else {
      _offTo = base + _endIn(i, k);
    }
  }

  var _offFrom = 0;
  var _offTo = 0;

  void _hit(int start, int end, bool isEllipsis) {
    _walk.hitStart = start;
    _walk.hitEnd = end;
    _walk.hitEllipsis = isEllipsis;
  }

  /// The columns of row [y] drawing the text from [start] to [end], as
  /// offsets into the text of the spans joined, in UTF-16 code units, as
  /// the last layout placed it: the first and the one past the last of
  /// the cells whose cluster has text in the range, a cell of a gap a
  /// justified row stretches with its space; null where none on the row
  /// does: the range empty, cut off, under an ellipsis (which draws none
  /// of the text it stands for), on another row, before a layout. The
  /// reverse of [textRangeAt]. In visual order ([TextOrder.visual]) the
  /// columns of a range are where it is drawn, which for text a row
  /// reorders may hold cells of other text between them.
  ///
  /// ```dart
  /// final p = TextPainter([
  ///   ('one ', const Pen()),
  ///   ('two', const Pen()),
  /// ], wrap: TextWrap.none)
  ///   ..layout(
  ///     const BoxConstraints(maxWidth: 20, maxHeight: 1),
  ///     segmenter: segmenter,
  ///   );
  /// final two = p.columnsOf(4, 7, 0); // (4, 7)
  /// ```
  ///
  /// It makes a record per call, as [cellAt] does: a call per pointer
  /// event or change, none per frame.
  (int, int)? columnsOf(int start, int end, int y) {
    if (y < 0 || start >= end || _constraints == null) {
      return null;
    }
    _walkRow(y, 0, start, end);
    return _walk.hullFrom < 0 ? null : (_walk.hullFrom, _walk.hullTo);
  }

  /// The text at column [x] of row [y] as the last layout placed it, as
  /// offsets (start, end) into the text of the spans joined, in UTF-16
  /// code units: the cluster drawn there, at either cell of a wide one (at
  /// an ellipsis, the clusters it stands for; in a gap a justified row
  /// stretches, the space before it). Left of a row's text it is the empty
  /// range where the row starts; right of it, and past the width, the
  /// empty range where the next row starts, after the spaces the row hangs
  /// and its line break, which right of the last row is the end of the
  /// text. Above the first row it is (0, 0), below the last (length,
  /// length). What takes no cell (a zero-width control, the CR of CR LF)
  /// goes with the cluster after it, so that the ranges tile the text. In
  /// visual order ([TextOrder.visual]) it is the cluster drawn there too,
  /// and the sides of a row keep their logical meaning: left of the text
  /// the start, right of it the next row's, in either direction.
  (int, int) textRangeAt(int x, int y) {
    _cellAt(x, y);
    return (_walk.hitStart, _walk.hitEnd);
  }

  /// [textRangeAt] without a record: finds the range at column [x] of row
  /// [y] and leaves it in [locatedStart] and [locatedEnd], until the next
  /// call of this, [textRangeAt] or [cellAt].
  void locateText(int x, int y) => _cellAt(x, y);

  /// The start of the range [locateText] found last.
  int get locatedStart => _walk.hitStart;

  /// The end of the range [locateText] found last.
  int get locatedEnd => _walk.hitEnd;

  /// The text at column [x] of row [y] as the last layout placed it, and
  /// whether the cell is an ellipsis, in one query; null where
  /// [textRangeAt] is the empty range: beside a row's text, above or below
  /// the rows, before a layout.
  ///
  /// `start` and `end` are [textRangeAt]'s. At a cell of an ellipsis
  /// `isEllipsis` is true and they are the clusters it stands for, which
  /// are not drawn.
  ///
  /// ```dart
  /// final p = TextPainter(
  ///   [('abcdefgh', const Pen())],
  ///   wrap: TextWrap.none,
  ///   overflow: TextOverflow.ellipsis,
  ///   maxLines: 1,
  /// )..layout(
  ///   const BoxConstraints(minWidth: 5, maxWidth: 5, maxHeight: 100),
  ///   segmenter: segmenter,
  /// );
  /// final b = p.cellAt(1, 0); // (start: 1, end: 2, isEllipsis: false)
  /// final cut = p.cellAt(4, 0); // (start: 4, end: 8, isEllipsis: true)
  /// final none = p.cellAt(9, 0); // null
  /// ```
  ///
  /// It makes a record per call, which the caller's pattern may not keep:
  /// a call per pointer event, none per frame.
  ({int start, int end, bool isEllipsis})? cellAt(int x, int y) {
    _cellAt(x, y);
    final start = _walk.hitStart;
    final end = _walk.hitEnd;
    final isEllipsis = _walk.hitEllipsis;
    return start == end
        ? null
        : (start: start, end: end, isEllipsis: isEllipsis);
  }

  /// Paints the text onto [canvas] with its top left cell at ([x], [y]), as
  /// the last [layout] placed it, cut off at the canvas's clip as any
  /// drawing is. Spans given since are broken at the width it had, as
  /// [textRangeAt], [cellAt] and [columnsOf] take them: what is drawn is the
  /// same whether or not one of those was asked first. [width] and [height]
  /// stay the layout's.
  void paint(Canvas canvas, int x, int y) {
    prepare(canvas);
    draw(canvas, x, y);
  }

  /// What [paint] does before it draws: finds the lines, the ids of the
  /// clusters and pens in [canvas]'s tables, and what the rows are drawn
  /// from, so that [changedRows] says which differ from the last
  /// prepared. [draw] draws what it prepared.
  void prepare(Canvas canvas) {
    if (_linesAt < 0 || _textStale) {
      // split again since the layout: the lines at the width it had
      _layoutLines(_constraints!.maxWidth);
    }
    if (_hasMulti) {
      if (!identical(_internedIn, canvas.glyphs) ||
          canvas.glyphs.sweeps != _internedSweeps) {
        _intern(canvas.glyphs, 0, _count);
        _rowsKept = false;
      } else if (_internFrom < _internTo) {
        _changed(_internFrom, _internTo);
        _intern(canvas.glyphs, _internFrom, _internTo);
      }
    }
    if (_segmentsStale) {
      _buildSegments();
    } else if (tracksDamage) {
      _damageFirst = 1 << 30;
      _damageEnd = 0;
    }
    _resolvePens(canvas.styles);
    final seg = _segments;
    if (tracksDamage) {
      if (_looked) {
        // the rows drawn in a pen looked up again
        for (var k = 0; k < _segmentCount; k++) {
          final at = k * _segmentStride;
          final span = seg[at + 2];
          if (span >= _lookedFrom && span < _lookedTo) {
            _damage(seg[at + 1]);
          }
        }
      }
      if (_c?.overlayDirty.isNotEmpty ?? false) {
        _damageOverlays();
      }
      if (_damageFirst >= _damageEnd) {
        _damageFirst = _damageEnd = 0;
      }
    }
  }

  /// Counts the rows the overlays changed since the last prepare as
  /// damaged: those whose text meets a range of an old or new overlay.
  @pragma('vm:never-inline')
  void _damageOverlays() {
    final cold = _cold;
    final dirty = cold.overlayDirty;
    cold.overlayDirty = <int>[];
    if (_offsetsStale) {
      _findOffsets();
    }
    final rows = _lineCount < height ? _lineCount : height;
    for (var row = 0; row < rows; row++) {
      final at = row * _lineStride;
      final from = _offsetAt(row == 0 ? 0 : _lines[at + 7]);
      final next = _offsetAt(
        row + 1 < _lineCount ? _lines[at + _lineStride + 7] : _count,
      );
      for (var k = 0; k < dirty.length; k += 2) {
        if (dirty[k] < dirty[k + 1] && dirty[k] < next && dirty[k + 1] > from) {
          _damage(row);
          break;
        }
      }
    }
  }

  /// Draws onto [canvas] with the top left cell at ([x], [y]) what
  /// [prepare] prepared, cut off at the canvas's clip.
  void draw(Canvas canvas, int x, int y) {
    final ids = _penIds;
    final seg = _segments;
    var first = 0;
    var end = _segmentCount;
    final rowAt = _rowAt;
    final rows = _rowsWere;
    if (rows > 1 && rowAt.length >= 2 * rows + 2 && !_segmentsStale) {
      // only the rows in the clip: the segments are in the order of the rows
      final top = canvas.clipTop;
      final bottom = canvas.clipBottom;
      final r0 = top - (y + canvas.originY);
      final r1 = bottom - (y + canvas.originY);
      if (r0 > 0) {
        first = r0 >= rows ? rows : r0;
      }
      if (r1 < rows) {
        end = r1 <= 0 ? 0 : r1;
      } else {
        end = rows;
      }
      end = rowAt[2 * end];
      first = rowAt[2 * first];
    }
    for (var k = first; k < end; k++) {
      final at = k * _segmentStride;
      final sx = x + seg[at];
      final sy = y + seg[at + 1];
      final pen = ids[seg[at + 2]];
      switch (seg[at + 4]) {
        case _fromClusters:
          canvas.runRange(sx, sy, _glyphs, seg[at + 5], seg[at + 6], pen);
        case _fromOrdered:
          canvas.runRange(sx, sy, _runGlyphs, seg[at + 5], seg[at + 6], pen);
        case _fromEllipsis:
          canvas.run(sx, sy, _ellipsisRunOn(canvas), pen);
        default:
          canvas.fill(sx, sy, seg[at + 3], 1, pen);
      }
    }
    final c = _c;
    if (_overlays.isNotEmpty || (c != null && c.selStart < c.selEnd)) {
      _drawOverlays(canvas, x, y);
    }
  }

  /// Composes the overlays over what [draw] drew, the cells of each in the
  /// rows in the clip; the slow path, kept out of [draw].
  @pragma('vm:never-inline')
  void _drawOverlays(Canvas canvas, int x, int y) {
    final cold = _cold;
    final ordered = cold.orderedBuffer;
    if (!cold.overlaysOrdered) {
      final given = _overlays;
      final n = given.length;
      for (var k = 0; k < n; k++) {
        if (k < ordered.length) {
          ordered[k] = given[k];
        } else {
          ordered.add(given[k]);
        }
      }
      cold.orderedCount = n;
      // a stable sort: by priority, those of one in the order given
      for (var i = 1; i < n; i++) {
        final o = ordered[i];
        var j = i - 1;
        while (j >= 0 && ordered[j].priority > o.priority) {
          ordered[j + 1] = ordered[j];
          j--;
        }
        ordered[j + 1] = o;
      }
      cold.overlaysOrdered = true;
    }
    final rows = _lineCount < height ? _lineCount : height;
    final top = canvas.clipTop;
    final bottom = canvas.clipBottom;
    var r0 = top - (y + canvas.originY);
    var r1 = bottom - (y + canvas.originY);
    r0 = r0 < 0 ? 0 : r0;
    r1 = r1 > rows ? rows : r1;
    if (r0 >= r1) {
      return;
    }
    _layoutLines(_constraints!.maxWidth);
    if (_offsetsStale) {
      _findOffsets();
    }
    final c = _cold;
    var selecting = c.selStart < c.selEnd;
    for (var k = 0; k < c.orderedCount; k++) {
      final o = ordered[k];
      if (selecting && o.priority > c.selPriority) {
        selecting = false;
        _drawOverlay(canvas, x, y, r0, r1, c.selStart, c.selEnd, c.selPen);
      }
      if (o.start < o.end) {
        _drawOverlay(canvas, x, y, r0, r1, o.start, o.end, o.pen);
      }
    }
    if (selecting) {
      _drawOverlay(canvas, x, y, r0, r1, c.selStart, c.selEnd, c.selPen);
    }
  }

  // the cells of the range [start], [end] in the rows [r0], [r1], composed
  // in [pen]
  void _drawOverlay(
    Canvas canvas,
    int x,
    int y,
    int r0,
    int r1,
    int start,
    int end,
    Pen overlayPen,
  ) {
    final pen = canvas.styles.pen(overlayPen);
    for (var row = r0; row < r1; row++) {
      final at = row * _lineStride;
      final from = row == 0 ? 0 : _lines[at + 7];
      final next = row + 1 < _lineCount ? _lines[at + _lineStride + 7] : _count;
      if (_offsetAt(from) >= end || _offsetAt(next) <= start) {
        continue;
      }
      _walk.canvas = canvas;
      _walk.canvasX = x;
      _walk.canvasY = y + row;
      _walk.pen = pen;
      _walkRow(row, 0, start, end);
      _walk.canvas = null;
    }
  }

  /// The number of rows the text is laid out in, as the last [layout]
  /// placed it (before [maxLines] and the height cut it): rows of text,
  /// whose text [lineTextRange] gives.
  int get lineCount {
    if (_constraints == null) {
      return 0;
    }
    _layoutLines(_constraints!.maxWidth);
    return _lineCount < height ? _lineCount : height;
  }

  /// The text of row [row] as offsets (start, end) into the text of the
  /// spans joined, in UTF-16 code units, as the last layout placed it: the
  /// rows tile the text, a line break and the spaces a wrap hangs going
  /// with the row they end. The empty range at the end of the text for a
  /// row outside `0 .. lineCount - 1`.
  (int, int) lineTextRange(int row) {
    if (_constraints == null) {
      return (0, 0);
    }
    _layoutLines(_constraints!.maxWidth);
    if (_offsetsStale) {
      _findOffsets();
    }
    final rows = _lineCount < height ? _lineCount : height;
    if (row < 0 || row >= rows) {
      final end = _offsetAt(_count);
      return (end, end);
    }
    final at = row * _lineStride;
    final from = row == 0 ? 0 : _lines[at + 7];
    final next = row + 1 < _lineCount ? _lines[at + _lineStride + 7] : _count;
    return (_offsetAt(from), _offsetAt(next));
  }

  // the spans whose pens the last paint looked up
  var _looked = false;
  var _lookedFrom = 0;
  var _lookedTo = 0;

  /// Looks the pens of the spans up in [styles] unless they were.
  void _resolvePens(StyleTable styles) {
    var from = 0;
    var to = _spanCount;
    if (identical(styles, _pensIn)) {
      from = _pensFrom;
      to = _pensTo;
    } else {
      _pensIn = styles;
      if (_penIds.length < to) {
        _penIds = Int32List(_room(to, _penIds.length));
      }
    }
    final ids = _penIds;
    for (var k = from; k < to; k++) {
      ids[k] = styles.pen(_penIn(k));
    }
    _looked = from < to;
    _lookedFrom = from;
    _lookedTo = to;
    _pensFrom = _pensTo = _spanCount;
  }

  /// Gives the clusters of several code points among [from, to) their
  /// ids in [glyphs], which the others have.
  void _intern(GlyphTable glyphs, int from, int to) {
    for (var i = from; i < to; i++) {
      if ((_kinds[i] & _multi) != 0) {
        final k = _spanOf(i);
        final o = _baseIn(k);
        final id = glyphs.intern(_textIn(k), o + _startOf(i), o + _endOf(i));
        _glyphs[i] = (_glyphs[i] & ~kGlyphMask) | id;
      }
    }
    _internedIn = glyphs;
    _internedSweeps = glyphs.sweeps;
    _internFrom = 0;
    _internTo = 0;
    // the lines ordered for drawing hold copies
    _segmentsStale = true;
  }

  /// Works out what painting draws: a glyph run for each piece of a line
  /// in one span, the ellipsis, and the gaps a justified line stretches.
  void _buildSegments() {
    final track = tracksDamage;
    if (track) {
      _damageFirst = 1 << 30;
      _damageEnd = 0;
    }
    final rows = _lineCount < height ? _lineCount : height;
    if (_bidiOn) {
      _buildOrdered(rows);
    } else {
      _buildStored(rows);
    }
    _segmentsStale = false;
    _c?.resetChanged();
  }

  // the rows [_damageFirst, _damageEnd) the last paint drew otherwise than
  // the one before
  var _damageFirst = 0;
  var _damageEnd = 0;

  /// Whether [changedRows] is worked out. Off by default: painting costs
  /// then what it did without it.
  var tracksDamage = false;

  /// The rows the last [paint] drew otherwise than the paint before it, as
  /// (first, end): the rows from first up to, not including, end, in the
  /// rows of the text; both 0 when it drew the same. A row is counted that
  /// is built again, that is where the row before it was not, or that is
  /// past the last row the paint before it drew: those that went. All the
  /// rows are counted after a change that built them again (the width, the
  /// alignment, the spans' styles looked up again, the glyph table swept),
  /// and the first paint.
  ///
  /// It is not narrower than an edit is: the rows an edit reaches are
  /// those with a cluster it split again, and a row with a pen looked up
  /// again is counted whole.
  ///
  /// Counted only while [tracksDamage]; otherwise it stays 0 to 0 and the
  /// painter does none of the work of counting.
  (int, int) get changedRows => (_damageFirst, _damageEnd);

  void _damage(int y) {
    if (y < _damageFirst) {
      _damageFirst = y;
    }
    if (y >= _damageEnd) {
      _damageEnd = y + 1;
    }
  }

  /// [_buildSegments] for [rows] rows of a line ordered for drawing each:
  /// those of the rows built before that are drawn from clusters the
  /// changes since left as they were, at the same width, are taken from
  /// them; the others are ordered again.
  void _buildOrdered(int rows) {
    final keep = _rowsKept && !_rowsStored && width == _rowsWidth;
    // what the rows were built into is taken from, and built into next
    final segments = _segments;
    final glyphs = _runGlyphs;
    final rowAt = _rowAt;
    _segments = _segmentsWere;
    _segmentsWere = segments;
    _runGlyphs = _runGlyphsWere;
    _runGlyphsWere = glyphs;
    _rowAt = _rowAtWere;
    _rowAtWere = rowAt;
    _segmentCount = 0;
    _runGlyphCount = 0;
    if (_rowAt.length < 2 * rows + 2) {
      _rowAt = Int32List(_room(2 * rows + 2, _rowAt.length));
    }
    final lines = _lines;
    var j = 0;
    for (var y = 0; y < rows; y++) {
      _rowAt[2 * y] = _segmentCount;
      _rowAt[2 * y + 1] = _runGlyphCount;
      final at = y * _lineStride;
      if (keep) {
        final kept = _keptRow(at, j);
        j = _rowFound;
        if (kept) {
          _copyRow(j, y);
          if (tracksDamage && j != y) {
            _damage(y);
          }
          continue;
        }
      }
      if (tracksDamage) {
        _damage(y);
      }
      _orderRow(y);
    }
    if (tracksDamage) {
      for (var y = rows; y < _rowsWere; y++) {
        _damage(y);
      }
    }
    _rowAt[2 * rows] = _segmentCount;
    _rowAt[2 * rows + 1] = _runGlyphCount;
    final n = rows * _lineStride;
    if (_linesWere.length < n) {
      _linesWere = Int32List(_room(n, _linesWere.length));
    }
    _linesWere.setRange(0, n, lines);
    _rowsWere = rows;
    _rowsWidth = width;
    _rowsKept = true;
    _rowsStored = false;
  }

  /// Whether the row whose line is at [at] of [_lines] is drawn as a row
  /// of the [_rowsWere] built before, which the changes since left as it
  /// was: the search for it starts at row [j] (the rows are in order) and
  /// leaves where it got to in [_rowFound], the row itself when there is
  /// one, and the clusters it moved by in [_rowShift].
  bool _keptRow(int at, int j) {
    final lines = _lines;
    final were = _linesWere;
    final c = _c;
    final from = c?.changedFrom ?? _Cold.noChange;
    final to = c?.changedTo ?? 0;
    // the clusters the row is drawn from
    final first = lines[at + 7];
    final hs = lines[at];
    final lo = first < hs ? first : hs;
    var hi = lines[at + 1] > lines[at + 3] ? lines[at + 1] : lines[at + 3];
    hi = first + 1 > hi ? first + 1 : hi;
    final before = hi <= from;
    _rowFound = j;
    if (!before && (lo < to || (c?.spansMoved ?? false))) {
      return false;
    }
    final by = before ? 0 : (c?.changedShift ?? 0);
    var k = j;
    while (k < _rowsWere && _rowStart(were, k) < lo - by) {
      k++;
    }
    _rowFound = k;
    _rowShift = by;
    return k < _rowsWere && _sameRow(were, k, at, by);
  }

  // what _keptRow found
  var _rowFound = 0;
  var _rowShift = 0;

  /// The first cluster row [j] of [lines] is drawn from.
  static int _rowStart(Int32List lines, int j) {
    final first = lines[j * _lineStride + 7];
    final hs = lines[j * _lineStride];
    return first < hs ? first : hs;
  }

  /// Whether row [j] as it was built is the line at [at] of [_lines] with
  /// its clusters [by] before.
  bool _sameRow(Int32List were, int j, int at, int by) {
    final w = j * _lineStride;
    final l = _lines;
    return were[w] + by == l[at] &&
        were[w + 1] + by == l[at + 1] &&
        were[w + 2] + by == l[at + 2] &&
        were[w + 3] + by == l[at + 3] &&
        were[w + 4] == l[at + 4] &&
        were[w + 5] == l[at + 5] &&
        were[w + 6] == l[at + 6] &&
        were[w + 7] + by == l[at + 7];
  }

  /// Row [j] as it was built, as row [y].
  void _copyRow(int j, int y) {
    final s0 = _rowAtWere[2 * j];
    final s1 = _rowAtWere[2 * j + 2];
    final g0 = _rowAtWere[2 * j + 1];
    final n = _rowAtWere[2 * j + 3] - g0;
    final had = _runGlyphCount;
    if (_runGlyphs.length < had + n) {
      _runGlyphs = Uint32List(_room(had + n, _runGlyphs.length))
        ..setRange(0, had, _runGlyphs);
    }
    _runGlyphs.setRange(had, had + n, _runGlyphsWere, g0);
    _runGlyphCount = had + n;
    final by = had - g0;
    final were = _segmentsWere;
    for (var k = s0; k < s1; k++) {
      final at = k * _segmentStride;
      final from = were[at + 4];
      final o = from == _fromOrdered ? by : 0;
      _addSegment(
        from,
        were[at + 5] + o,
        were[at + 6] + o,
        were[at],
        y,
        were[at + 2],
        were[at + 3],
      );
    }
  }

  /// Orders row [y] for drawing and adds its segments.
  void _orderRow(int y) {
    _linesOrdered++;
    final at = y * _lineStride;
    final ellipsis = _lines[at + 4];
    final free = width - _lines[at + 5];
    final stretch =
        _align == TextAlign.justify &&
        _lines[at + 6] != 0 &&
        ellipsis < 0 &&
        free > 0;
    final n = _orderLine(y);
    final rtl = _rtlLine(y);
    final gaps = stretch ? _visualGaps(n, rtl) : 0;
    final x = gaps > 0 ? 0 : _lineX(free, rtl);
    _addVisual(n, x, y, gaps, free, rtl, ellipsis);
  }

  /// [_buildSegments] for [rows] rows of text drawn as stored: those of
  /// the rows built before that the changes since left as they were, at
  /// the same width, are taken from them, their clusters moved as the
  /// changes moved them; the others are built again.
  void _buildStored(int rows) {
    final keep = _rowsKept && _rowsStored && width == _rowsWidth;
    final segments = _segments;
    final rowAt = _rowAt;
    _segments = _segmentsWere;
    _segmentsWere = segments;
    _rowAt = _rowAtWere;
    _rowAtWere = rowAt;
    _segmentCount = 0;
    _runGlyphCount = 0;
    final room = (rows + _spanCount) * _segmentStride;
    if (_segments.length < room) {
      // a segment or so for each row, the buffer not grown by doubling
      _segments = Int32List(_room(room, _segments.length))
        ..setRange(0, _segments.length, _segments);
    }
    if (_rowAt.length < 2 * rows + 2) {
      _rowAt = Int32List(_room(2 * rows + 2, _rowAt.length));
    }
    var j = 0;
    for (var y = 0; y < rows; y++) {
      _rowAt[2 * y] = _segmentCount;
      _rowAt[2 * y + 1] = 0;
      final at = y * _lineStride;
      if (keep) {
        final kept = _keptRow(at, j);
        j = _rowFound;
        if (kept) {
          _copyStoredRow(j, y, _rowShift);
          if (tracksDamage && j != y) {
            _damage(y);
          }
          continue;
        }
      }
      if (tracksDamage) {
        _damage(y);
      }
      _storeRow(y);
    }
    if (tracksDamage) {
      for (var y = rows; y < _rowsWere; y++) {
        _damage(y);
      }
    }
    _rowAt[2 * rows] = _segmentCount;
    _rowAt[2 * rows + 1] = 0;
    final n = rows * _lineStride;
    if (_linesWere.length < n) {
      _linesWere = Int32List(_room(n, _linesWere.length));
    }
    _linesWere.setRange(0, n, _lines);
    _rowsWere = rows;
    _rowsWidth = width;
    _rowsKept = true;
    _rowsStored = true;
  }

  /// Row [j] as [_buildStored] built it, as row [y], its clusters [by]
  /// on.
  void _copyStoredRow(int j, int y, int by) {
    final s0 = _rowAtWere[2 * j];
    final s1 = _rowAtWere[2 * j + 2];
    final were = _segmentsWere;
    for (var k = s0; k < s1; k++) {
      final at = k * _segmentStride;
      final from = were[at + 4];
      final o = from == _fromClusters ? by : 0;
      _addSegment(
        from,
        were[at + 5] + o,
        were[at + 6] + o,
        were[at],
        y,
        were[at + 2],
        were[at + 3],
      );
    }
  }

  /// Builds the segments of row [y] of text drawn as stored.
  void _storeRow(int y) {
    final at = y * _lineStride;
    final ellipsis = _lines[at + 4];
    final free = width - _lines[at + 5];
    final stretch =
        _align == TextAlign.justify &&
        _lines[at + 6] != 0 &&
        ellipsis < 0 &&
        free > 0;
    final gaps = stretch ? _gapsIn(_lines[at], _lines[at + 1]) : 0;
    var x = gaps > 0 ? 0 : _lineX(free, false);
    _rowCol = 0;
    x = _addClusters(
      _lines[at],
      _lines[at + 1],
      x,
      y,
      gaps,
      free,
      ellipsis < 0 ? _lines[at + 5] : -1,
    );
    if (ellipsis >= 0) {
      final e = _ellipsisWidth;
      _addSegment(_fromEllipsis, 0, 0, x, y, ellipsis, e);
      x += e;
      _rowCol += e;
    }
    _addClusters(_lines[at + 2], _lines[at + 3], x, y, 0, 0);
  }

  GlyphRun _ellipsisRunOn(Canvas canvas) => _keepsEllipsis(_ellipsis)
      ? _ellipsisCache ??= _ellipsisGlyphs(canvas, _ellipsis, _ellipsisWidth)
      : canvas.shape(_ellipsis);

  /// The column a line that leaves [free] columns starts at, as [align]
  /// places it in a paragraph that runs right to left when [rtl].
  int _lineX(int free, bool rtl) {
    if (free < 0) {
      return rtl ? free : 0;
    }
    return switch (_align) {
      TextAlign.left => 0,
      TextAlign.center => free ~/ 2,
      TextAlign.right => free,
      TextAlign.justify || TextAlign.start => rtl ? free : 0,
      TextAlign.end => rtl ? 0 : free,
    };
  }

  /// Whether line [y] is in a paragraph that runs right to left; in visual
  /// order only.
  bool _rtlLine(int y) {
    final k = _lines[y * _lineStride + 7];
    final unit = k < _count ? _offsetAt(k + 1) - 1 : _offsetAt(_count);
    return _cold.paraLevels[_paragraphAt(unit)].isOdd;
  }

  /// Puts the items of line [y] in the order they are drawn from left to
  /// right (`_visual`, `_visualOdd`) and returns how many there are: its
  /// clusters at the levels UAX #9 resolves for the paragraph, rule L1
  /// applied to the line; its ellipsis at the lower level of what is
  /// either side of it, the paragraph's at an end; each run at a level or
  /// above reversed, from the highest level to the lowest odd one (rule
  /// L2), and the clusters of a grapheme kept in their order.
  int _orderLine(int y) {
    final cold = _cold;
    final at = y * _lineStride;
    final hs = _lines[at];
    final he = _lines[at + 1];
    final ts = _lines[at + 2];
    final te = _lines[at + 3];
    final ellipsis = _lines[at + 4] >= 0;
    final h = he - hs;
    final n = h + te - ts + (ellipsis ? 1 : 0);
    if (cold.items.length < n) {
      cold
        ..items = Int32List(n * 2)
        ..itemLevels = Uint8List(n * 2)
        ..itemOrder = Int32List(n * 2)
        ..visual = Int32List(n * 2)
        ..visualTab = Int32List(n * 2)
        ..itemTab = Int32List(n * 2)
        ..visualOdd = Uint8List(n * 2);
    }
    final items = cold.items;
    final levels = cold.itemLevels;
    _levelsOf(hs, he, 0);
    if (ellipsis) {
      _levelsOf(ts, te, h + 1);
      final k = _lines[at + 7];
      final unit = k < _count ? _offsetAt(k + 1) - 1 : _offsetAt(_count);
      final base = cold.paraLevels[_paragraphAt(unit)];
      final before = h > 0 ? levels[h - 1] : base;
      final after = te > ts ? levels[h + 1] : base;
      items[h] = -1;
      levels[h] = before < after ? before : after;
    }
    final tabbed = _tabbed;
    if (tabbed) {
      // a tab's columns are those layout measured, where the text is read:
      // its stops are counted in the order the line is stored, the ellipsis
      // in its place, so that the line is as wide as laid out
      var col = 0;
      for (var k = 0; k < n; k++) {
        final i = items[k];
        if (i < 0) {
          col += _ellipsisWidth;
          cold.itemTab[k] = 0;
        } else if (_glyphs[i] == _tabGlyph) {
          final cells = _tabAt(col);
          cold.itemTab[k] = cells;
          col += cells;
        } else {
          cold.itemTab[k] = 0;
          col += _cellsOf(i);
        }
      }
    }
    final order = cold.itemOrder;
    var highest = 0;
    var lowestOdd = 0xFF;
    for (var k = 0; k < n; k++) {
      order[k] = k;
      final l = levels[k];
      highest = l > highest ? l : highest;
      if (l.isOdd && l < lowestOdd) {
        lowestOdd = l;
      }
    }
    for (var level = highest; level >= lowestOdd; level--) {
      for (var i = 0; i < n; i++) {
        if (levels[order[i]] < level) {
          continue;
        }
        var j = i + 1;
        while (j < n && levels[order[j]] >= level) {
          j++;
        }
        for (var a = i, b = j - 1; a < b; a++, b--) {
          final t = order[a];
          order[a] = order[b];
          order[b] = t;
        }
        i = j;
      }
    }
    final vis = cold.visual;
    for (var j = 0; j < n; j++) {
      final k = order[j];
      vis[j] = items[k];
      cold.visualOdd[j] = levels[k] & 1;
      if (tabbed) {
        cold.visualTab[j] = cold.itemTab[k];
      }
    }
    if (_shapedMode != TextMode.graphemes) {
      // legacy mode: a grapheme of several clusters reversed with its run,
      // its clusters one before the other from the right, is put back
      for (var j = 0; j + 1 < n; j++) {
        var e = j;
        while (e + 1 < n &&
            vis[e] > 0 &&
            vis[e + 1] == vis[e] - 1 &&
            (_kinds[vis[e + 1]] & _glue) != 0) {
          e++;
        }
        for (var a = j, b = e; a < b; a++, b--) {
          final t = vis[a];
          vis[a] = vis[b];
          vis[b] = t;
        }
        j = e;
      }
    }
    return n;
  }

  /// Puts clusters [a, b) of a line into the items from [k] on, with
  /// their levels by rule L1 for them as the line, in pieces where a
  /// paragraph separator that breaks no line (FS, GS, RS) ends one.
  void _levelsOf(int a, int b, int k) {
    final cold = _cold;
    if (a == b) {
      return;
    }
    final end = _offsetAt(b);
    var from = _offsetAt(a);
    final start = from;
    var to = from;
    var at = k;
    // where each cluster ends, walked in order: its span, where that
    // starts in the text joined and its next span's first cluster, and
    // where the cluster starts in it ([_offsetAt] for each, without
    // looking each up)
    var span = _spanOf(a);
    var base = _spanBase[span];
    var next = _firstOf(span + 1);
    var x = _startOf(a);
    for (var i = a; i < b; i++) {
      final d = _advanceOf(i);
      final int unit;
      if (i + 1 >= _count) {
        unit = _offsetAt(_count) - 1;
      } else if ((_kinds[i] & _trailed) == 0 && i + 1 < next) {
        unit = base + x + d - 1;
      } else {
        unit = base + _endIn(i, span) - 1;
      }
      if (i + 1 < next) {
        x += d;
      } else if (i + 1 < _count) {
        span = _spanOf(i + 1);
        base = _spanBase[span];
        next = _firstOf(span + 1);
        x = _spanLead[span];
      }
      assert(
        unit >= start && unit < end,
        'cluster $i ends at $unit, outside the line [$start, $end)',
      );
      // the walk of paragraphs ends at the line's end whatever the offsets
      // say: one past it is read out of range, not looked for forever
      while (unit >= to && to < end) {
        from = to;
        final p = _paragraphAt(from);
        final e = _paragraphEnd(p);
        to = e < end ? e : end;
        _lineLevelsOf(from, to, cold.paraLevels[p]);
      }
      cold.items[at] = i;
      cold.itemLevels[at++] = cold.lineLevels[unit - from];
    }
  }

  /// Puts the levels of code units [start, end) of a line, in a paragraph
  /// of level [base], into `_lineLevels` after rule L1: separators, and
  /// the whitespace and isolate formatting characters before them and at
  /// the end of the line, take the paragraph's level.
  void _lineLevelsOf(int start, int end, int base) {
    final cold = _cold;
    final n = end - start;
    if (cold.lineLevels.length < n) {
      cold.lineLevels = Uint8List(_room(n, cold.lineLevels.length));
    }
    final out = cold.lineLevels;
    final levels = cold.levels;
    final classes = cold.classes;
    var reset = true;
    for (var i = end - 1; i >= start; i--) {
      final c = classes[i];
      if (c == _bcB || c == _bcS) {
        out[i - start] = base;
        reset = true;
      } else if (reset && (1 << c & _bcTrailing) != 0) {
        out[i - start] = base;
      } else {
        reset = false;
        out[i - start] = levels[i];
      }
    }
  }

  // the first and the last item of a line ordered for drawing that is not
  // a space, found by _visualGaps
  var _firstWord = 0;
  var _lastWord = 0;

  /// The spaces among the [n] items of a line ordered for drawing that a
  /// justified line stretches: those after a word as it reads, from the
  /// left or, when [rtl], from the right.
  int _visualGaps(int n, bool rtl) {
    final cold = _cold;
    _firstWord = n;
    _lastWord = -1;
    for (var j = 0; j < n; j++) {
      final i = cold.visual[j];
      if (i < 0 || (_kinds[i] & _space) == 0) {
        if (_firstWord == n) {
          _firstWord = j;
        }
        _lastWord = j;
      }
    }
    var gaps = 0;
    for (var j = 0; j < n; j++) {
      final i = cold.visual[j];
      if (i >= 0 && _gapAt(j, i, rtl)) {
        gaps++;
      }
    }
    return gaps;
  }

  /// Whether item [j], cluster [i], of a line ordered for drawing is a
  /// space a justified line stretches ([_visualGaps]).
  bool _gapAt(int j, int i, bool rtl) =>
      (_kinds[i] & _space) != 0 && (rtl ? j < _lastWord : j > _firstWord);

  /// Adds the [n] items of line [y] ordered for drawing at column [x]: a
  /// run for each piece in one span, the clusters at an odd level with
  /// their mirrored glyphs (rule L4), the ellipsis in the pen of span
  /// [ellipsis]; with [gaps], [free] blank cells shared out beside the
  /// spaces after words as the line reads, from the right when [rtl].
  void _addVisual(
    int n,
    int x,
    int y,
    int gaps,
    int free,
    bool rtl,
    int ellipsis,
  ) {
    final cold = _cold;
    final had = _runGlyphCount;
    if (_runGlyphs.length < had + n) {
      _runGlyphs = Uint32List(_room(had + n, _runGlyphs.length))
        ..setRange(0, had, _runGlyphs);
    }
    final glyphs = _runGlyphs;
    var at = x;
    // the glyphs gathered for the piece being added end at _runGlyphCount
    var count = 0;
    var w = 0;
    var span = -1;
    var gap = 0;
    final tabbed = _tabbed;
    for (var j = 0; j < n; j++) {
      final i = cold.visual[j];
      if (count > 0 && (i < 0 || _spanOf(i) != span)) {
        _addGlyphs(count, at, y, span, w);
        at += w;
        count = 0;
        w = 0;
      }
      if (i < 0) {
        _addSegment(_fromEllipsis, 0, 0, at, y, ellipsis, _ellipsisWidth);
        at += _ellipsisWidth;
        continue;
      }
      final stretched = gaps > 0 && _gapAt(j, i, rtl);
      final extra = stretched
          ? _part(free, gaps, rtl ? gaps - 1 - gap++ : gap++)
          : 0;
      if (extra > 0 && rtl) {
        if (count > 0) {
          _addGlyphs(count, at, y, span, w);
          at += w;
          count = 0;
          w = 0;
        }
        _addSegment(_fromGap, 0, 0, at, y, _spanOf(i), extra);
        at += extra;
      }
      if (tabbed && _glyphs[i] == _tabGlyph) {
        if (count > 0) {
          _addGlyphs(count, at, y, span, w);
          at += w;
          count = 0;
          w = 0;
        }
        span = _spanOf(i);
        final cells = cold.visualTab[j];
        _addSegment(_fromGap, 0, 0, at, y, span, cells);
        at += cells;
        if (extra > 0 && !rtl) {
          _addSegment(_fromGap, 0, 0, at, y, span, extra);
          at += extra;
        }
        continue;
      }
      span = _spanOf(i);
      var g = _glyphs[i];
      if (cold.visualOdd[j] != 0 && (_kinds[i] & (_multi | _newline)) == 0) {
        g = (g & ~kGlyphMask) | bidiMirror(g & kGlyphMask);
      }
      glyphs[_runGlyphCount++] = g;
      count++;
      final cells = _cellsOf(i);
      w += cells;
      if (extra > 0 && !rtl) {
        _addGlyphs(count, at, y, span, w);
        at += w;
        count = 0;
        w = 0;
        _addSegment(_fromGap, 0, 0, at, y, span, extra);
        at += extra;
      }
    }
    if (count > 0) {
      _addGlyphs(count, at, y, span, w);
    }
  }

  /// Adds the last [count] glyphs gathered for a line, [w] columns, at
  /// column [x] of row [y] in the pen of [span].
  void _addGlyphs(int count, int x, int y, int span, int w) => _addSegment(
    _fromOrdered,
    _runGlyphCount - count,
    _runGlyphCount,
    x,
    y,
    span,
    w,
  );

  /// The spaces among clusters [a, b) after the first that isn't one.
  int _gapsIn(int a, int b) {
    var gaps = 0;
    var words = false;
    for (var i = a; i < b; i++) {
      if ((_kinds[i] & _space) == 0) {
        words = true;
      } else if (words) {
        gaps++;
      }
    }
    return gaps;
  }

  /// Adds clusters [a, b) at column [x] of row [y], one run per span; with
  /// [gaps], [free] blank cells shared out after the spaces between words.
  /// Returns the column after them.
  /// [width] is their columns when known, else -1.
  int _addClusters(
    int a,
    int b,
    int x,
    int y,
    int gaps,
    int free, [
    int width = -1,
  ]) {
    if (a == b) {
      return x;
    }
    if (_tabWidth > 1) {
      return _addTabClusters(a, b, x, y, gaps, free);
    }
    final span = _spanOf(a);
    if (gaps == 0 && b <= _firstOf(span + 1)) {
      final w = width < 0 ? _widthOf(a, b) : width;
      _addRun(a, b, x, y, w);
      return x + w;
    }
    if (gaps == 0) {
      // a run a span, as the loop below makes them without gaps, with the
      // arrays in locals and no test for a gap at each cluster: a line of
      // two spans (text and a link, a highlight) is the common case
      final glyphs = _glyphs;
      final kinds = _kinds;
      var at = x;
      var i = a;
      var k = span;
      while (i < b) {
        while (_firstOf(k + 1) <= i) {
          k++;
        }
        final from = i;
        final next = _firstOf(k + 1);
        final end = next < b ? next : b;
        var w = 0;
        do {
          w += (glyphs[i] & kWide) != 0
              ? 2
              : ((kinds[i] & _newline) != 0 ? 0 : 1);
          i++;
        } while (i < end);
        _addSegment(_fromClusters, from, i, at, y, k, w);
        at += w;
      }
      return at;
    }
    var at = x;
    var start = a;
    var w = 0;
    var gap = 0;
    var words = false;
    // where the span of the cluster at start ends
    var spanEnd = _firstOf(span + 1);
    for (var i = a; i < b; i++) {
      if (i >= spanEnd) {
        if (i > start) {
          _addRun(start, i, at, y, w);
          at += w;
          start = i;
          w = 0;
        }
        spanEnd = _firstOf(_spanOf(i) + 1);
      }
      w += _cellsOf(i);
      final space = (_kinds[i] & _space) != 0;
      if (gaps > 0 && space && words) {
        _addRun(start, i + 1, at, y, w);
        at += w;
        start = i + 1;
        w = 0;
        final extra = _part(free, gaps, gap++);
        if (extra > 0) {
          _addSegment(_fromGap, 0, 0, at, y, _spanOf(i), extra);
          at += extra;
        }
      }
      words = words || !space;
    }
    if (start < b) {
      _addRun(start, b, at, y, w);
      at += w;
    }
    return at;
  }

  // the column of the row's text the next cluster of the row built starts
  // at, where a tab has its stops
  var _rowCol = 0;

  /// [_addClusters] where tabs have stops: a tab is a fill of the columns
  /// to its next stop, in the pen of its span, the other clusters in runs
  /// between them; a space of a gap shares the tab's fill. Goes on from
  /// [_rowCol].
  int _addTabClusters(int a, int b, int x, int y, int gaps, int free) {
    var at = x;
    var start = a;
    var w = 0;
    var gap = 0;
    var words = false;
    var lc = _rowCol;
    var spanEnd = _firstOf(_spanOf(a) + 1);
    for (var i = a; i < b; i++) {
      if (i >= spanEnd) {
        if (i > start) {
          _addRun(start, i, at, y, w);
          at += w;
          start = i;
          w = 0;
        }
        spanEnd = _firstOf(_spanOf(i) + 1);
      }
      final space = (_kinds[i] & _space) != 0;
      if (_glyphs[i] == _tabGlyph) {
        if (i > start) {
          _addRun(start, i, at, y, w);
          at += w;
          w = 0;
        }
        final cells = _tabAt(lc);
        lc += cells;
        final fill = gaps > 0 && words
            ? cells + _part(free, gaps, gap++)
            : cells;
        _addSegment(_fromGap, 0, 0, at, y, _spanOf(i), fill);
        at += fill;
        start = i + 1;
        continue;
      }
      final cells = _cellsOf(i);
      w += cells;
      lc += cells;
      if (gaps > 0 && space && words) {
        _addRun(start, i + 1, at, y, w);
        at += w;
        start = i + 1;
        w = 0;
        final extra = _part(free, gaps, gap++);
        if (extra > 0) {
          _addSegment(_fromGap, 0, 0, at, y, _spanOf(i), extra);
          at += extra;
        }
      }
      words = words || !space;
    }
    if (start < b) {
      _addRun(start, b, at, y, w);
      at += w;
    }
    _rowCol = lc;
    return at;
  }

  /// Adds clusters [a, b), [w] columns, at column [x] of row [y]: drawn
  /// from [_glyphs] where they are.
  void _addRun(int a, int b, int x, int y, int w) =>
      _addSegment(_fromClusters, a, b, x, y, _spanOf(a), w);

  /// Adds a segment of [w] columns at column [x] of row [y] in the pen of
  /// [span], its glyphs [start, end) of what [from] names.
  void _addSegment(
    int from,
    int start,
    int end,
    int x,
    int y,
    int span,
    int w,
  ) {
    final at = _segmentCount++ * _segmentStride;
    if (at + _segmentStride > _segments.length) {
      _segments = _grown(_segments, at + _segmentStride);
    }
    _segments
      ..[at] = x
      ..[at + 1] = y
      ..[at + 2] = span
      ..[at + 3] = w
      ..[at + 4] = from
      ..[at + 5] = start
      ..[at + 6] = end;
  }

  // the selection slot ([setSelection]): its range, pen and priority; the
  // last fields, so that the others keep the places they had
}

// An edit compares all of a long text with what it was, a code unit at a
// time, every frame: the hottest loop of typing into one. Apart and small
// they go through no bounds or interrupt check and stay out of the way of
// the rest of [TextPainter._resplit]. How fast a loop like this runs depends
// on its place against a 64-byte line (25 or 32 us for these on 40k
// characters, the same code): a bench that moves by 8 % with no more
// instructions a frame is that, not the change that moved it.

/// How many code units [a] and [b] have in common from their starts, [most]
/// at most, which neither is shorter than.
@pragma('vm:never-inline')
@pragma('vm:align-loops')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int _commonStart(String a, String b, int most) {
  var i = 0;
  while (i < most && a.codeUnitAt(i) == b.codeUnitAt(i)) {
    i++;
  }
  return i;
}

/// How many code units [a] and [b] have in common at their ends, [most] at
/// most, which neither is shorter than.
@pragma('vm:never-inline')
@pragma('vm:align-loops')
@pragma('vm:unsafe:no-interrupts')
@pragma('vm:unsafe:no-bounds-checks')
int _commonEnd(String a, String b, int most) {
  var i = a.length - 1;
  var j = b.length - 1;
  final end = i - most;
  while (i > end && a.codeUnitAt(i) == b.codeUnitAt(j)) {
    i--;
    j--;
  }
  return a.length - 1 - i;
}

/// What [breakPlain] found for the line: where what it draws ends, its
/// columns, whether wrapping ended it (1), whether it is the last (1) and
/// the last cluster it read.
final _lineOut = Int32List(lineOutLength);

/// What [asciiRun] found: where it stopped, and the last cluster it wrote
/// that is not a space (-1: none).
final _asciiOut = Int32List(asciiOutLength);

/// What few texts use: the levels and brackets of a text that reorders, the
/// order of a line for drawing, the selection, the overlays' damage, the
/// edit and the changes since the rows were built. Made on first use
/// ([TextPainter._cold]), so that a plain text carries one pointer, not
/// about forty fields.
final class _Cold {
  var overlaysOrdered = false;
  final orderedBuffer = <TextStyleOverlay>[];
  var orderedCount = 0;
  var overlayDirty = <int>[];
  var editFrom = 0;
  var editOld = 0;
  var editNew = 0;
  late var bidiWas = _Joined();
  late var bidiNow = _Joined();
  Uint8List levels = _noUint8s;
  Uint8List classes = _noUint8s;
  Uint8List levelsNext = _noUint8s;
  Uint8List classesNext = _noUint8s;
  Int32List paraStarts = _noInt32s;
  Uint8List paraLevels = _noUint8s;
  var paraCount = 0;
  var nonZero = 0;
  var levelsResolved = 0;
  Uint8List lineLevels = _noUint8s;
  static const int noChange = 1 << 30;
  int changedFrom = noChange;
  var changedTo = 0;
  var changedShift = 0;
  var spansMoved = false;
  Int32List visual = _noInt32s;
  Int32List visualTab = _noInt32s;
  Int32List itemTab = _noInt32s;
  Uint8List visualOdd = _noUint8s;
  Int32List items = _noInt32s;
  Uint8List itemLevels = _noUint8s;
  Int32List itemOrder = _noInt32s;
  late var marks = _Marks();
  late var marksNext = _Marks();
  late final spannedNow = _Pairs();
  late final spannedWas = _Pairs();
  late final found = _Pairs();
  late final openKeys = Int32List(_maxBrackets);
  late final openAt = Int32List(_maxBrackets);
  void resetChanged() {
    changedFrom = noChange;
    changedTo = 0;
    changedShift = 0;
    spansMoved = false;
  }

  var selStart = 0;
  var selEnd = 0;
  var selPen = const Pen();
  int selPriority = TextPainter.selectionPriority;
}
