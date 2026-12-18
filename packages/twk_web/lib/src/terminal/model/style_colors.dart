/// A cell's style as the colors and attributes it is drawn with.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show Attr, Color, StyleId;
import 'package:twk_term/emulator.dart';

/// The colors and attributes of the styles of an emulator's cells, resolved
/// to what a renderer draws, each computed once per style id.
///
/// A color is `0xRRGGBB`: the default colors are the emulator's
/// ([TerminalEmulator.foregroundColor], [TerminalEmulator.backgroundColor],
/// which a program's OSC 10 and 11 change), a palette entry the emulator's
/// ([TerminalEmulator.palette], OSC 4), a 24-bit color as it is. Reverse
/// video, an SGR 7 style's or the screen's (DECSCNM), swaps the text and
/// background colors here and is not in [attrs].
///
/// A style id names another style after a sweep and another color after the
/// palette changes; `ScreenView` clears this when that happens, and a user
/// of ids of its own (a glyph atlas) drops them at the same moment
/// (`ScreenView.generation`).
final class StyleColors {
  /// Resolves the styles of the emulator's cells.
  StyleColors(this._emulator);

  final TerminalEmulator _emulator;

  // -1: not resolved yet; a color fits 24 bits, attributes 11
  var _fg = Int32List(0);
  var _bg = Int32List(0);
  var _underline = Int32List(0);
  var _attrs = Int32List(0);

  /// Whether DECSCNM swaps every cell's colors; set by `ScreenView`.
  var reverseScreen = false;

  /// Forgets every style resolved, keeping the tables (a theme or palette
  /// change is a few frames' work, not a regrowth of them).
  void clear() {
    // only _fg says whether an id is resolved; a loop, as a typed list's
    // fillRange boxes each element under dart2wasm
    final fg = _fg;
    for (var i = 0; i < fg.length; i++) {
      fg[i] = -1;
    }
  }

  /// The text color of style [id], reverse applied.
  int fg(int id) {
    _need(id);
    return _fg[id];
  }

  /// The background color of style [id], reverse applied.
  int bg(int id) {
    _need(id);
    return _bg[id];
  }

  /// The underline color of style [id] (its text color where it set none).
  int underline(int id) {
    _need(id);
    return _underline[id];
  }

  /// The [Attr] bits of style [id], without [Attr.reverse] (applied to the
  /// colors).
  int attrs(int id) {
    _need(id);
    return _attrs[id];
  }

  void _need(int id) {
    if (id >= _fg.length) {
      _grow(id);
    }
    if (_fg[id] < 0) {
      _resolve(id);
    }
  }

  void _grow(int id) {
    var n = _fg.length < 64 ? 64 : _fg.length;
    while (n <= id) {
      n *= 2;
    }
    Int32List grown(Int32List old) => Int32List(n)
      ..fillRange(0, n, -1)
      ..setRange(0, old.length, old);

    _fg = grown(_fg);
    _bg = grown(_bg);
    _underline = grown(_underline);
    _attrs = grown(_attrs);
  }

  void _resolve(int id) {
    final em = _emulator;
    final styles = em.styles;
    final style = StyleId(id);
    var fg = _rgb(styles.fgOf(style), em.foregroundColor);
    var bg = _rgb(styles.bgOf(style), em.backgroundColor);
    final ul = styles.underlineColorOf(style);
    var attrs = styles.attrsOf(style);
    final underline = ul.isDefault ? -2 : _rgb(ul, 0);
    if (((attrs & Attr.reverse) != 0) != reverseScreen) {
      final t = fg;
      fg = bg;
      bg = t;
    }
    attrs &= ~Attr.reverse;
    _fg[id] = fg;
    _bg[id] = bg;
    _underline[id] = underline == -2 ? fg : underline;
    _attrs[id] = attrs;
  }

  int _rgb(Color c, int defaultRgb) {
    if (c.isDefault) {
      return defaultRgb & 0xFFFFFF;
    }
    if (c.isIndexed) {
      return _emulator.palette[c.index] & 0xFFFFFF;
    }
    return c.value & 0xFFFFFF;
  }
}
