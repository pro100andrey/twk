// Steps of a test are statements on one page, not a cascade.
// ignore_for_file: cascade_invocations

// The pointer in a page: drag, double click, Shift over mouse reports, the
// wheel in its three modes, the scrollbar, find's highlights, the menu.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/pointer
@TestOn('browser')
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;
import 'package:twk_web/src/terminal/input/find.dart';
import 'package:twk_web/src/terminal/input/selection.dart';
import 'package:twk_web/src/terminal/web/pointer.dart';
import 'package:twk_web/src/terminal/web/terminal_widget.dart';
import 'package:web/web.dart' as web;

/// Counts the page's `getBoundingClientRect` calls from now on, which each
/// force a layout.
int Function() _countRectReads() {
  final read = globalContext.callMethod<JSFunction>(
    'eval'.toJS,
    '(() => { const p = Element.prototype; const o = p.getBoundingClientRect;'
            ' let n = 0; p.getBoundingClientRect = function () { n++;'
            ' return o.call(this); };'
            ' return () => { p.getBoundingClientRect = o; return n; }; })()'
        .toJS,
  );
  var done = false;
  var last = 0;
  addTearDown(() {
    if (!done) {
      read.callAsFunction();
    }
  });
  return () {
    if (!done) {
      done = true;
      last = (read.callAsFunction()! as JSNumber).toDartInt;
    }
    return last;
  };
}

/// A widget with a pointer in a div of the page, a 20 by 6 grid.
final class _Page {
  _Page({List<String>? menus, int padding = 0}) : clock = FakeClock() {
    host = web.HTMLDivElement();
    host.style.padding = '${padding}px';
    web.document.body!.append(host);
    widget = TwkTerminalWidget(
      host: host,
      clock: clock.clock,
      columns: 20,
      rows: 6,
      renderer: RendererChoice.canvas2d,
      devicePixelRatio: 1,
      onOutput: (b) => sent.add(latin1.decode(b)),
      requestFrame: frames.add,
    );
    pointer = TerminalPointer(
      widget,
      clock.clock,
      onContextMenu: (x, y, has) {
        menus?.add('$x,$y,$has');
        return true;
      },
      onFindChanged: (i, n) => found.add((i, n)),
    );
    addTearDown(() {
      pointer.dispose();
      widget.dispose();
      host.remove();
    });
    runFrames();
  }

  final FakeClock clock;
  late final web.HTMLDivElement host;
  late final TwkTerminalWidget widget;
  late final TerminalPointer pointer;
  final frames = <void Function()>[];
  final sent = <String>[];
  final found = <(int, int)>[];

  void runFrames() {
    while (frames.isNotEmpty) {
      frames.removeAt(0)();
    }
  }

  void write(String text) {
    widget.writeText(text);
    runFrames();
  }

  double get cw => widget.metrics.cssCellWidth;
  double get ch => widget.metrics.cssCellHeight;

  web.MouseEventInit _init(
    int cx,
    int cy, {
    double dx = 0.3,
    double dy = 0.3,
    int buttons = 0,
    int button = 0,
    bool shift = false,
    bool alt = false,
    int detail = 0,
  }) {
    final box = widget.canvas.getBoundingClientRect();
    return web.MouseEventInit(
      bubbles: true,
      cancelable: true,
      clientX: (box.left + (cx + dx) * cw).round(),
      clientY: (box.top + (cy + dy) * ch).round(),
      button: button,
      buttons: buttons,
      shiftKey: shift,
      altKey: alt,
      detail: detail,
    );
  }

  /// Fires [type] at cell ([cx], [cy]) of the canvas; returns whether the
  /// page's default was left (not prevented).
  bool mouse(
    String type,
    int cx,
    int cy, {
    int buttons = 0,
    int button = 0,
    bool shift = false,
    bool alt = false,
    int detail = 0,
    web.EventTarget? on,
  }) {
    final e = web.MouseEvent(
      type,
      _init(
        cx,
        cy,
        buttons: buttons,
        button: button,
        shift: shift,
        alt: alt,
        detail: detail,
      ),
    );
    return (on ?? widget.canvas).dispatchEvent(e);
  }

  /// A drag from cell ([x0], [y0]) to ([x1], [y1]).
  void drag(
    int x0,
    int y0,
    int x1,
    int y1, {
    bool shift = false,
    bool alt = false,
  }) {
    mouse('mousedown', x0, y0, buttons: 1, shift: shift, alt: alt, detail: 1);
    mouse('mousemove', x1, y1, buttons: 1, shift: shift, alt: alt);
    mouse('mouseup', x1, y1, shift: shift, alt: alt);
    runFrames();
  }

  bool wheel(double dy, {int mode = 0, bool shift = false}) {
    final box = widget.canvas.getBoundingClientRect();
    return widget.canvas.dispatchEvent(
      web.WheelEvent(
        'wheel',
        web.WheelEventInit(
          bubbles: true,
          cancelable: true,
          clientX: (box.left + 5).round(),
          clientY: (box.top + 5).round(),
          deltaY: dy,
          deltaMode: mode,
          shiftKey: shift,
        ),
      ),
    );
  }

  web.CanvasRenderingContext2D get _overlayCtx =>
      pointer.overlayCanvas.getContext('2d')! as web.CanvasRenderingContext2D;

  /// The overlay's alpha at the middle of cell ([cx], [cy]).
  int overlayAlpha(int cx, int cy) {
    final m = widget.metrics;
    final data = _overlayCtx
        .getImageData(
          cx * m.cellWidth + m.cellWidth ~/ 2,
          cy * m.cellHeight + m.cellHeight ~/ 2,
          1,
          1,
        )
        .data
        .toDart;
    return data[3];
  }

  /// The overlay's color at the middle of cell ([cx], [cy]) as rgb.
  (int, int, int) overlayRgb(int cx, int cy) {
    final m = widget.metrics;
    final d = _overlayCtx
        .getImageData(
          cx * m.cellWidth + m.cellWidth ~/ 2,
          cy * m.cellHeight + m.cellHeight ~/ 2,
          1,
          1,
        )
        .data
        .toDart;
    return (d[0], d[1], d[2]);
  }
}

String _lines(int n) => List.generate(n, (i) => 'line$i').join('\r\n');

void main() {
  test('a drag selects, shows over the cells and copies', () {
    final page = _Page()
      ..write('hello world')
      ..drag(0, 0, 4, 0);
    expect(page.pointer.hasSelection, isTrue);
    expect(page.pointer.selectedText, 'hello');
    expect(page.overlayAlpha(0, 0), greaterThan(0));
    expect(page.overlayAlpha(4, 0), greaterThan(0));
    expect(page.overlayAlpha(5, 0), 0);
    expect(page.overlayAlpha(0, 1), 0);
    expect(page.sent, isEmpty, reason: 'the program was told nothing');
    // the selection color of the theme, blended
    final (r, g, b) = page.overlayRgb(0, 0);
    expect([r, g, b], [closeTo(0x3a, 2), closeTo(0x5a, 2), closeTo(0x8c, 2)]);
    // a click elsewhere clears it
    page
      ..mouse('mousedown', 8, 2, buttons: 1, detail: 1)
      ..mouse('mouseup', 8, 2);
    page.runFrames();
    expect(page.pointer.hasSelection, isFalse);
    expect(page.overlayAlpha(0, 0), 0);
  });

  test('a double click selects the word, a triple the line', () {
    final page = _Page()..write('foo bar-baz qux');
    page
      ..mouse('mousedown', 5, 0, buttons: 1, detail: 2)
      ..mouse('mouseup', 5, 0, detail: 2);
    page.runFrames();
    expect(page.pointer.selectedText, 'bar-baz');
    page
      ..mouse('mousedown', 5, 0, buttons: 1, detail: 3)
      ..mouse('mouseup', 5, 0, detail: 3);
    expect(page.pointer.selectedText, 'foo bar-baz qux');
  });

  test('Alt drags a rectangle', () {
    final page = _Page()
      ..write('abcdef\r\nghijkl\r\nmnopqr')
      ..drag(1, 0, 3, 2, alt: true);
    expect(page.pointer.selectedText, 'bcd\nhij\nnop');
  });

  test(
    "the mouse is the program's while it tracks it, Shift is the page's",
    () {
      final page = _Page()..write('\x1b[?1000h\x1b[?1006hhello world');
      final left = page.mouse('mousedown', 2, 1, buttons: 1, detail: 1);
      page.mouse('mouseup', 2, 1);
      expect(left, isFalse, reason: 'the page default is prevented');
      expect(page.sent, ['\x1b[<0;3;2M', '\x1b[<0;3;2m']);
      expect(page.pointer.hasSelection, isFalse);
      page.sent.clear();
      page.drag(0, 0, 4, 0, shift: true);
      expect(page.sent, isEmpty, reason: 'Shift: not reported');
      expect(page.pointer.selectedText, 'hello');
    },
  );

  test('pixel reports 1016 carry the pointer inside the cell', () {
    final page = _Page()..write('\x1b[?1000h\x1b[?1006h\x1b[?1016h');
    final m = page.widget.metrics;
    page.mouse('mousedown', 3, 2, buttons: 1, detail: 1);
    // the init puts the pointer 0.3 of the way into the cell
    final x = 3 * m.cellWidth + (0.3 * m.cellWidth).floor() + 1;
    final y = 2 * m.cellHeight + (0.3 * m.cellHeight).floor() + 1;
    expect(page.sent, hasLength(1));
    final match = RegExp(r'^\x1b\[<0;(\d+);(\d+)M$')
        .firstMatch(page.sent.single)!;
    expect((int.parse(match[1]!) - x).abs(), lessThanOrEqualTo(1));
    expect((int.parse(match[2]!) - y).abs(), lessThanOrEqualTo(1));
    expect(match[1], isNot('4'), reason: 'not the cell');
  });

  test('the wheel: the viewport, the program, arrows', () {
    final page = _Page()..write(_lines(30));
    expect(page.wheel(-2, mode: 1), isFalse, reason: 'taken');
    page.runFrames();
    expect(page.widget.view.scrollOffset, 2);
    expect(page.sent, isEmpty);
    // the program tracks the mouse: the wheel is reported
    page
      ..write('\x1b[?1000h\x1b[?1006h')
      ..wheel(-1, mode: 1);
    page.wheel(1, mode: 1);
    expect(page.sent, ['\x1b[<64;1;1M', '\x1b[<65;1;1M']);
    expect(page.widget.view.scrollOffset, 2);
    // Shift forces the viewport
    page.sent.clear();
    page.wheel(-1, mode: 1, shift: true);
    expect(page.sent, isEmpty);
    expect(page.widget.view.scrollOffset, 3);
    // the alternate screen with 1007: arrows
    page
      ..write('\x1b[?1000l\x1b[?1049h\x1b[?1007h')
      ..wheel(-1, mode: 1);
    expect(page.sent, ['\x1b[A']);
  });

  test('the overlay and the scrollbar sit on the canvas of a padded host', () {
    final page = _Page(padding: 4);
    page.write(_lines(60));
    final canvas = page.widget.canvas.getBoundingClientRect();
    final overlay = page.pointer.overlayCanvas.getBoundingClientRect();
    final track = page.pointer.scrollbarTrack.getBoundingClientRect();
    expect(overlay.left, closeTo(canvas.left, 0.5));
    expect(overlay.top, closeTo(canvas.top, 0.5));
    expect(track.right, closeTo(canvas.right, 0.5));
    expect(track.top, closeTo(canvas.top, 0.5));
  });

  test('the layers are placed once per layout, not measured every frame', () {
    final page = _Page(padding: 4);
    page.write(_lines(60));
    final count = _countRectReads();
    for (var i = 0; i < 10; i++) {
      page.write('line $i\r\n');
    }
    expect(count(), 0, reason: 'frames without a resize read no layout');

    // a padding change, then the fit that follows it, moves the layers
    page.host.style.padding = '11px';
    page.widget.fit();
    page.runFrames();
    final canvas = page.widget.canvas.getBoundingClientRect();
    final overlay = page.pointer.overlayCanvas.getBoundingClientRect();
    final track = page.pointer.scrollbarTrack.getBoundingClientRect();
    expect(overlay.left, closeTo(canvas.left, 0.5));
    expect(overlay.top, closeTo(canvas.top, 0.5));
    expect(track.right, closeTo(canvas.right, 0.5));

    // a resize that changes the grid keeps them on the canvas
    page.host.style.width = '${page.cw * 12 + 22}px';
    page.widget.fit();
    page.runFrames();
    final canvas2 = page.widget.canvas.getBoundingClientRect();
    final track2 = page.pointer.scrollbarTrack.getBoundingClientRect();
    expect(canvas2.width, lessThan(canvas.width));
    expect(track2.right, closeTo(canvas2.right, 0.5));
  });

  test('the scrollbar shows with scrollback and drags the viewport', () {
    final page = _Page();
    final track = page.pointer.scrollbarTrack;
    expect(track.style.display, 'none');
    page.write(_lines(60));
    expect(track.style.display, 'block');
    final thumb = track.firstElementChild! as web.HTMLElement;
    final box = track.getBoundingClientRect();
    expect(box.height, closeTo(page.ch * 6, 0.5));
    final thumbBottomLive = thumb.getBoundingClientRect().bottom;
    expect(
      thumbBottomLive,
      closeTo(box.bottom, 1),
      reason: 'live: at the bottom',
    );
    // drag the thumb to the top
    final t = thumb.getBoundingClientRect();
    thumb.dispatchEvent(
      web.MouseEvent(
        'mousedown',
        web.MouseEventInit(
          bubbles: true,
          cancelable: true,
          clientX: (t.left + 3).round(),
          clientY: (t.top + 2).round(),
          buttons: 1,
        ),
      ),
    );
    web.document.dispatchEvent(
      web.MouseEvent(
        'mousemove',
        web.MouseEventInit(
          bubbles: true,
          clientX: (t.left + 3).round(),
          clientY: (box.top - 50).round(),
        ),
      ),
    );
    web.document.dispatchEvent(
      web.MouseEvent('mouseup', web.MouseEventInit(bubbles: true)),
    );
    page.runFrames();
    expect(
      page.widget.view.scrollOffset,
      page.widget.view.scrollbackLength,
      reason: 'the oldest line at the top',
    );
    expect(thumb.getBoundingClientRect().top, closeTo(box.top, 1));
    // a click in the track below the thumb pages towards the bottom
    track.dispatchEvent(
      web.MouseEvent(
        'mousedown',
        web.MouseEventInit(
          bubbles: true,
          cancelable: true,
          clientX: (box.left + 4).round(),
          clientY: (box.bottom - 1).round(),
        ),
      ),
    );
    page.runFrames();
    expect(page.widget.view.scrollOffset, lessThan(3));
    expect(page.pointer.hasSelection, isFalse, reason: 'not a selection');
  });

  test('find highlights the matches, reveals the current one', () {
    final page = _Page()..write('${_lines(40)}\r\nneedle at the end');
    expect(page.pointer.findText('line1'), 11, reason: 'line1, line10..19');
    expect(page.found.last, (10, 11));
    // the newest match is on the screen's scrollback side; it is shown
    page.runFrames();
    final view = page.widget.view;
    final top = page.widget.emulator.screenAbsoluteRow - view.scrollOffset;
    final current = page.pointer.find.current!;
    expect(current.startRow, inInclusiveRange(top, top + 5));
    final y = current.startRow - top;
    expect(page.overlayAlpha(0, y), greaterThan(0));
    // the current match is another color than the others
    final (r, g, b) = page.overlayRgb(0, y);
    expect((r, g, b), isNot((0xd7, 0xba, 0x7d)));
    page.pointer.findPrevious();
    page.runFrames();
    expect(page.found.last.$1, 9);
    page.pointer.clearFind();
    page.runFrames();
    expect(page.overlayAlpha(0, y), 0);
    expect(page.found.last, (-1, 0));
    // options pass through
    expect(
      page.pointer.findText(
        'NEEDLE',
        options: const FindOptions(caseSensitive: true),
      ),
      0,
    );
    expect(page.pointer.findText('NEEDLE'), 1);
  });

  test('find follows output on the clock', () async {
    final page = _Page()
      ..write('one match')
      ..pointer.findText('match');
    page.write('\r\nanother match');
    expect(page.pointer.find.matches, hasLength(1), reason: 'not yet');
    await page.clock.elapse(TerminalPointer.findRefreshInterval);
    expect(page.pointer.find.matches, hasLength(2));
  });

  test(
    'the right click asks the host for its menu, unless the program has it',
    () {
      final menus = <String>[];
      final page = _Page(menus: menus)..write('hello');
      final kept = page.mouse('contextmenu', 1, 1, button: 2);
      expect(kept, isFalse, reason: 'the browser menu is prevented');
      expect(menus, hasLength(1));
      expect(menus.single, endsWith(',false'));
      page.write('\x1b[?1000h');
      expect(page.mouse('contextmenu', 1, 1, button: 2), isTrue);
      expect(page.mouse('contextmenu', 1, 1, button: 2, shift: true), isFalse);
      expect(menus, hasLength(2));
    },
  );

  test('the selection is cleared by output over it, kept by output below', () {
    final page = _Page()..write('one\r\ntwo');
    page
      ..drag(0, 0, 2, 0)
      ..write('\r\nthree');
    expect(page.pointer.hasSelection, isTrue);
    page.write('\x1b[1;1HX');
    expect(page.pointer.hasSelection, isFalse);
    expect(page.overlayAlpha(0, 0), 0);
  });

  test('a drag outside the page element goes on and ends on the document', () {
    final page = _Page()..write('hello world');
    page
      ..mouse('mousedown', 0, 0, buttons: 1, detail: 1)
      ..mouse('mousemove', 6, 0, buttons: 1, on: web.document);
    page
      ..mouse('mouseup', 6, 0, on: web.document)
      ..runFrames();
    expect(page.pointer.selectedText, 'hello w');
  });

  test('dispose removes what the pointer added and stops listening', () {
    final page = _Page()
      ..write('hello')
      ..pointer.dispose();
    expect(page.host.querySelectorAll('canvas').length, 1);
    page.drag(0, 0, 3, 0);
    expect(page.pointer.hasSelection, isFalse);
    expect(page.widget.onFrame, isNull);
  });
}
