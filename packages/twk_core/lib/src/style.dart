/// Colors ([Color]), text attributes ([Attr]), paint styles ([Pen]) and
/// [StyleTable], the interned cell styles with their SGR sequences and the
/// shortest SGR transitions between them, in a [ColorMode].
///
/// @docImport 'canvas.dart';
/// @docImport 'screen.dart';
/// @docImport 'surface.dart';
library;

import 'dart:typed_data';

import 'byte_sink.dart';
import 'fill.dart';
import 'int_stack.dart';

/// A terminal color: the terminal's default, an entry of its palette, or
/// 24-bit RGB, packed into a small int (always a Smi):
///
///  * `0`: the terminal's default ([defaultColor]);
///  * `0x1000000 | 0xRRGGBB`: 24-bit color (`Color.rgb`);
///  * `0x2000000 | index`: palette entry 0 to 255 (`Color.indexed`).
///
/// A color the terminal can't show is brought down to the nearest it can
/// when it is written ([StyleTable.colorMode]).
///
/// A color is an [Object], so it fills a type parameter bound by one, as
/// that of `TweenAnimationBuilder<Color>` in package:twk is; `Color.lerp`
/// gives the colors between two.
///
/// ```dart
/// const pen = Pen(fg: Color.rgb(255, 128, 0), bg: Color.blue);
/// ```
extension type const Color._(
  /// The color packed in an int: 0 for the default, a palette entry or a
  /// 24-bit color tagged in the bits above 24 ([isIndexed], [isRgb]).
  int value,
) implements Object {
  /// The 24-bit color of red [r], green [g] and blue [b], each 0 to 255.
  const Color.rgb(int r, int g, int b)
    : value = 0x1000000 | (r << 16) | (g << 8) | b;

  /// Entry [index] (0 to 255) of the terminal's palette: 0 to 15 the ANSI
  /// colors, as the terminal's theme shows them, 16 to 231 a 6 x 6 x 6
  /// color cube, 232 to 255 grays.
  const Color.indexed(int index) : value = 0x2000000 | index;

  /// Makes the color [t] of the way from [a], at 0, to [b], at 1.
  ///
  /// Between two RGB colors each channel is as far from [a]'s to [b]'s as
  /// [t] says, rounded, and kept from 0 to 255 where [t] is past the ends
  /// (a curve that overshoots). A palette entry or the default is what
  /// the terminal's theme makes it, which is not known here, so between
  /// colors of which either is not RGB it is [a] until halfway ([t] under
  /// 0.5) and [b] from there.
  ///
  /// ```dart
  /// // Color.rgb(128, 64, 0)
  /// final mid = Color.lerp(
  ///   const Color.rgb(255, 128, 0),
  ///   const Color.rgb(0, 0, 0),
  ///   0.5,
  /// );
  /// ```
  factory Color.lerp(Color a, Color b, double t) {
    if (!a.isRgb || !b.isRgb) {
      return t < 0.5 ? a : b;
    }
    int channel(int x, int y) => (x + (y - x) * t).round().clamp(0, 255);
    return Color.rgb(channel(a.r, b.r), channel(a.g, b.g), channel(a.b, b.b));
  }

  /// The terminal's default color: its text color as a foreground, its
  /// background as a background.
  static const defaultColor = Color._(0);

  /// ANSI black, palette entry 0. The ANSI colors (palette 0 to 15) are
  /// what the terminal's theme makes them.
  static const black = Color.indexed(0);

  /// ANSI red, palette entry 1.
  static const red = Color.indexed(1);

  /// ANSI green, palette entry 2.
  static const green = Color.indexed(2);

  /// ANSI yellow, palette entry 3.
  static const yellow = Color.indexed(3);

  /// ANSI blue, palette entry 4.
  static const blue = Color.indexed(4);

  /// ANSI magenta, palette entry 5.
  static const magenta = Color.indexed(5);

  /// ANSI cyan, palette entry 6.
  static const cyan = Color.indexed(6);

  /// ANSI white, palette entry 7: a light gray in most themes.
  static const white = Color.indexed(7);

  /// ANSI bright black, palette entry 8: a dark gray in most themes.
  static const brightBlack = Color.indexed(8);

  /// ANSI bright white, palette entry 15.
  static const brightWhite = Color.indexed(15);

  /// Whether this is the terminal's default color ([defaultColor]).
  bool get isDefault => value == 0;

  /// Whether this is a 24-bit color (`Color.rgb`).
  bool get isRgb => (value & 0x1000000) != 0;

  /// Whether this is a palette entry (`Color.indexed`).
  bool get isIndexed => (value & 0x2000000) != 0;

  /// The palette entry of a `Color.indexed` color, 0 to 255; meaningless
  /// for another.
  int get index => value & 0xFF;

  /// The red of a `Color.rgb` color, 0 to 255; meaningless for another.
  int get r => (value >> 16) & 0xFF;

  /// The green of a `Color.rgb` color, 0 to 255; meaningless for another.
  int get g => (value >> 8) & 0xFF;

  /// The blue of a `Color.rgb` color, 0 to 255; meaningless for another.
  int get b => value & 0xFF;
}

/// The bits of text attributes, combined with `|` into a [Pen.attrs].
///
/// The underline styles are values of bits 3 to 5 ([underlineMask]), of
/// which a pen has one: `Attr.bold | Attr.curlyUnderline`, not two
/// underlines. A terminal that doesn't know an underline style draws a
/// plain one, or none.
///
/// ```dart
/// const pen = Pen(attrs: Attr.bold | Attr.italic);
/// ```
abstract final class Attr {
  /// Bold text (SGR 1); some terminals also brighten its color.
  static const int bold = 1 << 0;

  /// Faint text (SGR 2).
  static const int dim = 1 << 1;

  /// Italic text (SGR 3).
  static const int italic = 1 << 2;

  /// A single underline (SGR 4), the first of the underline styles, which
  /// are values of bits 3 to 5 ([underlineMask]; 0 for none).
  static const int underline = 1 << 3;

  /// A double underline (SGR 4:2).
  static const int doubleUnderline = 2 << 3;

  /// A curly underline (SGR 4:3), as spell checkers draw.
  static const int curlyUnderline = 3 << 3;

  /// A dotted underline (SGR 4:4).
  static const int dottedUnderline = 4 << 3;

  /// A dashed underline (SGR 4:5).
  static const int dashedUnderline = 5 << 3;

  /// The bits of the underline style: `attrs & Attr.underlineMask` is one
  /// of [underline] to [dashedUnderline], or 0.
  static const int underlineMask = 7 << 3;

  /// Blinking text (SGR 5).
  static const int blink = 1 << 6;

  /// The text and background colors swapped (SGR 7).
  static const int reverse = 1 << 7;

  /// Text not shown, its cells' background still is (SGR 8).
  static const int hidden = 1 << 8;

  /// A line through the text (SGR 9).
  static const int strike = 1 << 9;

  /// A line over the text (SGR 53).
  static const int overline = 1 << 10;

  /// Attributes that make a blank cell look different from an erased one.
  static const int visibleOnBlank = underlineMask | reverse | strike | overline;
}

/// A paint style. `null` colors inherit from the cell being painted over
/// (like Flutter text over a background); colors with alpha < 255 are
/// blended: the background over the existing one, the text over the
/// background the cell ends up with. A background with alpha 0 leaves the
/// cell's background as it was.
///
/// A canvas paints with a pen's id in a [StyleTable] ([StyleTable.pen]),
/// which turns it and the cell's style into the cell's new style. An
/// opaque pen (both colors set, alpha 255) makes the same style over any
/// cell; attributes, the underline color and the link are the pen's
/// whatever the cell had.
///
/// Green text over the background already there, and a half-transparent
/// highlight over it:
///
/// ```dart
/// final styles = StyleTable();
/// final text = styles.pen(const Pen(fg: Color.green, attrs: Attr.bold));
/// final highlight = styles.pen(
///   const Pen(bg: Color.rgb(255, 255, 0), bgAlpha: 64),
/// );
/// ```
final class Pen {
  /// A pen that paints [fg] text over [bg], both inherited when left out,
  /// with [attrs] (bits of [Attr]) and an underline of [underlineColor]
  /// (the text's color by default), and links the cells to [link].
  const Pen({
    this.fg,
    this.bg,
    this.fgAlpha = 255,
    this.bgAlpha = 255,
    this.attrs = 0,
    this.underlineColor = Color.defaultColor,
    this.link,
  });

  /// The text color; null keeps the cell's.
  final Color? fg;

  /// The background color; null keeps the cell's.
  final Color? bg;

  /// How opaque [fg] is, 0 to 255: under 255 it is blended over the
  /// background the cell ends up with. Default-colored text with alpha
  /// stays default while the terminal's text color is unknown
  /// ([StyleTable.defaultForegroundRgb]).
  final int fgAlpha;

  /// How opaque [bg] is, 0 to 255: under 255 it is blended over the cell's
  /// background; 0 leaves that as it was.
  final int bgAlpha;

  /// The text attributes, bits of [Attr]; they replace the cell's.
  final int attrs;

  /// The color of the underline ([Attr.underlineMask]); the default color
  /// draws it in the text's color.
  final Color underlineColor;

  /// Hyperlink target (OSC 8), e.g. `https://…` or `file:///…`; replaces
  /// the link of the cells painted over (like attributes, not inherited).
  final String? link;

  @override
  bool operator ==(Object other) =>
      other is Pen &&
      other.fg == fg &&
      other.bg == bg &&
      other.fgAlpha == fgAlpha &&
      other.bgAlpha == bgAlpha &&
      other.attrs == attrs &&
      other.underlineColor == underlineColor &&
      other.link == link;

  @override
  int get hashCode =>
      Object.hash(fg, bg, fgAlpha, bgAlpha, attrs, underlineColor, link);
}

/// The colors a terminal shows, which a [StyleTable] brings its colors
/// down to as it writes them.
enum ColorMode {
  /// 24-bit RGB: every color as it is.
  trueColor,

  /// The 256 palette entries: an RGB color is written as the nearest of
  /// the color cube and the grays.
  ansi256,

  /// The 16 ANSI colors: an RGB color or a palette entry above 15 is
  /// written as the nearest of them, measured by xterm's palette.
  ansi16,

  /// No colors: only attributes are written.
  none,
}

/// xterm's default palette: what a palette color is blended as where the
/// terminal didn't tell its own ([StyleTable.paletteRgb]), and what color
/// downgrading measures by.
final Int32List _palette = () {
  const base = <int>[
    0x000000, 0xcd0000, 0x00cd00, 0xcdcd00, 0x0000ee, 0xcd00cd, 0x00cdcd,
    0xe5e5e5, 0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00, 0x5c5cff, 0xff00ff,
    0x00ffff, 0xffffff, //
  ];
  final p = Int32List(256)..setRange(0, 16, base);
  const levels = <int>[0, 95, 135, 175, 215, 255];
  for (var i = 0; i < 216; i++) {
    p[16 + i] =
        (levels[i ~/ 36] << 16) | (levels[(i ~/ 6) % 6] << 8) | levels[i % 6];
  }
  for (var i = 0; i < 24; i++) {
    final v = 8 + 10 * i;
    p[232 + i] = (v << 16) | (v << 8) | v;
  }
  return p;
}();

/// The id of a cell's style in a [StyleTable]: its colors, attributes and
/// link, each set of them interned once ([StyleTable.style]).
///
/// It is not a pen id ([StyleTable.pen]), which a [Canvas] paints with
/// and is a plain int: the two are apart types, so that
/// `styles.compose(pen, style)` or a cell's style given to `canvas.text`
/// as the pen does not compile. A [Surface] keeps its cells' ids raw, in
/// the high halves of [Surface.words], for speed; one read from it is
/// `StyleId(raw)` where a [StyleTable] is asked about it, and one stored is
/// its [value].
///
/// A style id is the table's own until [StyleTable.sweep] frees it; one
/// kept from before the sweep is made again when [StyleTable.sweeps]
/// has changed.
///
/// The type is erased: a style id is an int at run time, with no box.
///
/// ```dart
/// final styles = StyleTable();
/// final red = styles.style(bg: Color.red);
/// print(red == StyleId.base); // false
/// print(styles.bgOf(red) == Color.red); // true
/// ```
extension type const StyleId(
  /// The id as the int a [Surface] keeps for a cell: 0 for the default
  /// style ([base]).
  int value,
) implements Object {
  /// The style of all defaults, which every [StyleTable] has as its first.
  static const base = StyleId(0);

  /// What [StyleTable.opaqueStyleOf] answers for a pen whose style depends
  /// on the cell underneath: no style.
  static const none = StyleId(-1);
}

/// Interned cell styles (style id [StyleId.base] = all defaults) and
/// registered pens.
///
/// A cell holds a style id: its colors, attributes and link, each set of
/// them interned once ([style]). A canvas paints with pen ids ([pen]),
/// which [compose] turns, with the style of the cell painted over, into
/// the cell's new style, blending colors with alpha with the cell's and
/// the terminal's default colors ([defaultBackgroundRgb],
/// [defaultForegroundRgb], [paletteRgb]). The presenter writes a style's
/// SGR sequence ([sgrFromReset], [transition]) in [colorMode].
///
/// All lookups on the paint and encode paths are open-addressing probes into
/// typed arrays: no allocation once the working set of styles is known.
///
/// A pen is the table's for good. A style is until the table is swept
/// ([sweep]): the styles no cell has then are freed and their ids given
/// out again, so that a table of ever new colors (a video in a terminal
/// view) holds those on screen, not every one there ever was. What keeps
/// style ids from one frame to the next, beyond the cells the sweep is
/// told of, makes them again when [sweeps] has changed.
///
/// ```dart
/// final styles = StyleTable(colorMode: ColorMode.ansi256);
/// final warning = styles.pen(const Pen(fg: Color.yellow, attrs: Attr.bold));
/// final cell = styles.compose(StyleId.base, warning); // over a default cell
/// print(styles.attrsOf(cell) & Attr.bold != 0); // true
/// ```
///
/// See also:
///
///  * [Screen.styles], the table of a screen, whose canvas paints with
///    its pens.
final class StyleTable {
  /// A table with only style 0, all defaults, and no pens.
  ///
  /// [colorMode] is the colors the terminal shows, true color by default;
  /// [styledUnderlines] whether it shows the underline styles, as it does
  /// by default; [defaultBackgroundRgb] the RGB of its default background,
  /// unknown (null) until the terminal tells it.
  StyleTable({
    this._colorMode = ColorMode.trueColor,
    this._styledUnderlines = true,
    this._defaultBg,
  }) {
    _intern(0, 0, 0, 0, 0); // id 0
  }

  // resolved styles
  var _fg = Int32List(64);
  var _bg = Int32List(64);
  var _ul = Int32List(64);
  var _attrs = Int32List(64);
  var _link = Int32List(64);
  // the hyperlink targets by link id: '' for 0 and for an id [sweep] freed
  final _uris = <String>[''];
  final _uriIds = <String, int>{};
  // the link ids sweep freed, given out again before new ones
  final _freeLinks = <int>[];
  var _count = 0;
  var _styleSlots = Int32List(128)..fillRange(0, 128, -1);

  /// How many style ids there are: they are 0 to one less, those [sweep]
  /// freed among them until given out again.
  int get length => _count;

  /// How many styles are in use: [length] less those [sweep] freed.
  int get live => _count - _free.length;

  /// How many times [sweep] ran: an id kept from before it may be another
  /// style's now.
  int get sweeps => _sweeps;
  var _sweeps = 0;

  // the ids sweep freed, given out again before new ones
  final _free = IntStack();

  // with asserts: which ids are free now, so that one kept past the sweep
  // that freed it fails where it is read, not as another style's colors
  Uint8List? _freeMarks;

  /// [style]'s id, asserted not to be one a sweep freed and no style has again.
  @pragma('vm:prefer-inline')
  int _kept(StyleId style) {
    final id = style.value;
    assert(
      _freeMarks == null || id >= _freeMarks!.length || _freeMarks![id] == 0,
      'style $id was freed by a sweep: a style id kept from one frame to '
      'the next is made again when StyleTable.sweeps changes',
    );
    return id;
  }

  /// Frees the styles [roots] marks none of (it is called with the mark),
  /// style 0 and the styles of pens ([opaqueStyleOf]) kept: their ids are
  /// given out again, before new ones. The caches by style id are cleared,
  /// to be filled again as styles are asked for.
  ///
  /// The roots are everything that keeps style ids: a screen's surface and
  /// what its presenter knows the terminal shows ([Screen.sweepIfDue]).
  void sweep(void Function(void Function(StyleId id) mark) roots) {
    final marks = Uint8List(_count)..[0] = 1;
    roots((id) => marks[id.value] = 1);
    _sweepMarked(marks);
  }

  /// [sweep] with the roots given as rows of style ids, each marked in one
  /// loop: no call per cell (under dart2wasm a closure's int argument is
  /// boxed).
  void sweepRows(void Function(void Function(Uint32List ids) row) roots) {
    final marks = Uint8List(_count)..[0] = 1;
    roots((ids) {
      for (var x = 0; x < ids.length; x++) {
        marks[ids[x]] = 1;
      }
    });
    _sweepMarked(marks);
  }

  /// [sweepRows] with the roots given as rows of 64-bit words, each a
  /// style id in its high half (a terminal line's cells, `twk_term`'s
  /// `cellWord`).
  void sweepWordRows(void Function(void Function(Uint64List words) row) roots) {
    final marks = Uint8List(_count)..[0] = 1;
    roots((words) {
      for (var x = 0; x < words.length; x++) {
        marks[words[x] >>> 32] = 1;
      }
    });
    _sweepMarked(marks);
  }

  void _sweepMarked(Uint8List marks) {
    for (var p = 0; p < _pens.length; p++) {
      final o = _penOpaque[p];
      if (o >= 0) {
        marks[o] = 1;
      }
    }
    _free.clear();
    // the links a style in use has, where there are links
    final links = _uris.length > 1 ? Uint8List(_uris.length) : null;
    // the lowest last: given out first
    for (var id = _count - 1; id > 0; id--) {
      if (marks[id] == 0) {
        _free.add(id);
      } else if (links != null) {
        links[_link[id]] = 1;
      }
    }
    if (links != null) {
      _freeLinks.clear();
      for (var l = _uris.length - 1; l > 0; l--) {
        if (links[l] == 0) {
          // no style has it: its target is forgotten, its id given out again
          _uriIds.remove(_uris[l]);
          _uris[l] = '';
          _freeLinks.add(l);
        }
      }
    }
    _transitions.clear();
    _nearBlanks.clear();
    fillI32(_blank, 0, _blank.length, -1);
    _clearComposeCache();
    _slotsOf(marks);
    _sweeps++;
    assert(() {
      _freeMarks = Uint8List(_count);
      for (final id in _free) {
        _freeMarks![id] = 1;
      }
      return true;
    }(), 'free marks');
  }

  /// The text color of style [id].
  Color fgOf(StyleId id) => Color._(_fg[_kept(id)]);

  /// The background color of style [id].
  Color bgOf(StyleId id) => Color._(_bg[_kept(id)]);

  /// The underline color of style [id]; the default color for the text's.
  Color underlineColorOf(StyleId id) => Color._(_ul[_kept(id)]);

  /// The attributes of style [id], bits of [Attr].
  int attrsOf(StyleId id) => _attrs[_kept(id)];

  /// RGB of the terminal's default background (OSC 11), for blending with
  /// alpha over "default"; null while it is unknown (the terminal has not
  /// answered, nor has it been set), which is not black (0). Where a color
  /// is blended over it before it is known, black is what it is taken to be.
  int? get defaultBackgroundRgb => _defaultBg;
  set defaultBackgroundRgb(int? rgb) {
    if (rgb != _defaultBg) {
      _defaultBg = rgb;
      _clearComposeCache();
    }
  }

  int? _defaultBg;

  /// RGB of the terminal's default text color (OSC 10), for blending
  /// default-colored text with alpha; while it is unknown (null) such text
  /// stays default.
  int? get defaultForegroundRgb => _defaultFg;
  set defaultForegroundRgb(int? rgb) {
    if (rgb != _defaultFg) {
      _defaultFg = rgb;
      _clearComposeCache();
    }
  }

  int? _defaultFg;

  /// RGB palette entry [index] (0..255) is blended as: the terminal's own
  /// where it told it (OSC 4, [setPaletteRgb]), xterm's otherwise.
  int paletteRgb(int index) => _rgbs[index & 0xFF];

  /// The RGB (0xRRGGBB) [color] shows as: its own; a palette entry's as
  /// [paletteRgb] has it; the default background's
  /// ([defaultBackgroundRgb]), or with [text] the default text color's
  /// ([defaultForegroundRgb]), null where the terminal has not told it.
  /// What a color is mixed from, a fade or a tint over cells of any color.
  int? rgbOf(Color color, {bool text = false}) {
    if (color.isRgb) {
      return color.value & 0xFFFFFF;
    }
    if (color.isDefault) {
      return text ? _defaultFg : _defaultBg;
    }
    return _rgbs[color.index & 0xFF];
  }

  /// The terminal shows palette entry [index] (0..255) as [rgb]
  /// (0xRRGGBB, from an OSC 4 query); null puts back xterm's. Colors with
  /// alpha over or under that entry are blended with it from then on.
  ///
  /// Throws a [RangeError] when [index] is not 0 to 255.
  void setPaletteRgb(int index, int? rgb) {
    RangeError.checkValueInInterval(index, 0, 255, 'index');
    final value = rgb == null ? _palette[index] : rgb & 0xFFFFFF;
    if (value == _rgbs[index]) {
      return;
    }
    if (identical(_rgbs, _palette)) {
      _rgbs = Int32List.fromList(_palette); // copied on the first change
    }
    _rgbs[index] = value;
    _clearComposeCache();
  }

  /// xterm's table until an entry is set.
  Int32List _rgbs = _palette;

  ColorMode _colorMode;

  /// The colors the terminal shows: a color it can't is written as the
  /// nearest it can.
  ///
  /// Setting it rewrites the SGR sequences from then on; the styles keep
  /// their colors as they were painted.
  ColorMode get colorMode => _colorMode;
  set colorMode(ColorMode m) {
    if (m == _colorMode) {
      return;
    }
    _colorMode = m;
    _transitions.clear();
    _nearBlanks.clear();
  }

  final bool _styledUnderlines;

  /// Whether the terminal shows the underline styles (SGR `4:2` to `4:5`,
  /// `TerminalCaps.styledUnderlines`); false writes each as a plain
  /// underline (`4`), and no underline color (SGR 58), whose colon form
  /// such a terminal misreads too; a blank under such an underline keeps
  /// the text's color for it, as the text does.
  bool get styledUnderlines => _styledUnderlines;

  /// The attributes of style [id] as written: a styled underline a plain
  /// one where the terminal has no [styledUnderlines].
  int _sentAttrs(int id) {
    final a = _attrs[id];
    if (_styledUnderlines || (a & Attr.underlineMask) == 0) {
      return a;
    }
    return (a & ~Attr.underlineMask) | Attr.underline;
  }

  /// The id of the style of [fg] text over [bg] with [attrs], an underline
  /// of [underlineColor] and [link], interned: the same id for the same
  /// values. All left out, it is 0.
  StyleId style({
    Color fg = Color.defaultColor,
    Color bg = Color.defaultColor,
    int attrs = 0,
    Color underlineColor = Color.defaultColor,
    String? link,
  }) => StyleId(
    _intern(
      fg.value,
      bg.value,
      attrs,
      underlineColor.value,
      link == null ? 0 : linkId(link),
    ),
  );

  /// Id of a hyperlink target (0 = no link).
  int linkId(String uri) {
    if (uri.isEmpty) {
      return 0;
    }
    final cached = _uriIds[uri];
    if (cached != null) {
      return cached;
    }
    if (_freeLinks.isNotEmpty) {
      final id = _freeLinks.removeLast();
      _uris[id] = uri;
      return _uriIds[uri] = id;
    }
    _uris.add(uri);
    return _uriIds[uri] = _uris.length - 1;
  }

  /// The link id of style [id] ([linkId]); 0 for none.
  int linkIdOf(StyleId id) => _link[_kept(id)];

  /// The hyperlink target of style [id], or null for none.
  String? linkOf(StyleId id) {
    final link = _link[_kept(id)];
    return link == 0 ? null : _uris[link];
  }

  /// The hyperlink target of [linkId] ([linkId]); empty for 0. A link id kept
  /// from before [sweep] is another's, or none, after it ([sweeps]): the
  /// ids of links no style in use has are given out again.
  String linkUri(int linkId) => _uris[linkId];

  /// A blank of this style can be produced by an erase (EL/ECH/ED/ICH/
  /// DCH/SU): nothing visible on a space and no hyperlink.
  @pragma('vm:prefer-inline')
  bool erasable(StyleId id) =>
      (_attrs[id.value] & Attr.visibleOnBlank) == 0 && _link[id.value] == 0;

  static int _hash5(int a, int b, int c, int d, int e) {
    var h =
        a * 0x9E3779B1 ^
        (b * 0x85EBCA77) ^
        (c * 0xC2B2AE3D) ^
        (d * 0x27D4EB2F) ^
        (e * 0x165667B1);
    h ^= h >> 15;
    return h & 0x3FFFFFFF;
  }

  int _intern(int fg, int bg, int attrs, int ul, int link) {
    final mask = _styleSlots.length - 1;
    var slot = _hash5(fg, bg, attrs, ul, link) & mask;
    while (true) {
      final id = _styleSlots[slot];
      if (id < 0) {
        break;
      }
      if (_link[id] == link &&
          _fg[id] == fg &&
          _bg[id] == bg &&
          _attrs[id] == attrs &&
          _ul[id] == ul) {
        return id;
      }
      slot = (slot + 1) & mask;
    }
    final int id;
    if (_free.isNotEmpty) {
      id = _free.removeLast();
      if (id < _blank.length) {
        _blank[id] = -1;
      }
      assert(() {
        _freeMarks![id] = 0;
        return true;
      }(), 'free marks');
    } else {
      id = _count++;
    }
    if (id == _fg.length) {
      _fg = _grow(_fg);
      _bg = _grow(_bg);
      _ul = _grow(_ul);
      _attrs = _grow(_attrs);
      _link = _grow(_link);
    }
    _fg[id] = fg;
    _bg[id] = bg;
    _attrs[id] = attrs;
    _link[id] = link;
    _ul[id] = ul;
    if (live * 2 > _styleSlots.length) {
      _rehashStyles();
    } else {
      _styleSlots[slot] = id;
    }
    return id;
  }

  void _rehashStyles() {
    final n = _styleSlots.length * 2;
    _styleSlots = Int32List(n);
    Uint8List? inUse;
    if (_free.isNotEmpty) {
      inUse = Uint8List(_count)..fillRange(0, _count, 1);
      for (final id in _free) {
        inUse[id] = 0;
      }
    }
    _slotsOf(inUse);
  }

  /// Fills [_styleSlots] with the styles [inUse] marks, every one where it
  /// is null.
  void _slotsOf(Uint8List? inUse) {
    final n = _styleSlots.length;
    fillI32(_styleSlots, 0, n, -1);
    final mask = n - 1;
    for (var id = 0; id < _count; id++) {
      if (inUse != null && inUse[id] == 0) {
        continue;
      }
      var slot =
          _hash5(_fg[id], _bg[id], _attrs[id], _ul[id], _link[id]) & mask;
      while (_styleSlots[slot] >= 0) {
        slot = (slot + 1) & mask;
      }
      _styleSlots[slot] = id;
    }
  }

  static Int32List _grow(Int32List a) => Int32List(a.length * 2)..setAll(0, a);

  // blank appearance
  var _blank = Int32List(64)..fillRange(0, 64, -1);

  /// The style a *blank* cell of style [style] looks like: only the background
  /// and the attributes visible on a space matter, plus fg under reverse
  /// video and when it colours a line drawn on the space (strike-through,
  /// overline, an underline without its own colour). Two blanks with the
  /// same blank style are indistinguishable, so the presenter neither
  /// rewrites nor switches SGR for them.
  @pragma('vm:prefer-inline')
  StyleId blankStyleOf(StyleId style) {
    final id = style.value;
    if (id < _blank.length) {
      final b = _blank[id];
      if (b >= 0) {
        return StyleId(b);
      }
    }
    return StyleId(_blankSlow(id));
  }

  final _nearBlanks = _PairCache<int>();

  /// The style nearest [from] a blank of style [to] looks the same in, for
  /// the terminal's state over blanks to change as little as it has to:
  /// [from]'s foreground and what of its attributes a blank does not show.
  /// [to] where a blank shows more of it.
  StyleId nearBlank(StyleId from, StyleId to) {
    final cached = _nearBlanks.get(from.value, to.value);
    if (cached != null) {
      return StyleId(cached);
    }
    final f = from.value;
    final t = to.value;
    final near = _intern(
      _fg[f],
      _bg[t],
      (_attrs[f] & ~Attr.visibleOnBlank) | (_attrs[t] & Attr.visibleOnBlank),
      _ul[t],
      _link[t],
    );
    final best = blankStyleOf(StyleId(near)) == blankStyleOf(to) ? near : t;
    _nearBlanks.put(f, t, best);
    return StyleId(best);
  }

  int _blankSlow(int id) {
    final a = _attrs[id];
    final int result;
    if ((a & Attr.reverse) != 0) {
      result = id;
    } else {
      final keep = a & (Attr.underlineMask | Attr.strike | Attr.overline);
      // without underline styles no underline color is written: the line
      // takes the text's color, on a blank as on the text
      final ul = _styledUnderlines && (keep & Attr.underlineMask) != 0
          ? _ul[id]
          : 0;
      final linesUseFg =
          (keep & (Attr.strike | Attr.overline)) != 0 ||
          ((keep & Attr.underlineMask) != 0 && ul == 0);
      result = _intern(linesUseFg ? _fg[id] : 0, _bg[id], keep, ul, _link[id]);
    }
    if (id >= _blank.length) {
      var n = _blank.length * 2;
      while (n <= id) {
        n *= 2;
      }
      final grown = Int32List(n)
        ..fillRange(0, n, -1)
        ..setRange(0, _blank.length, _blank);
      _blank = grown;
    }
    _blank[id] = result;
    return result;
  }

  // pens
  final _penIds = <Pen, int>{};
  final _pens = <Pen>[];
  var _penOpaque = Int32List(16);

  /// Registers [pen] and returns its id (stable for the table's lifetime).
  int pen(Pen pen) {
    final existing = _penIds[pen];
    if (existing != null) {
      return existing;
    }
    final id = _pens.length;
    _pens.add(pen);
    _penIds[pen] = id;
    if (id == _penOpaque.length) {
      _penOpaque = _grow(_penOpaque);
    }
    _penOpaque[id] =
        pen.fg != null &&
            pen.bg != null &&
            pen.fgAlpha == 255 &&
            pen.bgAlpha == 255
        ? style(
            fg: pen.fg!,
            bg: pen.bg!,
            attrs: pen.attrs,
            underlineColor: pen.underlineColor,
            link: pen.link,
          ).value
        : StyleId.none.value;
    return id;
  }

  /// The pen registered as [id] ([pen]).
  Pen penOf(int id) => _pens[id];

  final _ownPens = <int, int>{};

  /// [id], or the same pen with the terminal's own foreground where it has
  /// none: what a repaint boundary fills its cells with. Those hold its own
  /// old paint when it repaints alone, its parent's in a whole paint, so a
  /// foreground taken from them would depend on what was painted there.
  int ownPen(int id) => _ownPens[id] ??= switch (penOf(id)) {
    Pen(fg: null) && final p => pen(
      Pen(
        fg: Color.defaultColor,
        bg: p.bg,
        fgAlpha: p.fgAlpha,
        bgAlpha: p.bgAlpha,
        attrs: p.attrs,
        underlineColor: p.underlineColor,
        link: p.link,
      ),
    ),
    _ => id,
  };

  /// The resolved style id a pen always produces, or [StyleId.none] when the
  /// result depends on the cell underneath (inherited or translucent colors).
  @pragma('vm:prefer-inline')
  StyleId opaqueStyleOf(int penId) {
    assert(penId < _pens.length, _unknownPen);
    return StyleId(_penOpaque[penId]);
  }

  static const _unknownPen = 'pen id not registered in this StyleTable';

  // compose cache: (style, pen) -> style
  var _composeKeysA = Int32List(256)..fillRange(0, 256, -1);
  var _composeKeysB = Int32List(256);
  var _composeValues = Int32List(256);
  var _composeCount = 0;

  /// Style that results from painting with [penId] over a cell of [style].
  @pragma('vm:prefer-inline')
  StyleId compose(StyleId style, int penId) {
    assert(penId < _pens.length, _unknownPen);
    final opaque = _penOpaque[penId];
    if (opaque >= 0) {
      return StyleId(opaque);
    }
    final styleId = style.value;
    final mask = _composeKeysA.length - 1;
    var slot =
        ((styleId * 0x9E3779B1) ^ (penId * 0x85EBCA77)) & 0x3FFFFFFF & mask;
    while (true) {
      final a = _composeKeysA[slot];
      if (a < 0) {
        break;
      }
      if (a == styleId && _composeKeysB[slot] == penId) {
        return StyleId(_composeValues[slot]);
      }
      slot = (slot + 1) & mask;
    }
    final result = _composeSlow(styleId, penId);
    _composeKeysA[slot] = styleId;
    _composeKeysB[slot] = penId;
    _composeValues[slot] = result;
    if (++_composeCount * 2 > _composeKeysA.length) {
      _rehashCompose();
    }
    return StyleId(result);
  }

  void _rehashCompose() {
    final oldA = _composeKeysA;
    final oldB = _composeKeysB;
    final oldV = _composeValues;
    final n = oldA.length * 2;
    _composeKeysA = Int32List(n);
    fillI32(_composeKeysA, 0, n, -1);
    _composeKeysB = Int32List(n);
    _composeValues = Int32List(n);
    final mask = n - 1;
    for (var i = 0; i < oldA.length; i++) {
      final a = oldA[i];
      if (a < 0) {
        continue;
      }
      var slot =
          ((a * 0x9E3779B1) ^ (oldB[i] * 0x85EBCA77)) & 0x3FFFFFFF & mask;
      while (_composeKeysA[slot] >= 0) {
        slot = (slot + 1) & mask;
      }
      _composeKeysA[slot] = a;
      _composeKeysB[slot] = oldB[i];
      _composeValues[slot] = oldV[i];
    }
  }

  void _clearComposeCache() {
    fillI32(_composeKeysA, 0, _composeKeysA.length, -1);
    _composeCount = 0;
  }

  int _composeSlow(int styleId, int penId) {
    final p = _pens[penId];
    final existingBg = _bg[styleId];
    int bg;
    if (p.bg == null || p.bgAlpha == 0) {
      bg = existingBg;
    } else if (p.bgAlpha < 255) {
      bg = _blend(p.bg!.value, p.bgAlpha, existingBg);
    } else {
      bg = p.bg!.value;
    }
    // text blends over the background it ends up on (the pen's own one if
    // it sets one)
    int fg;
    if (p.fg == null) {
      fg = _fg[styleId];
    } else if (p.fgAlpha < 255 && (p.fg!.value != 0 || _defaultFg != null)) {
      fg = _blend(p.fg!.value, p.fgAlpha, bg, srcDefault: _defaultFg);
    } else {
      fg = p.fg!.value;
    }
    return _intern(
      fg,
      bg,
      p.attrs,
      p.underlineColor.value,
      p.link == null ? 0 : linkId(p.link!),
    );
  }

  int _rgbOf(int color, int defaultRgb) {
    if (color == 0) {
      return defaultRgb;
    }
    if ((color & 0x2000000) != 0) {
      return _rgbs[color & 0xFF];
    }
    return color & 0xFFFFFF;
  }

  /// [src] over [dstColor], a background. [srcDefault] is the RGB of a
  /// default [src] when that isn't the background's.
  int _blend(int src, int alpha, int dstColor, {int? srcDefault}) {
    final s = _rgbOf(src, srcDefault ?? _defaultBg ?? 0);
    final d = _rgbOf(dstColor, _defaultBg ?? 0);
    int ch(int shift) {
      final a = (s >> shift) & 0xFF;
      final b = (d >> shift) & 0xFF;
      return ((a * alpha + b * (255 - alpha)) / 255).round();
    }

    return 0x1000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }

  // SGR
  // What is cached is per pair of styles, in one open-addressing table.
  // A pair seen once is only noted ([_seen]) and its bytes made into a
  // reused scratch, written to the sink and forgotten: a style that is
  // fresh every frame (a blended bitmap) costs no list, string or byte
  // list. One seen again is built (one byte list) and kept.
  final _transitions = _PairCache<Uint8List>();

  /// The second key of a style's sequence from a reset in [_transitions].
  static const _fromResetKey = 0x3FFFFFFF;

  /// Past this many pairs the cache is emptied, so a long run of styles
  /// that are never repeated holds no more than this.
  static const int _maxPairs = 1 << 15;

  static final _empty = Uint8List(0);

  /// Noted in the cache for a pair seen once.
  static final _seen = Uint8List(0);

  static var _built = 0;

  /// How many sequences were made into byte lists of their own since the
  /// program started (the cache's entries and [sgrFromReset],
  /// [transition]'s results), for tests of what a frame allocates.
  static int get sgrBuilt => _built;

  // reused: the parameters of one sequence, and its bytes
  final _ps = _Params();
  final _viaDelta = ByteSink(64);
  final _viaReset = ByteSink(64);

  /// Full SGR sequence for [id] starting from a reset state (`ESC[0;...m`).
  Uint8List sgrFromReset(StyleId id) {
    final cached = _transitions.get(id.value, _fromResetKey);
    if (cached != null && !identical(cached, _seen)) {
      return cached;
    }
    return _keep(id.value, _fromResetKey, _resetBytes(id.value));
  }

  /// Shortest SGR sequence that turns terminal state [from] into [to].
  /// Cached per pair, so steady-state rendering never builds strings.
  Uint8List transition(StyleId from, StyleId to) {
    if (from == to) {
      return _empty;
    }
    final cached = _transitions.get(from.value, to.value);
    if (cached != null && !identical(cached, _seen)) {
      return cached;
    }
    return _keep(from.value, to.value, _bestBytes(from.value, to.value));
  }

  /// Writes to [out] what turns the terminal state of style [from] into
  /// [to], or, where [from] is negative (the state is not known), [to] from a
  /// reset.
  void writeSgr(ByteSink out, int from, StyleId to) {
    if (from < 0) {
      writeFromReset(out, to);
    } else {
      writeTransition(out, StyleId(from), to);
    }
  }

  /// Writes [sgrFromReset] of [id] to [out]; allocates nothing for a style
  /// not seen before.
  void writeFromReset(ByteSink out, StyleId id) {
    final cached = _transitions.get(id.value, _fromResetKey);
    if (cached == null) {
      _note(id.value, _fromResetKey);
      _params(id.value, reset: true);
      _writeInto(out, _ps);
    } else if (identical(cached, _seen)) {
      out.bytes(_keep(id.value, _fromResetKey, _resetBytes(id.value)));
    } else {
      out.bytes(cached);
    }
  }

  /// Writes [transition] from [from] to [to] to [out]; allocates nothing for
  /// a pair not seen before.
  void writeTransition(ByteSink out, StyleId from, StyleId to) {
    if (from == to) {
      return;
    }
    final cached = _transitions.get(from.value, to.value);
    if (cached == null) {
      _note(from.value, to.value);
      out.appendSink(_best(from.value, to.value));
    } else if (identical(cached, _seen)) {
      out.bytes(_keep(from.value, to.value, _bestBytes(from.value, to.value)));
    } else {
      out.bytes(cached);
    }
  }

  void _note(int a, int b) {
    if (_transitions.count >= _maxPairs) {
      _transitions.clear();
    }
    _transitions.put(a, b, _seen);
  }

  Uint8List _keep(int a, int b, Uint8List bytes) {
    if (_transitions.count >= _maxPairs) {
      _transitions.clear();
    }
    _transitions.put(a, b, bytes);
    return bytes;
  }

  Uint8List _resetBytes(int id) {
    _params(id, reset: true);
    _viaReset.reset();
    _writeInto(_viaReset, _ps);
    return _copy(_viaReset);
  }

  Uint8List _bestBytes(int from, int to) => _copy(_best(from, to));

  Uint8List _copy(ByteSink s) {
    if (s.length == 0) {
      return _empty;
    }
    _built++;
    return s.takeCopy();
  }

  /// The shorter of the sequences that turn [from] into [to], in a scratch
  /// sink that is valid until the next call.
  ByteSink _best(int from, int to) {
    _deltaParams(from, to);
    _viaDelta.reset();
    _writeInto(_viaDelta, _ps);
    _params(to, reset: true);
    _viaReset.reset();
    _writeInto(_viaReset, _ps);
    return _viaDelta.length < _viaReset.length ? _viaDelta : _viaReset;
  }

  void _params(int id, {required bool reset}) {
    final out = _ps..clear();
    if (reset) {
      out.add(0);
    }
    _attrParams(0, _sentAttrs(id), out);
    _colorParams(_fg[id], 30, out);
    _colorParams(_bg[id], 40, out);
    if (_styledUnderlines &&
        _ul[id] != 0 &&
        (_attrs[id] & Attr.underlineMask) != 0) {
      _colorParams(_ul[id], 50, out);
    }
  }

  /// Fills [_ps] with the parameters that turn [from] into [to].
  void _deltaParams(int from, int to) {
    final out = _ps..clear();
    final fa = _sentAttrs(from);
    final ta = _sentAttrs(to);
    _attrParams(fa, ta, out);
    if (_fg[from] != _fg[to]) {
      _colorParams(_fg[to], 30, out, reset: true);
    }
    if (_bg[from] != _bg[to]) {
      _colorParams(_bg[to], 40, out, reset: true);
    }
    final ful = _styledUnderlines && (fa & Attr.underlineMask) != 0
        ? _ul[from]
        : 0;
    final tul = _styledUnderlines && (ta & Attr.underlineMask) != 0
        ? _ul[to]
        : 0;
    if (ful != tul) {
      _colorParams(tul, 50, out, reset: true);
    }
  }

  /// Parameters that turn attributes [from] into [to].
  static void _attrParams(int from, int to, _Params out) {
    // bold and dim share one reset (22)
    const weight = Attr.bold | Attr.dim;
    if ((from & weight) != (to & weight)) {
      if ((from & weight & ~to) != 0) {
        out.add(22);
      }
      final add = (from & weight & ~to) != 0
          ? to & weight
          : to & ~from & weight;
      if ((add & Attr.bold) != 0) {
        out.add(1);
      }
      if ((add & Attr.dim) != 0) {
        out.add(2);
      }
    }
    void flag(int bit, int on, int off) {
      if ((from & bit) == (to & bit)) {
        return;
      }
      out.add((to & bit) != 0 ? on : off);
    }

    flag(Attr.italic, 3, 23);
    final fu = from & Attr.underlineMask;
    final tu = to & Attr.underlineMask;
    if (fu != tu) {
      final u = tu >> 3;
      if (u == 0) {
        out.add(24);
      } else if (u == 1) {
        out.add(4);
      } else {
        out.add(-u); // emitted as "4:u"
      }
    }
    flag(Attr.blink, 5, 25);
    flag(Attr.reverse, 7, 27);
    flag(Attr.hidden, 8, 28);
    flag(Attr.strike, 9, 29);
    flag(Attr.overline, 53, 55);
  }

  /// [base] is 30 (fg), 40 (bg) or 50 (underline color: 58/59).
  void _colorParams(int color, int base, _Params out, {bool reset = false}) {
    if (_colorMode == ColorMode.none) {
      return; // no color was ever sent, so none is reset either
    }
    if (color == 0) {
      if (reset) {
        out.add(base + 9);
      }
      return;
    }
    var c = color;
    if ((c & 0x1000000) != 0) {
      if (_colorMode == ColorMode.ansi256) {
        c = 0x2000000 | _rgbTo256(c & 0xFFFFFF);
      } else if (_colorMode == ColorMode.ansi16) {
        c = 0x2000000 | _nearest16(c & 0xFFFFFF);
      }
    } else if (_colorMode == ColorMode.ansi16 && (c & 0xFF) >= 16) {
      c = 0x2000000 | _nearest16(_palette[c & 0xFF]);
    }
    if (base == 50) {
      out.add(_underlineColorTag | c);
      return;
    }
    if ((c & 0x2000000) != 0) {
      final i = c & 0xFF;
      if (i < 8) {
        out.add(base + i);
      } else if (i < 16) {
        out.add(base + 60 + i - 8);
      } else {
        out
          ..add(base + 8)
          ..add(5)
          ..add(i);
      }
      return;
    }
    out
      ..add(base + 8)
      ..add(2)
      ..add((c >> 16) & 0xFF)
      ..add((c >> 8) & 0xFF)
      ..add(c & 0xFF);
  }

  /// Marks an underline color parameter, emitted in the colon form
  /// (`58:5:i`, `58:2::r:g:b`) SGR 58 was introduced with: a terminal that
  /// doesn't know SGR 58 usually skips such a parameter whole instead of
  /// reading the color's numbers as attributes (`5` blink, `2` dim).
  static const int _underlineColorTag = 1 << 32;

  /// The sequence of [params] into [out]: nothing for none.
  static void _writeInto(ByteSink out, _Params params) {
    if (params.isEmpty) {
      return;
    }
    out
      ..byte(0x1b)
      ..byte(0x5b);
    for (var i = 0; i < params.length; i++) {
      if (i > 0) {
        out.byte(0x3b);
      }
      final p = params[i];
      if (p < 0) {
        out
          ..byte(0x34)
          ..byte(0x3a) // "4:u"
          ..decimal(-p);
      } else if (p >= _underlineColorTag) {
        final c = p ^ _underlineColorTag;
        if ((c & 0x2000000) != 0) {
          out
            ..ascii('58:5:')
            ..decimal(c & 0xFF);
        } else {
          out
            ..ascii('58:2::')
            ..decimal((c >> 16) & 0xFF)
            ..byte(0x3a)
            ..decimal((c >> 8) & 0xFF)
            ..byte(0x3a)
            ..decimal(c & 0xFF);
        }
      } else {
        out.decimal(p);
      }
    }
    out.byte(0x6d);
  }

  static int _rgbTo256(int rgb) {
    final r = (rgb >> 16) & 0xFF;
    final g = (rgb >> 8) & 0xFF;
    final b = rgb & 0xFF;
    int level(int v) => v < 48 ? 0 : (v < 115 ? 1 : (v - 35) ~/ 40);
    final ri = level(r);
    final gi = level(g);
    final bi = level(b);
    final cube = 16 + 36 * ri + 6 * gi + bi;
    final avg = (r + g + b) ~/ 3;
    final grayIdx = avg > 238 ? 23 : (avg - 3) ~/ 10;
    final gray = 232 + (grayIdx < 0 ? 0 : grayIdx);
    return _dist(rgb, _palette[gray]) < _dist(rgb, _palette[cube])
        ? gray
        : cube;
  }

  static int _nearest16(int rgb) {
    var best = 0;
    var bestD = 1 << 30;
    for (var i = 0; i < 16; i++) {
      final d = _dist(rgb, _palette[i]);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    return best;
  }

  static int _dist(int a, int b) {
    final dr = ((a >> 16) & 0xFF) - ((b >> 16) & 0xFF);
    final dg = ((a >> 8) & 0xFF) - ((b >> 8) & 0xFF);
    final db = (a & 0xFF) - (b & 0xFF);
    return 2 * dr * dr + 4 * dg * dg + 3 * db * db;
  }
}

/// The parameters of one SGR sequence, in a buffer that is kept: clearing
/// a growable list gives its storage back, so each sequence would make one.
final class _Params {
  var _v = Int64List(32);

  /// How many parameters are held.
  var length = 0;

  bool get isEmpty => length == 0;

  int operator [](int i) => _v[i];

  void add(int p) {
    if (length == _v.length) {
      _v = Int64List(length * 2)..setRange(0, length, _v);
    }
    _v[length++] = p;
  }

  void clear() => length = 0;
}

/// Open-addressing map from a pair of small non-negative ints to [V].
final class _PairCache<V extends Object> {
  var _a = Int32List(256)..fillRange(0, 256, -1);
  var _b = Int32List(256);
  var _v = List<V?>.filled(256, null);
  var _count = 0;

  @pragma('vm:prefer-inline')
  static int _hash(int a, int b) =>
      ((a * 0x9E3779B1) ^ (b * 0x85EBCA77)) & 0x3FFFFFFF;

  V? get(int a, int b) {
    final mask = _a.length - 1;
    var slot = _hash(a, b) & mask;
    while (true) {
      final ka = _a[slot];
      if (ka < 0) {
        return null;
      }
      if (ka == a && _b[slot] == b) {
        return _v[slot];
      }
      slot = (slot + 1) & mask;
    }
  }

  void put(int a, int b, V value) {
    if ((_count + 1) * 2 > _a.length) {
      _grow();
    }
    final mask = _a.length - 1;
    var slot = _hash(a, b) & mask;
    while (_a[slot] >= 0 && !(_a[slot] == a && _b[slot] == b)) {
      slot = (slot + 1) & mask;
    }
    if (_a[slot] < 0) {
      _count++;
    }
    _a[slot] = a;
    _b[slot] = b;
    _v[slot] = value;
  }

  /// How many pairs are held.
  int get count => _count;

  void clear() {
    fillI32(_a, 0, _a.length, -1);
    _v.fillRange(0, _v.length, null);
    _count = 0;
  }

  void _grow() {
    final oa = _a;
    final ob = _b;
    final ov = _v;
    final n = oa.length * 2;
    _a = Int32List(n);
    fillI32(_a, 0, n, -1);
    _b = Int32List(n);
    _v = List<V?>.filled(n, null);
    _count = 0;
    for (var i = 0; i < oa.length; i++) {
      if (oa[i] >= 0) {
        put(oa[i], ob[i], ov[i]!);
      }
    }
  }
}
