part of 'emulator.dart';

/// Draws an emulator's rows with a canvas: the cells' styles made in the
/// canvas's style table, drawn as they are ([Canvas.runStyled]) and not
/// with a pen each, which the table would keep for good, and the glyph
/// ids in its glyph table; both kept between frames, the styles until
/// either table is swept ([StyleTable.sweeps]).
final class _Painter {
  StyleTable? _styles;
  // the sweeps of the canvas's table and of the emulator's when _ids
  // were made
  var _sweeps = -1;
  var _ownSweeps = -1;
  GlyphTable? _glyphs;
  var _reverse = false;
  // what the default colors are painted in
  Color _fg = Color.defaultColor;
  Color _bg = Color.defaultColor;
  // the canvas's style of each of the emulator's, -1 for none made yet
  var _ids = Int32List(0);
  // the canvas's glyph id of each interned one of the emulator's, by
  // index, -1 for none made yet; the sweeps of both tables then
  var _glyphIds = Int32List(0);
  var _glyphSweeps = -1;
  var _ownGlyphSweeps = -1;
  var _buf = Uint32List(256);

  void paint(
    TerminalEmulator t,
    Canvas canvas,
    int x,
    int y,
    int scrollOffset,
    Color fg,
    Color bg,
  ) {
    _prepare(t, canvas, fg, bg);
    final back = t.alternateScreen
        ? 0
        : scrollOffset.clamp(0, t._scrollback.length);
    final sb = t._scrollback;
    for (var row = 0; row < t._height; row++) {
      final line = row < back
          ? sb[sb.length - back + row]
          : t._screen.lines[row - back];
      _line(t, canvas, line, x, y + row);
    }
  }

  void paintLine(
    TerminalEmulator t,
    Canvas canvas,
    TerminalLine line,
    int x,
    int y,
    Color fg,
    Color bg,
  ) {
    _prepare(t, canvas, fg, bg);
    _line(t, canvas, line, x, y);
  }

  /// The pens and glyph ids kept are for [canvas]'s tables, the screen's
  /// reverse video and the default colors in [fg] and [bg].
  void _prepare(TerminalEmulator t, Canvas canvas, Color fg, Color bg) {
    final reverse = t.mode(TerminalMode.reverseVideo);
    if (!identical(canvas.styles, _styles) ||
        canvas.styles.sweeps != _sweeps ||
        t.styles.sweeps != _ownSweeps ||
        reverse != _reverse ||
        fg != _fg ||
        bg != _bg) {
      _styles = canvas.styles;
      _sweeps = canvas.styles.sweeps;
      _ownSweeps = t.styles.sweeps;
      _reverse = reverse;
      _fg = fg;
      _bg = bg;
      _ids = Int32List(0);
    }
    if (!identical(canvas.glyphs, _glyphs) ||
        canvas.glyphs.sweeps != _glyphSweeps ||
        t.glyphs.sweeps != _ownGlyphSweeps) {
      _glyphs = canvas.glyphs;
      _glyphSweeps = canvas.glyphs.sweeps;
      _ownGlyphSweeps = t.glyphs.sweeps;
      _glyphIds = Int32List(0);
    }
  }

  void _line(
    TerminalEmulator t,
    Canvas canvas,
    TerminalLine line,
    int x,
    int y,
  ) {
    final words = line.words;
    final n = line.width < t._width ? line.width : t._width;
    if (_buf.length < n) {
      _buf = Uint32List(n);
    }
    final buf = _buf;
    var col = 0;
    while (col < n) {
      final s = words.s(col);
      var end = col;
      var k = 0;
      while (end < n) {
        final word = words[end];
        if (words.s(end) != s) {
          break;
        }
        end++;
        final c = word & kGlyphHalf;
        if ((c & kCont) != 0) {
          continue;
        }
        buf[k++] = (c & kGlyphMask) < kFirstInterned ? c : _glyph(t, c);
      }
      canvas.runRangeStyled(
        x + col,
        y,
        buf,
        0,
        k,
        _style(t, StyleId(s)),
      );
      col = end;
    }
  }

  /// [word] with its interned glyph id in the canvas's table.
  int _glyph(TerminalEmulator t, int word) {
    final g = word & kGlyphMask;
    // the first interned id is past the last code point
    final i = g - kFirstInterned;
    if (i >= _glyphIds.length) {
      _glyphIds = _grown(_glyphIds, i);
    }
    var mapped = _glyphIds[i];
    if (mapped < 0) {
      final s = t.glyphs.stringOf(g);
      mapped = _glyphIds[i] = _glyphs!.intern(s, 0, s.length);
    }
    return (word & ~kGlyphMask) | mapped;
  }

  /// The canvas's style of style [style] of the emulator's table.
  StyleId _style(TerminalEmulator t, StyleId style) {
    final id = style.value;
    if (id >= _ids.length) {
      _ids = _grown(_ids, id);
    }
    final cached = _ids[id];
    if (cached >= 0) {
      return StyleId(cached);
    }
    final st = t.styles;
    final fg = st.fgOf(style);
    final bg = st.bgOf(style);
    final made = _styles!.style(
      fg: fg.isDefault ? _fg : fg,
      bg: bg.isDefault ? _bg : bg,
      attrs: st.attrsOf(style) ^ (_reverse ? Attr.reverse : 0),
      underlineColor: st.underlineColorOf(style),
      link: st.linkOf(style),
    );
    _ids[id] = made.value;
    return made;
  }
}

/// [old] in a list with room for index [need], doubled until it fits; the
/// new entries -1 (none made yet). A loop of stores, as fillRange boxes
/// its value per element under dart2wasm.
Int32List _grown(Int32List old, int need) {
  var size = old.isEmpty ? 64 : old.length * 2;
  while (size <= need) {
    size *= 2;
  }
  final list = Int32List(size)..setRange(0, old.length, old);
  for (var i = old.length; i < size; i++) {
    list[i] = -1;
  }
  return list;
}
