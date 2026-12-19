/// A terminal emulator for programs run inside a twk app: what they write
/// goes in as bytes, their screen comes out as cells the core's Canvas
/// draws, answers to their queries and what keys, the mouse and pasted
/// text send go back to them as bytes, and what they ask of the terminal
/// beyond the screen comes out as [TerminalEvent]s.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;
import 'package:twk_core/twk_core.dart';

import 'answers.dart';
import 'buffer.dart';
import 'events.dart';
import 'image_store.dart';
import 'input.dart';
import 'modes.dart';
import 'parser.dart';
import 'rows.dart';
import 'unsupported.dart';

// Examples can assume:
// import 'package:twk_core/twk_core.dart';

part 'dispatch.dart';
part 'paint.dart';
part 'print_runs.dart';

/// Where the cursor and its attributes were saved (DECSC), per screen.
final class _Saved {
  var x = 0;
  var y = 0;
  var pendingWrap = false;
  Color fg = Color.defaultColor;
  Color bg = Color.defaultColor;
  Color ul = Color.defaultColor;
  var attrs = 0;
  String? link;
  final charsets = Uint8List(4);
  var gl = 0;
  var origin = false;
}

/// The primary or the alternate screen.
final class _Screen {
  _Screen(int width, int height, {required this.alternate, int limit = 0})
    : lines = Rows([
        for (var y = 0; y < height; y++) TerminalLine(width),
      ], limit: limit);

  final bool alternate;
  final Rows lines;
  var saved = _Saved();

  /// The kitty keyboard protocol's flags, pushed and popped (`CSI > u`,
  /// `CSI < u`): the last are the current ones.
  final keyFlags = <int>[0];
}

/// How many flags of the kitty keyboard protocol a screen's stack keeps;
/// the oldest go beyond.
const _keyFlagsDepth = 16;

/// The longest URI an OSC 8 hyperlink takes, VTE's; a longer one ends the
/// link, as an empty one does.
const _maxLink = 2083;

/// The most code units of a title, an icon name, a notification's title or
/// body or a pointer shape a program sets: the rest is cut off, so that the
/// sequence's limit, a megabyte, is not what each of them may keep.
const _maxText = 4096;

/// [text] cut to [_maxText] code units, not inside a surrogate pair.
String _bounded(String text) {
  if (text.length <= _maxText) {
    return text;
  }
  final end =
      _maxText - (_isHighSurrogate(text.codeUnitAt(_maxText - 1)) ? 1 : 0);
  return text.substring(0, end);
}

bool _isHighSurrogate(int c) => c >= 0xD800 && c <= 0xDBFF;

// Character sets (G0..G3 designations).
const _ascii = 0;
const _decGraphics = 1;
const _uk = 2;

/// xterm's palette as 0xRRGGBB.
final Int32List _xtermPalette = () {
  const base = [
    0x000000, 0xcd0000, 0x00cd00, 0xcdcd00, 0x0000ee, 0xcd00cd, 0x00cdcd, //
    0xe5e5e5, 0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00, 0x5c5cff, 0xff00ff,
    0x00ffff, 0xffffff,
  ];
  final p = Int32List(256)..setRange(0, 16, base);
  const levels = [0, 95, 135, 175, 215, 255];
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

/// DEC special graphics for 0x5F..0x7E.
const _decGraphicsMap = [
  0x0020, 0x25C6, 0x2592, 0x2409, 0x240C, 0x240D, 0x240A, 0x00B0, //
  0x00B1, 0x2424, 0x240B, 0x2518, 0x2510, 0x250C, 0x2514, 0x253C,
  0x23BA, 0x23BB, 0x2500, 0x23BC, 0x23BD, 0x251C, 0x2524, 0x2534,
  0x252C, 0x2502, 0x2264, 0x2265, 0x03C0, 0x2260, 0x00A3, 0x00B7,
];

/// A permissive VT emulator (xterm's dialect): a primary screen with a
/// scrollback and an alternate one, the cursor and its modes, SGR with 16,
/// 256 and 24-bit colors and underline styles, DEC special graphics,
/// scroll margins, insertion and deletion of lines and characters, tab
/// stops, autowrap with a pending wrap, wide and combining characters as
/// the core's [TextSegmenter] splits them, OSC titles, hyperlinks and
/// clipboard requests, the mouse, focus and paste modes, and the answers
/// to DSR, DA, DECRQM, DECRQSS and XTVERSION. A sequence it doesn't know is
/// ignored, told to [onUnsupported] where one is set (with [strict], an
/// error).
///
/// A resize rewraps the primary screen and its scrollback: lines the
/// program's text wrapped are joined and split again at the new width,
/// the cursor staying on the character it was on, and the screen shows the
/// last lines with the cursor's among them (lines go to the scrollback when
/// the screen gets shorter, come back from it when it gets taller). The
/// alternate screen, which its program redraws, is cut or padded.
///
/// What a program wrote, read back as text:
///
/// ```dart
/// final term = TerminalEmulator(width: 40, height: 10);
/// term.feedText('\x1b[1mbold\x1b[0m and plain\r\n');
/// print(term.lineText(0)); // bold and plain
/// ```
///
/// A program run in a `Pty`, its answers and keys written back to it:
///
/// ```dart
/// final pty = Pty.start('bash', const [], width: 80, height: 24);
/// final term = TerminalEmulator(onOutput: pty.write);
/// pty.output.listen(term.feed);
/// term.sendKey(const KeyEvent(KeyCode.up));
/// ```
///
/// See also:
///
///  * `TerminalView`, the widget that shows a program's emulator and hands
///    it the keys, the mouse and its size.
final class TerminalEmulator {
  /// An emulator of [width] x [height] cells (at least 1 x 1) in its
  /// initial state, keeping [scrollbackLimit] lines of scrollback.
  ///
  /// Its cells' styles are in [styles] and their glyphs in [glyphs],
  /// tables of its own. Text is split into cells by [textMode] (code
  /// points by default; DEC mode 2027 switches it), characters whose width
  /// is ambiguous taking [ambiguousWidth] columns. [onOutput], [onEvent]
  /// and [strict] are as the fields of those names.
  TerminalEmulator({
    int width = 80,
    int height = 24,
    int scrollbackLimit = 1000,
    TextMode textMode = TextMode.legacy,
    int ambiguousWidth = 1,
    this.onOutput,
    this.onEvent,
    this.onUnsupported,
    this.strict = false,
    AnswersPolicy answers = const AnswersPolicy(),
  }) : _answers = answers,
       _deniedModes = Int32List.fromList(answers.unrecognisedModes.toList()),
       _inBandResizeKnown = answers.inBandResize,
       _width = width < 1 ? 1 : width,
       _height = height < 1 ? 1 : height,
       styles = StyleTable(),
       glyphs = GlyphTable(),
       segmenter = TextSegmenter(
         mode: textMode,
         ambiguousWidth: ambiguousWidth,
       ),
       _textMode = textMode {
    _modes = _defaultModes;
    _primary = _Screen(
      _width,
      _height,
      alternate: false,
      limit: scrollbackLimit,
    );
    _alternate = _Screen(_width, _height, alternate: true);
    _screen = _primary;
    _parser = VtParser(_Dispatch(this))..onIgnoredString = _ignoredString;
    _resetState();
  }

  /// Whether sixel, kitty graphics and iTerm2 image strings are kept and
  /// told as [ImageCommand]s (to [onEvent]); off, they are skipped as they
  /// always were and nothing is paid for them. A host that draws images sets
  /// it. A string past [imageLimit] is told refused, its bytes dropped.
  bool get keepImages => _parser.onImageString != null;
  set keepImages(bool on) {
    _parser.onImageString = on ? _imageString : null;
    if (on) {
      images;
    } else {
      _imageStore?.clear();
    }
  }

  /// The protocols whose image strings are kept while [keepImages] is set:
  /// all three by default; a string of another is skipped whole: nothing
  /// kept, nothing answered, and, unlike with [keepImages] off (where
  /// [onUnsupported] is told), [onUnsupported] not told of it either. A
  /// string already open when the set changes is skipped at its end if its
  /// protocol is out. The set read back cannot be changed.
  ///
  /// Changing the set drops the images kept so far (those of a protocol
  /// left would otherwise stay and be drawn); setting the same set again
  /// changes nothing. The parser is told the kinds, so a protocol left out
  /// costs little more than [keepImages] off: a sixel or kitty string of a
  /// protocol left out is not buffered; an iTerm2 `OSC 1337;File=` still is,
  /// up to the parser's `maxString`, and dropped at its end.
  Set<ImageProtocol> get imageProtocols => _imageProtocols;
  set imageProtocols(Set<ImageProtocol> protocols) {
    final next = {...protocols};
    if (next.length == _imageProtocols.length &&
        next.containsAll(_imageProtocols)) {
      return;
    }
    _imageProtocols = Set.unmodifiable(next);
    var kinds = 0;
    for (final p in next) {
      kinds |= switch (p) {
        ImageProtocol.sixel => VtParser.imageSixel,
        ImageProtocol.kitty => VtParser.imageKitty,
        ImageProtocol.iterm2 => VtParser.imageIterm2,
      };
    }
    _parser.imageKinds = kinds;
    _imageStore?.clear();
  }

  Set<ImageProtocol> _imageProtocols = Set.unmodifiable(ImageProtocol.values);

  /// The images the program drew where [keepImages] is set: the cell
  /// rectangles they cover, which scroll with the text and go as the
  /// protocols say (see [ImageStore]). Empty while [keepImages] is off.
  ImageStore get images {
    var store = _imageStore;
    if (store == null) {
      store = _imageStore = ImageStore();
      store.onLive = ({required live}) {
        _imagesLive = live ? store : null;
      };
      _imageScreen.rowWords = (y) => _screen.lines[y].words;
      if (alternateScreen) {
        store.screenSwitched(alternate: true);
      }
    }
    return store;
  }

  // What the store needs to know of the screen now.
  ImageScreen _imageScreenNow() {
    final s = _imageScreen
      ..width = _width
      ..height = _height
      ..base = _scrollbackAdded
      ..floor = _scrollbackAdded - _scrollback.length
      ..x = _x
      ..y = _y
      ..cellWidth = cellPixelWidth
      ..cellHeight = cellPixelHeight
      ..imageLimit = _parser.imageLimit;
    return s;
  }

  /// The most bytes of one image string kept, 32 MB by default.
  int get imageLimit => _parser.imageLimit;
  set imageLimit(int bytes) => _parser.imageLimit = bytes;

  void _imageString(
    int kind,
    VtParams params,
    Uint8List data,
    int length,
    bool truncated,
  ) {
    final protocol = switch (kind) {
      0x50 => ImageProtocol.sixel,
      0x5F => ImageProtocol.kitty,
      _ => ImageProtocol.iterm2,
    };
    final command = ImageCommand(
      protocol: protocol,
      payload: truncated
          ? Uint8List(0)
          : Uint8List.fromList(Uint8List.sublistView(data, 0, length)),
      params: kind == 0x50
          ? [for (var i = 0; i < params.length; i++) params.values[i]]
          : const [],
      row: _scrollbackAdded + _y,
      column: _x,
      refused: truncated,
    );
    _event(command);
    final store = _imageStore;
    if (store == null) {
      return;
    }
    final advance = store.command(command, _imageScreenNow());
    if (advance != null) {
      for (var i = 0; i < advance.down; i++) {
        _index();
      }
      if (advance.column >= 0) {
        _x = advance.column;
      }
      _pendingWrap = false;
    }
  }

  /// Bytes for the program: answers to its queries and what [sendKey],
  /// [sendMouse], [sendPaste] and the others encode.
  void Function(Uint8List bytes)? onOutput;

  /// What the program asks of the terminal beyond its screen.
  void Function(TerminalEvent event)? onEvent;

  /// Which of the queries the emulator answers: all it has always
  /// answered, unless the host says otherwise. It may be set while a
  /// program runs; what it denies is denied from then on, a mode it had
  /// set staying as it is.
  AnswersPolicy get answers => _answers;
  set answers(AnswersPolicy policy) {
    _answers = policy;
    _deniedModes = Int32List.fromList(policy.unrecognisedModes.toList());
    _inBandResizeKnown = policy.inBandResize;
  }

  AnswersPolicy _answers;

  // The policy's modes as a typed list, and its switch for 2048 as a field,
  // read for each mode a program sets or asks: the Set lookup would box the
  // int under dart2wasm.
  Int32List _deniedModes;
  bool _inBandResizeKnown;

  /// Whether private mode [code] is one the policy leaves recognised.
  bool _recognises(int code) {
    for (var i = 0; i < _deniedModes.length; i++) {
      if (_deniedModes[i] == code) {
        return false;
      }
    }
    return code != 2048 || _inBandResizeKnown;
  }

  /// Rows `[top, bottom)` of the screen shown moved up by `n` rows (down
  /// when `n` is negative), as a line feed at the bottom margin, IND, RI,
  /// SU, SD, IL and DL move them; the rows they leave are blank. A view
  /// moves what it painted of them with them (a hardware scroll) instead of
  /// painting them again.
  void Function(int top, int bottom, int n)? onScrolled;

  /// Told each sequence the emulator has no meaning for, as it reads it: an
  /// ESC, CSI, OSC or DCS it does not know, a mode number it neither knows
  /// nor leaves reset on purpose ([UnsupportedSequence]). It is a census, not
  /// an error: the sequence is ignored as ever. Unset, it costs nothing: the
  /// sequence is not built. It runs inside [feed], so it should return
  /// quickly and not feed the emulator.
  ///
  /// ```dart
  /// final counts = <String, int>{};
  /// final term = TerminalEmulator(
  ///   onUnsupported: (s) => counts[s.key] = (counts[s.key] ?? 0) + 1,
  /// );
  /// term.feedText('\x1b[?9999h');
  /// print(counts); // {CSI ? 9999 h: 1}
  /// ```
  void Function(UnsupportedSequence sequence)? onUnsupported;

  /// An unknown sequence throws a [FormatException] instead of being
  /// ignored (for tests), after [onUnsupported] has been told it.
  final bool strict;

  /// The styles of the cells, a table of the emulator's own: a host's
  /// canvas takes them as [paint] makes them again in its table.
  ///
  /// It is swept ([StyleTable.sweepWordRows]) once
  /// twice as many styles are in use as after the last sweep, and at
  /// least [sweepFloor]: a program that writes 24-bit color (a video, an
  /// image viewer) gives each color it sends a style, which would
  /// otherwise be kept as long as the emulator is. What no cell of its
  /// screens and scrollback has is freed; ids kept from before are noted
  /// by [StyleTable.sweeps]. It is no host's, as a host's screen would
  /// sweep it without the emulator's scrollback.
  final StyleTable styles;

  /// The fewest styles, or glyphs, in use [styles], or [glyphs], is swept
  /// past; a test's may be fewer.
  @visibleForTesting
  static var sweepFloor = 4096;

  // each swept once this many are in use
  var _stylesAt = 0;
  var _glyphsAt = 0;

  /// The multi-code-point glyphs of the cells, a table of the emulator's
  /// own, swept as [styles] is ([GlyphTable.sweepWordRows]): a program
  /// that writes ever new clusters (letters with combining marks, emoji
  /// sequences) keeps those on its screens and scrollback, not every one it
  /// sent.
  final GlyphTable glyphs;

  /// How printed text is split into cells; DEC mode 2027 switches its
  /// mode between grapheme clusters and code points.
  final TextSegmenter segmenter;
  final TextMode _textMode;
  final _scan = ClusterScan();

  late final VtParser _parser;
  late final _Screen _primary;
  late final _Screen _alternate;
  late _Screen _screen;
  RowsHistory get _scrollback => _primary.lines.history;

  int _width;
  int _height;

  /// How many columns the screen has.
  int get width => _width;

  /// How many rows the screen has.
  int get height => _height;

  // cursor
  var _x = 0;
  var _y = 0;
  var _pendingWrap = false;

  /// The cursor's column (where the next character goes; with a wrap
  /// pending, the last column).
  int get cursorX => _x;

  /// The cursor's row on the screen.
  int get cursorY => _y;

  /// The last character was printed in the last column and the next one
  /// goes to the next row.
  bool get wrapPending => _pendingWrap;

  /// Whether the program shows the cursor (DECTCEM).
  bool get cursorVisible => mode(TerminalMode.cursorVisible);

  /// The cursor's shape the program set (DECSCUSR);
  /// [CursorShape.terminalDefault] until it sets one.
  CursorShape get cursorShape => _cursorShape;
  CursorShape _cursorShape = CursorShape.terminalDefault;

  // scroll region: rows [_top, _bottom)
  var _top = 0;
  var _bottom = 0;

  /// The scroll margins (DECSTBM): rows [top, bottom).
  (int, int) get margins => (_top, _bottom);

  late Uint8List _tabs;

  // SGR
  Color _fg = Color.defaultColor;
  Color _bg = Color.defaultColor;
  Color _ul = Color.defaultColor;
  var _attrs = 0;
  String? _link;
  StyleId _style = StyleId.base;
  StyleId _eraseStyle = StyleId.base;
  var _styleDirty = true;

  // character sets
  final _charsets = Uint8List(4);
  var _gl = 0;
  var _singleShift = -1;

  var _modes = 0;
  final _savedModes = <TerminalMode, bool>{};

  int get _defaultModes =>
      TerminalMode.autowrap.bit |
      TerminalMode.cursorVisible.bit |
      TerminalMode.autorepeat.bit |
      (_textMode == TextMode.graphemes
          ? TerminalMode.graphemeClustering.bit
          : 0);

  /// The glyph REP repeats, -1 before anything was printed.
  var _lastGlyph = -1;
  var _lastWidth = 1;

  /// Whether the last character that reached the print path ended its
  /// cluster (a control of the segmenter's, a mark with no base, a glyph
  /// dropped for want of room): a mark in a later write has no base. The C0
  /// controls do not set it (they go through `execute`): they move the
  /// cursor, off the glyph a mark would join.
  var _joinBroken = false;

  /// What a narrow glyph written in the last column with autowrap off
  /// overwrote, so that a later widening of it that finds no room (a flag
  /// completed, a VS16) can put it back, as a glyph written whole is
  /// dropped and leaves the cell as it was: the cell's word, the word of
  /// the wide glyph's first half it cut in two (or -1), the glyph written
  /// and its row.
  var _overCell = 0;
  var _overLead = -1;
  var _overGlyph = -1;
  var _overRow = -1;

  /// A glyph that may join what follows (kUncertain) was printed since
  /// the start: until then ASCII printing has nothing to join.
  var _mayJoin = false;

  /// Window title (OSC 0, 2).
  String get title => _title;
  var _title = '';

  /// Icon name (OSC 0, 1).
  String get iconName => _iconName;
  var _iconName = '';
  final _titleStack = <(String, String)>[];

  /// The working directory the program last told (OSC 7).
  Uri? get workingDirectory => _cwd;
  Uri? _cwd;

  /// The palette as RGB (0xRRGGBB), which OSC 4 sets and asks for; cells
  /// keep palette indices.
  final palette = Int32List(256);

  /// The default text color (0xRRGGBB) the host draws with, which OSC 10
  /// reports until the program sets its own.
  var defaultForeground = 0xE5E5E5;

  /// The default background, for OSC 11. Changing it from dark to light or
  /// back, with no [colorSchemeDark] set, is a change of the color scheme
  /// ([colorSchemeDark]).
  int get defaultBackground => _defaultBackground;
  set defaultBackground(int rgb) {
    if (rgb == _defaultBackground) {
      return;
    }
    _defaultBackground = rgb;
    _schemeMayHaveChanged();
  }

  var _defaultBackground = 0x000000;

  /// Whether the host's color scheme is dark, which DSR `CSI ? 996 n` asks
  /// and mode 2031 ([TerminalMode.colorScheme]) is told the changes of.
  ///
  /// Until the host sets it, it is read from [defaultBackground] (not the
  /// color a program set with OSC 11, which is not the host's): dark where
  /// that is. Setting it fixes the answer to the host's own scheme whatever
  /// the colors are; null gives the background back.
  ///
  /// A change while the program has mode 2031 set is sent to it as
  /// `CSI ? 997 ; 1 n` (dark) or `CSI ? 997 ; 2 n` (light), once for each
  /// change; nothing is sent when the program sets the mode, which it
  /// follows with a query.
  bool get colorSchemeDark =>
      _schemeDark ?? Brightness.ofRgb(defaultBackground) == Brightness.dark;
  set colorSchemeDark(bool? dark) {
    _schemeDark = dark;
    _schemeMayHaveChanged();
  }

  bool? _schemeDark;
  var _schemeWasDark = true; // the black default background

  void _schemeMayHaveChanged() {
    final dark = colorSchemeDark;
    if (dark == _schemeWasDark) {
      return;
    }
    _schemeWasDark = dark;
    if (mode(TerminalMode.colorScheme)) {
      _reply('\x1b[?997;${dark ? 1 : 2}n');
    }
  }

  /// The cursor color, for OSC 12 (the text color when null).
  int? defaultCursorColor;

  int? _fgSet;
  int? _bgSet;
  int? _cursorSet;

  /// The default text color: the program's (OSC 10) or the host's.
  int get foregroundColor => _fgSet ?? defaultForeground;

  /// The default background: the program's (OSC 11) or the host's.
  int get backgroundColor => _bgSet ?? defaultBackground;

  /// The cursor color: the program's (OSC 12), the host's or the text
  /// color.
  int get cursorColor => _cursorSet ?? defaultCursorColor ?? foregroundColor;

  /// The width of a cell in pixels, for XTWINOPS 14 and 16; unknown (0)
  /// leaves those unanswered.
  var cellPixelWidth = 0;

  /// The height of a cell in pixels, for XTWINOPS 14 and 16; unknown (0)
  /// leaves those unanswered.
  var cellPixelHeight = 0;

  /// Whether [mode] is set.
  bool mode(TerminalMode mode) => _modes & mode.bit != 0;

  /// The alternate screen is shown.
  bool get alternateScreen => identical(_screen, _alternate);

  /// What the program wants to hear of the mouse.
  MouseProtocol get mouseProtocol => mode(TerminalMode.mouseMotion)
      ? MouseProtocol.motion
      : mode(TerminalMode.mouseDrags)
      ? MouseProtocol.drags
      : mode(TerminalMode.mouseButtons)
      ? MouseProtocol.buttons
      : mode(TerminalMode.mouseX10)
      ? MouseProtocol.x10
      : MouseProtocol.off;

  /// How mouse reports are encoded.
  MouseEncoding get mouseEncoding => mode(TerminalMode.mouseSgr)
      ? MouseEncoding.sgr
      : mode(TerminalMode.mouseUrxvt)
      ? MouseEncoding.urxvt
      : mode(TerminalMode.mouseUtf8)
      ? MouseEncoding.utf8
      : MouseEncoding.x10;

  // ------------------------------------------------------------ reading --

  /// Row [y] of the screen shown.
  TerminalLine line(int y) {
    // the rows' reads are unchecked ([Rows.[]]): a row off the screen is
    // refused here
    RangeError.checkValidIndex(y, null, 'y', _height);
    return _screen.lines[y];
  }

  /// Lines scrolled off the top of the primary screen.
  int get scrollbackLength => _scrollback.length;

  /// Scrollback line [i], 0 the oldest.
  TerminalLine scrollbackLine(int i) {
    RangeError.checkValidIndex(i, null, 'i', _scrollback.length);
    return _scrollback[i];
  }

  /// How many lines the scrollback keeps; lines beyond go, oldest first.
  int get scrollbackLimit => _scrollback.limit;
  set scrollbackLimit(int value) => _scrollback.limit = value;

  /// How many lines have gone into the scrollback since the emulator was
  /// made; a view scrolled back keeps its lines in place by it.
  int get scrollbackAdded => _scrollbackAdded;
  var _scrollbackAdded = 0;

  /// The kitty keyboard protocol's flags the program set on the screen
  /// shown (`CSI = u`, `CSI > u`), 0 for the legacy keys: 1 disambiguate,
  /// 2 report event types, 4 alternate keys, 8 all keys as escape codes, 16
  /// associated text. [sendKey] encodes the keys by them.
  int get keyboardFlags => _screen.keyFlags.last;

  /// Row [y] of the screen as text, the blanks at its end left out.
  String lineText(int y) => line(y).text(glyphs);

  /// The screen as text, a line per row.
  String get text => [for (var y = 0; y < _height; y++) lineText(y)].join('\n');

  /// The glyph word of the cell at ([x], [y]): glyph id and flags (`kWide`,
  /// `kCont`, `kUncertain`).
  int cellAt(int x, int y) => line(y).glyphAt(x);

  /// The text of the cell at ([x], [y]); empty for the trailing half of a
  /// two-column glyph.
  String cellText(int x, int y) {
    final c = cellAt(x, y);
    return (c & kCont) != 0 ? '' : glyphs.stringOf(c);
  }

  /// The style id (in [styles]) of the cell at ([x], [y]).
  StyleId styleAt(int x, int y) => StyleId(line(y).styleAt(x));

  final _painter = _Painter();

  /// Draws the screen with [canvas], its top left cell at ([x], [y]) (the
  /// canvas's translation and clip apply), shown [scrollOffset] lines back
  /// in the scrollback (on the primary screen); the screen's reverse video
  /// (DECSCNM) applied, the cursor not drawn. The cells' styles and glyphs
  /// are carried over to the canvas's tables, once each.
  ///
  /// The program's default text color is painted in [fg] and its default
  /// background in [bg] (underlines in the default color follow [fg]);
  /// [Color.defaultColor], as by default, leaves them the host terminal's.
  /// The emulator's state is not changed: what the program is told of its
  /// colors ([defaultForeground], [defaultBackground]) is set apart.
  void paint(
    Canvas canvas, {
    int x = 0,
    int y = 0,
    int scrollOffset = 0,
    Color fg = Color.defaultColor,
    Color bg = Color.defaultColor,
  }) => _painter.paint(this, canvas, x, y, scrollOffset, fg, bg);

  /// Draws [line] — a row of the screen or of the scrollback, or a copy of
  /// one, its ids in [styles] and [glyphs] — as [paint] draws each row,
  /// its first cell at ([x], [y]), the default colors in [fg] and [bg]; as
  /// many cells as the narrower of the line and the screen.
  void paintLine(
    Canvas canvas,
    TerminalLine line, {
    int x = 0,
    int y = 0,
    Color fg = Color.defaultColor,
    Color bg = Color.defaultColor,
  }) => _painter.paintLine(this, canvas, line, x, y, fg, bg);

  // ------------------------------------------------------------ writing --

  /// Takes what the program wrote; a sequence may be split across calls.
  void feed(List<int> bytes) {
    _parser.feed(bytes);
    final images = _imagesLive;
    if (images != null) {
      images.checkOverwrites(_imageScreenNow());
    }
    _sweepIfDue();
    assert(debugAssertInvariants(full: false), 'the state after feed');
  }

  /// [text] as the program would write it (UTF-8).
  void feedText(String text) => feed(utf8.encode(text));

  /// Sweeps [styles] and [glyphs] when each is due.
  void _sweepIfDue() {
    final stylesDue = styles.live > sweepFloor && styles.live > _stylesAt;
    final glyphsDue = glyphs.live > sweepFloor && glyphs.live > _glyphsAt;
    if (!stylesDue && !glyphsDue) {
      return;
    }
    // the words of every line of the screens and the scrollback
    void each(void Function(Uint64List) row) {
      for (var y = 0; y < _primary.lines.length; y++) {
        row(_primary.lines[y].words);
      }
      for (var y = 0; y < _alternate.lines.length; y++) {
        row(_alternate.lines[y].words);
      }
      for (var i = 0; i < _scrollback.length; i++) {
        row(_scrollback[i].words);
      }
    }

    if (stylesDue) {
      styles.sweepWordRows((row) {
        each(row);
        // the cells a narrow glyph in the last column covered
        row(_overWords());
      });
      // the pen's own ids may be gone: made again as text comes
      _styleDirty = true;
      _stylesAt = 2 * styles.live;
    }
    if (glyphsDue) {
      glyphs.sweepWordRows((row) {
        each(row);
        // what REP repeats
        if (_lastGlyph >= 0) {
          row(Uint64List(1)..[0] = _lastGlyph);
        }
        // what a later piece of the input may put back or continue: the
        // cells a narrow glyph in the last column covered, the glyph
        // dropped for want of room (it differs from the last one where the
        // cluster ends in a mark)
        row(_overWords());
        if (_dropGlyph >= 0) {
          row(Uint64List(1)..[0] = _dropGlyph);
        }
      });
      _glyphsAt = 2 * glyphs.live;
    }
  }

  /// [glyph] (of width [w]) is the last glyph written, by a path that does
  /// not remember what it covered ([_forgetOver]) and that leaves no
  /// cluster ended.
  @pragma('vm:prefer-inline')
  void _noteLast(int glyph, int w) {
    _lastGlyph = glyph;
    _lastWidth = w;
    _joinBroken = false;
    _forgetOver();
  }

  /// A glyph was written by a path that does not remember what it covered:
  /// what [_overCell] says is no longer what the last column held (the line
  /// at that row may be another since, and end in the same glyph).
  @pragma('vm:prefer-inline')
  void _forgetOver() {
    _overRow = -1;
  }

  /// What the print path remembers of the text before that names a place on
  /// the screen, forgotten: the cluster a mark ended, the glyph dropped
  /// for want of room (and where), the cells a narrow glyph in the last
  /// column covered. For a new size, which moves the cursor and the rows
  /// they name; [_mayJoin] is not here, a fact about the whole stream.
  void _forgetJoin() {
    _joinBroken = false;
    _dropGlyph = -1;
    _dropPos = -1;
    _overRow = -1;
  }

  /// The cell words [_overCell] and [_overLead] hold, as rows for a sweep.
  Uint64List _overWords() => _overRow < 0
      ? Uint64List(0)
      : _overLead >= 0
      ? (Uint64List(2)
          ..[0] = _overCell
          ..[1] = _overLead)
      : (Uint64List(1)..[0] = _overCell);

  /// A new size; see the class comment for what happens to the screen.
  void resize(int width, int height) {
    final w = width < 1 ? 1 : width;
    final h = height < 1 ? 1 : height;
    if (w == _width && h == _height) {
      return;
    }
    final onPrimary = !alternateScreen;
    // rows are rewrapped: no image is where it was
    _imageStore?.clear();
    var x = _x + (_pendingWrap ? 1 : 0);
    var y = _y;
    // the primary screen: rewrapped with its scrollback
    final saved = _primary.saved;
    final lines = [..._scrollback.toList(), ..._primary.lines];
    final base = _scrollback.length;
    // the blank rows below the cursor (and below the saved cursor) go
    var last = lines.length - 1;
    final keepTo = base + (onPrimary ? y : saved.y);
    while (last > keepTo && _isBlank(lines[last])) {
      last--;
    }
    final (wrapped, cl, cc) = reflow(
      lines.sublist(0, last + 1),
      w,
      base + (onPrimary ? y : saved.y),
      onPrimary ? x : saved.x,
    );
    var start = wrapped.length - h;
    if (start > cl) {
      start = cl; // the cursor's line stays on the screen
    }
    if (start < 0) {
      start = 0;
    }
    final shown = wrapped.sublist(
      start,
      start + h < wrapped.length ? start + h : wrapped.length,
    );
    while (shown.length < h) {
      shown.add(TerminalLine(w));
    }
    _primary.lines.reset(wrapped.sublist(0, start), shown);
    var pending = false;
    if (onPrimary) {
      pending = cc >= w;
      x = pending ? w - 1 : cc;
      y = cl - start;
    } else {
      saved
        ..x = cc >= w ? w - 1 : cc
        ..y = cl - start
        ..pendingWrap = cc >= w;
    }
    // the alternate screen: cut or padded, the cursor's row kept
    final alt = _alternate.lines;
    for (final line in alt) {
      line.resize(w, StyleId.base);
    }
    if (!onPrimary && y >= h) {
      alt.removeRange(0, y - h + 1);
      y = h - 1;
    }
    if (alt.length > h) {
      alt.removeRange(h, alt.length);
    }
    while (alt.length < h) {
      alt.add(TerminalLine(w));
    }
    for (final s in [_primary.saved, _alternate.saved]) {
      s
        ..x = s.x.clamp(0, w - 1)
        ..y = s.y.clamp(0, h - 1);
    }
    _width = w;
    _height = h;
    _x = x.clamp(0, w - 1);
    _y = y.clamp(0, h - 1);
    _pendingWrap = pending;
    _top = 0;
    _bottom = h;
    final tabs = Uint8List(w);
    for (var i = 8; i < w; i += 8) {
      tabs[i] = 1;
    }
    tabs.setRange(0, w < _tabs.length ? w : _tabs.length, _tabs);
    _tabs = tabs;
    _forgetJoin();
    assert(debugAssertInvariants(), 'the state after resize');
    if (mode(TerminalMode.inBandResize) && _inBandResizeKnown) {
      _reportSize();
    }
  }

  /// Tells the program the size, as in-band resize (DEC 2048) does:
  /// `CSI 48 ; rows ; cols ; height ; width t`, the last two in pixels (0
  /// where the cell's size is not known or the policy holds it back).
  void _reportSize() {
    final known = answers.cellSize;
    _reply(
      '\x1b[48;$_height;$_width;${known ? _height * cellPixelHeight : 0};'
      '${known ? _width * cellPixelWidth : 0}t',
    );
  }

  /// Answers the [ColorQueryRequested] [query] with [rgb] (0xRRGGBB).
  void answerColorQuery(ColorQueryRequested query, int rgb) {
    final c = query.index == null ? '${query.code}' : '4;${query.index}';
    _reply('\x1b]$c;${_Dispatch._colorSpec(rgb)}${query.terminator}');
  }

  /// Asserts the emulator's own state is consistent, and returns true (for
  /// `assert(debugAssertInvariants())`, which [feed] and [resize] end
  /// with): the cursor on the screen, in the last column where a wrap is
  /// pending; the scroll margins `0 <= top < bottom <= height`; both
  /// screens [height] lines of [width] cells; one tab stop per column; the
  /// saved cursors on the screen; the scrollback within its limit, its
  /// lines [width] cells wide.
  ///
  /// It checks what the emulator keeps, never the bytes a program wrote,
  /// which are clamped or ignored whatever they are.
  ///
  /// With [full] false it is O(screen): of the scrollback it checks only
  /// the lines pushed since the last check (a line keeps its width until a
  /// resize, which checks them all, or until it goes), what [feed] does
  /// per chunk; [full] checks every line, and the rows' rings through.
  @visibleForTesting
  bool debugAssertInvariants({bool full = true}) {
    assert(_width >= 1 && _height >= 1, 'size $_width x $_height');
    assert(
      _x >= 0 && _x < _width && _y >= 0 && _y < _height,
      'cursor ($_x, $_y) off the $_width x $_height screen',
    );
    assert(
      !_pendingWrap || _x == _width - 1,
      'wrap pending at column $_x of $_width',
    );
    assert(
      _top >= 0 && _top < _bottom && _bottom <= _height,
      'margins [$_top, $_bottom) of $_height rows',
    );
    assert(_tabs.length == _width, 'tab stops ${_tabs.length} for $_width');
    for (final s in [_primary, _alternate]) {
      final name = s.alternate ? 'alternate' : 'primary';
      assert(
        s.lines.length == _height,
        '$name screen has ${s.lines.length} lines of $_height',
      );
      for (var y = 0; y < s.lines.length; y++) {
        final l = s.lines[y];
        assert(
          l.width == _width,
          '$name line $y is ${l.width} cells of $_width',
        );
        assert(l.debugUsedHolds, '$name line $y written past used ${l.used}');
      }
      assert(s.lines.debugCheck(full: full), '$name screen rows');
      final v = s.saved;
      assert(
        v.x >= 0 && v.x < _width && v.y >= 0 && v.y < _height,
        '$name saved cursor (${v.x}, ${v.y}) off the screen',
      );
    }
    assert(
      identical(_screen, _primary) || identical(_screen, _alternate),
      'the screen is neither of the two',
    );
    assert(
      _scrollback.length <= _scrollback.limit,
      'scrollback ${_scrollback.length} lines over its limit '
      '${_scrollback.limit}',
    );
    final fresh = _scrollbackAdded - _invariantsAdded;
    final from = full || fresh >= _scrollback.length
        ? 0
        : _scrollback.length - fresh;
    _invariantsAdded = _scrollbackAdded;
    for (var i = from; i < _scrollback.length; i++) {
      _debugScrollbackChecked++;
      final l = _scrollback[i];
      assert(
        l.width == _width,
        'scrollback line $i is ${l.width} cells of $_width',
      );
      assert(l.debugUsedHolds, 'scrollback line $i written past ${l.used}');
    }
    return true;
  }

  var _invariantsAdded = 0;
  var _debugScrollbackChecked = 0;

  /// How many scrollback lines [debugAssertInvariants] has looked at in
  /// all, for a test to show [feed] does not look at them all each time.
  @visibleForTesting
  int get debugScrollbackChecked => _debugScrollbackChecked;

  /// The emulator's own constants for the mode bits the print and cursor
  /// paths test (`static const`, so the test is one `and`), by mode, for a
  /// test to hold each to `TerminalMode.bit`.
  @visibleForTesting
  static const Map<TerminalMode, int> debugModeBits = {
    TerminalMode.insert: _insertBit,
    TerminalMode.newLine: _newLineBit,
    TerminalMode.origin: _originBit,
    TerminalMode.autowrap: _autowrapBit,
  };

  /// Breaks one thing [debugAssertInvariants] holds, to show it bites:
  /// the cursor column, the top margin, the tab stops, the alternate
  /// screen's height or the scrollback's width, or the rows' ring: a row
  /// without a line ([deadRow]), a slot outside the ring's window pointing
  /// at one ([strayRingSlot]), two rows with one line ([sharedLine]), a
  /// line in use also free ([leakedFree]).
  @visibleForTesting
  void debugCorrupt({
    int? cursorX,
    int? top,
    bool shortTabs = false,
    bool shortAlternate = false,
    bool narrowScrollback = false,
    bool deadRow = false,
    bool strayRingSlot = false,
    bool sharedLine = false,
    bool leakedFree = false,
  }) {
    // only in a debug run: a release build has no way to corrupt
    assert(() {
      if (cursorX != null) {
        _x = cursorX;
      }
      if (top != null) {
        _top = top;
      }
      if (shortTabs) {
        _tabs = Uint8List(_width - 1);
      }
      if (shortAlternate) {
        _alternate.lines.removeLast();
      }
      if (narrowScrollback && _scrollback.length > 0) {
        _scrollback[0].resize(_width + 1, StyleId.base);
      }
      _primary.lines.debugCorrupt(
        deadRow: deadRow,
        strayRingSlot: strayRingSlot,
        sharedLine: sharedLine,
        leakedFree: leakedFree,
      );
      return true;
    }(), 'corrupting');
  }

  static bool _isBlank(TerminalLine line) =>
      !line.wrapped && line.contentWidth == 0;

  /// Back to the state of a new terminal (RIS), the scrollback cleared (as
  /// by xterm, whose RIS also clears its saved lines).
  void reset() {
    _parser.reset();
    _switchScreen(alternate: false);
    _scrollback.clear();
    _imageStore?.clear();
    for (final s in [_primary, _alternate]) {
      for (final line in s.lines) {
        line.clear(StyleId.base);
      }
      s.saved = _Saved();
      s.keyFlags
        ..clear()
        ..add(0);
    }
    _resetState();
  }

  void _resetState() {
    _x = 0;
    _y = 0;
    _pendingWrap = false;
    _top = 0;
    _bottom = _height;
    _tabs = Uint8List(_width);
    for (var i = 8; i < _width; i += 8) {
      _tabs[i] = 1;
    }
    _sgrReset();
    _link = null;
    _charsets.fillRange(0, 4, _ascii);
    _gl = 0;
    _singleShift = -1;
    final modes = _defaultModes;
    for (final m in TerminalMode.values) {
      _setMode(m, on: modes & m.bit != 0);
    }
    segmenter.mode = _textMode;
    _savedModes.clear();
    if (_cursorShape != CursorShape.terminalDefault) {
      _cursorShape = CursorShape.terminalDefault;
      _event(const CursorShapeChanged(CursorShape.terminalDefault));
    }
    _resetPalette();
    _fgSet = null;
    _bgSet = null;
    _cursorSet = null;
    _forgetJoin();
    _lastGlyph = -1;
    _lastWidth = 1;
  }

  void _resetPalette() => palette.setAll(0, defaultPalette);

  // -------------------------------------------------------------- input --

  /// Sends [key] as the program's modes want it: in its kitty keyboard
  /// protocol flags ([keyboardFlags], [kittyKeySequence]) where it set
  /// any that change the keys, else as xterm does ([keySequence]); false
  /// when it sends nothing (a release the program doesn't hear of).
  bool sendKey(KeyEvent key) {
    final flags = keyboardFlags;
    final s = flags & _kittyKeys != 0
        ? kittyKeySequence(key, flags)
        : keySequence(
            key,
            cursorKeys: mode(TerminalMode.cursorKeys),
            newLine: mode(TerminalMode.newLine),
            keypad: mode(TerminalMode.keypad),
          );
    if (s == null) {
      return false;
    }
    _send(utf8.encode(s));
    return true;
  }

  /// The kitty flags that change what keys send: disambiguate, event
  /// types, all keys as escape codes.
  static const int _kittyKeys = 1 | 2 | 8;

  /// Sends [text] as typed.
  void sendText(String text) => _send(utf8.encode(text));

  /// Sends [text] as pasted (bracketed when the program asked).
  void sendPaste(String text) => _send(
    utf8.encode(
      pasteSequence(text, bracketed: mode(TerminalMode.bracketedPaste)),
    ),
  );

  /// Sends a focus change when the program asked for them; false when it
  /// didn't.
  bool sendFocus({required bool focused}) {
    if (!mode(TerminalMode.focus)) {
      return false;
    }
    _send(utf8.encode(focused ? '\x1b[I' : '\x1b[O'));
    return true;
  }

  /// Sends [event] (cell coordinates on this screen) as the program's mouse
  /// modes want it; false when the program doesn't hear of it, and the
  /// mouse is the host's. On the alternate screen with mode 1007 the wheel
  /// of an untracked mouse goes as arrow keys.
  bool sendMouse(MouseEvent event) {
    final protocol = mouseProtocol;
    if (protocol == MouseProtocol.off) {
      if (alternateScreen &&
          mode(TerminalMode.alternateScroll) &&
          (event.kind == MouseKind.wheelUp ||
              event.kind == MouseKind.wheelDown)) {
        return sendKey(
          KeyEvent(
            event.kind == MouseKind.wheelUp ? KeyCode.up : KeyCode.down,
          ),
        );
      }
      return false;
    }
    final pixels =
        mode(TerminalMode.mousePixels) &&
        cellPixelWidth > 0 &&
        cellPixelHeight > 0;
    final bytes = mouseSequence(
      event,
      protocol,
      mouseEncoding,
      cellWidth: pixels ? cellPixelWidth : 0,
      cellHeight: pixels ? cellPixelHeight : 0,
    );
    if (bytes == null) {
      return false;
    }
    _send(Uint8List.fromList(bytes));
    return true;
  }

  /// Answers a [ClipboardRead] with [text] from [selection].
  void answerClipboard(String selection, String text) => _reply(
    '\x1b]52;$selection;${base64.encode(utf8.encode(text))}\x1b\\',
  );

  void _send(List<int> bytes) =>
      onOutput?.call(bytes is Uint8List ? bytes : Uint8List.fromList(bytes));

  void _reply(String s) => _send(utf8.encode(s));

  void _event(TerminalEvent e) => onEvent?.call(e);

  // A string the parser skips whole, told to [onUnsupported] only: under
  // [strict] such a string has always been skipped.
  void _ignoredString(int introducer, int first) {
    final hook = onUnsupported;
    if (hook == null) {
      return;
    }
    hook(
      UnsupportedSequence(
        UnsupportedKind.string,
        finalByte: introducer,
        text: first < 0x20 ? '' : String.fromCharCode(first),
      ),
    );
  }

  // An unknown sequence, told to [onUnsupported] and, with [strict], thrown.
  // The arguments are the parts the parser had, none of them built into
  // anything until a hook or [strict] asks: with neither it returns at once,
  // and the call allocates nothing.
  void _unknown(
    UnsupportedKind kind, {
    int prefix = 0,
    int intermediates = 0,
    int finalByte = 0,
    VtParams? params,
    int number = -1,
    bool private = false,
    Uint8List? data,
    int length = 0,
  }) {
    final hook = onUnsupported;
    if (hook == null && !strict) {
      return;
    }
    final sequence = UnsupportedSequence(
      kind,
      prefix: prefix == 0 ? '' : String.fromCharCode(prefix),
      intermediates: String.fromCharCodes([
        if (intermediates & 0xFF != 0) intermediates & 0xFF,
        if (intermediates > 0xFF) intermediates >> 8,
      ]),
      finalByte: finalByte,
      params: params == null
          ? const []
          : [for (var i = 0; i < params.length; i++) params.values[i]],
      number: number,
      private: private,
      text: data == null ? '' : String.fromCharCodes(data, 0, length),
    );
    hook?.call(sequence);
    if (strict) {
      throw FormatException('unsupported sequence: ${sequence.description}');
    }
  }

  // -------------------------------------------------------------- modes --

  void _setMode(TerminalMode m, {required bool on}) {
    if (mode(m) == on) {
      return;
    }
    _modes = on ? _modes | m.bit : _modes & ~m.bit;
    _event(ModeChanged(m, enabled: on));
  }

  static const List<TerminalMode> _mouseModes = [
    TerminalMode.mouseX10,
    TerminalMode.mouseButtons,
    TerminalMode.mouseDrags,
    TerminalMode.mouseMotion,
  ];
  static const List<TerminalMode> _mouseEncodings = [
    TerminalMode.mouseUtf8,
    TerminalMode.mouseSgr,
    TerminalMode.mouseUrxvt,
  ];

  /// DECSET / DECRST of private mode [code].
  void _privateMode(int code, {required bool on}) {
    if (!_recognises(code)) {
      _unknown(
        UnsupportedKind.mode,
        number: code,
        private: true,
        finalByte: on ? 0x68 : 0x6C,
      );
      return;
    }
    switch (code) {
      case 47:
        _switchScreen(alternate: on);
        return;
      case 1047:
        if (on) {
          _switchScreen(alternate: true);
        } else if (alternateScreen) {
          _clearScreen(_alternate);
          _switchScreen(alternate: false);
        }
        return;
      case 1048:
        on ? _saveCursor() : _restoreCursor();
        return;
      case 1049:
        if (on) {
          if (!alternateScreen) {
            _saveCursor();
            _switchScreen(alternate: true);
            _clearScreen(_alternate);
          }
        } else if (alternateScreen) {
          _switchScreen(alternate: false);
          _restoreCursor();
        }
        return;
    }
    final m = TerminalMode.of(code, private: true);
    if (m == null) {
      if (!_ignoredModes.contains(code)) {
        _unknown(
          UnsupportedKind.mode,
          number: code,
          private: true,
          finalByte: on ? 0x68 : 0x6C,
        );
      }
      return;
    }
    _applyMode(m, on: on);
  }

  /// Private modes known and left reset, DECRQM 4 (permanently reset): 132
  /// columns and what allows them (3, 40), smooth scrolling (4), reverse
  /// wraparound (45), highlight tracking (1001), the meta and keypad variants
  /// of xterm (1034 to 1043, 1070), and the DEC modes of printing (18, 19),
  /// Hebrew keyboards and national replacement sets (35, 42), horizontal
  /// cursor coupling (60) and the backspace key (67), whose reset state is
  /// what twk_term does: it prints nothing, has one character set per
  /// designation and sends DEL for Backspace. The state is told; setting one
  /// changes nothing.
  static const _ignoredModes = {
    3, 4, 18, 19, 35, 40, 42, 45, 60, 67, 1001, 1034, 1035, 1036, 1037, //
    1039, 1042, 1043, 1070, //
  };

  /// ANSI modes known and left reset, DECRQM 4: the keyboard action (KAM,
  /// 2) never locks it, the send/receive mode (SRM, 12) never echoes locally,
  /// and the rest are the controls of terminals with a printer, forms or a
  /// character-oriented transfer: GATM 1, SRTM 5, VEM 7, HEM 10, PUM 11,
  /// FEAM 13, FETM 14, MATM 15, TTM 16, SATM 17, TSM 18, EBM 19.
  static const _ignoredAnsiModes = {
    1, 2, 5, 7, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, //
  };

  void _applyMode(TerminalMode m, {required bool on}) {
    if (_mouseModes.contains(m)) {
      // one of them at a time; any of them reset turns tracking off
      for (final other in _mouseModes) {
        _setMode(other, on: on && other == m);
      }
    } else if (_mouseEncodings.contains(m)) {
      for (final other in _mouseEncodings) {
        _setMode(other, on: on && other == m);
      }
    } else if (m == TerminalMode.alternateScreen) {
      _privateMode(1049, on: on);
    } else {
      if (m == TerminalMode.graphemeClustering) {
        segmenter.mode = on ? TextMode.graphemes : TextMode.legacy;
      }
      final was = mode(m);
      _setMode(m, on: on);
      if (m == TerminalMode.inBandResize && on && !was) {
        _reportSize();
      }
      if (m == TerminalMode.origin) {
        _moveTo(0, 0);
      }
    }
  }

  /// The DECRQM value of private mode [code].
  int _privateModeValue(int code) {
    if (!_recognises(code)) {
      return 0;
    }
    if (code == 47 || code == 1047) {
      return alternateScreen ? 1 : 2;
    }
    if (code == 1048) {
      // save and restore the cursor: a command, always ready to be set
      return 2;
    }
    final m = TerminalMode.of(code, private: true);
    if (m == null) {
      return _ignoredModes.contains(code) ? 4 : 0;
    }
    return mode(m) ? 1 : 2;
  }

  /// The DECRQM value of ANSI mode [code].
  int _ansiModeValue(int code) {
    final m = TerminalMode.of(code, private: false);
    if (m == null) {
      return _ignoredAnsiModes.contains(code) ? 4 : 0;
    }
    return mode(m) ? 1 : 2;
  }

  void _switchScreen({required bool alternate}) {
    if (alternateScreen == alternate) {
      return;
    }
    // the cursor and its pending wrap go with the program to the other
    // screen, as in xterm and Alacritty: DECSC there saves them
    _screen = alternate ? _alternate : _primary;
    _setMode(TerminalMode.alternateScreen, on: alternate);
    _imageStore?.screenSwitched(alternate: alternate);
  }

  void _clearScreen(_Screen s) {
    for (final line in s.lines) {
      line.clear(_eraseStyleNow);
    }
  }

  // ---------------------------------------------------------------- SGR --

  void _sgrReset() {
    _fg = Color.defaultColor;
    _bg = Color.defaultColor;
    _ul = Color.defaultColor;
    _attrs = 0;
    _styleDirty = true;
  }

  @pragma('vm:prefer-inline')
  StyleId get _styleNow {
    if (_styleDirty) {
      _updateStyle();
    }
    return _style;
  }

  @pragma('vm:prefer-inline')
  StyleId get _eraseStyleNow {
    if (_styleDirty) {
      _updateStyle();
    }
    if (_eraseDirty) {
      // erased cells take the background alone (BCE)
      _eraseStyle = _bg.isDefault ? StyleId.base : styles.style(bg: _bg);
      _eraseDirty = false;
    }
    return _eraseStyle;
  }

  void _updateStyle() {
    _style = styles.style(
      fg: _fg,
      bg: _bg,
      attrs: _attrs,
      underlineColor: _ul,
      link: _link,
    );
    _styleDirty = false;
    _eraseDirty = true;
  }

  /// [_eraseStyle] is to be made again from the pen, once it is needed.
  var _eraseDirty = true;

  // ----------------------------------------------------------- printing --

  @pragma('vm:prefer-inline')
  bool get _autowrap => _modes & _autowrapBit != 0;
  static const int _autowrapBit = 1 << 5; // TerminalMode.autowrap.bit
  static const int _insertBit = 1 << 0; // TerminalMode.insert.bit

  /// CR or LF, as [VtHandler.execute] takes them.
  @pragma('vm:prefer-inline')
  void _lineControl(int b) {
    if (b == 0x0D) {
      _x = 0;
    } else {
      _index();
      if (_modes & _newLineBit != 0) {
        _x = 0;
      }
    }
    _pendingWrap = false;
  }

  static const int _newLineBit = 1 << 1; // TerminalMode.newLine.bit
  static const int _originBit = 1 << 4; // TerminalMode.origin.bit

  /// Whether text is mapped through a character set (a charset other than
  /// ASCII in GL, or a single shift due): it goes the way [_mapCharset] says.
  @pragma('vm:prefer-inline')
  bool get _mapsText => _charsets[_gl] != _ascii || _singleShift >= 0;

  /// Whether ASCII text may join the glyph before it: only in graphemes mode
  /// (a Prepend), and only once a glyph that may join what follows was
  /// printed.
  @pragma('vm:prefer-inline')
  bool get _textMayJoin => _mayJoin && segmenter.mode != TextMode.legacy;

  /// Whether the glyph left of the cursor may join what follows (a Prepend):
  /// the text after it goes the way text goes ([_printText]).
  @pragma('vm:prefer-inline')
  bool _leftJoinsNext() {
    final left = _joinCell();
    return left >= 0 && (_screen.lines[_y].words[left] & kUncertain) != 0;
  }

  /// One character, then an ESC or the chunk's end (the mark of a
  /// cursor-addressed UI), written without [_printAscii]'s loop and its
  /// set-up (a line end stays with the loop, which goes on over the lines):
  /// false, nothing written, where a wrap is pending, insert mode or another
  /// charset is on, or a join is possible.
  @pragma('vm:never-inline')
  bool _printOne(int c) {
    final x0 = _x;
    final w = _width;
    if (_pendingWrap || _modes & _insertBit != 0 || _mapsText || _textMayJoin) {
      return false;
    }
    final hi = packCell(0, _styleNow.value);
    final line = _screen.lines[_y];
    final words = line.wordsFrom(x0);
    if (x0 > 0 && (words[x0] & kCont) != 0) {
      words[x0 - 1] = kBlank | hi;
    }
    words[x0] = c | hi;
    final x1 = x0 + 1;
    line.wrote(x1);
    _noteLast(c, 1);
    if (x1 < w) {
      if ((words[x1] & kCont) != 0) {
        line.setGlyph(x1, kBlank);
      }
      _x = x1;
    } else {
      _pendingWrap = true; // as the loop leaves it, whatever DECAWM says
    }
    return true;
  }

  /// [_printAscii] where [start] is the last character of the run before an
  /// ESC or the end of the chunk.
  @pragma('vm:never-inline')
  int _printAsciiOne(Uint8List data, int start, int end) =>
      _printOne(data[start]) ? start + 1 : _printAscii(data, start, end);

  int _printAscii(Uint8List data, int start, int end) {
    if (_mapsText || _modes & _insertBit != 0) {
      var i = start;
      var fresh = true; // text starts here: it may join the glyph before
      for (; i < end; i++) {
        final b = data[i];
        if (b < 0x20) {
          if (b != 0x0D && b != 0x0A) {
            break;
          }
          _lineControl(b);
          fresh = true;
        } else if (b < 0x7F) {
          if (fresh) {
            fresh = false;
            // as the fast way below: after a glyph that joins what follows
            // (a Prepend) the first character goes the way text goes
            if (_textMayJoin && _leftJoinsNext()) {
              _printText(String.fromCharCode(b));
              continue;
            }
          }
          if (i + 1 < end &&
              data[i + 1] >= 0x80 &&
              _joinsBefore(data, i + 1, end)) {
            return i; // it goes with what joins it
          }
          _putGlyph(_mapCharset(b), 1);
        } else {
          break;
        }
      }
      return i;
    }
    final w = _width;
    var i = start;
    // the pen's word, the same for the whole call (no SGR comes in it),
    // once a character needs it: its style id shifted ([packCell])
    var hi = -1;
    var fresh = true; // text starts here: it may join the glyph before
    // the cursor's row, once known: a line feed that scrolls hands over the
    // row it blanked, the one the cursor is on then; whatever else may
    // move rows or the cursor (a wrap, text through [_printText]) forgets it
    TerminalLine? row;
    while (i < end) {
      final b0 = data[i];
      if (b0 < 0x20) {
        if (b0 != 0x0D && b0 != 0x0A) {
          break;
        }
        if (b0 == 0x0D) {
          _x = 0;
          // CR LF, the pair most output ends its lines with, in one turn
          if (i + 1 >= end || data[i + 1] != 0x0A) {
            _pendingWrap = false;
            i++;
            fresh = true;
            continue;
          }
          i++;
        }
        if (_y == _bottom - 1) {
          row = _scrollUp(1);
        } else if (_y < _height - 1) {
          _y++;
          row = null;
        }
        if (_modes & _newLineBit != 0) {
          _x = 0;
        }
        _pendingWrap = false;
        i++;
        fresh = true;
        continue;
      }
      if (b0 >= 0x7F) {
        break;
      }
      if (fresh) {
        fresh = false;
        // only in graphemes mode does ASCII join a glyph before it (a
        // Prepend); in legacy mode a cluster takes in no character of width
        if (_textMayJoin && _leftJoinsNext()) {
          // a glyph that joins what follows (a Prepend): the first
          // character goes the way text goes, as in one write with it
          _printText(String.fromCharCode(b0));
          row = null;
          i++;
          fresh = true;
          continue;
        }
      }
      if (_pendingWrap) {
        if (_autowrap) {
          _wrap();
          row = null;
        } else {
          if (i + 1 < end &&
              data[i + 1] >= 0x80 &&
              _joinsBefore(data, i + 1, end)) {
            // one character that goes with what joins it, the cursor still
            // on the glyph before: the next call's, as it was
            break;
          }
          _pendingWrap = false;
        }
      }
      if (hi < 0) {
        hi = packCell(0, _styleNow.value);
      }
      final line = row ??= _screen.lines[_y];
      final x0 = _x;
      final words = line.wordsFrom(x0);
      if (x0 > 0 && (words[x0] & kCont) != 0) {
        words[x0 - 1] = kBlank | hi; // as erasing it whole would ([_putGlyph])
      }
      // the text up to a control or the edge, each character written once
      // the next is known not to join it
      final stop = end - i > w - x0 ? i + w - x0 : end;
      // a run of one (a short line) without the call
      var k = i + 1 < stop && data[i + 1] >= 0x20 && data[i + 1] < 0x7F
          ? copyAscii(data, i, stop, words, x0, hi)
          : i;
      var x = x0 + k - i;
      final pend = data[k];
      k++;
      if (k < end && data[k] >= 0x80 && _joinsBefore(data, k, end)) {
        k--; // the last goes with what joins it
        if (k == i) {
          // the only one: none written, the cluster is the next call's (a
          // narrow one, from an ASCII base, where a wrap was due anyway)
          break;
        }
      } else {
        words[x] = pend | hi;
        x++;
      }
      line.wrote(x);
      final x1 = x;
      if (x1 < w && (words[x1] & kCont) != 0) {
        line.setGlyph(x1, kBlank);
      }
      i = k;
      // the last glyph, as [_flushLast] keeps it, in the fields at once:
      // fewer values live across the loop
      _noteLast(data[k - 1], 1);
      if (x1 >= w) {
        _x = w - 1;
        // pending whatever DECAWM says, as xterm: the next character wraps
        // only if autowrap is on then
        _pendingWrap = true;
        if (!_autowrap) {
          // the rest of the text overwrites the last column
          while (i < end && data[i] >= 0x20 && data[i] < 0x7F) {
            i++;
          }
          if (i > k &&
              i < end &&
              data[i] >= 0x80 &&
              _joinsBefore(data, i, end)) {
            i--;
          }
          if (i > k) {
            final last = data[i - 1];
            _lastGlyph = last;
            words[w - 1] = last | hi;
          }
        }
      } else {
        _x = x1;
      }
    }
    return i;
  }

  /// Whether the character at [k] (a byte beyond ASCII) joins the one
  /// before it: of no width in legacy mode, anything from U+0300 on
  /// (which the full scan judges) in graphemes mode.
  bool _joinsBefore(Uint8List data, int k, int end) {
    final cp = utf8At(data, k, end);
    if (cp < 0x300) {
      return false;
    }
    if (segmenter.mode != TextMode.legacy) {
      return true;
    }
    return (widthProperty(cp) & 3) == 0 && !_isControl(cp);
  }

  int _mapCharset(int c) {
    var set = _charsets[_gl];
    if (_singleShift >= 0) {
      set = _charsets[_singleShift];
      _singleShift = -1;
    }
    if (set == _decGraphics && c >= 0x5F && c <= 0x7E) {
      return _decGraphicsMap[c - 0x5F];
    }
    if (set == _uk && c == 0x23) {
      return 0xA3;
    }
    return c;
  }

  /// Text beyond ASCII straight from UTF-8 ([VtHandler.printUtf8]), in
  /// legacy mode: a character with width is a cell of its own unless a
  /// character of no width follows it, which joins it. Such a pair, and
  /// anything else the decoding cannot settle here, it leaves to
  /// [_printUnits].
  int _printUtf8(Uint8List data, int start, int end) {
    if (segmenter.mode != TextMode.legacy || _mapsText) {
      return start;
    }
    var i = start;
    final b0 = data[i];
    // an ASCII character here is a cluster's base, the marks after it
    var cp = b0 < 0x80
        ? (b0 >= 0x20 && b0 < 0x7F ? b0 : -1)
        : utf8At(data, i, end);
    if (cp >= 0x80 && (widthProperty(cp) & 3) == 0) {
      // marks first: they join the glyph left of the cursor
      i = _joinMarks(data, i, end, cp);
      if (i == start) {
        return start;
      }
      cp = i < end ? utf8At(data, i, end) : -1;
    }
    final amb = segmenter.ambiguousWidth;
    // the tables in locals: a top-level final is checked at each read
    final wt = _wt ??= widthTableDirect;
    final st = _st ??= segmentationTableDirect;
    final rt1 = _rt1 ??= runTable1;
    final width = _width;
    // the pen's word ([packCell]), once a glyph needs it: no SGR comes in
    // the call
    var hi = -1;
    // the general way: insert mode, a wrap pending, a wide glyph at the end
    final slow = _modes & _insertBit != 0;
    var wp = cp >= 0 ? (cp < directLimit ? wt[cp] : widthProperty(cp)) : 0;
    var lastGlyph = -1;
    var lastW = 0;
    TerminalLine? row; // the cursor's, while it stays on it
    while (cp >= 0) {
      var w = wp & 3;
      if (w == 0 || _isControlIn(st, cp)) {
        break; // a mark with nothing to join here, a control (C1, SHY)
      }
      // a run of characters of one width, each a cluster of its own and
      // sure of its width (no emoji): written by [fillRun] as long as the
      // next is one of them too (it may not join the one before); a wrap
      // pending is the cursor on the last column, which the width test
      // below turns away
      if (cp >= 0x80 &&
          !slow &&
          cp < directLimit &&
          (st[cp] & 0x0F) == gcbOther &&
          _x + (w == 3 ? amb : w) < width) {
        if (hi < 0) {
          hi = packCell(0, _styleNow.value);
        }
        final line = row ??= _screen.lines[_y];
        final words = line.words;
        final j = fillRun(
          data,
          i,
          end,
          cp,
          width,
          amb == 2 ? runTable2 : rt1,
          words,
          _x,
          hi,
          _run,
        );
        if (j > i) {
          final run = _run;
          final x = run.x;
          if (x < width && (words[x] & kCont) != 0) {
            line.setGlyph(x, kBlank);
          }
          line.touch(x);
          _x = x;
          if (run.uncertain) {
            _mayJoin = true; // a glyph that may join what follows
          }
          lastGlyph = run.last;
          lastW = run.lastWidth;
          i = j;
          cp = run.cp; // the first left unwritten, below directLimit
          wp = wt[cp];
          w = wp & 3;
        }
      }
      // the cluster: the character, then those of no width after it
      var n = i + utf8Length(cp);
      var count = 1;
      var units = 0;
      var next = -1;
      var nwp = 0;
      while (n < end && data[n] >= 0x80) {
        next = utf8At(data, n, end);
        if (next < 0) {
          break;
        }
        nwp = next < directLimit ? wt[next] : widthProperty(next);
        if ((nwp & 3) != 0 || _isControlIn(st, next)) {
          break;
        }
        if (count == 1) {
          units = _putUnits(_units, 0, cp);
        }
        if (!_roomFor(units, 2)) {
          _lastFromUtf8(lastGlyph, lastW);
          return i; // a very long cluster: the String way
        }
        units = _putUnits(_units, units, next);
        count++;
        n += utf8Length(next);
        next = -1;
      }
      if (next < 0 && n + 1 < end) {
        // one ASCII character between others, as in text with emoji in
        // it, here rather than through the parser and back; a run of them
        // is left to [_printAscii]
        final b = data[n];
        if (b >= 0x20 && b < 0x7F && data[n + 1] >= 0x80) {
          next = b;
          nwp = wt[b];
        }
      }
      if (w == 3) {
        w = amb;
      }
      var glyph = count == 1 ? cp : glyphs.internUnits(_units, 0, units);
      // Emoji or Emoji_Presentation beyond Latin-1, or an Emoji with more
      // after it: terminals differ
      if ((cp > 0xFF && (wp & 0x0C) != 0) || (count > 1 && (wp & 0x08) != 0)) {
        glyph |= kUncertain;
        _mayJoin = true;
      }
      final x = _x;
      if (slow ||
          _pendingWrap ||
          (w == 2 && x >= width - 1) ||
          // a glyph in the last column that no wrap follows keeps what it
          // covers: [_putGlyph]
          (x == width - 1 && (_modes & _autowrapBit == 0 || width < 2))) {
        _lastFromUtf8(lastGlyph, lastW);
        lastGlyph = -1;
        _putGlyph(glyph, w);
        if (count > 1) {
          _lastGlyph = -1; // it ends in a mark: REP repeats nothing
        }
        row = null; // it may have wrapped
      } else {
        // [_putGlyph]'s common case
        if (hi < 0) {
          hi = packCell(0, _styleNow.value);
        }
        final line = row ??= _screen.lines[_y];
        final words = line.words;
        if (x > 0 && (words[x] & kCont) != 0) {
          words[x - 1] = kBlank | hi; // as erasing it whole would
        }
        final e = x + w;
        if (e < width && (words[e] & kCont) != 0) {
          line.setGlyph(e, kBlank);
        }
        if (w == 2) {
          words[x] = glyph | kWide | hi;
          words[x + 1] = kCont | hi;
        } else {
          words[x] = glyph | hi;
        }
        line.touch(e);
        if (e >= width) {
          _x = width - 1;
          _pendingWrap = true;
        } else {
          _x = e;
        }
        // -2: it ends in a mark, which REP repeats nothing of
        lastGlyph = count > 1 ? -2 : glyph;
        lastW = w;
      }
      i = n;
      cp = next;
      wp = nwp;
    }
    _lastFromUtf8(lastGlyph, lastW);
    return i;
  }

  /// The last glyph [_printUtf8] put in itself, on the cursor's row: none
  /// where [glyph] is -1, a mark REP does not repeat where it is -2.
  @pragma('vm:prefer-inline')
  void _lastFromUtf8(int glyph, int w) {
    if (glyph == -1) {
      return;
    }
    _noteLast(glyph < 0 ? -1 : glyph, w);
  }

  /// UTF-16 of a cluster being read, for [GlyphTable.internUnits].
  var _units = Uint16List(32);

  /// [_units] with room for [need] more past [at], up to 256 in all:
  /// false beyond.
  bool _roomFor(int at, int need) {
    if (at + need <= _units.length) {
      return true;
    }
    if (at + need > 256) {
      return false;
    }
    _units = Uint16List(256)..setRange(0, at, _units);
    return true;
  }

  @pragma('vm:prefer-inline')
  static int _putUnits(Uint16List u, int at, int cp) {
    if (cp < 0x10000) {
      u[at] = cp;
      return at + 1;
    }
    final v = cp - 0x10000;
    u[at] = 0xD800 + (v >> 10);
    u[at + 1] = 0xDC00 + (v & 0x3FF);
    return at + 2;
  }

  /// [_isControl] with the segmentation table in a local.
  @pragma('vm:prefer-inline')
  static bool _isControlIn(Uint8List st, int cp) =>
      _isControlBreak(cp < directLimit ? st[cp] : segmentationProperty(cp));

  /// Whether a segmentation byte ([segmentationProperty]) is of a control.
  @pragma('vm:prefer-inline')
  static bool _isControlBreak(int property) {
    final g = property & 0x0F;
    return g == gcbControl || g == gcbCR || g == gcbLF;
  }

  // The table of ambiguousWidth 2 is built on its first use, not here.
  // The tables are shared and built on first use: set by the first text
  // beyond ASCII, so a program of ASCII alone never pays for them.
  Uint8List? _rt1;
  Uint8List? _wt;
  Uint8List? _st;

  /// Whether the unicode tables of the text path are read yet: not before
  /// the first character beyond ASCII.
  @visibleForTesting
  bool get unicodeTablesRead => _wt != null;

  /// Where [fillRun] left the cursor, one object for the emulator.
  final _run = RunEnd();

  static bool _isControl(int cp) => _isControlBreak(segmentationProperty(cp));

  /// Characters of no width at [i] ([cp] the first) joined to the glyph
  /// left of the cursor, where that is one character that is sure of its
  /// width ([_joinLeft]'s case of a mark after a letter); returns the index
  /// after them, [i] where it leaves them to [_joinLeft].
  int _joinMarks(Uint8List data, int i, int end, int cp) {
    if (cp < 0x300 || _isControl(cp)) {
      return i;
    }
    final px = _joinCell();
    if (px < 0) {
      return i;
    }
    final line = _screen.lines[_y];
    final cell = line.glyphAt(px);
    final base = cell & kGlyphMask;
    if ((cell & kUncertain) != 0 ||
        base >= kFirstInterned ||
        _isControl(base)) {
      return i; // a control takes nothing in
    }
    var units = _putUnits(_units, 0, base);
    final first = units;
    var n = i;
    var c = cp;
    while (true) {
      if (units - first > 30) {
        return i; // more than [_joinLeft] takes: its way
      }
      units = _putUnits(_units, units, c);
      n += utf8Length(c);
      if (n >= end || data[n] < 0x80) {
        break;
      }
      c = utf8At(data, n, end);
      if (c < 0 || (widthProperty(c) & 3) != 0 || _isControl(c)) {
        break;
      }
    }
    var glyph = glyphs.internUnits(_units, 0, units);
    final wp = widthProperty(base);
    if ((base > 0xFF && (wp & 0x0C) != 0) || (wp & 0x08) != 0) {
      glyph |= kUncertain;
      _mayJoin = true;
    }
    final wide = (cell & kWide) != 0;
    line
      ..setGlyph(px, wide ? glyph | kWide : glyph)
      ..touch(px + 1);
    _lastGlyph = -1; // the last character is a mark: REP repeats nothing
    return n;
  }

  /// Text beyond ASCII as code units ([VtHandler.printUnits]): each
  /// cluster of one code unit put straight into the cells, a String made
  /// only from the first that is not one on.
  void _printUnits(Uint16List u, int n) {
    if (_mapsText) {
      _printText(String.fromCharCodes(u, 0, n));
      return;
    }
    // what may join the cell left of the cursor goes as a String
    final px = _joinCell();
    if (px < 0 && _dropGlyph >= 0 && _joinBroken) {
      // right after a wide glyph dropped for want of room: what continues
      // it is dropped too
      _printText(String.fromCharCodes(u, 0, n));
      return;
    }
    if (px >= 0) {
      final cell = _screen.lines[_y].glyphAt(px);
      final c0 = u[0];
      final bool apart;
      if (segmenter.mode == TextMode.legacy) {
        // a legacy cluster takes in only code points of no width
        var cp = c0;
        if (c0 >= 0xD800 && c0 <= 0xDBFF && n > 1) {
          final lo = u[1];
          if (lo >= 0xDC00 && lo <= 0xDFFF) {
            cp = 0x10000 + ((c0 - 0xD800) << 10) + (lo - 0xDC00);
          }
        }
        apart = (widthProperty(cp) & 3) != 0;
      } else {
        apart =
            (cell & kUncertain) == 0 &&
            (c0 < 0x300 ||
                (c0 < 0xD800 || c0 > 0xDFFF) &&
                    (segmentationProperty(c0) & 0x0F) == gcbOther &&
                    (widthProperty(c0) & 3) != 0);
      }
      if (!apart) {
        _printText(String.fromCharCodes(u, 0, n));
        return;
      }
    }
    final scan = _scan;
    final seg = segmenter;
    for (var i = 0; i < n;) {
      if (!seg.scanUnits(u, i, n, scan)) {
        _printText(String.fromCharCodes(u, i, n));
        return;
      }
      final start = i;
      i = scan.end;
      final w = scan.width;
      if (w == 0) {
        // a mark after the format characters kept in the cell joins it (a
        // ZWJ or ZWNJ too, as it does when the feed is cut before it)
        // ([_joinLeft] scans on: what [scan] held is read first)
        final first = scan.first;
        i = _afterNoWidth(
          start,
          i,
          first,
          scan.length == 1 && _isControl(first)
              ? 0
              : _joinLeft(String.fromCharCodes(u, start, n)),
        );
        continue;
      }
      _putScanned(
        scan.length == 1 ? scan.first : glyphs.internUnits(u, start, i),
        w,
      );
      if (scan.length > 1 && _zeroWidthUnit(u[i - 1], i > 1 ? u[i - 2] : 0)) {
        _lastGlyph = -1; // the cluster ends in a mark: REP repeats nothing
      }
    }
  }

  /// Where the text goes on after a cluster of no width that [_scan] read
  /// from [start] to [end], and [taken] code units of which [_joinLeft] put
  /// in the cell before (0 where it took none; it takes none of a control):
  /// the code units it took, else a format character kept in the cell
  /// ([_joinZeroWidth]; a mark after it, in a cluster of no width, is read
  /// on its own, as when cut after it), else [end], the cluster ended (a
  /// control, a mark without a base, a zero-width character).
  @pragma('vm:prefer-inline')
  int _afterNoWidth(int start, int end, int first, int taken) {
    if (taken > 0) {
      return start + taken;
    }
    if (_joinZeroWidth(first)) {
      return start + 1;
    }
    _endCluster();
    return end;
  }

  /// Prints the cluster [_scan] read, of width [w] and [glyph] (marked as
  /// one that may join what follows where it does).
  @pragma('vm:prefer-inline')
  void _putScanned(int glyph, int w) {
    final scan = _scan;
    if (scan.uncertain || scan.joinsNext) {
      _mayJoin = true;
      _putGlyph(glyph | kUncertain, w);
    } else {
      _putGlyph(glyph, w);
    }
  }

  /// Whether the code point ending at a code unit [last] (its leading
  /// surrogate [before], where [last] is a trailing one) takes no width.
  static bool _zeroWidthUnit(int last, int before) {
    var cp = last;
    if (last >= 0xDC00 &&
        last <= 0xDFFF &&
        before >= 0xD800 &&
        before <= 0xDBFF) {
      cp = 0x10000 + ((before - 0xD800) << 10) + (last - 0xDC00);
    }
    return (widthProperty(cp) & 3) == 0;
  }

  void _printText(String text) {
    var s = text;
    if (_mapsText) {
      final sb = StringBuffer();
      for (var i = 0; i < s.length; i++) {
        final c = s.codeUnitAt(i);
        sb.writeCharCode(c >= 0x20 && c < 0x7F ? _mapCharset(c) : c);
      }
      s = sb.toString();
    }
    var i = _joinLeft(s);
    final scan = _scan;
    while (i < s.length) {
      final start = i;
      segmenter.scan(s, i, scan);
      i = scan.end;
      final w = scan.width;
      if (w == 0) {
        // a mark after the format characters kept in the cell joins it (a
        // ZWJ or ZWNJ too, as it does when the feed is cut before it)
        // ([_joinLeft] scans on: what [scan] held is read first)
        final first = scan.first;
        i = _afterNoWidth(
          start,
          i,
          first,
          scan.length == 1 && _isControl(first)
              ? 0
              : _joinLeft(s.substring(start)),
        );
        continue;
      }
      if (scan.length > 1 &&
          (widthProperty(scan.first) & 3) == 0 &&
          !_isControl(scan.first)) {
        // a cluster that begins with a mark and gets its width from a later
        // piece (a VS16, then a skin tone): the mark has no base here, as it
        // has none when the feed is cut after it, and is taken or dropped
        // alone; the rest is read as a cluster of its own
        final one = scan.first > 0xFFFF ? 2 : 1;
        final taken = _joinLeft(s.substring(start));
        if (taken > 0) {
          i = start + taken;
        } else {
          i = start + one;
          _endCluster();
        }
        continue;
      }
      _putScanned(
        scan.length == 1 ? scan.first : glyphs.intern(s, start, i),
        w,
      );
      if (scan.length > 1 &&
          _zeroWidthUnit(
            s.codeUnitAt(i - 1),
            i > 1 ? s.codeUnitAt(i - 2) : 0,
          )) {
        _lastGlyph = -1; // the cluster ends in a mark: REP repeats nothing
      }
    }
  }

  /// Whether [cp] is a format character (Unicode category Cf) that takes no
  /// width and, though the segmentation tables call it a control, is kept
  /// in the cell left of the cursor, as Ghostty and Alacritty keep it:
  /// U+200B to U+200F, the bidi controls U+202A to U+202E and U+2060 to
  /// U+206F, U+180E, U+FEFF, the interlinear annotation marks. (xterm drops
  /// them; U+2028 and U+2029, which it does not know either, nothing keeps.)
  static bool _isFormatting(int cp) =>
      cp == 0xFEFF ||
      cp == 0x180E ||
      (cp >= 0x200B && cp <= 0x200F) ||
      (cp >= 0x202A && cp <= 0x202E) ||
      (cp >= 0x2060 && cp <= 0x2064) ||
      (cp >= 0x2066 && cp <= 0x206F) ||
      (cp >= 0xFFF9 && cp <= 0xFFFB);

  /// A format character ([cp], [_isFormatting]) is part of the cell
  /// left of the cursor, as in Ghostty and Alacritty (the segmentation
  /// tables call it a control, which takes no cell and no place in one):
  /// put there, true; false where there is no such cell, or it holds
  /// as much as a cell takes.
  bool _joinZeroWidth(int cp) {
    if (!_isFormatting(cp)) {
      return false;
    }
    final px = _joinCell();
    if (px < 0) {
      return false;
    }
    final line = _screen.lines[_y];
    final cell = line.glyphAt(px);
    final prev = glyphs.stringOf(cell);
    if (prev.length > 30) {
      return false;
    }
    final joined = prev + String.fromCharCode(cp);
    final glyph = glyphs.intern(joined, 0, joined.length);
    final keep = cell & (kWide | kUncertain);
    line
      ..setGlyph(px, glyph | keep)
      ..touch(px + 1); // the cell may be a blank past the text
    _lastGlyph = -1; // a zero-width last character: REP repeats nothing
    return true;
  }

  /// What a wide glyph dropped for want of room (in the last column with
  /// autowrap off, or on a one-column screen) was, and where the cursor
  /// stood ([_y] * [_width] + [_x]): a mark
  /// that continues its cluster is dropped with it, as it is when the glyph
  /// and the mark come in one write.
  var _dropGlyph = -1;
  var _dropPos = -1;

  /// [glyph], of width [w], found no room at the cursor and is not printed:
  /// REP repeats it (it drops it again), and what continues its cluster is
  /// dropped with it ([_joinDropped]).
  void _dropped(int glyph, int w) {
    _joinBroken = true;
    _lastGlyph = _dropGlyph = glyph;
    _lastWidth = w;
    _dropPos = _y * _width + _x;
  }

  /// A character that takes no cell and joins nothing ends the cluster
  /// before it: a mark after it has no base, and there is no glyph dropped
  /// for it to continue.
  void _endCluster() {
    _joinBroken = true;
    _dropGlyph = -1;
  }

  /// [_joinLeft] where the glyph before is the one just dropped: the code
  /// units of [s] that continue its cluster are taken (and dropped).
  int _joinDropped(String s) {
    if (!_joinBroken || _dropGlyph < 0 || _dropPos != _y * _width + _x) {
      return 0;
    }
    final taken = _continueCluster(glyphs.stringOf(_dropGlyph), s);
    if (taken == 0) {
      return 0;
    }
    _dropGlyph = _lastGlyph = _joined;
    if (_joinedEndsInMark) {
      _lastGlyph = -1; // it ends in a mark: REP repeats nothing
    }
    return taken;
  }

  /// The glyph [_continueCluster] made, and whether its last character
  /// takes no width (REP repeats nothing then).
  var _joined = 0;
  var _joinedEndsInMark = false;

  /// The palette OSC 104 and [reset] (RIS) return [palette] to, as RGB:
  /// xterm's until the host writes its own entries here (a theme's sixteen
  /// colors). Writing it changes [palette] only at the next such reset.
  // Declared after the print path's fields on purpose: among the hot ones
  // (before them) it moved their offsets by 8 bytes, and cat retired 0.8 %
  // and vte-scrolling 2 % more instructions.
  final defaultPalette = Int32List.fromList(_xtermPalette);

  // The images' store, made the first time it is asked for, and the same
  // once it holds something: the hooks of scrolling, erasing and feeding look
  // at this one field, null while there is nothing to keep.
  // (After the hot fields, like [defaultPalette].)
  ImageStore? _imageStore;
  ImageStore? _imagesLive;
  final _imageScreen = ImageScreen();

  /// How many code units of [s] continue the cluster of [prev] (a cell's
  /// text), 0 where none. Where some do, [_joined] is the glyph of the
  /// whole, marked as one that may join what follows where it does
  /// ([_mayJoin] then too), and [_scan] is left with the scan that decided
  /// it.
  int _continueCluster(String prev, String s) {
    final tail = s.length > 32 ? s.substring(0, 32) : s;
    final taken = _tailJoining(prev, tail);
    if (taken == 0) {
      return 0;
    }
    final whole = prev + tail.substring(0, taken);
    var glyph = glyphs.intern(whole, 0, whole.length);
    final scan = _scan;
    if (scan.uncertain || scan.joinsNext) {
      glyph |= kUncertain;
      _mayJoin = true;
    }
    _joined = glyph;
    final n = whole.length;
    _joinedEndsInMark = _zeroWidthUnit(
      whole.codeUnitAt(n - 1),
      n > 1 ? whole.codeUnitAt(n - 2) : 0,
    );
    return taken;
  }

  /// How many code units of [tail] continue the cluster of [prev] (a cell's
  /// text), 0 where none; [_scan] is left with the scan that decided it.
  ///
  /// The format characters kept in the cell end a cluster for the
  /// segmenter (as a ZWSP does), yet a mark after them, or a chain of them
  /// (a VS16, then a skin tone), joins the base before them: the cell is
  /// read as if they were not in it.
  int _tailJoining(String prev, String tail) {
    final scan = _scan;
    segmenter.scan(prev + tail, 0, scan);
    if (scan.end > prev.length) {
      return scan.end - prev.length;
    }
    final bare = StringBuffer();
    var ended = false; // one that is a control of the segmenter's
    var chain = false; // characters after the last of them
    for (var k = 0; k < prev.length; k++) {
      final u = prev.codeUnitAt(k);
      if (_isFormatting(u) && _isControl(u)) {
        ended = true;
        chain = false;
      } else {
        bare.writeCharCode(u);
        chain = ended;
      }
    }
    if (!ended || bare.isEmpty) {
      // a ZWJ alone does not end the cluster: the scan above had it
      return 0;
    }
    if (!chain && (widthProperty(tail.runes.first) & 3) != 0) {
      // only a mark of no width of its own starts the cluster that is taken
      // in after them, as whole text takes it (a SpacingMark, a Hangul
      // jamo, a Prepend starts a cell of its own); what follows that mark
      // goes on with the cluster
      return 0;
    }
    final kept = bare.length;
    bare.write(tail);
    segmenter.scan(bare.toString(), 0, scan);
    return scan.end <= kept ? 0 : scan.end - kept;
  }

  /// Joins the start of [s] to the cell left of the cursor where it
  /// continues that cell's cluster (a combining mark, a variation
  /// selector, an emoji ZWJ sequence arriving in pieces); returns the code
  /// units of [s] taken.
  int _joinLeft(String s) {
    final px = _joinCell();
    if (px < 0) {
      return _joinDropped(s);
    }
    final line = _screen.lines[_y];
    final cell = line.glyphAt(px);
    if (s.codeUnitAt(0) < 0x300 && (cell & kUncertain) == 0) {
      return 0; // below U+0300 only a Prepend joins
    }
    if ((cell & kUncertain) == 0) {
      // a spacing character of no break class of its own (Other) starts a
      // cluster after one that does not join what follows: nothing to join
      final c0 = s.codeUnitAt(0);
      if ((c0 < 0xD800 || c0 > 0xDFFF) &&
          (segmentationProperty(c0) & 0x0F) == gcbOther &&
          (widthProperty(c0) & 3) != 0) {
        return 0;
      }
    }
    final taken = _continueCluster(glyphs.stringOf(cell), s);
    if (taken == 0) {
      return 0;
    }
    final glyph = _joined;
    final scan = _scan;
    final wide = (cell & kWide) != 0;
    if (scan.width == 2 &&
        !wide &&
        px == _width - 1 &&
        (!_autowrap || _width < 2)) {
      // wider now, with no column for it and no wrap: not printed, as it
      // would not have been written whole; the cell is as it was before
      // the narrow glyph, REP repeats the dropped one
      if (_overRow == _y && _overGlyph == (cell & kGlyphHalf)) {
        final words = line.words;
        words[px] = _overCell;
        if (_overLead >= 0) {
          words[px - 1] = _overLead;
        }
      } else {
        line.erase(px, px + 1, _styleNow);
      }
      _overRow = -1;
      _pendingWrap = false;
      _dropped(glyph, 2);
    } else if (scan.width == 2 && !wide) {
      // wider now (a VS16, a flag completed): printed again from where the
      // glyph started, as if written whole, so that it wraps where it
      // doesn't fit and moves the cells after it in insert mode
      final style = line.words[px] & kStyleHalf;
      final y = _y;
      _x = px;
      _pendingWrap = false;
      if (_modes & _insertBit != 0) {
        _deleteChars(1); // takes back the cell the narrow glyph inserted
      }
      _putGlyph(glyph, 2);
      final words = _screen.lines[y].words;
      if (_y == y && (words[px] & kWide) != 0) {
        words[px] = (words[px] & kGlyphHalf) | style;
        words[px + 1] = (words[px + 1] & kGlyphHalf) | style;
      }
    } else {
      final remembered = _overRow == _y && _overGlyph == (cell & kGlyphHalf);
      line
        ..setGlyph(px, wide ? glyph | kWide : glyph)
        ..touch(px + 1); // a mark may join a blank past the text
      if (remembered) {
        // still the glyph in the last column that a later piece may widen
        _overGlyph = line.glyphAt(px) & kGlyphHalf;
      }
      _lastWidth = wide ? 2 : 1;
      _lastGlyph = glyph;
    }
    if (_joinedEndsInMark) {
      // it ends in a mark, a selector, a joiner: REP repeats nothing
      _lastGlyph = -1;
    }
    return taken;
  }

  /// The column of the glyph a text written now continues, or -1.
  int _joinCell() {
    if (_joinBroken) {
      return -1;
    }
    // the cursor stays on the glyph in the last column, a wrap pending
    var px = _pendingWrap ? _x : _x - 1;
    if (px < 0) {
      return -1;
    }
    if ((_screen.lines[_y].words[px] & kCont) != 0) {
      if (px == 0) {
        return -1;
      }
      px--;
    }
    return px;
  }

  /// Prints one glyph of width [w] (1 or 2) at the cursor.
  void _putGlyph(int glyph, int w) {
    if (_pendingWrap) {
      if (_autowrap) {
        _wrap();
      } else {
        _pendingWrap = false;
      }
    }
    if (w == 2) {
      if (_width < 2) {
        // no room for it at all: dropped like one that finds none at the
        // end of the line, with what continues it
        _dropped(glyph, w);
        return;
      }
      if (_x == _width - 1) {
        if (_autowrap) {
          // doesn't fit: the last column stays blank, the glyph goes on
          _screen.lines[_y].erase(_x, _x + 1, _styleNow);
          _wrap();
        } else {
          // not printed, as xterm: it takes the one column left or none;
          // nothing a mark could join, and REP repeats the dropped one (it
          // drops it again), as xterm's last character is the one it got
          _dropped(glyph, w);
          return;
        }
      }
    }
    final line = _screen.lines[_y];
    final x = _x;
    if (w == 1 && x == _width - 1 && (!_autowrap || _width < 2)) {
      // may be widened by what follows with no room: remember what it
      // covers (before insert mode moves it)
      final cells = line.words;
      _overCell = cells[x];
      _overLead = x > 0 && (_overCell & kCont) != 0 ? cells[x - 1] : -1;
      _overGlyph = glyph;
      _overRow = _y;
    } else {
      _overRow = -1;
    }
    if (_modes & _insertBit != 0) {
      _insertCells(line, _x, w, _eraseStyleNow);
    }
    final words = line.words;
    final hi = packCell(0, _styleNow.value);
    if (x > 0 && (words[x] & kCont) != 0) {
      words[x - 1] = kBlank | hi; // as erasing it whole would
    }
    final end = x + w;
    if (end < _width && (words[end] & kCont) != 0) {
      line.setGlyph(end, kBlank);
    }
    if (w == 2) {
      words[x] = glyph | kWide | hi;
      words[x + 1] = kCont | hi;
    } else {
      words[x] = glyph | hi;
    }
    line.touch(end);
    if (end >= _width) {
      _x = _width - 1;
      _pendingWrap = true;
    } else {
      _x = end;
    }
    _lastGlyph = glyph;
    _lastWidth = w;
    _joinBroken = false;
  }

  /// REP: the last glyph printed, [n] times more.
  void _repeat(int n) {
    if (_lastGlyph < 0) {
      return;
    }
    final glyph = _lastGlyph & ~kWide;
    final w = _lastWidth;
    final count = n > _width * _height ? _width * _height : n;
    for (var i = 0; i < count; i++) {
      _putGlyph(glyph, w);
    }
  }

  /// To the start of the next row, the row ending wrapped.
  void _wrap() {
    _screen.lines[_y].wrapped = true;
    _x = 0;
    _pendingWrap = false;
    _index();
  }

  // ----------------------------------------------------- cursor and rows --

  /// IND / LF: down a row, scrolling at the bottom margin.
  void _index() {
    if (_y == _bottom - 1) {
      _scrollUp(1);
    } else if (_y < _height - 1) {
      _y++;
    }
  }

  /// RI: up a row, scrolling at the top margin.
  void _reverseIndex() {
    if (_y == _top) {
      _scrollDown(1);
    } else if (_y > 0) {
      _y--;
    }
  }

  /// Scrolls the margins up [n] rows; off the top of the primary screen
  /// (margin at its top row) into the scrollback. Returns the row now last
  /// in the margins (the one blanked).
  TerminalLine _scrollUp(int n) {
    if (n == 1 && _top == 0 && _bottom == _height) {
      // a line fed at the bottom: the ring turned, its new last row blank
      final lines = _screen.lines;
      final keep = !identical(_screen, _alternate);
      final style = _eraseStyleNow;
      final fresh = lines.scrollUp(keep: keep);
      final TerminalLine row;
      if (fresh == null || fresh.width != _width) {
        row = lines[_height - 1] = TerminalLine(_width, style);
      } else {
        row = fresh..clear(style);
      }
      if (keep && lines.limit > 0) {
        _scrollbackAdded++;
      }
      onScrolled?.call(0, _height, 1);
      final images = _imagesLive;
      if (images != null) {
        images.scrolled(
          0,
          _height,
          1,
          kept: keep && lines.limit > 0,
          s: _imageScreenNow(),
        );
      }
      return row;
    }
    return _scrollRegion(n);
  }

  /// [_scrollUp] of anything but one line of the whole screen.
  TerminalLine _scrollRegion(int n) {
    final top = _top;
    final bottom = _bottom;
    if (top != 0) {
      _shiftUp(top, bottom, n);
      return _screen.lines[bottom - 1];
    }
    final k = n > bottom ? bottom : n;
    final lines = _screen.lines;
    final keep = !alternateScreen;
    final style = _eraseStyleNow;
    final len = lines.length;
    for (var i = 0; i < k; i++) {
      // the ring turned: row 0 into the history (or round to the bottom)
      var fresh = lines.scrollUp(keep: keep);
      if (fresh == null || fresh.width != _width) {
        fresh = TerminalLine(_width, style);
        lines[len - 1] = fresh;
      } else {
        fresh.clear(style);
      }
      if (bottom < len) {
        // the rows below the margin back where they were
        lines.rotateDown(bottom - 1, len, 1);
      }
    }
    if (keep && lines.limit > 0) {
      _scrollbackAdded += k;
    }
    onScrolled?.call(0, bottom, k);
    final images = _imagesLive;
    if (images != null) {
      images.scrolled(
        0,
        bottom,
        k,
        kept: keep && lines.limit > 0,
        s: _imageScreenNow(),
      );
    }
    return lines[bottom - 1];
  }

  /// Rows `[top, bottom)` up [n] (at most all of them), no line kept: the
  /// rows that go round to the bottom blanked, [onScrolled] told.
  void _shiftUp(int top, int bottom, int n) {
    final k = n > bottom - top ? bottom - top : n;
    final lines = _screen.lines;
    final style = _eraseStyleNow;
    lines.rotateUp(top, bottom, k);
    for (var y = bottom - k; y < bottom; y++) {
      lines[y].clear(style);
    }
    onScrolled?.call(top, bottom, k);
    final images = _imagesLive;
    if (images != null) {
      images.scrolled(top, bottom, k, kept: false, s: _imageScreenNow());
    }
  }

  /// Scrolls the margins down [n] rows.
  void _scrollDown(int n) => _shiftDown(_top, _bottom, n);

  /// Rows `[top, bottom)` down [n] (at most all of them): the rows that go
  /// round to the top blanked, [onScrolled] told.
  void _shiftDown(int top, int bottom, int n) {
    final k = n > bottom - top ? bottom - top : n;
    final lines = _screen.lines;
    final style = _eraseStyleNow;
    if (k == bottom - top) {
      for (var y = top; y < bottom; y++) {
        lines[y].clear(style);
      }
    } else {
      lines.rotateDown(top, bottom, k);
      for (var y = top; y < top + k; y++) {
        lines[y].clear(style);
      }
    }
    onScrolled?.call(top, bottom, -k);
    final images = _imagesLive;
    if (images != null) {
      images.scrolled(top, bottom, -k, kept: false, s: _imageScreenNow());
    }
  }

  /// To column [x], row [y] (counted from the top margin in origin mode),
  /// within the screen (the margins in origin mode).
  void _moveTo(int x, int y) {
    final origin = _modes & _originBit != 0;
    final lo = origin ? _top : 0;
    final hi = origin ? _bottom - 1 : _height - 1;
    final row = y + lo;
    _y = row < lo ? lo : (row > hi ? hi : row);
    _x = x < 0 ? 0 : (x >= _width ? _width - 1 : x);
    _pendingWrap = false;
  }

  void _setColumn(int x) {
    _x = x < 0 ? 0 : (x >= _width ? _width - 1 : x);
    _pendingWrap = false;
  }

  /// Up [n] rows, stopping at the top margin when below it.
  void _cursorUp(int n) {
    final stop = _y >= _top ? _top : 0;
    _y = _y - n < stop ? stop : _y - n;
    _pendingWrap = false;
  }

  /// Down [n] rows, stopping at the bottom margin when above it.
  void _cursorDown(int n) {
    final stop = _y < _bottom ? _bottom - 1 : _height - 1;
    _y = _y + n > stop ? stop : _y + n;
    _pendingWrap = false;
  }

  void _tab(int n) {
    var x = _x;
    for (var i = 0; i < n && x < _width - 1; i++) {
      x++;
      while (x < _width - 1 && _tabs[x] == 0) {
        x++;
      }
    }
    _x = x;
    _pendingWrap = false;
  }

  void _backTab(int n) {
    var x = _x;
    for (var i = 0; i < n && x > 0; i++) {
      x--;
      while (x > 0 && _tabs[x] == 0) {
        x--;
      }
    }
    _x = x;
    _pendingWrap = false;
  }

  void _saveCursor() {
    final s = _screen.saved
      ..x = _x
      ..y = _y
      ..pendingWrap = _pendingWrap
      ..fg = _fg
      ..bg = _bg
      ..ul = _ul
      ..attrs = _attrs
      ..link = _link
      ..gl = _gl
      ..origin = mode(TerminalMode.origin);
    s.charsets.setAll(0, _charsets);
  }

  void _restoreCursor() {
    final s = _screen.saved;
    _x = s.x.clamp(0, _width - 1);
    _y = s.y.clamp(0, _height - 1);
    _pendingWrap = s.pendingWrap && _x == _width - 1;
    _fg = s.fg;
    _bg = s.bg;
    _ul = s.ul;
    _attrs = s.attrs;
    _link = s.link;
    _styleDirty = true;
    _gl = s.gl;
    _charsets.setAll(0, s.charsets);
    _setMode(TerminalMode.origin, on: s.origin);
  }

  // ---------------------------------------------------------- editing --

  /// Shifts cells [x, width) of [line] right by [n], blanks in [style]
  /// coming in.
  void _insertCells(TerminalLine line, int x, int n, StyleId style) {
    final w = _width;
    final k = n > w - x ? w - x : n;
    final words = line.words;
    if (x > 0 && (words[x] & kCont) != 0) {
      line.breakWide(x);
    }
    if (k < w - x) {
      // a two-column glyph pushed off the edge in halves goes whole
      if ((words[w - k - 1] & kWide) != 0) {
        line.breakWide(w - k - 1);
      }
      words.setRange(x + k, w, words, x);
    }
    fillU64(words, x, x + k, packCell(kBlank, style.value));
    line.touch(style == StyleId.base ? line.used + k : w);
    if (line.used > w) {
      line.used = w;
    }
  }

  /// ICH.
  void _insertChars(int n) {
    _imagesLive?.erased(_y, _x, _width, _imageScreenNow());
    _insertCells(_screen.lines[_y], _x, n, _eraseStyleNow);
    _pendingWrap = false;
  }

  /// DCH.
  void _deleteChars(int n) {
    _imagesLive?.erased(_y, _x, _width, _imageScreenNow());
    final line = _screen.lines[_y];
    final w = _width;
    final x = _x;
    final k = n > w - x ? w - x : n;
    final words = line.words;
    if ((words[x] & kCont) != 0) {
      line.breakWide(x);
    }
    if (x + k < w && (words[x + k] & kCont) != 0) {
      line.breakWide(x + k);
    }
    words.setRange(x, w - k, words, x + k);
    fillU64(words, w - k, w, packCell(kBlank, _eraseStyleNow.value));
    if (_eraseStyleNow != StyleId.base) {
      line.used = w;
    }
    _pendingWrap = false;
  }

  /// IL / DL: lines at the cursor's row, inside the margins only.
  void _insertLines(int n, {required bool delete}) {
    if (_y < _top || _y >= _bottom) {
      return;
    }
    if (delete) {
      // lines deleted are not kept: no scrollback from here
      _shiftUp(_y, _bottom, n);
    } else {
      _shiftDown(_y, _bottom, n);
    }
    _x = 0;
    _pendingWrap = false;
  }

  /// ED.
  void _eraseDisplay(int how) {
    final lines = _screen.lines;
    final style = _eraseStyleNow;
    final images = _imagesLive;
    if (images != null) {
      final s = _imageScreenNow();
      switch (how) {
        case 0:
          images
            ..erased(_y, _x, _width, s)
            ..erasedRows(_y + 1, _height, s);
        case 1:
          images
            ..erasedRows(0, _y, s)
            ..erased(_y, 0, _x + 1, s);
        case 2:
          images.erasedRows(0, _height, s, clearScreen: true);
        case 3:
          images.scrollbackCleared(s);
      }
    }
    switch (how) {
      case 0:
        lines[_y]
          ..erase(_x, _width, style)
          ..wrapped = false;
        for (var y = _y + 1; y < _height; y++) {
          lines[y].clear(style);
        }
      case 1:
        for (var y = 0; y < _y; y++) {
          lines[y].clear(style);
        }
        lines[_y].erase(0, _x + 1, style);
      case 2:
        for (final line in lines) {
          line.clear(style);
        }
      case 3:
        _scrollback.clear();
    }
    _pendingWrap = false;
  }

  /// EL.
  void _eraseLine(int how) {
    final line = _screen.lines[_y];
    final style = _eraseStyleNow;
    final images = _imagesLive;
    if (images != null) {
      images.erased(
        _y,
        how == 0 ? _x : 0,
        how == 1 ? _x + 1 : _width,
        _imageScreenNow(),
      );
    }
    switch (how) {
      case 0:
        line
          ..erase(_x, _width, style)
          ..wrapped = false;
      case 1:
        line.erase(0, _x + 1, style);
      case 2:
        line.clear(style);
    }
    _pendingWrap = false;
  }

  /// DECALN: the screen full of `E`, margins reset, the cursor home.
  void _alignmentTest() {
    _imagesLive?.erasedRows(0, _height, _imageScreenNow(), clearScreen: true);
    for (final line in _screen.lines) {
      line.clear(StyleId.base);
      fillU64(line.words, 0, _width, 0x45);
      line.used = _width;
    }
    _top = 0;
    _bottom = _height;
    _setMode(TerminalMode.origin, on: false);
    _moveTo(0, 0);
  }

  /// DECSTR.
  void _softReset() {
    _setMode(TerminalMode.cursorVisible, on: true);
    _setMode(TerminalMode.insert, on: false);
    _setMode(TerminalMode.origin, on: false);
    _setMode(TerminalMode.autowrap, on: true);
    _setMode(TerminalMode.cursorKeys, on: false);
    _setMode(TerminalMode.keypad, on: false);
    _top = 0;
    _bottom = _height;
    _sgrReset();
    _link = null;
    _charsets.fillRange(0, 4, _ascii);
    _gl = 0;
    _singleShift = -1;
    _screen.saved = _Saved();
  }
}
