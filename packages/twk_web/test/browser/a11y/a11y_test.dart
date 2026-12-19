// Steps of a test are statements on one page, not a cascade.
// ignore_for_file: cascade_invocations

// The screen reader's mirror in a page: the rows as a log of list items that
// follows changes, the cursor row, the polite announcements, and nothing
// while it is off.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/a11y
@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;
import 'package:twk_web/src/terminal/web/a11y.dart';
import 'package:twk_web/src/terminal/web/pointer.dart';
import 'package:twk_web/src/terminal/web/terminal_widget.dart';
import 'package:web/web.dart' as web;

final class _Page {
  _Page({bool enabled = true}) : clock = FakeClock() {
    host = web.HTMLDivElement();
    web.document.body!.append(host);
    widget = TwkTerminalWidget(
      host: host,
      clock: clock.clock,
      columns: 20,
      rows: 5,
      renderer: RendererChoice.canvas2d,
      devicePixelRatio: 1,
      requestFrame: frames.add,
    );
    mirror = AccessibilityMirror(widget, clock.clock, enabled: enabled);
    pointer = TerminalPointer(
      widget,
      clock.clock,
      afterFrame: mirror.frame,
    );
    addTearDown(() {
      pointer.dispose();
      mirror.dispose();
      widget.dispose();
      host.remove();
    });
    runFrames();
  }

  final FakeClock clock;
  late final web.HTMLDivElement host;
  late final TwkTerminalWidget widget;
  late final AccessibilityMirror mirror;
  late final TerminalPointer pointer;
  final frames = <void Function()>[];

  void runFrames() {
    while (frames.isNotEmpty) {
      frames.removeAt(0)();
    }
  }

  void write(String text) {
    widget.writeText(text);
    runFrames();
  }

  Future<void> settle() => clock.elapse(AccessibilityMirror.updateInterval);

  /// The items of the log: their role and text.
  List<String> get rows {
    final items = host.querySelectorAll('[role=log] > [role=listitem]');
    return [
      for (var i = 0; i < items.length; i++)
        (items.item(i)! as web.HTMLElement).textContent ?? '',
    ];
  }

  String get announced {
    final live = host.querySelector('[aria-live=polite]');
    return live?.textContent ?? '';
  }

  int? get currentRow {
    final items = host.querySelectorAll('[role=log] > [role=listitem]');
    for (var i = 0; i < items.length; i++) {
      if ((items.item(i)! as web.Element).getAttribute('aria-current') ==
          'true') {
        return i;
      }
    }
    return null;
  }
}

void main() {
  test('the rows are a log of list items, the text of the cells', () async {
    final page = _Page()..write('hello\r\n  wide 日本 x\r\n');
    await page.settle();
    final log = page.host.querySelector('[role=log]')!;
    expect(log.getAttribute('aria-live'), 'off');
    expect(page.rows, ['hello', '  wide 日本 x', '', '', '']);
    // hidden from sight, not from the tree
    final style = web.window.getComputedStyle(log);
    expect(style.position, 'absolute');
    expect(style.getPropertyValue('display'), isNot('none'));
    expect(log.getAttribute('aria-hidden'), isNull);
  });

  test('it follows changes, at most every 100 ms', () async {
    final page = _Page()..write('one');
    await page.settle();
    expect(page.rows.first, 'one');
    page.write('\x1b[1;1Htwo');
    await page.clock.elapse(const Duration(milliseconds: 99));
    expect(page.rows.first, 'one', reason: 'not yet');
    await page.clock.elapse(const Duration(milliseconds: 1));
    expect(page.rows.first, 'two');
    // several writes in the interval are one update
    page.write('\x1b[2;1Ha');
    page.write('b');
    await page.settle();
    expect(page.rows[1], 'ab');
  });

  test('the cursor row is aria-current and moves', () async {
    final page = _Page()..write('a\r\nb');
    await page.settle();
    expect(page.currentRow, 1);
    page.write('\r\nc');
    await page.settle();
    expect(page.currentRow, 2);
    expect(
      page.host.querySelectorAll('[aria-current]').length,
      1,
      reason: 'one row only',
    );
  });

  test('scrolling output keeps the rows of the viewport', () async {
    final page = _Page()..write('l1\r\nl2\r\nl3\r\nl4\r\nl5\r\nl6\r\nl7');
    await page.settle();
    expect(page.rows, ['l3', 'l4', 'l5', 'l6', 'l7']);
  });

  test(
    'lines newly written are announced politely, scrolled ones not',
    () async {
      final page = _Page()..write('first\r\n');
      await page.settle();
      expect(page.announced, contains('first'));
      final live = page.host.querySelector('[aria-live=polite]')!;
      expect(live.getAttribute('aria-atomic'), 'false');
      // 'first' scrolls up by two lines with the new ones: announce the new
      page.write('s1\r\ns2\r\ns3\r\ns4\r\ns5');
      await page.settle();
      expect(page.announced, contains('s1'));
      final before = page.announced;
      // lines that only scroll are not said again
      page.write('\r\n');
      await page.settle();
      expect(page.announced.split('s2').length, before.split('s2').length);
    },
  );

  test(
    'a full-screen app on the alternate screen is mirrored, not read out',
    () async {
      final page = _Page()..write('\x1b[?1049h\x1b[1;1Hmenu');
      await page.settle();
      expect(page.rows.first, 'menu');
      expect(page.announced, isEmpty);
    },
  );

  test('resizing follows the rows', () async {
    final page = _Page()..write('x');
    await page.settle();
    page.widget.resize(20, 3);
    page.runFrames();
    await page.settle();
    expect(page.rows, hasLength(3));
  });

  test('off, nothing is in the page and no timer runs; on builds it', () async {
    final page = _Page(enabled: false)..write('secret');
    await page.settle();
    expect(page.host.querySelector('[role=log]'), isNull);
    expect(page.host.querySelector('[aria-live]'), isNull);
    page.mirror.enabled = true;
    expect(page.rows.first, 'secret');
    page.mirror.enabled = false;
    expect(page.host.querySelector('[role=log]'), isNull);
    expect(page.clock.pendingTimers, 0);
  });
}
