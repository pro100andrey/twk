/// The terminal widget: an emulator, its view and a renderer in an element of
/// the page, drawing what is written to it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show Clock, CursorShape, TextMode;
import 'package:twk_term/emulator.dart';
import 'package:web/web.dart' as web;

import '../model/metrics.dart';
import '../model/resolved_font.dart';
import '../model/screen_view.dart';
import '../model/theme.dart';
import '../ports.dart';
import '../render/write_queue.dart';
import 'canvas2d_renderer.dart';
import 'font_probe.dart';
import 'gl_renderer.dart';
import 'image_decoder.dart' show browserImageDecoder;

/// Which renderer a widget draws with.
enum RendererChoice {
  /// WebGL2 where the browser has it, else Canvas 2D.
  auto,

  /// WebGL2 only: a widget without it throws a [StateError].
  webgl2,

  /// Canvas 2D only.
  canvas2d,
}

/// Which adapter of the port draws now.
enum RendererKind {
  /// [GlRenderer].
  webgl2,

  /// [Canvas2dRenderer].
  canvas2d,
}

/// Asks the host to call back once at the next frame (`requestAnimationFrame`
/// in a page).
typedef FrameRequest = void Function(void Function() callback);

/// A terminal in [host]: what is written is fed to a [TerminalEmulator] a
/// frame at a time (within a time budget, so that a flood of output does not
/// hold the page), the rows that changed are found by [ScreenView] and drawn
/// by a [CellRenderer] on a canvas the widget keeps in [host].
///
/// What it takes through its constructor: the [Clock] (the budget, the
/// blink, the synchronized-output timeout), the element, and the frame
/// request. It reads the page for what only the page knows: the device pixel
/// ratio and the fonts as they load. Where the WebGL2 context is lost the
/// widget goes on drawing with Canvas 2D on a canvas of its own.
///
/// Input, selection and links are other layers' and use [view] and
/// [requestDraw].
final class TwkTerminalWidget {
  /// A terminal of [columns] by [rows] cells in [host].
  ///
  /// [devicePixelRatio] fixes the ratio (a test's); null follows the page's.
  /// [ambiguousWidth], 1 or 2, is the columns of a character of East Asian
  /// ambiguous width. [onOutput] receives what the emulator sends the
  /// program, [onEvent] what the program asks of the host beyond drawing.
  TwkTerminalWidget({
    required this.host,
    required Clock clock,
    this._font = const TerminalFont(family: 'monospace', size: 14),
    TerminalTheme? theme,
    int columns = 80,
    int rows = 24,
    RendererChoice renderer = RendererChoice.auto,
    double? devicePixelRatio,
    int scrollbackLimit = 1000,
    int ambiguousWidth = 1,
    void Function(Uint8List bytes)? onOutput,
    void Function(TerminalEvent event)? onEvent,
    FrameRequest? requestFrame,
  }) : _clock = clock,
       _choice = renderer,
       _fixedRatio = devicePixelRatio,
       _request = requestFrame ?? _animationFrame,
       emulator = TerminalEmulator(
         width: columns,
         height: rows,
         scrollbackLimit: scrollbackLimit,
         ambiguousWidth: ambiguousWidth,
         textMode: TextMode.graphemes,
         onOutput: onOutput,
         onEvent: onEvent,
       ) {
    view = ScreenView(emulator, theme: theme ?? TerminalTheme());
    _queue = WriteQueue(emulator.feed, clock);
    _columns = columns;
    _rows = rows;
    _makeRenderer();
    _measure();
    _watchFonts();
    _watchRatio();
  }

  /// The element the canvas is in.
  final web.HTMLElement host;

  /// The emulator everything written reaches.
  final TerminalEmulator emulator;

  /// What the renderer draws: the viewport, the rows that changed, the
  /// cursor.
  late final ScreenView view;

  final Clock _clock;
  final RendererChoice _choice;
  final double? _fixedRatio;
  final FrameRequest _request;
  late final WriteQueue _queue;

  TerminalFont _font;
  late ResolvedFont _resolved;
  CellRenderer? _renderer;
  RendererKind? _kind;
  web.HTMLCanvasElement? _canvas;
  var _columns = 0;
  var _rows = 0;
  var _focused = true;
  var _scheduled = false;
  var _needsDraw = true;
  var _disposed = false;
  var _heldSince = -1;
  var _holdTimer = false;
  var _blinkOn = true;
  Timer? _blinkTimer;
  web.MediaQueryList? _ratioQuery;
  JSFunction? _ratioListener;
  JSFunction? _fontsListener;

  /// How long a synchronized frame may be held (DEC 2026) before the screen
  /// is shown as it is: a program that never ends it must not freeze the
  /// terminal.
  static const syncTimeout = Duration(milliseconds: 150);

  /// The blink's half period.
  static const blinkInterval = Duration(milliseconds: 530);

  /// Called at the end of each frame, after it was drawn, with whether the
  /// emulator's rows or cursor changed: the layers over the cells (the
  /// selection, the scrollbar) follow it. One host sets it.
  void Function(bool changed)? onFrame;

  /// Changes whenever the canvas may have moved or changed size in the host:
  /// a resize, a [fit] (the host's padding is read there), a new font or
  /// ratio, a new canvas. The layers over the canvas measure it again only
  /// when this differs, as measuring forces a layout. A change of the host's
  /// padding, border or position of the canvas that nothing here sees is
  /// not noticed until the embedder calls [fit] (an embedder that changes
  /// the host's layout calls it, as it does for the size; no observer of
  /// the host runs here).
  int get layoutVersion => _layoutVersion;
  var _layoutVersion = 0;

  /// Which adapter draws now.
  RendererKind get rendererKind => _kind!;

  /// The canvas drawn on; replaced when the renderer is.
  web.HTMLCanvasElement get canvas => _canvas!;

  /// The font as drawn, measured at the page's ratio.
  ResolvedFont get font => _resolved;

  /// The cell grid's geometry.
  Metrics get metrics => _resolved.metrics;

  /// Columns of the screen.
  int get columns => _columns;

  /// Rows of the screen.
  int get rows => _rows;

  /// Whether the terminal has the focus: an unfocused cursor is hollow.
  bool get focused => _focused;
  set focused(bool value) {
    if (value != _focused) {
      _focused = value;
      requestDraw();
    }
  }

  // --------------------------------------------------------------- input --

  /// Queues [bytes], the program's output, for the next frame.
  void write(Uint8List bytes) {
    if (_disposed) {
      return;
    }
    _queue.add(bytes);
    _requestFrame();
  }

  /// Takes [policy] as the emulator's answers from now on, the previous
  /// app's kitty keyboard flags gone (`CSI < 99 u`). What was written before
  /// is parsed first, under the policy it was written for, and the pop is
  /// fed under that policy too: where the new one does not speak the
  /// protocol it would ignore the pop and the flags would stay.
  void switchAnswers(AnswersPolicy policy) {
    while (!_queue.drain()) {}
    emulator
      ..feed(Uint8List.fromList(utf8.encode('\x1b[<99u')))
      ..answers = policy;
    requestDraw();
  }

  /// Whether the emulator keeps the images the program draws (sixel, kitty
  /// graphics, iTerm2's) and the renderer draws them: off, they are
  /// dropped as before and a frame pays nothing for them. The emulator's
  /// cell size in pixels, which its image placements are measured in, is
  /// the renderer's (see [metrics]), kept in step by every measuring.
  bool get showsImages => _images;
  var _images = false;

  /// Keeps and draws the images of [protocol] only (null: none).
  void setImages(ImageProtocol? protocol) {
    final on = protocol != null;
    _images = on;
    emulator
      ..imageProtocols = {?protocol}
      ..keepImages = on;
    _giveImageSettings(_renderer!);
    requestDraw();
  }

  // The renderer's settings are its own: every renderer, a replacement
  // after a lost context too, gets them again.
  void _giveImageSettings(CellRenderer renderer) {
    renderer.imageSettings
      ..decoder = _images ? (_decoder ??= browserImageDecoder()) : null
      ..onReady = _images ? requestDraw : null;
  }

  ImageDecoder? _decoder;

  /// Queues [text] as UTF-8.
  void writeText(String text) => write(Uint8List.fromList(utf8.encode(text)));

  /// Asks for the frame to be drawn again with the view as it is (the
  /// viewport moved, the focus changed).
  void requestDraw() {
    _needsDraw = true;
    _requestFrame();
  }

  /// Feeds what is queued, reads the emulator and draws, now: what the next
  /// frame does. The frame request calls it; a test calls it at once.
  void flush() {
    if (_disposed) {
      return;
    }
    _scheduled = false;
    final drained = _queue.drain();
    var changed = view.update();
    if (view.held) {
      final now = _clock.elapsedMicroseconds;
      if (_heldSince < 0) {
        _heldSince = now;
        _lookAgainAt(syncTimeout);
      } else if (now - _heldSince >= syncTimeout.inMicroseconds) {
        changed = view.update(syncOverdue: true);
        _heldSince = -1;
      } else {
        // a timer that fired early (its clock is not this one's): look
        // again when the rest of the timeout is over
        _lookAgainAt(
          Duration(
            microseconds: syncTimeout.inMicroseconds - (now - _heldSince),
          ),
        );
      }
    } else {
      _heldSince = -1;
    }
    if (changed) {
      _blinkOn = true;
    }
    if (changed || _needsDraw) {
      _needsDraw = false;
      _renderer!.draw(view, _state());
    }
    _keepBlinking();
    onFrame?.call(changed);
    if (!drained) {
      _requestFrame();
    }
  }

  // The frame is held: look again [after], whether or not more is written;
  // one timer at a time.
  void _lookAgainAt(Duration after) {
    if (_holdTimer) {
      return;
    }
    _holdTimer = true;
    _clock.timer(after, () {
      _holdTimer = false;
      _requestFrame();
    });
  }

  FrameState _state() => FrameState(
    focused: _focused,
    textBlinkOn: _blinkOn,
    cursorBlinkOn: _blinkOn,
  );

  void _requestFrame() {
    if (_scheduled || _disposed) {
      return;
    }
    _scheduled = true;
    _request(flush);
  }

  static void _animationFrame(void Function() callback) {
    web.window.requestAnimationFrame(
      ((double _) => callback()).toJS,
    );
  }

  // --------------------------------------------------------------- blink --

  void _keepBlinking() {
    final kind = view.cursorShape;
    final cursorBlinks =
        view.cursorVisible &&
        _focused &&
        (kind == CursorShape.blinkingBlock ||
            kind == CursorShape.blinkingUnderline ||
            kind == CursorShape.blinkingBar);
    final needed = cursorBlinks || _renderer!.hasBlinkingCells;
    final timer = _blinkTimer;
    if (needed && timer == null) {
      _blinkTimer = _clock.periodic(blinkInterval, (_) {
        _blinkOn = !_blinkOn;
        requestDraw();
      });
    } else if (!needed && timer != null) {
      timer.cancel();
      _blinkTimer = null;
      if (!_blinkOn) {
        // drawn in its off phase: draw it on, in a frame of its own
        _blinkOn = true;
        requestDraw();
      }
    }
  }

  // ------------------------------------------------------ size and theme --

  /// Sets the screen to [columns] by [rows] cells: the emulator reflows and
  /// the canvas has the new size.
  void resize(int columns, int rows) {
    _columns = columns < 1 ? 1 : columns;
    _rows = rows < 1 ? 1 : rows;
    emulator.resize(_columns, _rows);
    _renderer!.resize(_resolved, _columns, _rows);
    _layoutVersion++;
    requestDraw();
  }

  /// How many columns and rows fit [cssWidth] by [cssHeight] CSS pixels.
  (int, int) cellsFor(double cssWidth, double cssHeight) =>
      (metrics.columnsFor(cssWidth), metrics.rowsFor(cssHeight));

  /// Resizes to the cells that fit the host element's content box: its
  /// client size without its padding, where the canvas is not.
  void fit() {
    // the padding may have changed with the cells the same
    _layoutVersion++;
    final style = web.window.getComputedStyle(host);
    double px(String value) => double.tryParse(value.replaceAll('px', '')) ?? 0;
    final (columns, rows) = cellsFor(
      host.clientWidth - px(style.paddingLeft) - px(style.paddingRight),
      host.clientHeight - px(style.paddingTop) - px(style.paddingBottom),
    );
    if (columns != _columns || rows != _rows) {
      resize(columns, rows);
    }
  }

  /// Draws with [font] from now on; the cells change size, the screen's
  /// count of them does not.
  void setFont(TerminalFont font) {
    _font = font;
    _measure();
  }

  /// Gives the terminal [theme]: the emulator answers the program's color
  /// queries with it and every row is drawn again.
  void setTheme(TerminalTheme theme) {
    view.theme = theme;
    _renderer!.setTheme(theme);
    requestDraw();
  }

  void _measure() {
    final ratio = _fixedRatio ?? web.window.devicePixelRatio;
    final resolved = resolveFont(_font, ratio);
    _resolved = resolved;
    // the cell as the program is told it (`CSI 16 t`) and as pixel mouse
    // reports (1016) count: device pixels
    emulator
      ..cellPixelWidth = resolved.metrics.cellWidth
      ..cellPixelHeight = resolved.metrics.cellHeight;
    _renderer!.resize(resolved, _columns, _rows);
    _layoutVersion++;
    requestDraw();
  }

  // ------------------------------------------------------------ renderer --

  void _makeRenderer() {
    final old = _canvas;
    final canvas = web.HTMLCanvasElement()..style.display = 'block';
    CellRenderer? renderer;
    if (_choice != RendererChoice.canvas2d) {
      final gl = GlRenderer.tryCreate(canvas);
      if (gl != null) {
        gl.onContextLost = _contextLost;
        renderer = gl;
        _kind = RendererKind.webgl2;
      } else if (_choice == RendererChoice.webgl2) {
        throw StateError('this browser has no WebGL2');
      }
    }
    if (renderer == null) {
      renderer = Canvas2dRenderer(canvas);
      _kind = RendererKind.canvas2d;
    }
    if (old != null) {
      host.replaceChild(canvas, old);
    } else {
      host.append(canvas);
    }
    _renderer?.dispose();
    _renderer = renderer;
    _canvas = canvas;
    _layoutVersion++;
    _giveImageSettings(renderer);
    renderer.setTheme(view.theme!);
  }

  void _contextLost() {
    if (_disposed || _kind != RendererKind.webgl2) {
      return;
    }
    // a canvas keeps its kind of context: the fallback has a canvas of
    // its own, and the lost one is taken out of the page
    final lost = _canvas!;
    _renderer?.dispose();
    final renderer = Canvas2dRenderer(
      web.HTMLCanvasElement()..style.display = 'block',
    );
    host.replaceChild(renderer.canvas, lost);
    _renderer = renderer;
    _kind = RendererKind.canvas2d;
    _canvas = renderer.canvas;
    _layoutVersion++;
    _giveImageSettings(renderer);
    renderer
      ..setTheme(view.theme!)
      ..resize(_resolved, _columns, _rows);
    requestDraw();
  }

  // ------------------------------------------------------------- the page --

  void _watchFonts() {
    final fonts = web.document.fonts;
    final listener = ((web.Event _) => _measure()).toJS;
    _fontsListener = listener;
    fonts
      ..addEventListener('loadingdone', listener)
      // ask for the font, so that a webfont is fetched; its arrival is the
      // event above
      ..load(_resolved.css(), 'M');
  }

  void _watchRatio() {
    if (_fixedRatio != null) {
      return;
    }
    final query = web.window.matchMedia(
      '(resolution: ${web.window.devicePixelRatio}dppx)',
    );
    final listener = ((web.Event _) {
      _unwatchRatio();
      _measure();
      _watchRatio();
    }).toJS;
    _ratioQuery = query;
    _ratioListener = listener;
    query.addEventListener('change', listener);
  }

  void _unwatchRatio() {
    final listener = _ratioListener;
    if (listener != null) {
      _ratioQuery?.removeEventListener('change', listener);
    }
    _ratioListener = null;
    _ratioQuery = null;
  }

  /// Takes the terminal out of the page: its canvas, its timers and its
  /// listeners.
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _blinkTimer?.cancel();
    _unwatchRatio();
    final fonts = _fontsListener;
    if (fonts != null) {
      web.document.fonts.removeEventListener('loadingdone', fonts);
    }
    _renderer?.dispose();
    _canvas?.remove();
  }
}
