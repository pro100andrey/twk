// Steps of a test are statements on one page, not a cascade.
// ignore_for_file: cascade_invocations

// Links in a page: the OSC 8 and plain-text links underlined on hover, the
// pointer's cursor and tooltip, the click that opens them.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/pointer/links_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;
import 'package:twk_web/src/terminal/input/links.dart';
import 'package:twk_web/src/terminal/web/pointer.dart';
import 'package:twk_web/src/terminal/web/terminal_widget.dart';
import 'package:web/web.dart' as web;

final class _Page {
  _Page({bool plainText = true}) : clock = FakeClock() {
    host = web.HTMLDivElement();
    web.document.body!.append(host);
    widget = TwkTerminalWidget(
      host: host,
      clock: clock.clock,
      columns: 30,
      rows: 6,
      renderer: RendererChoice.canvas2d,
      devicePixelRatio: 1,
      requestFrame: frames.add,
    );
    pointer = TerminalPointer(
      widget,
      clock.clock,
      plainTextLinks: plainText,
      onLink: opened.add,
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
  final opened = <LinkTarget>[];

  void runFrames() {
    while (frames.isNotEmpty) {
      frames.removeAt(0)();
    }
  }

  void write(String text) {
    widget.writeText(text);
    runFrames();
  }

  bool mouse(
    String type,
    int cx,
    int cy, {
    int buttons = 0,
    bool ctrl = false,
    bool shift = false,
    int detail = 1,
  }) {
    final box = widget.canvas.getBoundingClientRect();
    final m = widget.metrics;
    final e = web.MouseEvent(
      type,
      web.MouseEventInit(
        bubbles: true,
        cancelable: true,
        clientX: (box.left + (cx + 0.3) * m.cssCellWidth).round(),
        clientY: (box.top + (cy + 0.3) * m.cssCellHeight).round(),
        buttons: buttons,
        ctrlKey: ctrl,
        shiftKey: shift,
        detail: detail,
      ),
    );
    final r = widget.canvas.dispatchEvent(e);
    runFrames();
    return r;
  }

  void click(int cx, int cy, {bool ctrl = false}) {
    mouse('mousedown', cx, cy, buttons: 1, ctrl: ctrl);
    mouse('mouseup', cx, cy, ctrl: ctrl);
  }

  // the underline's alpha at the bottom of cell ([cx], [cy])
  int underlineAlpha(int cx, int cy) {
    final m = widget.metrics;
    final ctx =
        pointer.overlayCanvas.getContext('2d')! as web.CanvasRenderingContext2D;
    return ctx
        .getImageData(
          cx * m.cellWidth + m.cellWidth ~/ 2,
          (cy + 1) * m.cellHeight - 2,
          1,
          1,
        )
        .data
        .toDart[3];
  }
}

const _osc = '\x1b]8;;https://dart.dev\x1b\\docs\x1b]8;;\x1b\\';

void main() {
  test('hover underlines an OSC 8 link, shows the pointer and the uri', () {
    final page = _Page()..write('go $_osc here');
    page.mouse('mousemove', 1, 0);
    for (var x = 0; x < 30; x++) {
      expect(page.underlineAlpha(x, 0), 0, reason: 'cell $x not hovered');
    }
    expect(page.host.style.cursor, isNot('pointer'));
    page.mouse('mousemove', 5, 0);
    expect(page.host.style.cursor, 'pointer');
    expect(page.host.title, 'https://dart.dev');
    for (var x = 3; x < 7; x++) {
      expect(page.underlineAlpha(x, 0), 255, reason: 'cell $x underlined');
    }
    expect(page.underlineAlpha(7, 0), 0);
    expect(page.underlineAlpha(2, 0), 0);
    page.mouse('mousemove', 10, 0);
    expect(page.host.style.cursor, isNot('pointer'));
    expect(page.host.title, '');
    expect(page.underlineAlpha(4, 0), 0);
  });

  test('the underline follows a link over a soft wrap', () {
    final page = _Page()..write('${'x' * 25}\x1b]8;;http://a.io\x1b\\abcdefgh');
    page.mouse('mousemove', 27, 0);
    expect(page.underlineAlpha(25, 0), 255);
    expect(page.underlineAlpha(29, 0), 255);
    expect(page.underlineAlpha(0, 1), 255);
    expect(page.underlineAlpha(2, 1), 255);
    expect(page.underlineAlpha(3, 1), 0);
  });

  test('a click opens the link; a drag or a click elsewhere does not', () {
    final page = _Page()..write('go $_osc here');
    page.click(5, 0);
    expect(page.opened.map((t) => t.uri), ['https://dart.dev']);
    expect(page.opened.single.kind, LinkKind.osc8);
    page.click(10, 0);
    expect(page.opened, hasLength(1));
    // a drag over it selects
    page.mouse('mousedown', 3, 0, buttons: 1);
    page.mouse('mousemove', 6, 0, buttons: 1);
    page.mouse('mouseup', 6, 0);
    expect(page.opened, hasLength(1));
    expect(page.pointer.hasSelection, isTrue);
    // a double click selects the word
    page.mouse('mousedown', 4, 0, buttons: 1, detail: 2);
    page.mouse('mouseup', 4, 0, detail: 2);
    expect(page.opened, hasLength(1));
    // pressed on the link, released off it
    page.mouse('mousedown', 4, 0, buttons: 1);
    page.mouse('mouseup', 12, 0);
    expect(page.opened, hasLength(1));
  });

  test('plain text: a URL and a file with line and column', () {
    final page = _Page()
      ..write('see https://dart.dev/x.\r\n  error - lib/a.dart:12:5 - bad\r\n');
    page.click(10, 0);
    page.click(12, 1);
    expect(page.opened, hasLength(2));
    expect(page.opened[0].kind, LinkKind.url);
    expect(page.opened[0].uri, 'https://dart.dev/x');
    expect(page.opened[1].kind, LinkKind.file);
    expect(page.opened[1].path, 'lib/a.dart');
    expect((page.opened[1].line, page.opened[1].column), (12, 5));
    page.mouse('mousemove', 12, 1);
    expect(page.underlineAlpha(10, 1), 255);
    expect(page.underlineAlpha(24, 1), 255);
    expect(page.underlineAlpha(9, 1), 0);
    expect(page.underlineAlpha(25, 1), 0);
  });

  test('plainTextLinks off leaves the text alone, OSC 8 still works', () {
    final page = _Page(plainText: false)..write('https://dart.dev $_osc\r\n');
    page.click(3, 0);
    expect(page.opened, isEmpty);
    page.click(18, 0);
    expect(page.opened, hasLength(1));
  });

  test('with the mouse taken, Ctrl click opens the link, a plain one is the '
      "program's", () {
    final page = _Page()..write('\x1b[?1000h\x1b[?1006h go $_osc here');
    page.click(6, 0);
    expect(page.opened, isEmpty, reason: 'the program has the mouse');
    page.click(6, 0, ctrl: true);
    expect(page.opened.map((t) => t.uri), ['https://dart.dev']);
  });

  test('output over the link drops the underline', () {
    final page = _Page()..write('go $_osc here');
    page.mouse('mousemove', 5, 0);
    expect(page.underlineAlpha(5, 0), 255);
    page.write('\x1b[1;1H\x1b[2Jplain');
    expect(page.underlineAlpha(5, 0), 0);
    expect(page.host.style.cursor, isNot('pointer'));
  });

  test('dispose restores the host', () {
    final page = _Page()..write('go $_osc');
    page.mouse('mousemove', 5, 0);
    expect(page.host.style.cursor, 'pointer');
    page.pointer.dispose();
    expect(page.host.style.cursor, isNot('pointer'));
    expect(page.host.title, '');
  });
}
