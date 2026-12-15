part of 'render.dart';

// ----------------------------------------------------- selectable surface --

/// How much one click or drag step selects of a [SelectableSurface].
enum SelectionGranularity {
  /// The cluster under the pointer.
  grapheme,

  /// The word under the pointer, as the area's word rule says it.
  word,

  /// The line under the pointer, between the line breaks of its text.
  line,
}

/// A place in a [SelectableSurface], ordered by where it is in the surface:
/// the object it belongs to says what it is made of ([TextAnchor] for a
/// surface of one text). Anchors of different surfaces are never compared.
/// Two anchors are equal ([==]) only where they are the same place: two
/// that order alike, at one index of a document whose item there was
/// replaced, are not, and a [SurfaceSelection] between them is another.
abstract interface class SelectionAnchor
    implements Comparable<SelectionAnchor> {}

/// The place of an offset into a surface's text, in UTF-16 code units.
final class TextAnchor implements SelectionAnchor {
  /// The place before the code unit [offset].
  const TextAnchor(this.offset);

  /// The offset into the text.
  final int offset;

  @override
  int compareTo(SelectionAnchor other) => offset.compareTo(
    other is TextAnchor ? other.offset : throw ArgumentError.value(other),
  );

  @override
  bool operator ==(Object other) =>
      other is TextAnchor && other.offset == offset;

  @override
  int get hashCode => offset.hashCode;

  @override
  String toString() => 'TextAnchor($offset)';
}

/// What is selected of one [SelectableSurface]: from [start] to [end] (both
/// of the surface's own anchors, [start] not after [end]), and the pane it
/// is held to.
final class SurfaceSelection {
  /// The selection from [start] to [end] in the pane [paneId], if any.
  const SurfaceSelection(this.start, this.end, {this.paneId});

  /// Where it starts.
  final SelectionAnchor start;

  /// Where it ends.
  final SelectionAnchor end;

  /// The pane of the surface (a column, a side) it is held to; null when
  /// the surface has no panes.
  final int? paneId;

  @override
  bool operator ==(Object other) =>
      other is SurfaceSelection &&
      other.paneId == paneId &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(paneId, start, end);

  @override
  String toString() => 'SurfaceSelection($start, $end, paneId: $paneId)';
}

/// Where a surface answers a hit, written in place by
/// [SelectableSurface.hitTestSelection], and the range of a word or a line
/// a rule finds: ints in fields of one object the caller owns and keeps,
/// where an anchor object is made only for what is kept
/// ([SelectableSurface.anchorOf]).
///
/// What it holds orders as the anchors of the surface do: by [index], then
/// [pane], then the offset ([from] for the start of the range, [to] for its
/// end). Both ends of a hit are in the one item, pane and [key].
final class SurfaceHitBuffer {
  /// A buffer holding the empty range at 0 of the first item.
  SurfaceHitBuffer();

  /// What names the item the range is in, where the surface knows items by
  /// something other than their [index]; null for none.
  Object? key;

  /// Which item of the surface the range is in (0 for a surface of one
  /// text); the first thing places are ordered by.
  var index = 0;

  /// Which pane of the item the range is in, the second thing places are
  /// ordered by.
  var pane = 0;

  /// The pane a drag that goes on from this hit is held to, null for none:
  /// what the area gives back as `paneLock`.
  int? paneId;

  /// Where the range starts, an offset into the text of its item (of the
  /// surface for one text).
  var from = 0;

  /// Where the range ends, not before [from].
  var to = 0;

  /// Sets the range [from] to [to] of the item [index], with [pane] and
  /// the lock [paneId].
  void set(
    int from,
    int to, {
    int index = 0,
    int pane = 0,
    int? paneId,
    Object? key,
  }) {
    this.from = from;
    this.to = to;
    this.index = index;
    this.pane = pane;
    this.paneId = paneId;
    this.key = key;
  }

  /// Copies [other] into this one.
  void copyFrom(SurfaceHitBuffer other) {
    key = other.key;
    index = other.index;
    pane = other.pane;
    paneId = other.paneId;
    from = other.from;
    to = other.to;
  }

  /// How the place at [offset] of this one orders against the place at
  /// [otherOffset] of [other], by item, pane, then offset.
  int compareAt(int offset, SurfaceHitBuffer other, int otherOffset) {
    if (index != other.index) {
      return index < other.index ? -1 : 1;
    }
    if (pane != other.pane) {
      return pane < other.pane ? -1 : 1;
    }
    return offset < otherOffset ? -1 : (offset > otherOffset ? 1 : 0);
  }
}

/// Finds the word of [text] the cluster [range]`.from` to [range]`.to` is
/// in, and sets [range] to it: the rule a selection area gives a surface to
/// select by words.
typedef WordRange = void Function(String text, SurfaceHitBuffer range);

/// A render object that a selection area selects in, across with the others
/// in the order of the tree: a paragraph, a painted view of a document.
///
/// The area asks it where a cell is ([hitTestSelection]), tells it what is
/// selected of it ([applySelection]: only its paint changes, nothing is
/// built again) and has it write the selected text out ([writeSelectedText],
/// into the area's sink, never as one string of the whole document). What
/// it holds that is not text it selects (line numbers, a gutter) is left
/// out of both.
///
/// Its children, if it has any, are walked by the area as any other render
/// objects; surfaces it holds that are not its children are named by
/// [visitNestedSelectables].
mixin SelectableSurface on RenderObject {
  /// The pane this surface is, among several side by side that a drag is
  /// held to one of (a column of a diff); null for one without.
  int? get paneId => null;

  /// Whether it has anything to select now, answered without building its
  /// text: a surface with nothing takes no part.
  bool get hasSelectableContent;

  /// The first place of what it holds, null while it holds nothing.
  SelectionAnchor? get firstSelectionAnchor;

  /// The last place of what it holds, null while it holds nothing.
  SelectionAnchor? get lastSelectionAnchor;

  /// What the cell [x], [y] (in its own coordinates, possibly outside it)
  /// stands for, by [granularity]: the cluster drawn there, at either cell
  /// of a wide one; left of a row's text the empty range where the row
  /// starts, right of it the one where the next row starts; above the first
  /// row the first place, below the last the last. [words] is the rule of a
  /// word, where [granularity] is [SelectionGranularity.word]; none selects
  /// the cluster. [paneLock] holds the answer to that pane: a cell of
  /// another pane answers the nearest of the locked one.
  ///
  /// The answer is written to [into] (its [SurfaceHitBuffer.from] and
  /// [SurfaceHitBuffer.to] the range, with the item, pane and lock), and
  /// whether there is one returned: no object is made for it. A place that
  /// is kept is made of it by [anchorOf].
  bool hitTestSelection(
    int x,
    int y,
    SurfaceHitBuffer into, {
    SelectionGranularity granularity = SelectionGranularity.grapheme,
    int? paneLock,
    WordRange? words,
  });

  /// The place [offset] of the item, pane and key [hit] holds: the anchor
  /// of a hit that is kept (a press, a selection). The place of a surface
  /// of one text by default.
  SelectionAnchor anchorOf(SurfaceHitBuffer hit, int offset) =>
      TextAnchor(offset);

  /// Tells it what is selected of it ([selection], null for nothing) and
  /// the [pen] to draw that in, over the pen of the text: it marks itself
  /// for paint, and builds and lays out nothing again.
  void applySelection(SurfaceSelection? selection, Pen pen);

  /// Writes the text of [selection] to [out], the lines it holds ended by
  /// line breaks between them; with [trimTrailingBlanks], without the blanks
  /// that end a line, those before a line break and at the end those only
  /// blanks follow to the end of its line. [maxBytes] stops it at that many
  /// bytes of UTF-8, at a character.
  void writeSelectedText(
    SurfaceSelection selection,
    StringSink out, {
    required bool trimTrailingBlanks,
    int? maxBytes,
  });

  /// Scrolls itself by [rows] (down for more than 0) and [columns] (right
  /// for more than 0), for a drag past its edge that selects in it; whether
  /// it moved. False by default: it does not scroll itself.
  bool scrollSelectionBy(int rows, int columns) => false;

  /// Told when a drag that selects in it starts ([active]) and when it ends.
  void onSelectionDragChanged(bool active) {}

  /// The place that is [offset] code units into the text
  /// [writeSelectedText] writes of the whole surface, as far as it goes: an
  /// offset before the text is the first place, past it the last. What a
  /// `SelectionAreaController` selects by offset asks. A surface of one text
  /// ([TextAnchor]s) needs not say; one whose places are others says how
  /// its text maps to them.
  SelectionAnchor anchorAtOffset(int offset) {
    final last = lastSelectionAnchor;
    if (last is TextAnchor) {
      return TextAnchor(
        offset < 0 ? 0 : (offset > last.offset ? last.offset : offset),
      );
    }
    return offset <= 0 ? firstSelectionAnchor! : last!;
  }

  /// The offset [anchor] of this surface is into the text
  /// [writeSelectedText] writes of the whole surface: the reverse of
  /// [anchorAtOffset].
  int offsetOfAnchor(SelectionAnchor anchor) =>
      anchor is TextAnchor ? anchor.offset : 0;

  /// Calls [visit] with each surface it holds that is not a child of it,
  /// with its offset from this one, in order.
  void visitNestedSelectables(
    void Function(SelectableSurface surface, int dx, int dy) visit,
  ) {}
}

/// Whether the code unit of [text] at [i] is a blank that breaks no line.
bool selectionBlankAt(String text, int i) {
  final c = text.codeUnitAt(i);
  return c == 0x20 ||
      c == 0x09 ||
      c == 0xA0 ||
      c == 0x3000 ||
      (c >= 0x2000 && c <= 0x200A);
}

/// Whether [c] breaks a line (LF, CR, VT, FF, NEL, LS, PS).
bool selectionBreaksLine(int c) =>
    (c >= 0x0A && c <= 0x0D) || c == 0x85 || c == 0x2028 || c == 0x2029;

/// Sets [into] to the line of [text] [offset] is in, between the line breaks
/// around it.
void selectionLineAt(String text, int offset, SurfaceHitBuffer into) {
  var s = offset;
  while (s > 0 && !selectionBreaksLine(text.codeUnitAt(s - 1))) {
    s--;
  }
  var e = offset;
  while (e < text.length && !selectionBreaksLine(text.codeUnitAt(e))) {
    e++;
  }
  into
    ..from = s
    ..to = e;
}

/// Writes [text] from [start] to [end] (as much of it as there is) to
/// [out], as a surface of text writes its selection: with [trim], the
/// blanks that end a line left out, those before a line break and at the
/// end those only blanks follow to the end of the line; [maxBytes] stops
/// at that many bytes of UTF-8, at a character.
void writeSelectedTextRange(
  String text,
  int start,
  int end,
  StringSink out, {
  required bool trim,
  int? maxBytes,
}) {
  final s = start < text.length ? start : text.length;
  var e = end < text.length ? end : text.length;
  if (maxBytes != null) {
    var bytes = 0;
    var i = s;
    while (i < e) {
      final c = text.codeUnitAt(i);
      final pair =
          c >= 0xD800 &&
          c < 0xDC00 &&
          i + 1 < e &&
          text.codeUnitAt(i + 1) >= 0xDC00 &&
          text.codeUnitAt(i + 1) < 0xE000;
      final n = c < 0x80
          ? 1
          : c < 0x800
          ? 2
          : pair
          ? 4
          : 3;
      if (bytes + n > maxBytes) {
        break;
      }
      bytes += n;
      i += pair ? 2 : 1;
    }
    e = i;
  }
  if (!trim) {
    out.write(text.substring(s, e));
    return;
  }
  var from = s;
  for (var i = s; i <= e; i++) {
    final atBreak = i < e && selectionBreaksLine(text.codeUnitAt(i));
    if (i < e && !atBreak) {
      continue;
    }
    var to = i;
    if (atBreak || _blanksToLineEnd(text, e)) {
      while (to > from && selectionBlankAt(text, to - 1)) {
        to--;
      }
    }
    out.write(text.substring(from, to));
    if (atBreak) {
      out.writeCharCode(text.codeUnitAt(i));
      from = i + 1;
    }
  }
}

/// Whether only blanks follow [at] in [text] up to the end of its line.
bool _blanksToLineEnd(String text, int at) {
  for (var i = at; i < text.length; i++) {
    if (selectionBreaksLine(text.codeUnitAt(i))) {
      return true;
    }
    if (!selectionBlankAt(text, i)) {
      return false;
    }
  }
  return true;
}

/// [base] merged under [over], as a selection's pen is over the pen of the
/// text: the colors and the link [over] sets win, the attributes of both
/// are drawn, an underline of [over] in place of one of [base].
Pen penOver(Pen base, Pen over) {
  final fg = over.fg != null;
  final bg = over.bg != null;
  final underline = (over.attrs & Attr.underlineMask) != 0;
  return Pen(
    fg: fg ? over.fg : base.fg,
    bg: bg ? over.bg : base.bg,
    fgAlpha: fg ? over.fgAlpha : base.fgAlpha,
    bgAlpha: bg ? over.bgAlpha : base.bgAlpha,
    attrs:
        (underline ? base.attrs & ~Attr.underlineMask : base.attrs) |
        over.attrs,
    underlineColor: over.underlineColor == Color.defaultColor
        ? base.underlineColor
        : over.underlineColor,
    link: over.link ?? base.link,
  );
}

/// A sink that counts the bytes of UTF-8 written to [out], for a copy cut
/// at a number of bytes.
final class CountingSink implements StringSink {
  /// Counts what is written on to [out].
  CountingSink(this.out);

  /// Where it goes.
  final StringSink out;

  /// The bytes of UTF-8 written so far.
  var bytes = 0;

  /// Whether the last code unit written was a high surrogate, which with a
  /// low one next, in this write or the next, makes one character of 4.
  var _high = false;

  @override
  void write(Object? object) {
    final s = '$object';
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c < 0x80) {
        bytes += 1;
      } else if (c < 0x800) {
        bytes += 2;
      } else if (_high && c >= 0xDC00 && c < 0xE000) {
        // the pair's 4: 3 counted with its high surrogate
        bytes += 1;
      } else {
        // a lone surrogate as U+FFFD, 3 like any other
        bytes += 3;
      }
      _high = c >= 0xD800 && c < 0xDC00;
    }
    out.write(s);
  }

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {
    var first = true;
    for (final o in objects) {
      if (!first) {
        write(separator);
      }
      first = false;
      write(o);
    }
  }

  @override
  void writeCharCode(int charCode) => write(String.fromCharCode(charCode));

  @override
  void writeln([Object? object = '']) => write('$object\n');
}
