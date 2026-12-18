/// What a renderer draws of an emulator, and which rows of it changed.
library;

import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show CursorShape;
import 'package:twk_term/emulator.dart';

import 'style_colors.dart';
import 'theme.dart';

/// The screen of a [TerminalEmulator] as a viewport over its scrollback,
/// kept as the rows last shown, so that [update] finds the rows that
/// differ by comparing them.
///
/// The emulator tracks no damage and needs none: comparing a 120 by 50 frame
/// costs 2 to 12 microseconds (part 2i.3 of `editors/vscode/DESIGN.md`), the
/// order of parsing it. A scrolled region is found by the same compare, as
/// each of its rows differs.
///
/// A host calls [update] once it has fed the emulator what it has (once a
/// frame, not once a write), then draws [changedRows] from [row], and the
/// cursor where [cursorChanged] says. What it keeps by an id (the glyph
/// atlas by a cluster's, a style's colors) it drops when [generation]
/// changes: a sweep of the emulator's glyph or style tables gives an id to
/// another cluster, and a cell whose word then equals the one shown would
/// otherwise be taken unchanged.
final class ScreenView {
  /// A view of [emulator], the colors of [theme] given to it where there is
  /// one.
  ScreenView(this.emulator, {TerminalTheme? theme})
    : colors = StyleColors(emulator) {
    if (theme != null) {
      this.theme = theme;
    }
  }

  /// The emulator shown.
  final TerminalEmulator emulator;

  /// The colors of the cells' styles, as drawn.
  final StyleColors colors;

  var _shown = <Uint64List>[];
  var _columns = 0;
  var _changed = Int32List(0);
  var _count = 0;
  var _full = true; // what the last update did
  var _redraw = true; // what the next must do
  var _generation = 0;

  // the viewport: lines back from the bottom
  var _offset = 0;
  var _seenAdded = 0;

  // what the shown frame was made of
  var _styleSweeps = -1;
  var _glyphSweeps = -1;
  var _reverse = false;
  var _fgSeen = -1;
  var _bgSeen = -1;
  final _palette = Int32List(256);

  // the cursor as shown
  var _cursorX = 0;
  var _cursorY = 0;
  CursorShape _cursorShape = CursorShape.terminalDefault;
  var _cursorVisible = false;
  var _cursorChanged = true;
  var _held = false;

  // the images in the viewport, and what they were made from
  var _images = const <ImagePlacement>[];
  var _imagesChanged = false;
  var _keptChanged = false;
  var _imagesTop = 0;
  Object? _imagesStore;
  var _imagesVersion = -1;
  var _imagesAlt = false;
  var _imagesRows = -1;

  TerminalTheme? _theme;

  /// The theme given, null if none was.
  TerminalTheme? get theme => _theme;

  /// Gives the emulator the theme's colors (palette entries 0 to 15, which
  /// a program's OSC 104 and RIS return to as well, the default text and
  /// background, the cursor), so that the program's color queries are
  /// answered with them, and redraws every row at the next [update].
  set theme(TerminalTheme? value) {
    _theme = value;
    if (value == null) {
      return;
    }
    emulator
      ..defaultForeground = value.foreground
      ..defaultBackground = value.background
      ..defaultCursorColor = value.cursor;
    emulator.palette.setRange(0, 16, value.ansi);
    // what a program's OSC 104 and RIS return the palette to
    emulator.defaultPalette.setRange(0, 16, value.ansi);
    colors.clear();
    _redraw = true;
    _generation++;
  }

  /// The columns of the rows shown (as of the last [update]).
  int get columns => _columns;

  /// The rows shown.
  int get rows => _shown.length;

  /// Bumped when what an id names may have changed: the emulator swept its
  /// glyph or style tables, a palette or default color changed, the theme
  /// was set, or reverse video toggled. Per-id caches are dropped when it
  /// differs from the one they were built at; every row is then in
  /// [changedRows].
  int get generation => _generation;

  /// Whether the last [update] marked every row changed (the first, a
  /// resize, a [generation] bump).
  bool get full => _full;

  /// Whether the last [update] left the frame as it was because the program
  /// is drawing one (DEC 2026) and [update] was not told it is overdue.
  bool get held => _held;

  /// The words of row [y] as shown (`packCell` words, [columns] of them):
  /// the frame as of the last [update], not the emulator's live row.
  Uint64List row(int y) => _shown[y];

  /// How many rows the last [update] found changed.
  int get changedCount => _count;

  /// The rows the last [update] found changed, ascending.
  Iterable<int> get changedRows => _ChangedRows(_changed, _count);

  /// The row index of the [i]-th changed row, `0 <= i < changedCount`.
  int changedAt(int i) => _changed[i];

  // ------------------------------------------------------------ viewport --

  /// How many lines the viewport is scrolled back from the bottom; 0 shows
  /// the live screen. Always 0 on the alternate screen, which keeps no
  /// scrollback.
  int get scrollOffset => emulator.alternateScreen ? 0 : _offset;

  /// The lines the viewport can go back: the scrollback's length, 0 on the
  /// alternate screen.
  int get scrollbackLength =>
      emulator.alternateScreen ? 0 : emulator.scrollbackLength;

  /// Whether the viewport shows the live screen.
  bool get atBottom => scrollOffset == 0;

  /// Moves the viewport [lines] back (negative: forward), within the
  /// scrollback. It takes effect at the next [update].
  void scrollBy(int lines) => scrollTo(scrollOffset + lines);

  /// Moves the viewport to [offset] lines back, within the scrollback.
  void scrollTo(int offset) {
    final max = scrollbackLength;
    _offset = offset < 0 ? 0 : (offset > max ? max : offset);
  }

  /// Shows the live screen.
  void scrollToBottom() => _offset = 0;

  // -------------------------------------------------------------- images --

  /// The image placements that show in the viewport as of the last
  /// [update], by z and then in the order they were made: empty unless the
  /// emulator keeps images (`TerminalEmulator.keepImages`) and has placed
  /// one in the lines shown. A placement's place is [imagesTop] and its own
  /// absolute row, so that they follow the text as the viewport scrolls.
  /// Placements that are only virtual (kitty's placeholders) are not
  /// listed.
  List<ImagePlacement> get images => _images;

  /// The absolute row of the viewport's first line, the number
  /// `ImagePlacement.row` counts in.
  int get imagesTop => _imagesTop;

  /// Whether the last [update] found the images to draw different: one
  /// placed, moved, removed, or the viewport moved past one. Rows of text
  /// that did not change are no sign of it.
  bool get imagesChanged => _imagesChanged;

  /// Whether an [update] since a renderer last [takeKeptChange]d found the
  /// images the emulator keeps (shown or not) different: a renderer's caches
  /// may then hold what is no longer in [keptImages], whether or not the
  /// images in view changed. It stays set over later updates (a held frame,
  /// a second update before a draw) until a renderer takes it.
  bool get keptChanged => _keptChanged;

  /// Returns [keptChanged] and clears it: a renderer calls it where it
  /// drops what its caches hold of images no longer kept.
  bool takeKeptChange() {
    final changed = _keptChanged;
    _keptChanged = false;
    return changed;
  }

  /// The images the emulator keeps, shown or not (what a renderer's
  /// caches may hold), none where it keeps none.
  Iterable<KeptImage> get keptImages =>
      emulator.keepImages ? emulator.images.images : const <KeptImage>[];

  // Returns whether the images kept differ from the last update's.
  bool _takeImages() {
    final em = emulator;
    if (!em.keepImages) {
      _imagesChanged = _images.isNotEmpty;
      final kept = _imagesChanged || _imagesStore != null;
      _images = const [];
      _imagesStore = null;
      return kept;
    }
    final store = em.images;
    final top = em.scrollbackAdded - scrollOffset;
    final rows = _shown.length;
    if (identical(store, _imagesStore) &&
        store.version == _imagesVersion &&
        top == _imagesTop &&
        rows == _imagesRows &&
        em.alternateScreen == _imagesAlt) {
      _imagesChanged = false;
      return false;
    }
    final kept =
        !identical(store, _imagesStore) || store.version != _imagesVersion;
    _imagesStore = store;
    _imagesVersion = store.version;
    _imagesTop = top;
    _imagesRows = rows;
    _imagesAlt = em.alternateScreen;
    final shown = store.placements.isEmpty
        ? const <ImagePlacement>[]
        : [
            for (final p in store.inRows(top, top + rows - 1))
              if (!p.virtual) p,
          ];
    _imagesChanged = shown.isNotEmpty || _images.isNotEmpty;
    _images = shown;
    return kept;
  }

  // -------------------------------------------------------------- cursor --

  /// Whether the cursor is shown: the program shows it, the viewport is at
  /// the bottom, and no frame is held back.
  bool get cursorVisible => _cursorVisible;

  /// The cursor's column in the view.
  int get cursorX => _cursorX;

  /// The cursor's row in the view.
  int get cursorY => _cursorY;

  /// The cursor's shape (DECSCUSR).
  CursorShape get cursorShape => _cursorShape;

  /// Whether the cursor's place, shape or visibility differs from the
  /// previous [update]'s: it is an overlay, so moving it changes two cells,
  /// not their rows.
  bool get cursorChanged => _cursorChanged;

  /// The cursor's color: the program's (OSC 12), the theme's, else the text
  /// color.
  int get cursorColor => emulator.cursorColor & 0xFFFFFF;

  // -------------------------------------------------------------- update --

  /// Reads the emulator: moves the viewport with the lines it gained, finds
  /// the rows that differ from those shown, and takes the cursor. Returns
  /// whether anything changed, a row or the cursor.
  ///
  /// While the program holds a synchronized frame (DEC 2026 set) nothing is
  /// read and the frame shown stays whole, until the program ends it or the
  /// host, after its own timeout, passes [syncOverdue] (a program that never
  /// sends the reset must not freeze the screen). A resize is read at once.
  bool update({bool syncOverdue = false}) {
    final em = emulator;
    final sized = _shown.length == em.height && _columns == em.width;
    _held = sized && !syncOverdue && em.mode(TerminalMode.synchronizedOutput);
    if (_held) {
      _count = 0;
      _full = false;
      _cursorChanged = false;
      _imagesChanged = false;
      return false;
    }
    if (!sized) {
      _columns = em.width;
      _shown = [for (var y = 0; y < em.height; y++) Uint64List(_columns)];
      _changed = Int32List(em.height);
      _redraw = true;
    }
    _moveViewport();
    _checkIds();
    final full = _redraw;
    _redraw = false;
    _full = full;
    // the rows: the viewport's lines are the scrollback's last [offset]
    // before the screen's
    final back = scrollOffset;
    final sb = em.scrollbackLength;
    var n = 0;
    for (var y = 0; y < _shown.length; y++) {
      final i = sb - back + y;
      final line = i < sb ? em.scrollbackLine(i) : em.line(i - sb);
      if (_copyIfDifferent(_shown[y], line.words, full)) {
        _changed[n++] = y;
      }
    }
    _count = n;
    _takeCursor();
    final kept = _takeImages();
    _keptChanged = _keptChanged || kept;
    return n > 0 || _cursorChanged || _imagesChanged || kept;
  }

  /// Keeps what is shown where it is while lines scroll into the
  /// scrollback, once the viewport is back from the bottom.
  void _moveViewport() {
    final em = emulator;
    final added = em.scrollbackAdded - _seenAdded;
    _seenAdded = em.scrollbackAdded;
    if (em.alternateScreen) {
      _offset = 0;
      return;
    }
    final to = _offset > 0 ? _offset + added : 0;
    _offset = to > em.scrollbackLength ? em.scrollbackLength : to;
  }

  /// Takes what a sweep or a color change makes of the ids and colors held.
  void _checkIds() {
    final em = emulator;
    var stale = false;
    if (em.styles.sweeps != _styleSweeps || em.glyphs.sweeps != _glyphSweeps) {
      _styleSweeps = em.styles.sweeps;
      _glyphSweeps = em.glyphs.sweeps;
      stale = true;
    }
    final reverse = em.mode(TerminalMode.reverseVideo);
    if (reverse != _reverse) {
      _reverse = reverse;
      colors.reverseScreen = reverse;
      stale = true;
    }
    final p = em.palette;
    if (em.foregroundColor != _fgSeen || em.backgroundColor != _bgSeen) {
      _fgSeen = em.foregroundColor;
      _bgSeen = em.backgroundColor;
      stale = true;
    }
    for (var i = 0; i < 256; i++) {
      if (p[i] != _palette[i]) {
        _palette.setRange(0, 256, p);
        stale = true;
        break;
      }
    }
    if (stale) {
      colors.clear();
      _generation++;
      _redraw = true;
    }
  }

  void _takeCursor() {
    final em = emulator;
    final visible = em.cursorVisible && scrollOffset == 0;
    final shape = em.cursorShape;
    // the cursor's row: the screen's, which the view's bottom is
    final x = em.cursorX;
    final y = em.cursorY;
    _cursorChanged =
        visible != _cursorVisible ||
        (visible && (x != _cursorX || y != _cursorY || shape != _cursorShape));
    _cursorVisible = visible;
    _cursorX = x;
    _cursorY = y;
    _cursorShape = shape;
  }

  /// Makes [shown] the words of [live] and says whether it differed (or
  /// [force]).
  static bool _copyIfDifferent(Uint64List shown, Uint64List live, bool force) {
    final n = live.length < shown.length ? live.length : shown.length;
    var different = force;
    if (!different) {
      for (var x = 0; x < n; x++) {
        if (shown[x] != live[x]) {
          different = true;
          break;
        }
      }
      // a shorter line than the screen is wide: the rest is blank words 0
      for (var x = n; !different && x < shown.length; x++) {
        different = shown[x] != 0;
      }
    }
    if (different) {
      shown.setRange(0, n, live);
      for (var x = n; x < shown.length; x++) {
        shown[x] = 0;
      }
    }
    return different;
  }
}

final class _ChangedRows extends Iterable<int> {
  const _ChangedRows(this._rows, this._count);

  final Int32List _rows;
  final int _count;

  @override
  int get length => _count;

  @override
  Iterator<int> get iterator => _rows.take(_count).iterator;
}
