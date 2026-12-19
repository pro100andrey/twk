/// The terminal widget as the extension's page sees it: one object whose
/// members take and give JavaScript values (numbers, strings, arrays, plain
/// objects, functions), the Dart half of the page's `TwkSurface`
/// (`editors/vscode/src/webview/twk_surface.ts`).
///
/// It puts the widget's pieces together: [TwkTerminalWidget] (emulator, view,
/// renderer), [DomInput] and [InputController] (the keyboard), and the page's
/// policy: what the terminal answers and which requests of the program are
/// passed on (the extension's `Answers`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show Clock, StyleId, kCont, kWide;
import 'package:twk_term/emulator.dart';
import 'package:web/web.dart' as web;

import 'dom/dom_input.dart';
import 'input/dom_key.dart';
import 'input/find.dart' show FindOptions;
import 'input/input_controller.dart';
import 'input/links.dart' show LinkTarget;
import 'model/metrics.dart';
import 'model/theme.dart';
import 'web/a11y.dart';
import 'web/pointer.dart';
import 'web/terminal_widget.dart';

/// What the page's `Answers` ask of the emulator's answers policy: the
/// queries in [deny] (`synchronizedOutput`, `graphemes`, `inBandResize`,
/// `margins`, `colorSchemeReports`, `colors`, `deviceAttributes`) are not
/// answered, XTVERSION says [version] (none where null) and `CSI 16 t`
/// answers where [cellSize] and the kitty keyboard protocol is spoken where
/// [kittyKeyboard].
AnswersPolicy answersPolicyOf({
  Set<String> deny = const {},
  String? version,
  bool cellSize = false,
  bool kittyKeyboard = true,
}) => AnswersPolicy(
  unrecognisedModes: {
    if (deny.contains('synchronizedOutput')) 2026,
    if (deny.contains('graphemes')) 2027,
    if (deny.contains('margins')) 69,
    if (deny.contains('colorSchemeReports')) 2031,
  },
  inBandResize: !deny.contains('inBandResize'),
  deviceAttributes: !deny.contains('deviceAttributes'),
  colorQueries: deny.contains('colors')
      ? ColorQueries.deny
      : ColorQueries.answer,
  version: version,
  cellSize: cellSize,
  kittyKeyboard: kittyKeyboard,
);

/// What of the page's `Answers` the facade acts on besides the emulator's
/// policy: which requests of the program it passes to the page.
final class FacadeAnswers {
  /// Answers as the page sends them.
  const FacadeAnswers({
    this.deny = const {},
    this.version,
    this.cellSize = false,
    this.kittyKeyboard = false,
    this.notifications = false,
    this.progress = false,
    this.pointerShapes = false,
    this.clipboard = false,
    this.images,
  });

  /// Nothing answered, nothing passed on: until the page says what to.
  static const nothing = FacadeAnswers();

  /// The queries not answered.
  final Set<String> deny;

  /// XTVERSION's name, null for no answer.
  final String? version;

  /// Whether `CSI 16 t` is answered.
  final bool cellSize;

  /// Whether kitty's keyboard protocol is spoken: its query answered, its
  /// flags honoured.
  final bool kittyKeyboard;

  /// Whether OSC 777 notifications are passed on.
  final bool notifications;

  /// Whether OSC 9;4 progress is passed on.
  final bool progress;

  /// Whether OSC 22 changes the pointer's shape.
  final bool pointerShapes;

  /// Whether OSC 52 writes are passed on.
  final bool clipboard;

  /// The one protocol whose images are kept and drawn: the page's
  /// `graphics`; null where it is `none` or missing.
  final ImageProtocol? images;

  /// The emulator's policy for these answers.
  AnswersPolicy get policy => answersPolicyOf(
    deny: deny,
    version: version,
    cellSize: cellSize,
    kittyKeyboard: kittyKeyboard,
  );
}

/// The pointer's shape OSC 22 names, a CSS cursor name: null for the
/// terminal's own (an empty name), `none` (a name that is no cursor's) for
/// anything else.
String? pointerShapeOf(String name) {
  if (name.isEmpty) {
    return null;
  }
  return RegExp(r'^[a-z][a-z-]*$').hasMatch(name) ? name : 'none';
}

/// The terminal in `host` for the extension's page.
///
/// What it takes through its constructor is what the widget takes: the
/// [Clock] and, where a test drives the frames, the frame request.
@JSExport()
final class TwkTerminalFacade {
  /// A terminal of [columns] by [rows] in the host element, with no input where
  /// [readOnly] (the trace viewer's: no keys, no scrollback).
  TwkTerminalFacade({
    required web.HTMLElement host,
    required Clock clock,
    String fontFamily = 'monospace',
    double fontSize = 14,
    TerminalTheme? theme,
    int columns = 80,
    int rows = 24,
    bool readOnly = false,
    bool copyOnSelect = false,
    bool screenReader = false,
    int ambiguousWidth = 1,
    bool? darkScheme,
    RendererChoice renderer = RendererChoice.auto,
    double? devicePixelRatio,
    FrameRequest? requestFrame,
  }) : _host = host,
       _clock = clock,
       _font = TerminalFont(family: fontFamily, size: fontSize),
       _upstream = requestFrame ?? _animationFrame {
    if (web.window.getComputedStyle(host).position == 'static') {
      host.style.position = 'relative';
    }
    widget = TwkTerminalWidget(
      host: host,
      clock: clock,
      font: _font,
      theme: theme,
      columns: columns,
      rows: rows,
      renderer: renderer,
      devicePixelRatio: devicePixelRatio,
      scrollbackLimit: readOnly ? 0 : 1000,
      ambiguousWidth: ambiguousWidth,
      onOutput: _output,
      onEvent: _event,
      requestFrame: _requestFrame,
    );
    widget.emulator.answers = _answers.policy;
    widget.emulator.colorSchemeDark = darkScheme;
    _mirror = AccessibilityMirror(widget, clock, enabled: screenReader);
    _pointer = TerminalPointer(
      widget,
      clock,
      copyOnSelect: copyOnSelect,
      onLink: _link,
      afterFrame: _mirror.frame,
      onCopy: (text) => _tell(_copies, [text.toJS]),
      onContextMenu: (x, y, hasSelection) {
        if (_menus.isEmpty) {
          // nobody to show a menu: the page's own default one is left
          return false;
        }
        _tell(_menus, [x.toJS, y.toJS, hasSelection.toJS]);
        return true;
      },
      focusInput: () => _input?.focus(),
      onFindChanged: (index, count) => _tell(_finds, [index.toJS, count.toJS]),
    );
    _sizeCells();
    if (readOnly) {
      widget.focused = false;
    } else {
      _openInput();
    }
  }

  /// The widget the facade drives.
  late final TwkTerminalWidget widget;

  late final TerminalPointer _pointer;
  late final AccessibilityMirror _mirror;

  final web.HTMLElement _host;
  final Clock _clock;
  final FrameRequest _upstream;
  TerminalFont _font;
  FacadeAnswers _answers = FacadeAnswers.nothing;
  DomInput? _input;
  JSFunction? _beforeKey;
  web.KeyboardEvent? _keyEvent;
  JSFunction? _keyListener;
  final _inputs = <JSFunction>[];
  final _resizes = <JSFunction>[];
  final _requests = <JSFunction>[];
  final _acks = <JSFunction>[];
  final _copies = <JSFunction>[];
  final _menus = <JSFunction>[];
  final _finds = <JSFunction>[];
  final _diffs = <JSFunction>[];
  // the words of the rows the last frame showed, kept while the diff is on
  List<Uint64List>? _diffSeen;
  var _disposed = false;
  var _cursor = '';
  web.HTMLCanvasElement? _styled;

  // the frames, and the writes acknowledged by them
  void Function()? _wanted;
  Timer? _fallback;
  var _running = false;
  var _more = false;

  /// How long a frame may be asked for in vain (a page that is hidden gets
  /// no animation frames) before it is run anyway: what is written is still
  /// parsed, and acknowledged, and the pty is not held up.
  static const hiddenFrame = Duration(milliseconds: 100);

  static void _animationFrame(void Function() callback) {
    web.window.requestAnimationFrame(((double _) => callback()).toJS);
  }

  // -------------------------------------------------------------- frames --

  void _requestFrame(void Function() callback) {
    if (_disposed) {
      return;
    }
    if (_running) {
      // asked for again inside a frame: the queue was not drained
      _more = true;
    }
    _wanted = callback;
    _fallback ??= _clock.timer(hiddenFrame, _frame);
    _upstream(_frame);
  }

  void _frame() {
    final callback = _wanted;
    if (callback == null || _disposed) {
      return;
    }
    _wanted = null;
    _fallback?.cancel();
    _fallback = null;
    _running = true;
    _more = false;
    _sizeCells();
    try {
      callback();
    } finally {
      _running = false;
    }
    _afterFrame();
    if (!_more) {
      _acknowledge();
    }
  }

  void _acknowledge() {
    if (_acks.isEmpty) {
      return;
    }
    final acks = List<JSFunction>.of(_acks);
    _acks.clear();
    for (final ack in acks) {
      ack.callAsFunction();
    }
  }

  /// The cell's size in CSS pixels, for what the program asks of it
  /// (`CSI 16 t`, in-band resize).
  void _sizeCells() {
    final m = widget.metrics;
    widget.emulator
      ..cellPixelWidth = m.cssCellWidth.round()
      ..cellPixelHeight = m.cssCellHeight.round();
  }

  void _afterFrame() {
    _diffFrame();
    final input = _input;
    if (input != null) {
      final m = widget.metrics;
      input.moveTo(
        widget.view.cursorX * m.cssCellWidth,
        widget.view.cursorY * m.cssCellHeight,
        m.cssCellWidth,
        m.cssCellHeight,
      );
    }
    _applyCursor();
  }

  /// Tells the diff listeners which cells the frame just drawn changed.
  void _diffFrame() {
    final seen = _diffSeen;
    if (seen == null) {
      return;
    }
    final view = widget.view;
    if (seen.length != view.rows || view.full) {
      // a first frame, a resize, a redraw of everything: no cell is news
      _diffSeen = [
        for (var y = 0; y < view.rows; y++) Uint64List.fromList(view.row(y)),
      ];
      return;
    }
    final changed = <JSAny?>[];
    for (final y in view.changedRows) {
      final now = view.row(y);
      final before = seen[y];
      for (var x = 0; x < now.length; x++) {
        if (now[x] != before[x]) {
          changed
            ..add(x.toJS)
            ..add(y.toJS);
        }
      }
      before.setAll(0, now);
    }
    if (changed.isNotEmpty) {
      final cells = changed.toJS;
      for (final l in List<JSFunction>.of(_diffs)) {
        l.callAsFunction(null, cells);
      }
    }
  }

  void _applyCursor() {
    final canvas = widget.canvas;
    if (!identical(canvas, _styled) || canvas.style.cursor != _cursor) {
      canvas.style.cursor = _cursor;
      _styled = canvas;
    }
  }

  // ------------------------------------------------------------- output --

  void _output(Uint8List bytes) {
    String text;
    var binary = false;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      // a report no UTF-8 reads (the mouse's X10 encoding): one char a byte
      text = latin1.decode(bytes);
      binary = true;
    }
    for (final listener in List<JSFunction>.of(_inputs)) {
      listener.callAsFunction(null, text.toJS, binary.toJS);
    }
  }

  void _event(TerminalEvent event) {
    switch (event) {
      case NotificationRequested(:final title, :final body)
          // an OSC 9 notification has no title: the page's policy is for
          // OSC 777's
          when _answers.notifications && title.isNotEmpty:
        _request({'type': 'notify', 'title': title, 'body': body});
      case ProgressChanged(:final state, :final percent)
          when _answers.progress && state >= 0 && state <= 4:
        _request({
          'type': 'progress',
          'state': state,
          'percent': state == 0 || state == 3 ? null : percent,
        });
      case ClipboardWrite(:final text) when _answers.clipboard:
        _request({'type': 'clipboard', 'text': text});
      // what the program says of itself: no policy of the page's
      case TitleChanged(:final title):
        _request({'type': 'title', 'title': title});
      case WorkingDirectoryChanged(:final uri):
        _request({'type': 'cwd', 'uri': uri.toString()});
      case PointerShapeChanged(:final shape) when _answers.pointerShapes:
        final css = pointerShapeOf(shape);
        if (css != 'none') {
          _setPointer(css);
        }
      default:
        break;
    }
  }

  void _request(Map<String, Object?> request) {
    final value = request.jsify();
    for (final listener in List<JSFunction>.of(_requests)) {
      listener.callAsFunction(null, value);
    }
  }

  /// A link of the screen was activated: passed to the page, which decides
  /// whether it may be opened. What makes links (the widget's link layer)
  /// calls this.
  void openLink(String uri) => _request({'type': 'openLink', 'uri': uri});

  // a click on a link: what has a URI is the page's to open; a file named
  // relative to the program's directory, or as `package:`, has none, and the
  // page's host resolves its path
  void _link(LinkTarget target) {
    final uri = target.uri;
    if (uri != null) {
      openLink(uri);
      return;
    }
    final path = target.path;
    if (path != null) {
      _request({
        'type': 'openFile',
        'path': path,
        'line': target.line ?? 1,
        'column': target.column ?? 1,
      });
    }
  }

  void _setPointer(String? css) {
    _cursor = css ?? '';
    _applyCursor();
  }

  // --------------------------------------------------------------- input --

  void _openInput() {
    final controller = InputController(
      widget.emulator,
      beforeKey: _pageKey,
    );
    _input = DomInput(_host, controller);
    // the page's handler is given the browser's event, which the
    // controller's key is a copy of: kept while the event is dispatched
    // (the capture phase of the host comes before the textarea's)
    final listener = ((web.KeyboardEvent e) => _keyEvent = e).toJS;
    _keyListener = listener;
    for (final type in const ['keydown', 'keyup']) {
      _host.addEventListener(type, listener, true.toJS);
    }
    _input!.textarea
      ..addEventListener('focus', ((web.Event _) => _focus(focused: true)).toJS)
      ..addEventListener(
        'blur',
        ((web.Event _) => _focus(focused: false)).toJS,
      );
  }

  bool _pageKey(DomKey key) {
    final handler = _beforeKey;
    final event = _keyEvent;
    if (handler == null || event == null) {
      return false;
    }
    final taken = handler.callAsFunction(null, event);
    return taken.isA<JSBoolean>() && (taken! as JSBoolean).toDart;
  }

  void _focus({required bool focused}) {
    widget.focused = focused;
    widget.emulator.sendFocus(focused: focused);
  }

  // ---------------------------------------------------- the JS interface --

  /// Writes [data], the program's output (UTF-8 bytes), to the terminal;
  /// [parsed] is called once it is parsed and drawn (the page's
  /// acknowledgement of it), in the order of the writes.
  void write(JSUint8Array data, JSFunction? parsed) {
    if (_disposed) {
      return;
    }
    // a copy: the queue reads the bytes at the next frame, and the page's
    // buffer is not ours to keep
    widget.write(Uint8List.fromList(data.toDart));
    if (parsed != null) {
      _acks.add(parsed);
    }
  }

  /// Back to a new terminal, the scrollback gone.
  void reset() {
    widget.emulator.reset();
    widget.view.scrollToBottom();
    widget.requestDraw();
  }

  /// The screen [columns] by [lines] cells; the page is told once if that
  /// changes it.
  void resize(JSNumber columns, JSNumber lines) =>
      _resized(() => widget.resize(columns.toDartInt, lines.toDartInt));

  /// The screen the size of its element.
  void fit() {
    if (_host.clientWidth > 0 && _host.clientHeight > 0) {
      _resized(widget.fit);
    }
  }

  void _resized(void Function() change) {
    final columns = widget.columns;
    final rows = widget.rows;
    change();
    if (columns != widget.columns || rows != widget.rows) {
      for (final l in List<JSFunction>.of(_resizes)) {
        l.callAsFunction(null, widget.columns.toJS, widget.rows.toJS);
      }
    }
  }

  /// Takes the keyboard focus.
  void focus() => _input?.focus();

  /// Pastes [text]: bracketed where the program asked, lines ended by CR.
  void paste(JSString text) => widget.emulator.sendPaste(text.toDart);

  /// The text selected, empty where there is none.
  JSString selection() => _pointer.selectedText.toJS;

  /// Selects the scrollback and the screen.
  void selectAll() => _pointer.selectAll();

  /// Drops the selection.
  void clearSelection() => _pointer.clearSelection();

  /// Searches the scrollback and the screen for [query] and shows the newest
  /// match; [options] is `{caseSensitive, regex, wholeWord}`, every key
  /// optional. Returns the number of matches ([onFind] is told as well).
  JSNumber findText(JSString query, [JSObject? options]) {
    bool flag(String name) {
      final v = options?.getProperty<JSAny?>(name.toJS);
      return v.isA<JSBoolean>() && (v! as JSBoolean).toDart;
    }

    return _pointer
        .findText(
          query.toDart,
          options: FindOptions(
            caseSensitive: flag('caseSensitive'),
            regex: flag('regex'),
            wholeWord: flag('wholeWord'),
          ),
        )
        .toJS;
  }

  /// Shows the next match (the first after the last).
  void findNext() => _pointer.findNext();

  /// Shows the previous match.
  void findPrevious() => _pointer.findPrevious();

  /// Ends the find: the highlights go.
  void clearFind() => _pointer.clearFind();

  /// [listener] gets the text of a selection just made, where the terminal
  /// copies on select.
  void onCopy(JSFunction listener) => _copies.add(listener);

  /// [listener] gets `(x, y, hasSelection)` for a right click the program
  /// does not take: CSS pixels from the screen's top left, for the page's
  /// menu.
  void onContextMenu(JSFunction listener) => _menus.add(listener);

  /// Whether the cells each frame changes are told to [onFrameDiff]: off at
  /// first. A frame that redraws everything (the first, a resize, a new
  /// theme) is no news and is not told.
  void frameDiff(JSBoolean on) {
    if (!on.toDart) {
      _diffSeen = null;
    } else if (_diffSeen == null) {
      final view = widget.view;
      _diffSeen = [
        for (var y = 0; y < view.rows; y++) Uint64List.fromList(view.row(y)),
      ];
    }
  }

  /// [listener] gets `[x0, y0, x1, y1, ...]`, the cells the last frame
  /// changed (a glyph or a style), while [frameDiff] is on.
  void onFrameDiff(JSFunction listener) => _diffs.add(listener);

  /// [listener] gets `(index, count)` when the find's matches change: the
  /// current match's index (-1 for none) and how many there are.
  void onFind(JSFunction listener) => _finds.add(listener);

  void _tell(List<JSFunction> listeners, List<JSAny?> args) {
    for (final l in List<JSFunction>.of(listeners)) {
      switch (args.length) {
        case 1:
          l.callAsFunction(null, args[0]);
        case 2:
          l.callAsFunction(null, args[0], args[1]);
        default:
          l.callAsFunction(null, args[0], args[1], args[2]);
      }
    }
  }

  /// The colors, as `{foreground, background, cursor, selectionBackground,
  /// selectionInactiveBackground, ansi}` of `0xRRGGBB` numbers: a key left
  /// out, and an ansi entry that is -1, keep the default.
  void setTheme(JSObject theme) => widget.setTheme(themeOf(theme));

  /// The page theme's kind, `'dark'` or `'light'`: what `CSI ? 996 n` answers
  /// and mode 2031 reports a change of, whatever the colors of the theme
  /// are. Anything else gives it back to the background's brightness.
  void setColorScheme(JSString kind) =>
      widget.emulator.colorSchemeDark = _darkOf(kind.toDart);

  /// Draws with the font [family] of [size] CSS pixels.
  void setFont(JSString family, JSNumber size) {
    _font = TerminalFont(
      family: family.toDart,
      size: size.toDartDouble,
      lineHeight: _font.lineHeight,
      letterSpacing: _font.letterSpacing,
      weight: _font.weight,
      boldWeight: _font.boldWeight,
    );
    widget.setFont(_font);
    _sizeCells();
  }

  /// [listener] gets what the program is to receive, `(data, binary)`: the
  /// person's typing, the terminal's answers, the keys it encodes.
  /// `binary` is true where the bytes are not UTF-8 (then one char each).
  void onInput(JSFunction listener) => _inputs.add(listener);

  /// [listener] gets `(columns, lines)` when the size changes.
  void onResize(JSFunction listener) => _resizes.add(listener);

  /// [listener] gets what the program asks of the editor, as
  /// `{type: 'notify' | 'progress' | 'clipboard' | 'openLink' | 'openFile',
  /// ...}` of the extension's `TerminalRequest`; `openFile` is
  /// `{path, line, column}` for a file the text names relative to the
  /// program's directory or as `package:`.
  void onRequest(JSFunction listener) => _requests.add(listener);

  /// [handler], called with each `KeyboardEvent` before the terminal gets
  /// it, returns true for a key the page took: the terminal leaves it, and
  /// the event goes on. Null takes it off.
  void beforeKey(JSFunction? handler) => _beforeKey = handler;

  /// The screen as shown: `{buffer, rows, backgrounds, cursorRow}`, as the
  /// extension's `ScreenSnapshot`.
  JSObject snapshot() {
    final em = widget.emulator;
    final back = widget.view.scrollOffset;
    final sb = em.scrollbackLength;
    final rows = <String>[];
    final backgrounds = <String>[];
    for (var y = 0; y < em.height; y++) {
      final i = sb - back + y;
      final line = i < sb ? em.scrollbackLine(i) : em.line(i - sb);
      rows.add(line.text(em.glyphs));
      final bg = StringBuffer();
      for (var x = 0; x < line.width; x++) {
        bg.write(
          em.styles.bgOf(StyleId(line.styleAt(x))).isDefault ? ' ' : '#',
        );
      }
      backgrounds.add(bg.toString().trimRight());
    }
    return {
          'buffer': em.alternateScreen ? 'alternate' : 'normal',
          'rows': rows,
          'backgrounds': backgrounds,
          'cursorRow': cursorRow().toDartInt,
        }.jsify()!
        as JSObject;
  }

  /// The row of the screen shown the cursor is on; off it (below, or
  /// negative above) where scrolled back.
  JSNumber cursorRow() =>
      (widget.emulator.cursorY + widget.view.scrollOffset).toJS;

  /// The line of row [y] of the screen shown (scrolled back, the history's).
  TerminalLine _shownLine(int y) {
    final em = widget.emulator;
    final i = em.scrollbackLength - widget.view.scrollOffset + y;
    return i < em.scrollbackLength
        ? em.scrollbackLine(i)
        : em.line(i - em.scrollbackLength);
  }

  /// The cell at column [x] of [line], as the extension's `CellInfo`: its
  /// text (`''` for the second half of a wide glyph, which the first holds),
  /// its width in columns (0 for that second half), the colors as twk's
  /// `Color` values (0 default, `0x1000000 | rgb`, `0x2000000 | index`), the
  /// attributes as `Attr`'s bits, and the link's target or null.
  Map<String, Object?> _cellOf(TerminalLine line, int x) {
    final em = widget.emulator;
    final glyph = line.glyphAt(x);
    final id = StyleId(line.styleAt(x));
    final continuation = glyph & kCont != 0;
    return {
      'text': continuation ? '' : em.glyphs.stringOf(glyph),
      'width': continuation ? 0 : (glyph & kWide != 0 ? 2 : 1),
      'fg': em.styles.fgOf(id).value,
      'bg': em.styles.bgOf(id).value,
      'ul': em.styles.underlineColorOf(id).value,
      'attrs': em.styles.attrsOf(id),
      'link': em.styles.linkOf(id),
    };
  }

  /// The cell at column [x], row [y] of the screen shown, as the extension's
  /// `CellInfo`; null off the screen.
  JSObject? cellAt(JSNumber x, JSNumber y) {
    final cx = x.toDartInt;
    final cy = y.toDartInt;
    if (cx < 0 || cy < 0 || cx >= widget.columns || cy >= widget.rows) {
      return null;
    }
    return _cellOf(_shownLine(cy), cx).jsify()! as JSObject;
  }

  /// Every cell of the screen shown, as the extension's `ScreenCells`:
  /// `{columns, lines, cursor, cells}`, the cursor `[column, row]` or null
  /// where it is hidden or scrolled off the screen shown, `cells` rows of
  /// `CellInfo`.
  JSObject screenCells() {
    final em = widget.emulator;
    final row = em.cursorY + widget.view.scrollOffset;
    final shown = em.cursorVisible && row >= 0 && row < widget.rows;
    return {
          'columns': widget.columns,
          'lines': widget.rows,
          'cursor': shown ? [em.cursorX, row] : null,
          'cells': [
            for (var y = 0; y < widget.rows; y++)
              [
                for (final line in [_shownLine(y)])
                  for (var x = 0; x < widget.columns; x++) _cellOf(line, x),
              ],
          ],
        }.jsify()!
        as JSObject;
  }

  /// Where the screen is and what its cells are, as the extension's
  /// `CellGeometry`; null where it is not shown.
  JSObject? cellGeometry() {
    final box = widget.canvas.getBoundingClientRect();
    if (box.width <= 0 || box.height <= 0) {
      return null;
    }
    return {
          'left': box.left,
          'top': box.top,
          'width': box.width,
          'height': box.height,
          'columns': widget.columns,
          'lines': widget.rows,
        }.jsify()!
        as JSObject;
  }

  /// The pointer's shape over the terminal, a CSS cursor; null, its own.
  void pointerShape(JSString? css) => _setPointer(css?.toDart);

  /// What the terminal answers and passes on from now on, as the page's
  /// `Answers`: `{deny, version, cellSize, notifications, progress,
  /// pointerShapes, clipboard, graphics}`; `graphics` is `sixel`, `kitty` or
  /// `iterm2` to keep and draw the images of that protocol only, `none` or
  /// missing to keep none. An app is taken: the keyboard flags it set
  /// are dropped (on the screen shown) and the pointer is the terminal's.
  void configure(JSObject answers) => configureWith(answersOf(answers));

  /// [configure] for a Dart embedder: [answers] as they are.
  void configureWith(FacadeAnswers answers) {
    _answers = answers;
    widget.switchAnswers(_answers.policy);
    widget.setImages(_answers.images);
    _setPointer(null);
  }

  /// The columns of the screen.
  JSNumber get columns => widget.columns.toJS;

  /// The rows of the screen.
  JSNumber get lines => widget.rows.toJS;

  /// Takes the terminal out of the page.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _fallback?.cancel();
    _acks.clear();
    final listener = _keyListener;
    if (listener != null) {
      for (final type in const ['keydown', 'keyup']) {
        _host.removeEventListener(type, listener, true.toJS);
      }
    }
    _pointer.dispose();
    _mirror.enabled = false;
    _input?.dispose();
    widget.dispose();
  }

  /// This object as a JavaScript one, with the members above.
  JSObject get handle => createJSInteropWrapper(this);
}

/// The [FacadeAnswers] of the page's `Answers` object.
FacadeAnswers answersOf(JSObject answers) {
  bool flag(String name) =>
      answers.getProperty<JSAny?>(name.toJS).isA<JSBoolean>() &&
      answers.getProperty<JSBoolean>(name.toJS).toDart;
  final deny = answers.getProperty<JSAny?>('deny'.toJS);
  final version = answers.getProperty<JSAny?>('version'.toJS);
  final graphics = answers.getProperty<JSAny?>('graphics'.toJS);
  return FacadeAnswers(
    deny: deny.isA<JSArray<JSAny?>>()
        ? {
            for (final q in (deny! as JSArray<JSAny?>).toDart)
              if (q.isA<JSString>()) (q! as JSString).toDart,
          }
        : const {},
    version: version.isA<JSString>() ? (version! as JSString).toDart : null,
    cellSize: flag('cellSize'),
    kittyKeyboard: flag('kittyKeyboard'),
    notifications: flag('notifications'),
    progress: flag('progress'),
    pointerShapes: flag('pointerShapes'),
    clipboard: flag('clipboard'),
    images: switch (graphics.isA<JSString>()
        ? (graphics! as JSString).toDart
        : null) {
      'sixel' => ImageProtocol.sixel,
      'kitty' => ImageProtocol.kitty,
      'iterm2' => ImageProtocol.iterm2,
      _ => null,
    },
  );
}

bool? _darkOf(String? kind) => switch (kind) {
  'dark' => true,
  'light' => false,
  _ => null,
};

/// The [TerminalTheme] of the page's theme object (see
/// [TwkTerminalFacade.setTheme]).
TerminalTheme themeOf(JSObject theme) {
  final base = TerminalTheme();
  int? color(String name) {
    final v = theme.getProperty<JSAny?>(name.toJS);
    return v.isA<JSNumber>() ? (v! as JSNumber).toDartInt : null;
  }

  final ansi = base.ansi.toList();
  final given = theme.getProperty<JSAny?>('ansi'.toJS);
  if (given.isA<JSArray<JSAny?>>()) {
    final list = (given! as JSArray<JSAny?>).toDart;
    for (var i = 0; i < 16 && i < list.length; i++) {
      final c = list[i];
      if (c.isA<JSNumber>() && (c! as JSNumber).toDartInt >= 0) {
        ansi[i] = (c as JSNumber).toDartInt;
      }
    }
  }
  return TerminalTheme(
    foreground: color('foreground') ?? base.foreground,
    background: color('background') ?? base.background,
    cursor: color('cursor'),
    selectionBackground:
        color('selectionBackground') ?? base.selectionBackground,
    selectionInactiveBackground:
        color('selectionInactiveBackground') ??
        base.selectionInactiveBackground,
    ansi: ansi,
  );
}

/// What a page's JavaScript calls to make a terminal (`create(host,
/// options)`): `options` is `{fontFamily, fontSize, theme, readOnly,
/// columns, rows, copyOnSelect, screenReader, ambiguousWidth, colorScheme}`,
/// every key optional; `colorScheme` is `'dark'` or `'light'`
/// ([TwkTerminalFacade.setColorScheme]); `ambiguousWidth` is 1 (the default)
/// or 2, the columns of a character of East Asian ambiguous width;
/// `screenReader` builds the mirror of the rows a screen reader reads.
TwkTerminalFacade createFacade(
  web.HTMLElement host,
  JSObject options,
  Clock clock, {
  FrameRequest? requestFrame,
  RendererChoice renderer = RendererChoice.auto,
  double? devicePixelRatio,
}) {
  String? text(String name) {
    final v = options.getProperty<JSAny?>(name.toJS);
    return v.isA<JSString>() ? (v! as JSString).toDart : null;
  }

  double? number(String name) {
    final v = options.getProperty<JSAny?>(name.toJS);
    return v.isA<JSNumber>() ? (v! as JSNumber).toDartDouble : null;
  }

  final theme = options.getProperty<JSAny?>('theme'.toJS);
  final readOnly = options.getProperty<JSAny?>('readOnly'.toJS);
  final copy = options.getProperty<JSAny?>('copyOnSelect'.toJS);
  final reader = options.getProperty<JSAny?>('screenReader'.toJS);
  return TwkTerminalFacade(
    host: host,
    clock: clock,
    fontFamily: text('fontFamily') ?? 'monospace',
    fontSize: number('fontSize') ?? 14,
    theme: theme.isA<JSObject>() ? themeOf(theme! as JSObject) : null,
    columns: number('columns')?.toInt() ?? 80,
    rows: number('rows')?.toInt() ?? 24,
    readOnly: readOnly.isA<JSBoolean>() && (readOnly! as JSBoolean).toDart,
    copyOnSelect: copy.isA<JSBoolean>() && (copy! as JSBoolean).toDart,
    screenReader: reader.isA<JSBoolean>() && (reader! as JSBoolean).toDart,
    ambiguousWidth: number('ambiguousWidth')?.toInt() == 2 ? 2 : 1,
    darkScheme: _darkOf(text('colorScheme')),
    renderer: renderer,
    devicePixelRatio: devicePixelRatio,
    requestFrame: requestFrame,
  );
}
