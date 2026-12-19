import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_test/twk_test.dart' show FakeClock;
import 'package:twk_web/src/terminal/input/pointer_input.dart';
import 'package:twk_web/src/terminal/input/selection.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';

/// A 20 by 5 terminal of 10 by 20 pixel cells, at ratio `dpr`.
final class _Rig {
  _Rig({double dpr = 1, int limit = 100}) {
    metrics = Metrics(advance: 10 / dpr * dpr, lineHeight: 20, dpr: dpr);
    emulator = TerminalEmulator(
      width: 20,
      height: 5,
      scrollbackLimit: limit,
      textMode: TextMode.graphemes,
      onOutput: (b) => sent.add(latin1.decode(b)),
    );
    emulator.cellPixelWidth = metrics.cellWidth;
    emulator.cellPixelHeight = metrics.cellHeight;
    view = ScreenView(emulator)..update();
    selection = CellSelection(emulator);
    controller = PointerController(
      emulator: emulator,
      view: view,
      selection: selection,
      metrics: () => metrics,
      clock: clock.clock,
      onChanged: () => changes++,
      onCopy: copied.add,
      onContextMenu: (x, y, has) {
        menus.add((x, y, has));
        return menuTaken;
      },
    );
  }

  late final Metrics metrics;
  late final TerminalEmulator emulator;
  late final ScreenView view;
  late final CellSelection selection;
  late final PointerController controller;
  final clock = FakeClock();
  final sent = <String>[];
  final copied = <String>[];
  final menus = <(double, double, bool)>[];
  var menuTaken = true;
  var changes = 0;

  /// The pointer in cell ([cx], [cy]), a quarter of the way in.
  DomPointer at(
    int cx,
    int cy, {
    int button = 0,
    int buttons = 0,
    bool shift = false,
    bool alt = false,
    bool ctrl = false,
    int clickCount = 1,
    double dx = 3,
    double dy = 5,
  }) => DomPointer(
    x: cx * 10 + dx,
    y: cy * 20 + dy,
    button: button,
    buttons: buttons,
    shift: shift,
    alt: alt,
    ctrl: ctrl,
    clickCount: clickCount,
  );

  void feed(String s) {
    emulator.feedText(s);
    view.update();
  }
}

void main() {
  group('selection', () {
    test('a drag selects the cells under it, and copies on request', () {
      final r = _Rig()..feed('hello world');
      expect(r.controller.down(r.at(0, 0, buttons: 1)), PointerOutcome.taken);
      r.controller.move(r.at(4, 0, buttons: 1));
      r.controller.up(r.at(4, 0));
      expect(r.selection.text(), 'hello');
      expect(r.copied, isEmpty, reason: 'copy on select is off');
      expect(r.sent, isEmpty);
      r.controller.copyOnSelect = true;
      r.controller.down(r.at(6, 0));
      r.controller.move(r.at(10, 0, buttons: 1));
      r.controller.up(r.at(10, 0));
      expect(r.copied, ['world']);
    });

    test('a click clears the selection and selects nothing', () {
      final r = _Rig()..feed('hello world');
      r.controller
        ..down(r.at(0, 0))
        ..move(r.at(4, 0))
        ..up(r.at(4, 0))
        ..down(r.at(7, 0))
        ..up(r.at(7, 0));
      expect(r.selection.active, isFalse);
    });

    test('double click is a word, triple a line, Alt a rectangle', () {
      final r = _Rig()..feed('abc def\r\nghi jkl');
      r.controller.down(r.at(5, 0, clickCount: 2));
      expect(r.selection.text(), 'def');
      r.controller.up(r.at(5, 0));
      r.controller.down(r.at(1, 1, clickCount: 3));
      expect(r.selection.text(), 'ghi jkl');
      r.controller.up(r.at(1, 1));
      r.controller.down(r.at(1, 0, alt: true));
      r.controller.move(r.at(2, 1, alt: true, buttons: 1));
      expect(r.selection.text(), 'bc\nhi');
    });

    test('Shift click extends the selection', () {
      final r = _Rig()..feed('abcdefghij');
      r.controller
        ..down(r.at(1, 0))
        ..move(r.at(3, 0))
        ..up(r.at(3, 0))
        ..down(r.at(7, 0, shift: true))
        ..up(r.at(7, 0));
      expect(r.selection.text(), 'bcdefgh');
    });

    test('the selection is of the rows shown, scrolled back', () {
      final r = _Rig()
        ..feed(List.generate(12, (i) => 'line$i').join('\r\n'))
        ..view.scrollBy(3);
      r.view.update();
      r.controller
        ..down(r.at(0, 0))
        ..move(r.at(4, 1))
        ..up(r.at(4, 1));
      expect(r.selection.text(), 'line4\nline5');
    });

    test(
      'a drag outside the screen scrolls on the clock and extends',
      () async {
        final r = _Rig()..feed(List.generate(15, (i) => 'row$i').join('\r\n'));
        r.controller
          ..down(r.at(0, 2))
          ..move(const DomPointer(x: 3, y: -5, buttons: 1));
        expect(r.view.scrollOffset, 0);
        await r.clock.elapse(PointerController.autoScrollInterval * 3);
        expect(r.view.scrollOffset, 3);
        r.controller.up(const DomPointer(x: 3, y: -5));
        await r.clock.elapse(PointerController.autoScrollInterval * 3);
        expect(r.view.scrollOffset, 3, reason: 'the scrolling stopped');
        expect(r.clock.pendingTimers, 0);
        expect(r.selection.text().startsWith('row'), isTrue);
      },
    );
  });

  group('mouse reports', () {
    test('nothing is sent while the program does not track the mouse', () {
      final r = _Rig()..feed('x');
      r.controller
        ..down(r.at(1, 1))
        ..up(r.at(1, 1));
      expect(r.sent, isEmpty);
    });

    test('SGR presses, drags and releases in cells', () {
      final r = _Rig()..feed('\x1b[?1002h\x1b[?1006h');
      expect(r.controller.down(r.at(2, 1)), PointerOutcome.taken);
      r.controller
        ..move(r.at(2, 1, dx: 8, buttons: 1)) // the same cell: not again
        ..move(r.at(5, 3, buttons: 1))
        ..up(r.at(5, 3));
      expect(r.sent, ['\x1b[<0;3;2M', '\x1b[<32;6;4M', '\x1b[<0;6;4m']);
      expect(r.selection.active, isFalse, reason: 'the program has it');
    });

    test('motion without a button only in 1003', () {
      final r = _Rig()..feed('\x1b[?1002h\x1b[?1006h');
      r.controller.move(r.at(1, 1));
      expect(r.sent, isEmpty);
      r.feed('\x1b[?1003h');
      expect(r.controller.move(r.at(2, 1)), PointerOutcome.taken);
      expect(r.sent, ['\x1b[<35;3;2M']);
    });

    test(
      'pixel mode 1016 reports the pointer to the pixel, in device pixels',
      () {
        final r = _Rig(dpr: 2)..feed('\x1b[?1000h\x1b[?1006h\x1b[?1016h');
        // cells are 20 by 40 device pixels: 10 by 20 CSS
        r.controller.down(
          const DomPointer(x: 25, y: 33, buttons: 1),
        );
        // cell (2,1); 5 css px = 10 device px in; 13 css px = 26 device px in
        expect(r.sent, ['\x1b[<0;${2 * 20 + 10 + 1};${1 * 40 + 26 + 1}M']);
      },
    );

    test('Shift overrides the program: the terminal selects', () {
      final r = _Rig()..feed('\x1b[?1000h\x1b[?1006hhello world');
      r.controller
        ..down(r.at(0, 0, shift: true))
        ..move(r.at(4, 0, shift: true, buttons: 1))
        ..up(r.at(4, 0, shift: true));
      expect(r.sent, isEmpty);
      expect(r.selection.text(), 'hello');
    });

    test('modifiers go with the report', () {
      final r = _Rig()..feed('\x1b[?1000h\x1b[?1006h');
      r.controller.down(r.at(0, 0, ctrl: true));
      expect(r.sent, ['\x1b[<16;1;1M']);
    });

    test('the right button is the host menu only where the program is not', () {
      final r = _Rig()..feed('hello');
      expect(r.controller.contextMenu(r.at(1, 1, button: 2)), isTrue);
      expect(r.menus, [(13.0, 25.0, false)]);
      r.feed('\x1b[?1000h');
      expect(r.controller.contextMenu(r.at(1, 1, button: 2)), isFalse);
      expect(
        r.controller.contextMenu(r.at(1, 1, button: 2, shift: true)),
        isTrue,
      );
    });
  });

  group('the context menu', () {
    test('a menu nobody takes is left to the host', () {
      final r = _Rig()
        ..feed('hello')
        ..menuTaken = false;
      expect(r.controller.contextMenu(r.at(1, 1, button: 2)), isFalse);
      expect(r.menus, hasLength(1));
    });
  });

  group('the wheel', () {
    DomPointer wheel(
      double dy, {
      int mode = 0,
      bool shift = false,
      double dx = 0,
    }) => DomPointer(
      x: 15,
      y: 25,
      deltaY: dy,
      deltaX: dx,
      deltaMode: mode,
      shift: shift,
    );

    test('scrolls the viewport by lines, a remainder kept', () {
      final r = _Rig()..feed(List.generate(30, (i) => 'l$i').join('\r\n'));
      // 20 px a line: a trackpad's 8 px steps add up
      for (var i = 0; i < 5; i++) {
        r.controller.wheel(wheel(-8));
      }
      expect(r.view.scrollOffset, 2, reason: '40 px is 2 lines');
      r.controller.wheel(wheel(1, mode: 1));
      expect(r.view.scrollOffset, 1, reason: 'a line down; the remainder is 0');
      r.controller.wheel(wheel(1, mode: 2));
      expect(r.view.scrollOffset, 0, reason: 'a page down stops at the bottom');
    });

    test('a change of direction forgets the remainder', () {
      final r = _Rig()..feed(List.generate(30, (i) => 'l$i').join('\r\n'));
      r.controller
        ..wheel(wheel(-15))
        ..wheel(wheel(10));
      expect(r.view.scrollOffset, 0);
      r.controller.wheel(wheel(-15));
      expect(r.view.scrollOffset, 0, reason: '15 of 20: no line yet');
    });

    test('with the mouse tracked it is reported, up 64 and down 65', () {
      final r = _Rig()..feed('\x1b[?1000h\x1b[?1006h');
      r.controller
        ..wheel(wheel(-1, mode: 1))
        ..wheel(wheel(2, mode: 1));
      expect(r.sent, ['\x1b[<64;2;2M', '\x1b[<65;2;2M', '\x1b[<65;2;2M']);
      expect(r.view.scrollOffset, 0);
    });

    test('Shift forces the viewport while the mouse is tracked', () {
      final r = _Rig()
        ..feed(List.generate(30, (i) => 'l$i').join('\r\n'))
        ..feed('\x1b[?1000h\x1b[?1006h');
      r.controller.wheel(wheel(-2, mode: 1, shift: true));
      expect(r.sent, isEmpty);
      expect(r.view.scrollOffset, 2);
      r.controller.wheel(wheel(0, mode: 1, shift: true, dx: -1));
      expect(r.view.scrollOffset, 3, reason: 'Shift turns the wheel sideways');
    });

    test('on the alternate screen with 1007 it sends arrows', () {
      final r = _Rig()..feed('\x1b[?1049h\x1b[?1007h');
      r.controller
        ..wheel(wheel(-1, mode: 1))
        ..wheel(wheel(1, mode: 1));
      expect(r.sent, ['\x1b[A', '\x1b[B']);
    });

    test('on the alternate screen without 1007 nothing is sent', () {
      final r = _Rig()..feed('\x1b[?1049h');
      r.controller.wheel(wheel(-3, mode: 1));
      expect(r.sent, isEmpty);
    });

    test('Ctrl is the browser zoom', () {
      final r = _Rig();
      expect(
        r.controller.wheel(
          const DomPointer(x: 0, y: 0, deltaY: -40, ctrl: true),
        ),
        PointerOutcome.ignored,
      );
    });
  });
}
