/// The browser's side of the widget's pointer: the mouse and the wheel over
/// the terminal, its selection, find, scrollbar and the highlights over the
/// cells, all of one [TerminalPointer].
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:twk_core/twk_core.dart' show Clock;
import 'package:twk_term/emulator.dart' show MouseProtocol;
import 'package:web/web.dart' as web;

import '../input/find.dart';
import '../input/links.dart';
import '../input/pointer_input.dart';
import '../input/selection.dart';
import 'overlay.dart';
import 'scrollbar.dart';
import 'terminal_widget.dart';

const _mouseDown = web.EventStreamProvider<web.MouseEvent>('mousedown');
const _mouseMove = web.EventStreamProvider<web.MouseEvent>('mousemove');
const _mouseUp = web.EventStreamProvider<web.MouseEvent>('mouseup');
const _mouseLeave = web.EventStreamProvider<web.MouseEvent>('mouseleave');
const _contextMenu = web.EventStreamProvider<web.MouseEvent>('contextmenu');
const _wheel = web.EventStreamProvider<web.WheelEvent>('wheel');

/// The [DomPointer] of a mouse or wheel event [e], relative to [canvas].
DomPointer domPointerOf(web.MouseEvent e, web.HTMLCanvasElement canvas) {
  final box = canvas.getBoundingClientRect();
  final wheel = e.isA<web.WheelEvent>() ? e as web.WheelEvent : null;
  return DomPointer(
    x: e.clientX - box.left,
    y: e.clientY - box.top,
    button: e.button,
    buttons: e.buttons,
    shift: e.shiftKey,
    alt: e.altKey,
    ctrl: e.ctrlKey,
    meta: e.metaKey,
    deltaX: wheel?.deltaX ?? 0,
    deltaY: wheel?.deltaY ?? 0,
    deltaMode: wheel?.deltaMode ?? 0,
    clickCount: e.detail < 1 ? 1 : e.detail,
  );
}

/// Everything the pointer does in a [TwkTerminalWidget]: it reports the
/// mouse to the program where the program tracks it, selects where it does
/// not (or Shift is held), scrolls the scrollback by the wheel and a
/// scrollbar, finds in the scrollback and draws the selection and the
/// matches over the cells.
///
/// It listens on the widget's host element, so it survives the widget
/// swapping its canvas for Canvas 2D after a lost WebGL context. The host
/// is made `position: relative` where it is not positioned, for the overlay
/// and the scrollbar.
final class TerminalPointer {
  /// The pointer of [widget], times by [clock].
  ///
  /// [onCopy] is given the text of a selection made, where [copyOnSelect] is
  /// set; [onContextMenu] told of a right click the program does not take
  /// (the host shows its menu: copy, paste, select all, clear, find);
  /// [focusInput] called at each press, to give the keyboard focus to the
  /// widget's input; [onFindChanged] told the current match's index (-1 for
  /// none) and the count of matches whenever they change; [onLink] told of a
  /// click on a link: an OSC 8 one, or with [plainTextLinks] a URL or a
  /// `file:line:col` in the text (a plain click, or Ctrl or Cmd where the
  /// program has the mouse).
  TerminalPointer(
    this.widget,
    this.clock, {
    bool copyOnSelect = false,
    String wordSeparators = defaultWordSeparators,
    void Function(String text)? onCopy,
    ContextMenuRequest? onContextMenu,
    this.focusInput,
    this.onFindChanged,
    this.onLink,
    this.afterFrame,
    bool plainTextLinks = true,
  }) : links = LinkFinder(widget.emulator, plainText: plainTextLinks),
       selection = CellSelection(
         widget.emulator,
         wordSeparators: wordSeparators,
       ),
       find = FindSession(widget.emulator) {
    final host = widget.host;
    if (web.window.getComputedStyle(host).position == 'static') {
      host.style.position = 'relative';
    }
    controller = PointerController(
      emulator: widget.emulator,
      view: widget.view,
      selection: selection,
      metrics: () => widget.metrics,
      clock: clock,
      onChanged: widget.requestDraw,
      onCopy: onCopy,
      onContextMenu: onContextMenu,
      copyOnSelect: copyOnSelect,
    );
    _overlay = HighlightOverlay(host);
    _scrollbar = ScrollbarOverlay(host, _scrollTo);
    _subscriptions.addAll([
      _mouseDown.forTarget(host).listen(_down),
      _mouseMove.forTarget(host).listen(_hover),
      _mouseLeave.forTarget(host).listen((_) => _setHover(null)),
      _wheel.forTarget(host).listen(_onWheel),
      _contextMenu.forTarget(host).listen(_onContextMenu),
    ]);
    widget.onFrame = _frame;
    widget.requestDraw();
  }

  /// The widget.
  final TwkTerminalWidget widget;

  /// Times the scrolling of a drag outside the screen and the refresh of a
  /// find.
  final Clock clock;

  /// What is selected.
  final CellSelection selection;

  /// The find in progress.
  final FindSession find;

  /// Finds the link under a cell.
  final LinkFinder links;

  /// Told of a click on a link.
  final void Function(LinkTarget target)? onLink;

  /// Called at the end of each frame with whether the rows or cursor changed:
  /// the widget has one frame hook and the pointer holds it, so the other
  /// layers over the cells (`AccessibilityMirror.frame`) are called from here.
  final void Function(bool changed)? afterFrame;

  /// What the pointer does, as plain values.
  late final PointerController controller;

  /// Called at each press.
  final void Function()? focusInput;

  /// Told the find's current index and match count.
  final void Function(int index, int count)? onFindChanged;

  late final HighlightOverlay _overlay;
  late final ScrollbarOverlay _scrollbar;
  final _subscriptions = <StreamSubscription<void>>[];
  StreamSubscription<void>? _dragMoves;
  StreamSubscription<void>? _dragUps;
  Timer? _refresh;
  var _disposed = false;
  // the link under the pointer, and the viewport cell it is over
  LinkRun? _hovered;
  (int, int)? _hoverCell;
  // the link a press began on, for the click
  LinkRun? _pressed;
  String? _hostCursor;
  String? _hostTitle;

  /// How long a find waits, after the screen changed, to search again.
  static const findRefreshInterval = Duration(milliseconds: 250);

  /// The overlay's canvas.
  web.HTMLCanvasElement get overlayCanvas => _overlay.canvas;

  /// The scrollbar's track.
  web.HTMLElement get scrollbarTrack => _scrollbar.track;

  // --------------------------------------------------------------- events --

  void _down(web.MouseEvent e) {
    focusInput?.call();
    final p = domPointerOf(e, widget.canvas);
    _pressed = null;
    if (e.button == 0 && onLink != null) {
      final run = _linkAt(p);
      final program = widget.emulator.mouseProtocol != MouseProtocol.off;
      final plain = !p.shift && !p.alt && p.clickCount == 1;
      if (run != null && plain && (!program || p.ctrl || p.meta)) {
        _pressed = run;
        if (program) {
          // Ctrl or Cmd gives the click to the link, not the program
          e.preventDefault();
          _dragUps ??= _mouseUp.forTarget(web.document).listen(_up);
          return;
        }
      }
    }
    final outcome = controller.down(p);
    if (outcome == PointerOutcome.taken) {
      e.preventDefault();
      // a drag leaves the element: follow it on the page
      _dragMoves ??= _mouseMove.forTarget(web.document).listen(_dragMove);
      _dragUps ??= _mouseUp.forTarget(web.document).listen(_up);
    }
  }

  void _dragMove(web.MouseEvent e) {
    _setHover(null);
    if (controller.move(domPointerOf(e, widget.canvas)) ==
        PointerOutcome.taken) {
      e.preventDefault();
    }
  }

  // motion over the element with no button down
  void _hover(web.MouseEvent e) {
    final p = domPointerOf(e, widget.canvas);
    if (_dragMoves == null) {
      controller.move(p);
      _setHover(_linkAt(p), _cellAt(p));
    }
  }

  void _up(web.MouseEvent e) {
    unawaited(_dragMoves?.cancel());
    unawaited(_dragUps?.cancel());
    _dragMoves = _dragUps = null;
    final p = domPointerOf(e, widget.canvas);
    if (controller.up(p) == PointerOutcome.taken) {
      e.preventDefault();
    }
    final pressed = _pressed;
    _pressed = null;
    if (pressed != null && !selection.active) {
      // a click: the press and the release on the same link
      final now = _linkAt(p);
      if (now != null && now.target == pressed.target) {
        onLink?.call(now.target);
      }
    }
  }

  // ---------------------------------------------------------------- links --

  (int, int) _cellAt(DomPointer p) {
    final m = widget.metrics;
    var x = (p.x / m.cssCellWidth).floor();
    var y = (p.y / m.cssCellHeight).floor();
    x = x < 0 ? 0 : (x >= widget.columns ? widget.columns - 1 : x);
    y = y < 0 ? 0 : (y >= widget.rows ? widget.rows - 1 : y);
    return (x, y);
  }

  int _topRow() => widget.emulator.screenAbsoluteRow - widget.view.scrollOffset;

  LinkRun? _linkAt(DomPointer p) {
    if (p.x < 0 || p.y < 0) {
      return null;
    }
    final (x, y) = _cellAt(p);
    return links.at(_topRow() + y, x);
  }

  void _setHover(LinkRun? run, [(int, int)? cell]) {
    final old = _hovered;
    _hoverCell = run == null ? null : cell;
    if (old?.target == run?.target &&
        old?.start == run?.start &&
        old?.end == run?.end) {
      return;
    }
    final style = widget.host.style;
    if (old == null) {
      _hostCursor = style.cursor;
      _hostTitle = widget.host.title;
    }
    _hovered = run;
    if (run == null) {
      style.cursor = _hostCursor ?? '';
      widget.host.title = _hostTitle ?? '';
    } else {
      style.cursor = 'pointer';
      widget.host.title = run.target.uri ?? run.target.text;
    }
    widget.requestDraw();
  }

  void _onWheel(web.WheelEvent e) {
    if (controller.wheel(domPointerOf(e, widget.canvas)) ==
        PointerOutcome.taken) {
      e.preventDefault();
    }
  }

  void _onContextMenu(web.MouseEvent e) {
    if (controller.contextMenu(domPointerOf(e, widget.canvas))) {
      e.preventDefault();
    }
  }

  // ------------------------------------------------------------ the frame --

  void _frame(bool changed) {
    if (_disposed) {
      return;
    }
    if (changed) {
      selection.validate();
      final cell = _hoverCell;
      if (cell != null) {
        // what is under the pointer may have been written over
        _setHover(links.at(_topRow() + cell.$2, cell.$1), cell);
      }
      if (find.active) {
        _scheduleRefresh();
      }
    }
    _drawLayers();
    afterFrame?.call(changed);
  }

  // where the canvas is in the host's padding box, measured when the widget's
  // layout changed: reading it forces a layout, and the frames in between do
  // not move it. A host layout change that moves the canvas without a
  // resize reaches here through the widget's fit(), which the embedder calls
  // (nothing observes the host).
  var _measuredVersion = -1;
  var _canvasLeft = 0.0;
  var _canvasTop = 0.0;
  var _canvasWidth = 0.0;

  void _measureCanvas() {
    final version = widget.layoutVersion;
    if (version == _measuredVersion) {
      return;
    }
    _measuredVersion = version;
    final host = widget.host;
    final at = widget.canvas.getBoundingClientRect();
    final origin = host.getBoundingClientRect();
    _canvasLeft = at.left - origin.left - host.clientLeft;
    _canvasTop = at.top - origin.top - host.clientTop;
    _canvasWidth = at.width;
  }

  void _drawLayers() {
    final view = widget.view;
    final top = widget.emulator.screenAbsoluteRow - view.scrollOffset;
    final rows = view.rows;
    final columns = view.columns;
    final theme = view.theme;
    final hovered = _hovered;
    // the canvas is where the host's padding leaves it: the layers go there
    _measureCanvas();
    final left = _canvasLeft;
    final topEdge = _canvasTop;
    _overlay
      ..resize(widget.metrics, widget.columns, widget.rows)
      ..place(left, topEdge);
    _scrollbar.place(left + _canvasWidth, topEdge);
    var matches = const <CellSpan>[];
    var current = const <CellSpan>[];
    if (find.active) {
      final cur = find.current;
      final all = <CellSpan>[];
      for (final m in find.matches) {
        if (m.endRow < top || m.startRow >= top + rows) {
          continue;
        }
        if (m != cur) {
          all.addAll(m.spans(top, rows, columns));
        }
      }
      matches = all;
      current = cur?.spans(top, rows, columns) ?? const [];
    }
    _overlay.draw(
      Highlights(
        selection: selection.spans(top, rows, columns),
        matches: matches,
        current: current,
        link: hovered == null
            ? const []
            : LinkFinder.spans(hovered, top, rows, columns),
        selectionColor: theme == null
            ? 0x3a5a8c
            : (widget.focused
                  ? theme.selectionBackground
                  : theme.selectionInactiveBackground),
      ),
    );
    _scrollbar.update(
      ScrollbarGeometry(
        trackHeight: widget.metrics.cssCellHeight * widget.rows,
        rows: rows,
        scrollback: view.scrollbackLength,
        offset: view.scrollOffset,
      ),
    );
  }

  void _scrollTo(int offset) {
    widget.view.scrollTo(offset);
    widget.requestDraw();
  }

  // ----------------------------------------------------------- selection --

  /// Whether a selection is made.
  bool get hasSelection => selection.active;

  /// The text selected, '' where none is.
  String get selectedText => selection.text();

  /// Selects all of the scrollback and the screen.
  void selectAll() {
    selection.selectAll();
    widget.requestDraw();
  }

  /// Drops the selection.
  void clearSelection() {
    selection.clear();
    widget.requestDraw();
  }

  // ----------------------------------------------------------------- find --

  /// Searches for [query] and shows the newest match. Returns the number of
  /// matches.
  int findText(String query, {FindOptions options = const FindOptions()}) {
    find.search(query, options: options);
    _found();
    return find.matches.length;
  }

  /// Moves to the next match (the first after the last) and shows it.
  void findNext() {
    find.next();
    _found();
  }

  /// Moves to the previous match and shows it.
  void findPrevious() {
    find.previous();
    _found();
  }

  /// Ends the find: the highlights go.
  void clearFind() {
    find.clear();
    _refresh?.cancel();
    _refresh = null;
    onFindChanged?.call(-1, 0);
    widget.requestDraw();
  }

  void _found() {
    final m = find.current;
    if (m != null) {
      reveal(m.startRow);
    }
    onFindChanged?.call(find.currentIndex, find.matches.length);
    widget.requestDraw();
  }

  /// Scrolls the viewport, if it has to, to show the absolute row [row],
  /// in the middle.
  void reveal(int row) {
    final view = widget.view;
    final top = widget.emulator.screenAbsoluteRow - view.scrollOffset;
    if (row >= top && row < top + view.rows) {
      return;
    }
    view.scrollTo(widget.emulator.screenAbsoluteRow - (row - view.rows ~/ 2));
    widget.requestDraw();
  }

  void _scheduleRefresh() {
    if (_refresh != null) {
      return;
    }
    _refresh = clock.timer(findRefreshInterval, () {
      _refresh = null;
      if (_disposed || !find.active) {
        return;
      }
      final before = find.matches.length;
      final index = find.currentIndex;
      find.refresh();
      if (find.matches.length != before || find.currentIndex != index) {
        onFindChanged?.call(find.currentIndex, find.matches.length);
      }
      widget.requestDraw();
    });
  }

  /// Removes what it added to the page and stops listening.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final s in _subscriptions) {
      unawaited(s.cancel());
    }
    _subscriptions.clear();
    unawaited(_dragMoves?.cancel());
    unawaited(_dragUps?.cancel());
    _refresh?.cancel();
    _setHover(null);
    controller.dispose();
    if (widget.onFrame == _frame) {
      widget.onFrame = null;
    }
    _overlay.dispose();
    _scrollbar.dispose();
  }
}
