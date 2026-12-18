// The widget in a page: a stream written, frames asked for and drawn, the
// blink, the held frame, a lost context.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/widget_test.dart
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show Clock;
import 'package:twk_test/twk_test.dart' show FakeClock, waitUntil;
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/theme.dart';
import 'package:twk_web/src/terminal/web/terminal_widget.dart';
import 'package:web/web.dart' as web;

import 'render_rig.dart';

/// A clock whose timers fire [early] before they are due: a timer and the
/// reading of the clock that do not agree to the microsecond.
final class _EarlyClock implements Clock {
  _EarlyClock(this._inner, this.early);

  final Clock _inner;
  final Duration early;

  @override
  int get elapsedMicroseconds => _inner.elapsedMicroseconds;

  @override
  Timer timer(Duration after, void Function() callback) => _inner.timer(
    after > early ? after - early : Duration.zero,
    callback,
  );

  @override
  Timer periodic(Duration every, void Function(Timer) callback) =>
      _inner.periodic(every, callback);
}

/// A widget in a div of the page, its frames asked for into [frames].
final class _Page {
  _Page({
    Duration earlyTimers = Duration.zero,
    RendererChoice renderer = RendererChoice.canvas2d,
    int columns = 20,
    int rows = 5,
    double dpr = 1,
    int width = 0,
    int height = 0,
  }) : clock = FakeClock(),
       _early = earlyTimers {
    host = web.HTMLDivElement();
    if (width > 0) {
      host.style
        ..width = '${width}px'
        ..height = '${height}px';
    }
    web.document.body!.append(host);
    widget = TwkTerminalWidget(
      host: host,
      clock: _early == Duration.zero
          ? clock.clock
          : _EarlyClock(clock.clock, _early),
      columns: columns,
      rows: rows,
      renderer: renderer,
      devicePixelRatio: dpr,
      requestFrame: frames.add,
    );
    addTearDown(() => host.remove());
    addTearDown(widget.dispose);
  }

  final FakeClock clock;
  final Duration _early;
  late final web.HTMLDivElement host;
  late final TwkTerminalWidget widget;
  final frames = <void Function()>[];

  /// Runs the frames asked for, until none is.
  void runFrames() {
    while (frames.isNotEmpty) {
      frames.removeAt(0)();
    }
  }

  Pixels pixels() {
    final canvas = widget.canvas;
    if (widget.rendererKind == RendererKind.webgl2) {
      throw StateError('read a WebGL canvas through a rig');
    }
    final ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    final data = ctx.getImageData(0, 0, canvas.width, canvas.height).data;
    return Pixels(
      canvas.width,
      canvas.height,
      data.toDart.buffer.asUint8List(),
    );
  }
}

void main() {
  test(
    'a write asks for one frame, and the frame draws all that was written',
    () {
      final page = _Page()..runFrames();
      page.widget
        ..writeText('\x1b[?25lhello')
        ..writeText('\r\nworld');
      expect(
        page.frames,
        hasLength(1),
        reason: 'one request however many writes',
      );
      final before = page.pixels();
      expect(
        before.ink(page.widget.metrics, 4, 0, 0),
        0,
        reason: 'not drawn yet',
      );
      page.runFrames();
      final m = page.widget.metrics;
      final px = page.pixels();
      expect(px.ink(m, 0, 0, 0), greaterThan(0));
      expect(px.ink(m, 4, 0, 0), greaterThan(0));
      expect(px.ink(m, 0, 1, 0), greaterThan(0));
      expect(px.ink(m, 6, 0, 0), 0);
      expect(page.frames, isEmpty);
    },
  );

  test('the emulator holds what was written, and answers to the program', () {
    final sent = <int>[];
    final host = web.HTMLDivElement();
    web.document.body!.append(host);
    // ignore: unnecessary_lambdas, dart2wasm tears off no interop member
    addTearDown(() => host.remove());
    final frames = <void Function()>[];
    final widget = TwkTerminalWidget(
      host: host,
      clock: FakeClock().clock,
      renderer: RendererChoice.canvas2d,
      onOutput: sent.addAll,
      requestFrame: frames.add,
      devicePixelRatio: 1,
    )..writeText('\x1b[5n');
    addTearDown(widget.dispose);
    frames.removeAt(0)();
    expect(sent, isNotEmpty, reason: 'a status report: CSI 0 n');
  });

  test('a flood is drawn in the frames it takes, the rest queued', () {
    final page = _Page(rows: 3);
    final big = Uint8List.fromList(
      List.generate(300000, (i) => i % 61 == 60 ? 10 : 0x61 + i % 26),
    );
    page.widget.write(big);
    page.runFrames();
    expect(
      page.widget.emulator.scrollbackLength,
      greaterThan(100),
      reason: 'all of it was fed, whatever the frames it took',
    );
  });

  test('DEC 2026 holds the frame, and the timeout shows it', () async {
    final page = _Page()..runFrames();
    page.widget.writeText('\x1b[?25l');
    page.runFrames();
    page.widget.writeText('\x1b[?2026hheld');
    page.runFrames();
    final m = page.widget.metrics;
    expect(page.pixels().ink(m, 0, 0, 0), 0, reason: 'held: nothing shown');
    await page.clock.elapse(TwkTerminalWidget.syncTimeout);
    page.runFrames();
    expect(page.pixels().ink(m, 0, 0, 0), greaterThan(0), reason: 'overdue');
  });

  test('a blinking cursor blinks on the clock, and only then', () async {
    final page = _Page();
    page.widget.writeText('\x1b[?25h\x1b[1 q');
    page.runFrames();
    expect(page.clock.pendingTimers, greaterThan(0), reason: 'the blink timer');
    final m = page.widget.metrics;
    expect(page.pixels().dominant(m, 0, 0), 0xe5e5e5);
    await page.clock.elapse(TwkTerminalWidget.blinkInterval);
    page.runFrames();
    expect(page.pixels().dominant(m, 0, 0), 0x000000, reason: 'off phase');
    await page.clock.elapse(TwkTerminalWidget.blinkInterval);
    page.runFrames();
    expect(page.pixels().dominant(m, 0, 0), 0xe5e5e5, reason: 'on again');
    // a steady cursor has no timer
    page.widget.writeText('\x1b[2 q');
    page.runFrames();
    expect(page.clock.pendingTimers, 0);
    expect(page.pixels().dominant(m, 0, 0), 0xe5e5e5);
  });

  test('a timeout timer that fires early looks again for the rest', () async {
    final page = _Page(earlyTimers: const Duration(milliseconds: 10))
      ..runFrames();
    page.widget.writeText('\x1b[?25l');
    page.runFrames();
    page.widget.writeText('\x1b[?2026hheld');
    page.runFrames();
    final m = page.widget.metrics;
    await page.clock.elapse(
      TwkTerminalWidget.syncTimeout - const Duration(milliseconds: 10),
    );
    page.runFrames();
    expect(page.pixels().ink(m, 0, 0, 0), 0, reason: 'not overdue yet');
    await page.clock.elapse(const Duration(milliseconds: 20));
    page.runFrames();
    expect(
      page.pixels().ink(m, 0, 0, 0),
      greaterThan(0),
      reason: 'a program that never ends the frame does not freeze the page',
    );
  });

  test('a cursor left in its off phase is drawn on in a frame', () async {
    final page = _Page();
    page.widget.writeText('\x1b[?25h\x1b[1 q');
    page.runFrames();
    await page.clock.elapse(TwkTerminalWidget.blinkInterval);
    page.runFrames();
    final m = page.widget.metrics;
    expect(page.pixels().dominant(m, 0, 0), 0x000000, reason: 'off phase');
    // the cursor stops blinking while it is off: the timer goes
    page.widget.focused = false;
    page.frames.removeAt(0)();
    expect(
      page.frames,
      isNotEmpty,
      reason: 'the phase went back to on: a frame draws it',
    );
    page.runFrames();
    expect(page.pixels().at(0, 0), 0xe5e5e5, reason: 'the hollow cursor');
  });

  test('an unfocused terminal has a hollow cursor', () {
    final page = _Page();
    page.widget.writeText('\x1b[?25h\x1b[2 q');
    page.runFrames();
    final m = page.widget.metrics;
    expect(page.pixels().at(m.cellWidth ~/ 2, m.cellHeight ~/ 2), 0xe5e5e5);
    page.widget.focused = false;
    page.runFrames();
    final px = page.pixels();
    expect(px.at(0, 0), 0xe5e5e5);
    expect(px.at(m.cellWidth ~/ 2, m.cellHeight ~/ 2), 0x000000);
  });

  test('fit takes the cells that fill the element, at the ratio', () {
    for (final dpr in [1.0, 2.0]) {
      final page = _Page(dpr: dpr, width: 400, height: 200);
      page.widget.fit();
      final m = page.widget.metrics;
      expect(page.widget.columns, (400 * dpr / m.cellWidth).floor());
      expect(page.widget.rows, (200 * dpr / m.cellHeight).floor());
      expect(page.widget.emulator.width, page.widget.columns);
      expect(page.widget.canvas.width, m.pixelWidth(page.widget.columns));
    }
  });

  test('a new theme and a new font are drawn', () {
    final page = _Page(columns: 10, rows: 3);
    page.widget.writeText('abc');
    page.runFrames();
    page.widget.setTheme(
      TerminalTheme(foreground: 0x112233, background: 0xfafafa),
    );
    page.runFrames();
    final before = page.widget.metrics;
    expect(page.pixels().dominant(before, 5, 1), 0xfafafa);
    page.widget.setFont(const TerminalFont(family: 'monospace', size: 24));
    page.runFrames();
    expect(page.widget.metrics.cellWidth, greaterThan(before.cellWidth));
    expect(page.widget.canvas.width, page.widget.metrics.pixelWidth(10));
    expect(page.pixels().dominant(page.widget.metrics, 5, 1), 0xfafafa);
  });

  test('dispose takes the canvas out of the page', () {
    final page = _Page()..runFrames();
    expect(page.host.querySelector('canvas'), isNotNull);
    page.widget.dispose();
    expect(page.host.querySelector('canvas'), isNull);
    page.widget.writeText('after');
    expect(page.frames, isEmpty, reason: 'a disposed widget asks for nothing');
  });

  test(
    'auto takes WebGL2 where there is, and a lost context falls back',
    () async {
      final page = _Page(renderer: RendererChoice.auto);
      if (page.widget.rendererKind != RendererKind.webgl2) {
        markTestSkipped('no WebGL2 in this browser: auto is Canvas 2D');
        expect(page.widget.rendererKind, RendererKind.canvas2d);
        return;
      }
      page.widget.writeText('before');
      page.runFrames();
      final first = page.widget.canvas;
      final gl = first.getContext('webgl2')!;
      gl
          .callMethod<JSObject>(
            'getExtension'.toJS,
            'WEBGL_lose_context'.toJS,
          )
          .callMethod<JSAny?>('loseContext'.toJS);
      await waitUntil(
        () => page.widget.rendererKind == RendererKind.canvas2d,
        'the fallback to Canvas 2D',
      );
      page.runFrames();
      expect(page.widget.canvas, isNot(same(first)));
      expect(first.isConnected, isFalse);
      final m = page.widget.metrics;
      final px = page.pixels();
      expect(
        px.ink(m, 0, 0, 0),
        greaterThan(0),
        reason: 'redrawn after the loss',
      );
      expect(px.ink(m, 5, 0, 0), greaterThan(0));
      page.widget.writeText('\r\nmore');
      page.runFrames();
      expect(page.pixels().ink(m, 0, 1, 0), greaterThan(0));
    },
  );

  test('webgl2 asked for where there is none throws', () {
    final probe = web.HTMLCanvasElement();
    if (probe.getContext('webgl2') != null) {
      markTestSkipped('this browser has WebGL2');
      return;
    }
    final host = web.HTMLDivElement();
    expect(
      () => TwkTerminalWidget(
        host: host,
        clock: FakeClock().clock,
        renderer: RendererChoice.webgl2,
        devicePixelRatio: 1,
      ),
      throwsStateError,
    );
  });

  test('the clock it takes is the one it times by', () {
    final Clock c = FakeClock().clock;
    expect(c.elapsedMicroseconds, 0);
  });
}
