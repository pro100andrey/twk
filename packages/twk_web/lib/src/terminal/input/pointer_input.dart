/// The widget's pointer as plain values: presses, motion and the wheel to
/// the program's mouse reports, the selection and the scrollback viewport.
/// Layer 4's `DomPointer` copies the browser's events into these calls.
library;

import 'dart:async';

import 'package:twk_core/twk_core.dart' show Clock, Mod, MouseEvent, MouseKind;
import 'package:twk_term/emulator.dart';

import '../model/metrics.dart';
import '../model/screen_view.dart';

import 'selection.dart';

/// A pointer event as the browser gives it, in plain values.
final class DomPointer {
  /// An event at [x], [y] CSS pixels from the canvas's top left.
  const DomPointer({
    required this.x,
    required this.y,
    this.button = 0,
    this.buttons = 0,
    this.shift = false,
    this.alt = false,
    this.ctrl = false,
    this.meta = false,
    this.deltaX = 0,
    this.deltaY = 0,
    this.deltaMode = 0,
    this.clickCount = 1,
  });

  /// CSS pixels right of the canvas's left edge.
  final double x;

  /// CSS pixels below the canvas's top edge.
  final double y;

  /// `MouseEvent.button`: 0 left, 1 middle, 2 right, 3 back, 4 forward.
  final int button;

  /// `MouseEvent.buttons`: the buttons held, as bits.
  final int buttons;

  /// Whether Shift is held.
  final bool shift;

  /// Whether Alt (Option) is held.
  final bool alt;

  /// Whether Ctrl is held.
  final bool ctrl;

  /// Whether Meta (Cmd) is held.
  final bool meta;

  /// `WheelEvent.deltaX`.
  final double deltaX;

  /// `WheelEvent.deltaY`: positive towards the user, scrolling the content
  /// up.
  final double deltaY;

  /// `WheelEvent.deltaMode`: 0 pixels, 1 lines, 2 pages.
  final int deltaMode;

  /// `MouseEvent.detail` of a press: 1, 2, 3 for a click, a double and a
  /// triple click.
  final int clickCount;
}

/// What the host does with the browser event after a call of
/// [PointerController].
enum PointerOutcome {
  /// Not the widget's: the host leaves the event alone.
  ignored,

  /// The widget's: the host calls `preventDefault`.
  taken,
}

/// What a right click asks of the host: a menu at [x], [y] CSS pixels from
/// the canvas's top left. It answers whether the host took the click: false
/// leaves the event to the page's own menu.
typedef ContextMenuRequest = bool Function(
  double x,
  double y,
  bool hasSelection,
);

/// Sends what the user does with the pointer: to the program as mouse
/// reports where it tracks the mouse (and Shift is not held, which forces
/// the terminal's own selection), else to the [selection] and the viewport
/// of the [view].
final class PointerController {
  /// A controller of [emulator]'s pointer.
  ///
  /// [metrics] is read at each event (the font may change), [onChanged]
  /// told when the selection or the viewport moved (the host draws), [onCopy]
  /// given the text of a selection just made where [copyOnSelect] is set, and
  /// [onContextMenu] told of a right click the program does not take.
  PointerController({
    required this.emulator,
    required this.view,
    required this.selection,
    required this.metrics,
    required this.clock,
    this.onChanged,
    this.onCopy,
    this.onContextMenu,
    this.copyOnSelect = false,
  });

  /// The emulator the reports go to.
  final TerminalEmulator emulator;

  /// The viewport scrolled.
  final ScreenView view;

  /// The selection made.
  final CellSelection selection;

  /// The cell grid's geometry now.
  final Metrics Function() metrics;

  /// Times the scrolling of a drag outside the screen.
  final Clock clock;

  /// Told the selection or the viewport changed.
  final void Function()? onChanged;

  /// Given the text of a selection just made (with [copyOnSelect]).
  final void Function(String text)? onCopy;

  /// Told of a right click the program does not take.
  final ContextMenuRequest? onContextMenu;

  /// Whether a selection made is copied at once.
  bool copyOnSelect;

  /// How often a drag outside the screen scrolls.
  static const autoScrollInterval = Duration(milliseconds: 50);

  var _reporting = false; // a press was sent to the program
  var _reportButton = 0;
  var _dragging = false; // a selection is being made
  var _lastX = -1;
  var _lastY = -1;
  var _wheel = 0.0;
  var _lastMods = 0;
  DomPointer? _last;
  Timer? _scroller;

  // ---------------------------------------------------------- the cells --

  (int, int) _cellOf(DomPointer p) {
    final m = metrics();
    var x = (p.x / m.cssCellWidth).floor();
    var y = (p.y / m.cssCellHeight).floor();
    x = x < 0 ? 0 : (x >= emulator.width ? emulator.width - 1 : x);
    y = y < 0 ? 0 : (y >= emulator.height ? emulator.height - 1 : y);
    return (x, y);
  }

  // the pointer's offset in its cell, in device pixels
  (int, int) _offsetOf(DomPointer p, int cx, int cy) {
    final m = metrics();
    final ox = ((p.x - cx * m.cssCellWidth) * m.dpr).floor();
    final oy = ((p.y - cy * m.cssCellHeight) * m.dpr).floor();
    return (
      ox < 0 ? 0 : (ox >= m.cellWidth ? m.cellWidth - 1 : ox),
      oy < 0 ? 0 : (oy >= m.cellHeight ? m.cellHeight - 1 : oy),
    );
  }

  int _absRow(int y) => emulator.screenAbsoluteRow + y - view.scrollOffset;

  static int _mods(DomPointer p) =>
      (p.shift ? Mod.shift : 0) |
      (p.alt ? Mod.alt : 0) |
      (p.ctrl ? Mod.ctrl : 0);

  /// The twk button of a `MouseEvent.button`.
  static int _button(int dom) => switch (dom) {
    3 => 8,
    4 => 9,
    _ => dom,
  };

  bool _program(DomPointer p) =>
      emulator.mouseProtocol != MouseProtocol.off && !p.shift;

  bool _send(
    MouseKind kind,
    DomPointer p, {
    int button = 0,
    bool force = false,
    bool withoutShift = false,
  }) {
    final (cx, cy) = _cellOf(p);
    final pixels = emulator.mode(TerminalMode.mousePixels);
    final (ox, oy) = _offsetOf(p, cx, cy);
    final mods = withoutShift ? _mods(p) & ~Mod.shift : _mods(p);
    // the same cell (or pixel) again is not reported, but for presses,
    // releases and the wheel
    final px = pixels ? cx * metrics().cellWidth + ox : cx;
    final py = pixels ? cy * metrics().cellHeight + oy : cy;
    if (!force && px == _lastX && py == _lastY && mods == _lastMods) {
      return false;
    }
    _lastX = px;
    _lastY = py;
    _lastMods = mods;
    return emulator.sendMouse(
      MouseEvent(
        kind,
        cx,
        cy,
        button: button,
        modifiers: mods,
        offsetX: pixels ? ox : null,
        offsetY: pixels ? oy : null,
      ),
    );
  }

  // ------------------------------------------------------------ events --

  /// A `mousedown` of [p].
  PointerOutcome down(DomPointer p) {
    _last = p;
    if (_program(p)) {
      _reporting = true;
      _reportButton = _button(p.button);
      _lastX = _lastY = -1;
      _send(MouseKind.down, p, button: _reportButton, force: true);
      return PointerOutcome.taken;
    }
    if (p.button != 0) {
      return PointerOutcome.ignored;
    }
    final (cx, cy) = _cellOf(p);
    final row = _absRow(cy);
    if (p.clickCount >= 3) {
      selection.start(row, cx, mode: SelectionMode.line);
    } else if (p.clickCount == 2) {
      selection.start(row, cx, mode: SelectionMode.word);
    } else if (p.alt) {
      selection.start(row, cx, mode: SelectionMode.rectangle);
    } else if (p.shift && selection.active) {
      selection.extend(row, cx);
    } else {
      selection.start(row, cx);
    }
    _dragging = true;
    onChanged?.call();
    return PointerOutcome.taken;
  }

  /// A `mousemove` of [p], the pointer over the canvas or, while a button
  /// is held, anywhere.
  PointerOutcome move(DomPointer p) {
    _last = p;
    if (_reporting) {
      if (emulator.mouseProtocol == MouseProtocol.drags ||
          emulator.mouseProtocol == MouseProtocol.motion) {
        _send(MouseKind.drag, p, button: _reportButton);
      }
      return PointerOutcome.taken;
    }
    if (_dragging) {
      _drag(p);
      return PointerOutcome.taken;
    }
    if (p.buttons == 0 &&
        emulator.mouseProtocol == MouseProtocol.motion &&
        !p.shift) {
      _send(MouseKind.move, p);
      return PointerOutcome.taken;
    }
    return PointerOutcome.ignored;
  }

  void _drag(DomPointer p) {
    final m = metrics();
    final height = emulator.height * m.cssCellHeight;
    final (cx, cy) = _cellOf(p);
    if (p.y < 0 || p.y >= height) {
      _scroller ??= clock.periodic(autoScrollInterval, (_) => _autoScroll());
    } else {
      _stopScroller();
    }
    selection.extend(_absRow(cy), cx);
    onChanged?.call();
  }

  void _autoScroll() {
    final p = _last;
    if (p == null || !_dragging) {
      _stopScroller();
      return;
    }
    final height = emulator.height * metrics().cssCellHeight;
    if (p.y < 0) {
      view.scrollBy(1);
    } else if (p.y >= height) {
      view.scrollBy(-1);
    }
    _drag(p);
  }

  void _stopScroller() {
    _scroller?.cancel();
    _scroller = null;
  }

  /// A `mouseup` of [p].
  PointerOutcome up(DomPointer p) {
    _last = p;
    if (_reporting) {
      _reporting = false;
      _send(MouseKind.up, p, button: _reportButton, force: true);
      return PointerOutcome.taken;
    }
    if (_dragging) {
      _dragging = false;
      _stopScroller();
      if (selection.active && copyOnSelect) {
        onCopy?.call(selection.text());
      }
      onChanged?.call();
      return PointerOutcome.taken;
    }
    return PointerOutcome.ignored;
  }

  /// A `contextmenu` of [p]: true where the host shows its menu, the event
  /// taken; false where the program has the mouse (Shift gives it to the
  /// terminal).
  bool contextMenu(DomPointer p) {
    if (_program(p) || onContextMenu == null) {
      return false;
    }
    return onContextMenu!(p.x, p.y, selection.active);
  }

  /// A `wheel` of [p]: reported to the program where it has the mouse and
  /// Shift is not held, arrows on the alternate screen with mode 1007, else
  /// the viewport scrolls. A trackpad's small deltas add up to whole lines.
  PointerOutcome wheel(DomPointer p) {
    if (p.ctrl) {
      return PointerOutcome.ignored; // the browser's zoom
    }
    // Shift turns a wheel sideways in some browsers
    final delta = p.deltaY != 0 || !p.shift ? p.deltaY : p.deltaX;
    final m = metrics();
    final lines = switch (p.deltaMode) {
      1 => delta,
      2 => delta * emulator.height,
      _ => delta / m.cssCellHeight,
    };
    if ((_wheel < 0) != (lines < 0)) {
      _wheel = 0;
    }
    _wheel += lines;
    final n = _wheel.truncate();
    _wheel -= n;
    if (n == 0) {
      return PointerOutcome.taken;
    }
    final up = n < 0;
    final count = n.abs();
    final program = !p.shift;
    if (program &&
        (emulator.mouseProtocol != MouseProtocol.off ||
            (emulator.alternateScreen &&
                emulator.mode(TerminalMode.alternateScroll)))) {
      for (var i = 0; i < count && i < 100; i++) {
        _send(
          up ? MouseKind.wheelUp : MouseKind.wheelDown,
          p,
          force: true,
          withoutShift: true,
        );
      }
      return PointerOutcome.taken;
    }
    view.scrollBy(up ? count : -count);
    onChanged?.call();
    return PointerOutcome.taken;
  }

  /// Stops what the controller keeps running (the scrolling of a drag).
  void dispose() => _stopScroller();
}

/// Where the scrollbar's thumb is, and what a thumb position means: the
/// viewport's [rows] of the [scrollback] and the screen's, scrolled
/// [offset] lines back, on a track [trackHeight] long.
final class ScrollbarGeometry {
  /// The geometry of a track.
  const ScrollbarGeometry({
    required this.trackHeight,
    required this.rows,
    required this.scrollback,
    required this.offset,
    this.minThumb = 24,
  });

  /// The track's length.
  final double trackHeight;

  /// The rows shown.
  final int rows;

  /// The lines the scrollback holds.
  final int scrollback;

  /// How many lines back the viewport is.
  final int offset;

  /// The thumb's shortest length.
  final double minThumb;

  /// Whether there is anything to scroll.
  bool get visible => scrollback > 0;

  /// The thumb's length: the share of the lines shown, at least
  /// [minThumb].
  double get thumbHeight {
    final h = trackHeight * rows / (rows + scrollback);
    final least = minThumb < trackHeight ? minThumb : trackHeight;
    return h < least ? least : h;
  }

  /// The thumb's distance from the track's top: the bottom of the track for
  /// the live screen.
  double get thumbTop => scrollback == 0
      ? 0
      : (trackHeight - thumbHeight) * (scrollback - offset) / scrollback;

  /// The offset of a viewport whose thumb's top is [top] from the track's
  /// top, within the scrollback.
  int offsetFor(double top) {
    final travel = trackHeight - thumbHeight;
    if (scrollback == 0 || travel <= 0) {
      return 0;
    }
    final line = (top / travel * scrollback).round();
    final o = scrollback - line;
    return o < 0 ? 0 : (o > scrollback ? scrollback : o);
  }
}
