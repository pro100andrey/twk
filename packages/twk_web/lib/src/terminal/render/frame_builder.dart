/// The instance data of a frame: for each cell the atlas slot of its glyph
/// and of its decoration, its two colors and its blink bit, as the words a
/// renderer uploads and a shader reads.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart'
    show Attr, kCont, kGlyphHalf, kGlyphMask, kWide;

import '../model/metrics.dart';
import '../model/screen_view.dart';
import 'atlas_layout.dart';
import 'emoji.dart';
import 'shapes.dart';

/// What the atlas's picture is made by: the adapter draws a slot's glyph
/// into it, over whatever the slot held.
abstract interface class GlyphPainter {
  /// Draws [text] white on transparent (a mask the shader tints) or, where
  /// [color], as the font draws it (an emoji), into the [width] by [height]
  /// pixels at ([x], [y]) of the atlas, clearing them first. The font's
  /// [bold] and [italic] variants are asked for as given.
  void text(
    int x,
    int y,
    int width,
    int height,
    String text, {
    required bool bold,
    required bool italic,
    required bool color,
  });

  /// Draws [shape] white on transparent into the pixels at ([x], [y]) of the
  /// atlas, clearing them first.
  void shape(int x, int y, int width, int height, GlyphShape shape);
}

/// Words per cell in the instance data.
const kInstanceWords = 5;

/// A slot field that names no slot: nothing is drawn.
const kNoSlot = 0xFFFFFF;

/// The word 0 bit that says the slot holds a color glyph (its own colors,
/// not a mask).
const int kColorBit = 1 << 24;

/// The word 0 bit of a cell that blinks.
const int kBlinkBit = 1 << 25;

/// Turns the rows of a [ScreenView] into instance data and keeps the atlas'
/// layout they refer to.
///
/// Per cell, five words: `glyph slot | kColorBit | kBlinkBit`, the text
/// color, the background, the decoration's slot, the decoration's color
/// (all colors `0xRRGGBB`). The slot of a wide glyph's leading cell is its
/// first and its continuation cell's the second, so a quad is always one cell.
/// Dim text is blended into the background here, hidden text has no glyph,
/// reverse video is already in the view's colors.
///
/// A glyph is drawn into the atlas the first time a row holds it; when the
/// atlas is full [overflowed] is set and the cells that did not fit have no
/// glyph: the renderer calls [resetAtlas] and builds every row again.
final class FrameBuilder {
  /// A builder that draws new glyphs with a painter.
  FrameBuilder(this._painter);

  final GlyphPainter _painter;

  AtlasLayout? _layout;
  var _cellWidth = 1;
  var _cellHeight = 1;
  var _thin = 1;
  var _glyphSweeps = -1;
  var _color = Uint8List(0);
  // slot of an ASCII glyph by (code point, bold, italic), -2 unknown
  final _ascii = Int32List(128 * 4)..fillRange(0, 128 * 4, -2);
  var _overflowed = false;

  /// The atlas's slots; null until [configure].
  AtlasLayout? get layout => _layout;

  /// Whether a glyph did not fit the atlas since [resetAtlas] or
  /// [clearOverflow].
  bool get overflowed => _overflowed;

  /// Forgets that a glyph did not fit.
  void clearOverflow() => _overflowed = false;

  /// Sets the cell size and the atlas's size in pixels (whole slots of
  /// it are used); the atlas is empty afterwards.
  void configure(Metrics metrics, int atlasWidth, int atlasHeight) {
    _cellWidth = metrics.cellWidth;
    _cellHeight = metrics.cellHeight;
    _thin = metrics.dpr.round() < 1 ? 1 : metrics.dpr.round();
    final columns = atlasWidth ~/ _cellWidth;
    final rows = atlasHeight ~/ _cellHeight;
    final layout = AtlasLayout(columns, rows);
    _layout = layout;
    _color = Uint8List(layout.capacity);
    _ascii.fillRange(0, _ascii.length, -2);
    _overflowed = false;
  }

  /// Empties the atlas: every slot is given out again and drawn over.
  void resetAtlas() {
    _layout!.clear();
    _color.fillRange(0, _color.length, 0);
    _ascii.fillRange(0, _ascii.length, -2);
    _overflowed = false;
  }

  /// Writes the instance words of row [y] of [view] into [out] from
  /// [offset] on: [kInstanceWords] a column. True where a cell of the row
  /// blinks.
  bool buildRow(ScreenView view, int y, Uint32List out, int offset) {
    final layout = _layout!;
    final em = view.emulator;
    if (em.glyphs.sweeps != _glyphSweeps) {
      // a cluster's id names another cluster after a sweep
      _glyphSweeps = em.glyphs.sweeps;
      resetAtlas();
    }
    final colors = view.colors;
    final words = view.row(y);
    var wideSlot = -1;
    var blinks = false;
    var o = offset;
    for (var x = 0; x < words.length; x++, o += kInstanceWords) {
      final word = words[x];
      final g = word & kGlyphHalf;
      final id = word >>> 32;
      var fg = colors.fg(id);
      final bg = colors.bg(id);
      var ul = colors.underline(id);
      final attrs = colors.attrs(id);
      if ((attrs & Attr.dim) != 0) {
        fg = blend(fg, bg);
        ul = blend(ul, bg);
      }
      var slot = kNoSlot;
      var flags = 0;
      if ((g & kCont) != 0) {
        if (wideSlot >= 0 && (attrs & Attr.hidden) == 0) {
          slot = wideSlot + 1;
          flags = _color[wideSlot] != 0 ? kColorBit : 0;
        }
        wideSlot = -1;
      } else {
        wideSlot = -1;
        final cp = g & kGlyphMask;
        if (cp != 0 && cp != 0x20 && (attrs & Attr.hidden) == 0) {
          final wide = (g & kWide) != 0;
          final s = _slotOf(view, layout, cp, attrs, wide ? 2 : 1);
          if (s >= 0) {
            slot = s;
            if (_color[s] != 0) {
              flags = kColorBit;
            }
            if (wide) {
              wideSlot = s;
            }
          }
        }
      }
      if ((attrs & Attr.blink) != 0) {
        flags |= kBlinkBit;
        blinks = true;
      }
      var deco = kNoSlot;
      final key = _decorationKey(attrs);
      if (key != 0) {
        final s = _decorationSlot(layout, key);
        if (s >= 0) {
          deco = s;
        }
      }
      out[o] = slot | flags;
      out[o + 1] = fg;
      out[o + 2] = bg;
      out[o + 3] = deco;
      out[o + 4] = ul;
    }
    return blinks;
  }

  static int _decorationKey(int attrs) {
    var key = (attrs & Attr.underlineMask) >> 3;
    if ((attrs & Attr.strike) != 0) {
      key |= GlyphShapes.strikeBit;
    }
    if ((attrs & Attr.overline) != 0) {
      key |= GlyphShapes.overlineBit;
    }
    return key;
  }

  int _decorationSlot(AtlasLayout layout, int key) {
    final k = (2 << 40) | key;
    var slot = layout.find(k);
    if (slot < 0) {
      slot = layout.add(k, 1);
      if (slot < 0) {
        _overflowed = true;
        return -1;
      }
      _color[slot] = 0;
      _painter.shape(
        layout.columnOf(slot) * _cellWidth,
        layout.rowOf(slot) * _cellHeight,
        _cellWidth,
        _cellHeight,
        GlyphShapes.decoration(key, _cellWidth, _cellHeight, _thin),
      );
    }
    return slot;
  }

  int _slotOf(
    ScreenView view,
    AtlasLayout layout,
    int cp,
    int attrs,
    int cells,
  ) {
    final style =
        ((attrs & Attr.bold) != 0 ? 1 : 0) |
        ((attrs & Attr.italic) != 0 ? 2 : 0);
    final ascii = cp < 128 && cells == 1;
    if (ascii) {
      final known = _ascii[cp * 4 + style];
      if (known != -2) {
        return known;
      }
    }
    final shaped = cells == 1 && GlyphShapes.covers(cp);
    final key = shaped ? (1 << 40) | cp : (cp << 8) | (cells << 2) | style;
    var slot = layout.find(key);
    if (slot < 0) {
      slot = layout.add(key, cells);
      if (slot < 0) {
        _overflowed = true;
        return -1;
      }
      final x = layout.columnOf(slot) * _cellWidth;
      final y = layout.rowOf(slot) * _cellHeight;
      if (shaped) {
        _color[slot] = 0;
        _painter.shape(
          x,
          y,
          _cellWidth,
          _cellHeight,
          GlyphShapes.of(cp, _cellWidth, _cellHeight, _thin)!,
        );
      } else {
        final text = view.emulator.glyphs.stringOf(cp);
        final color = isColorGlyph(text, wide: cells == 2);
        _color[slot] = color ? 1 : 0;
        if (cells == 2) {
          _color[slot + 1] = color ? 1 : 0;
        }
        _painter.text(
          x,
          y,
          _cellWidth * cells,
          _cellHeight,
          text,
          bold: (style & 1) != 0,
          italic: (style & 2) != 0,
          color: color,
        );
      }
    }
    if (ascii) {
      _ascii[cp * 4 + style] = slot;
    }
    return slot;
  }
}

/// [fg] half-way to [bg], per channel: what dim text is drawn in.
int blend(int fg, int bg) {
  final r = (((fg >> 16) & 0xFF) + ((bg >> 16) & 0xFF)) >> 1;
  final g = (((fg >> 8) & 0xFF) + ((bg >> 8) & 0xFF)) >> 1;
  final b = ((fg & 0xFF) + (bg & 0xFF)) >> 1;
  return (r << 16) | (g << 8) | b;
}
