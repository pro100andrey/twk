// The terminal as the extension's page calls it, in Chrome:
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/terminal/facade
//
// The facade is used through its JavaScript object (`handle`), as
// `twk_surface.ts` does: the members the page calls are there, and take and
// give the values the page has. The frames are asked for into a list, the
// clock is a fake one.
// A sequence of calls reads better as statements than as a cascade.
// ignore_for_file: cascade_invocations
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show Clock;
import 'package:twk_test/twk_test.dart' show FakeClock, waitUntil;
import 'package:twk_web/src/terminal/facade.dart';
import 'package:twk_web/src/terminal/web/terminal_widget.dart';
import 'package:web/web.dart' as web;

/// A clock whose every reading is [step] later than the last, so that a
/// write queue's budget runs out; its timers are the fake clock's.
final class _SteppingClock implements Clock {
  _SteppingClock(this._inner, this.step);

  final Clock _inner;
  final Duration step;
  var _micros = 0;

  @override
  int get elapsedMicroseconds => _micros += step.inMicroseconds;

  @override
  Timer timer(Duration after, void Function() callback) =>
      _inner.timer(after, callback);

  @override
  Timer periodic(Duration every, void Function(Timer) callback) =>
      _inner.periodic(every, callback);
}

/// A facade in a div of the page, driven through its JavaScript object.
final class Rig {
  Rig({
    int columns = 20,
    int rows = 5,
    bool readOnly = false,
    bool copyOnSelect = false,
    Duration? budgetStep,
    int width = 400,
    int height = 200,
    int padding = 0,
    int? ambiguousWidth,
    bool screenReader = false,
    bool menu = true,
    String? colorScheme,
  }) : clock = FakeClock() {
    host = web.HTMLDivElement();
    host.style
      ..width = '${width}px'
      ..height = '${height}px'
      ..padding = '${padding}px';
    web.document.body!.append(host);
    final options =
        <String, Object?>{
              'fontFamily': 'monospace',
              'fontSize': 14,
              'columns': columns,
              'rows': rows,
              'readOnly': readOnly,
              'copyOnSelect': copyOnSelect,
              'ambiguousWidth': ?ambiguousWidth,
              'screenReader': screenReader,
              'colorScheme': ?colorScheme,
            }.jsify()!
            as JSObject;
    facade = createFacade(
      host,
      options,
      budgetStep == null
          ? clock.clock
          : _SteppingClock(clock.clock, budgetStep),
      requestFrame: frames.add,
      renderer: RendererChoice.canvas2d,
      devicePixelRatio: 1,
    );
    js = facade.handle;
    js.callMethodVarArgs<JSAny?>('onInput'.toJS, [
      ((JSString data, JSBoolean binary) => input.add((
        data.toDart,
        binary.toDart,
      ))).toJS,
    ]);
    js.callMethodVarArgs<JSAny?>('onResize'.toJS, [
      ((JSNumber c, JSNumber l) => sizes.add((c.toDartInt, l.toDartInt))).toJS,
    ]);
    js.callMethodVarArgs<JSAny?>('onRequest'.toJS, [
      ((JSObject r) => requests.add(_dartMap(r))).toJS,
    ]);
    js.callMethodVarArgs<JSAny?>('onCopy'.toJS, [
      ((JSString t) => copies.add(t.toDart)).toJS,
    ]);
    if (menu) {
      js.callMethodVarArgs<JSAny?>('onContextMenu'.toJS, [
        ((JSNumber x, JSNumber y, JSBoolean s) => menus.add((
          x.toDartDouble,
          y.toDartDouble,
          s.toDart,
        ))).toJS,
      ]);
    }
    js.callMethodVarArgs<JSAny?>('onFrameDiff'.toJS, [
      ((JSArray<JSNumber> cells) => diffs.add([
        for (final c in cells.toDart) c.toDartInt,
      ])).toJS,
    ]);
    js.callMethodVarArgs<JSAny?>('onFind'.toJS, [
      ((JSNumber i, JSNumber c) => finds.add((i.toDartInt, c.toDartInt))).toJS,
    ]);
    runFrames();
    addTearDown(() {
      facade.dispose();
      host.remove();
    });
  }

  final FakeClock clock;
  late final web.HTMLDivElement host;
  late final TwkTerminalFacade facade;
  late final JSObject js;
  final frames = <void Function()>[];
  final input = <(String, bool)>[];
  final sizes = <(int, int)>[];
  final requests = <Map<String, Object?>>[];
  final copies = <String>[];
  final menus = <(double, double, bool)>[];
  final finds = <(int, int)>[];
  final diffs = <List<int>>[];

  /// A mouse event of [type] on the host over cell [column], [row].
  bool mouse(
    String type,
    int column,
    int row, {
    int buttons = 1,
    int button = 0,
  }) {
    final box = facade.widget.canvas.getBoundingClientRect();
    final m = facade.widget.metrics;
    return host.dispatchEvent(
      web.MouseEvent(
        type,
        web.MouseEventInit(
          clientX: (box.left + (column + 0.5) * m.cssCellWidth).round(),
          clientY: (box.top + (row + 0.5) * m.cssCellHeight).round(),
          button: button,
          buttons: type == 'mouseup' ? 0 : buttons,
          detail: 1,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );
  }

  /// Drags over cells [from] to [to] (column, row), the button released.
  void drag((int, int) from, (int, int) to) {
    mouse('mousedown', from.$1, from.$2);
    mouse('mousemove', to.$1, to.$2);
    mouse('mouseup', to.$1, to.$2);
    runFrames();
  }

  static Map<String, Object?> _dartMap(JSObject o) =>
      (o.dartify()! as Map<Object?, Object?>).cast<String, Object?>();

  /// Runs the frames asked for, until none is.
  void runFrames() {
    while (frames.isNotEmpty) {
      frames.removeAt(0)();
    }
  }

  JSAny? call(String name, [List<JSAny?> args = const []]) =>
      js.callMethodVarArgs<JSAny?>(name.toJS, args);

  /// Calls `setFont` with [font] as the page's object.
  void setFont(Map<String, Object> font) => call('setFont', [font.jsify()]);

  /// Writes [text] and runs frames until it is parsed (acknowledged).
  void write(String text) {
    var parsed = false;
    call('write', [
      Uint8List.fromList(utf8.encode(text)).toJS,
      (() => parsed = true).toJS,
    ]);
    runFrames();
    expect(parsed, isTrue, reason: 'acknowledged');
  }

  void configure(Map<String, Object?> answers) =>
      call('configure', [answers.jsify()]);

  Map<String, Object?> snapshot() => _dartMap(call('snapshot')! as JSObject);

  String take() {
    final s = input.map((e) => e.$1).join().replaceAll('\x1b', r'\e');
    input.clear();
    return s;
  }

  web.HTMLTextAreaElement get area =>
      host.querySelector('textarea')! as web.HTMLTextAreaElement;

  bool key(
    String type,
    String key,
    String code, {
    bool ctrl = false,
    bool alt = false,
  }) => area.dispatchEvent(
    web.KeyboardEvent(
      type,
      web.KeyboardEventInit(
        key: key,
        code: code,
        ctrlKey: ctrl,
        altKey: alt,
        bubbles: true,
        cancelable: true,
      ),
    ),
  );
}

void main() {
  test('the object has the members the page calls', () {
    final r = Rig();
    for (final name in const [
      'write',
      'reset',
      'resize',
      'fit',
      'focus',
      'paste',
      'selection',
      'selectAll',
      'clearSelection',
      'findText',
      'findNext',
      'findPrevious',
      'clearFind',
      'onCopy',
      'onContextMenu',
      'onFind',
      'setTheme',
      'setColorScheme',
      'setFont',
      'onInput',
      'onResize',
      'onRequest',
      'beforeKey',
      'snapshot',
      'cursorRow',
      'cellGeometry',
      'cellAt',
      'screenCells',
      'frameDiff',
      'onFrameDiff',
      'pointerShape',
      'configure',
      'dispose',
    ]) {
      expect(r.js.has(name), isTrue, reason: name);
      expect(r.js[name].typeofEquals('function'), isTrue, reason: name);
    }
    expect((r.js['columns']! as JSNumber).toDartInt, 20);
    expect((r.js['lines']! as JSNumber).toDartInt, 5);
  });

  group('write', () {
    test('is acknowledged once parsed, in the order made', () {
      final r = Rig();
      final order = <int>[];
      for (final (i, text) in ['a', 'b'].indexed) {
        r.call('write', [
          Uint8List.fromList(utf8.encode(text)).toJS,
          (() => order.add(i)).toJS,
        ]);
      }
      expect(order, isEmpty, reason: 'parsed at the frame, not at the call');
      r.runFrames();
      expect(order, [0, 1]);
      expect(r.snapshot()['rows'], ['ab', '', '', '', '']);
    });

    test('is acknowledged only when the whole queue is drained', () {
      // each reading of the clock is 20 ms: one 64 KB slice spends the
      // 12 ms budget
      final r = Rig(budgetStep: const Duration(milliseconds: 20));
      var acked = 0;
      r.call('write', [
        Uint8List(150 * 1024).toJS,
        (() => acked++).toJS,
      ]);
      expect(r.frames, hasLength(1));
      r.frames.removeAt(0)();
      expect(acked, 0, reason: 'bytes are left: the frame asked for another');
      expect(r.frames, hasLength(1));
      r.frames.removeAt(0)();
      expect(acked, 0);
      r.runFrames();
      expect(acked, 1);
    });

    test(
      'is acknowledged where the page gets no frames (it is hidden)',
      () async {
        final r = Rig();
        var acked = false;
        r.call('write', [
          Uint8List.fromList(utf8.encode('x')).toJS,
          (() => acked = true).toJS,
        ]);
        await r.clock.elapse(TwkTerminalFacade.hiddenFrame);
        expect(acked, isTrue);
        expect(r.snapshot()['rows'], ['x', '', '', '', '']);
        // the frame the page does give is then a frame like any other
        r.runFrames();
      },
    );

    test('takes no write once disposed', () {
      final r = Rig();
      r.call('dispose');
      var acked = false;
      r.call('write', [
        Uint8List.fromList(utf8.encode('x')).toJS,
        (() => acked = true).toJS,
      ]);
      r.runFrames();
      expect(acked, isFalse);
      expect(r.host.querySelector('canvas'), isNull);
    });
  });

  group('input', () {
    test('an answer of the terminal is input, as text', () {
      final r = Rig();
      r.write('\x1b[5n');
      expect(r.input, [('\x1b[0n', false)]);
    });

    test('a report that is no UTF-8 is binary, a char a byte', () {
      final r = Rig();
      // the mouse in X10's encoding: ESC [ M and three bytes, 0xE0 and
      // above the last one a continuation byte alone
      r.write('\x1b[?1000h');
      r.facade.widget.emulator.onOutput!(
        Uint8List.fromList([0x1b, 0xff, 0x80]),
      );
      expect(r.input, [('\x1bÿ\u0080', true)]);
    });

    test(
      'pastes plain, and bracketed where the program asked, ended by CR',
      () {
        final r = Rig();
        r.call('paste', ['a\nb'.toJS]);
        expect(r.input.removeLast(), ('a\rb', false));
        r.write('\x1b[?2004h');
        r.call('paste', ['a\nb'.toJS]);
        expect(r.input.removeLast(), ('\x1b[200~a\rb\x1b[201~', false));
      },
    );

    test("a key on the textarea is sent, and the event is the widget's", () {
      final r = Rig();
      expect(r.key('keydown', 'ArrowUp', 'ArrowUp'), isFalse);
      expect(r.take(), r'\e[A');
      expect(r.key('keydown', 'a', 'KeyA', ctrl: true), isFalse);
      expect(r.take(), '\x01');
    });

    test("the page's handler gets the event first, and a key it took stays "
        'with the page', () {
      final r = Rig();
      final seen = <web.KeyboardEvent>[];
      r.call('beforeKey', [
        ((web.KeyboardEvent e) {
          seen.add(e);
          return e.code == 'KeyR' && e.altKey;
        }).toJS,
      ]);
      expect(r.key('keydown', 'r', 'KeyR', ctrl: true, alt: true), isTrue);
      expect(r.input, isEmpty, reason: 'the page took it');
      expect(seen.single.code, 'KeyR');
      expect(r.key('keydown', 'b', 'KeyB'), isFalse);
      expect(r.take(), 'b');
      expect(seen, hasLength(2));
      r.call('beforeKey', [null]);
      r.key('keydown', 'c', 'KeyC');
      expect(r.take(), 'c');
    });

    test('where the program pushed the kitty keyboard, keys are its', () {
      final r = Rig();
      r.configure({'kittyKeyboard': true});
      r.write('\x1b[>1u');
      r.key('keydown', 'Escape', 'Escape');
      expect(r.take(), r'\e[27u');
    });

    test('a read-only terminal has no textarea and takes no keys', () {
      final r = Rig(readOnly: true);
      expect(r.host.querySelector('textarea'), isNull);
    });
  });

  group('ambiguous width', () {
    test('the option is the width of an ambiguous character', () {
      final one = Rig();
      one.write('\u03b1');
      expect(one.facade.widget.emulator.cursorX, 1);
      final two = Rig(ambiguousWidth: 2);
      two.write('\u03b1');
      expect(two.facade.widget.emulator.cursorX, 2);
    });
  });

  group('size', () {
    test('resize tells the page once, and not where nothing changed', () {
      final r = Rig();
      r.call('resize', [30.toJS, 8.toJS]);
      expect(r.sizes, [(30, 8)]);
      expect((r.js['columns']! as JSNumber).toDartInt, 30);
      r.call('resize', [30.toJS, 8.toJS]);
      expect(r.sizes, hasLength(1));
      expect(r.facade.widget.emulator.width, 30);
    });

    test('fit takes the cells the element holds', () {
      final r = Rig();
      r.call('fit');
      final m = r.facade.widget.metrics;
      expect(r.sizes, hasLength(1));
      expect((r.js['columns']! as JSNumber).toDartInt, m.columnsFor(400));
      expect((r.js['lines']! as JSNumber).toDartInt, m.rowsFor(200));
    });

    test('fit counts the cells of the content box, not the padding', () {
      // a host 4 px padded: its client box is 8 px wider than its content
      final probe = Rig();
      final m = probe.facade.widget.metrics;
      final w = (m.cssCellWidth * 21 - 4).floor();
      final h = (m.cssCellHeight * 9 - 4).floor();
      final r = Rig(width: w, height: h, padding: 4);
      r.call('fit');
      expect(r.host.clientWidth, w + 8);
      final columns = (r.js['columns']! as JSNumber).toDartInt;
      expect(columns, m.columnsFor(w.toDouble()));
      expect((r.js['lines']! as JSNumber).toDartInt, m.rowsFor(h.toDouble()));
      expect((r.js['columns']! as JSNumber).toDartInt, lessThan(21));
      expect((r.js['lines']! as JSNumber).toDartInt, lessThan(9));
    });

    test("cell geometry is the screen's box and its count of cells", () {
      final r = Rig();
      final box =
          (r.call('cellGeometry')! as JSObject).dartify()!
              as Map<Object?, Object?>;
      final m = r.facade.widget.metrics;
      expect(box['columns'], 20);
      expect(box['lines'], 5);
      expect(box['width'], closeTo(20 * m.cssCellWidth, 0.5));
      expect(box['height'], closeTo(5 * m.cssCellHeight, 0.5));
    });

    test('cell geometry is none where the screen is not shown', () {
      final r = Rig();
      r.host.style.display = 'none';
      expect(r.call('cellGeometry'), isNull);
    });

    test('a font changes the cells and keeps the count of them', () {
      final r = Rig();
      final before = r.facade.widget.metrics.cellWidth;
      r.setFont({'family': 'monospace', 'size': 28});
      expect(r.facade.widget.metrics.cellWidth, greaterThan(before));
      expect((r.js['columns']! as JSNumber).toDartInt, 20);
    });

    test('a font with a line height, a letter spacing and weights is drawn '
        'with them, and the cell the program is told follows', () {
      final r = Rig();
      r.setFont({'family': 'monospace', 'size': 14});
      final plain = r.facade.widget.metrics;
      r.setFont({
        'family': 'monospace',
        'size': 14,
        'lineHeight': 2,
        'letterSpacing': 6,
        'weight': 300,
        'boldWeight': 900,
      });
      final font = r.facade.widget.font.font;
      expect(
        (font.lineHeight, font.letterSpacing, font.weight, font.boldWeight),
        (2.0, 6.0, 300, 900),
      );
      final m = r.facade.widget.metrics;
      expect(m.cellHeight, greaterThan(plain.cellHeight * 1.7));
      expect(m.cellWidth, greaterThan(plain.cellWidth + 4));
      final em = r.facade.widget.emulator;
      expect(em.cellPixelHeight, m.cssCellHeight.round());
      expect(em.cellPixelWidth, m.cssCellWidth.round());
    });

    test('a font that names only the family and size gives the rest back to '
        'what a font has', () {
      final r = Rig();
      r.setFont({
        'family': 'monospace',
        'size': 14,
        'lineHeight': 2,
        'weight': 300,
      });
      r.setFont({'family': 'monospace', 'size': 14});
      final font = r.facade.widget.font.font;
      expect(
        (font.lineHeight, font.letterSpacing, font.weight, font.boldWeight),
        (1.0, 0.0, 400, 700),
      );
    });

    test('a number of a font that is none (not positive, not a number) is '
        'the default one', () {
      final r = Rig();
      r.setFont({
        'family': 'monospace',
        'size': 14,
        'lineHeight': -1,
        'letterSpacing': 'wide',
        'weight': 0,
        'boldWeight': 2000,
      });
      final font = r.facade.widget.font.font;
      expect(
        (font.lineHeight, font.letterSpacing, font.weight, font.boldWeight),
        (1.0, 0.0, 400, 700),
      );
    });
  });

  group('the screen', () {
    test(
      'a snapshot has the rows, the cells with a background, the cursor',
      () {
        final r = Rig();
        r.write('ab\r\n\x1b[44m c\x1b[0m\r\nd');
        final s = r.snapshot();
        expect(s['buffer'], 'normal');
        expect((s['rows']! as List).take(3), ['ab', ' c', 'd']);
        expect((s['backgrounds']! as List).take(3), ['', '##', '']);
        expect(s['cursorRow'], 2);
        expect((r.call('cursorRow')! as JSNumber).toDartInt, 2);
      },
    );

    test('the alternate screen says so', () {
      final r = Rig();
      r.write('\x1b[?1049hx');
      expect(r.snapshot()['buffer'], 'alternate');
    });

    test("scrolled back, the rows are the history's and the cursor row is "
        'off the screen', () {
      final r = Rig();
      r.write([for (var i = 0; i < 9; i++) 'line $i'].join('\r\n'));
      expect((r.snapshot()['rows']! as List).first, 'line 4');
      r.facade.widget.view.scrollBy(2);
      final s = r.snapshot();
      expect((s['rows']! as List).first, 'line 2');
      expect(s['cursorRow'], 6, reason: 'below the five rows shown');
    });

    test('a reset shows an empty screen', () {
      final r = Rig();
      r.write('gone');
      r.call('reset');
      r.runFrames();
      expect(r.snapshot()['rows'], ['', '', '', '', '']);
    });

    test('the selection is the one made over the cells, none until then', () {
      final r = Rig();
      String selection() => (r.call('selection')! as JSString).toDart;
      r.write('hello world');
      expect(selection(), '');
      r.drag((0, 0), (4, 0));
      expect(selection(), 'hello');
      r.call('clearSelection');
      expect(selection(), '');
      r.call('selectAll');
      expect(selection(), contains('hello world'));
    });
  });

  group('the pointer', () {
    test('a press gives the keyboard focus to the input', () {
      final r = Rig();
      r.mouse('mousedown', 1, 1);
      expect(web.document.activeElement, r.area);
    });

    test('a selection is copied where the terminal copies on select', () {
      final plain = Rig();
      plain.write('hello world');
      plain.drag((0, 0), (4, 0));
      expect(plain.copies, isEmpty);
      final r = Rig(copyOnSelect: true);
      r.write('hello world');
      r.drag((6, 0), (10, 0));
      expect(r.copies, ['world']);
    });

    test("a right click is the page's menu, told whether it selects", () {
      final r = Rig();
      r.write('hello world');
      r.mouse('contextmenu', 2, 1, button: 2, buttons: 2);
      expect(r.menus, hasLength(1));
      expect(r.menus.single.$3, isFalse);
      r.drag((0, 0), (4, 0));
      r.mouse('contextmenu', 2, 1, button: 2, buttons: 2);
      expect(r.menus.last.$3, isTrue);
    });

    test("a right click nobody listens to is left to the page's own menu", () {
      final r = Rig(menu: false);
      r.write('hello world');
      expect(r.mouse('contextmenu', 2, 1, button: 2, buttons: 2), isTrue);
      expect(r.menus, isEmpty);
      final listened = Rig();
      expect(
        listened.mouse('contextmenu', 2, 1, button: 2, buttons: 2),
        isFalse,
        reason: 'taken: the default menu is prevented',
      );
    });

    test('find counts, steps and ends, and tells the page', () {
      final r = Rig();
      r.write('foo bar\r\nfoo baz\r\nqux');
      int find(String q, [Map<String, Object?>? o]) =>
          (r.call('findText', [q.toJS, o.jsify()])! as JSNumber).toDartInt;
      expect(find('foo'), 2);
      expect(r.finds.last, (1, 2));
      r.call('findPrevious');
      expect(r.finds.last, (0, 2));
      r.call('findNext');
      expect(r.finds.last, (1, 2));
      expect(find('FOO', {'caseSensitive': true}), 0);
      expect(find('ba.', {'regex': true}), 2);
      r.call('clearFind');
      expect(r.finds.last, (-1, 0));
    });

    test('its layers go with the terminal', () {
      final r = Rig();
      expect(r.host.querySelectorAll('canvas').length, greaterThan(1));
      r.facade.dispose();
      expect(r.host.querySelectorAll('canvas').length, 0);
    });
  });

  group('configure', () {
    const asked = {
      'deny': <String>[],
      'version': 'twk-vscode(0.1.0)',
      'cellSize': true,
      'kittyKeyboard': true,
      'notifications': true,
      'progress': true,
      'pointerShapes': true,
      'clipboard': true,
    };

    group('the color scheme kind', () {
      test('answers CSI ? 996 n with the kind given, whatever the colors', () {
        final r = Rig(colorScheme: 'light');
        r.configure(asked);
        r.call('setTheme', [
          <String, Object?>{'background': 0x000000}.jsify(),
        ]);
        r.write('\x1b[?996n');
        expect(r.take(), r'\e[?997;2n');
        r.call('setColorScheme', ['dark'.toJS]);
        r.write('\x1b[?996n');
        expect(r.take(), r'\e[?997;1n');
      });

      test('reports a change once while 2031 is set, not before', () {
        final r = Rig(colorScheme: 'dark');
        r.configure(asked);
        r.call('setColorScheme', ['light'.toJS]);
        expect(r.take(), '', reason: 'mode 2031 not set');
        r.write('\x1b[?2031h');
        expect(r.take(), '', reason: 'setting it reports nothing');
        r.call('setColorScheme', ['dark'.toJS]);
        expect(r.take(), r'\e[?997;1n');
        r.call('setColorScheme', ['dark'.toJS]);
        expect(r.take(), '', reason: 'the same kind is no change');
        r.write('\x1b[?2031l');
        r.call('setColorScheme', ['light'.toJS]);
        expect(r.take(), '');
      });

      test('is not answered where the page denies colorSchemeReports', () {
        final r = Rig(colorScheme: 'light');
        r.configure({
          ...asked,
          'deny': ['colorSchemeReports'],
        });
        r.write('\x1b[?996n\x1b[?2031\$p');
        expect(r.take(), r'\e[?2031;0$y');
      });
    });

    group('images', () {
      // a sixel of 8 by 6 pixels, all of colour 0 (green)
      const sixel = '\x1bPq"1;1;8;6#0;2;0;100;0#0!8~\x1b\\';

      bool anyGreen(Rig r) {
        final canvas = r.facade.widget.canvas;
        final ctx = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
        final d = ctx
            .getImageData(0, 0, canvas.width, canvas.height)
            .data
            .toDart;
        for (var i = 0; i < d.length; i += 4) {
          if (d[i] < 30 && d[i + 1] > 220 && d[i + 2] < 30) {
            return true;
          }
        }
        return false;
      }

      test('are kept and drawn where graphics is asked', () async {
        final r = Rig();
        r.configure({...asked, 'graphics': 'sixel'});
        expect(r.facade.widget.emulator.keepImages, isTrue);
        r.write('\x1b[?25l$sixel');
        r.runFrames();
        await waitUntil(
          () {
            r.runFrames();
            return anyGreen(r);
          },
          'the sixel drawn',
        );
      });

      test('are not kept where graphics is none, or not said', () {
        final r = Rig();
        r.configure(asked);
        expect(r.facade.widget.emulator.keepImages, isFalse);
        r.configure({...asked, 'graphics': 'sixel'});
        r.configure({...asked, 'graphics': 'none'});
        expect(r.facade.widget.emulator.keepImages, isFalse);
        r.write('\x1b[?25l$sixel');
        r.runFrames();
        expect(r.facade.widget.emulator.images.placements, isEmpty);
        expect(anyGreen(r), isFalse);
      });

      test('keep only the protocol graphics names', () {
        const kitty = '\x1b_Ga=T,f=24,s=1,v=1;AAAA\x1b\\';
        for (final (graphics, kept) in [
          ('iterm2', false),
          ('kitty', true),
          ('sixel', false),
        ]) {
          final r = Rig();
          r.configure({...asked, 'graphics': graphics});
          r.write('\x1b[?25l$kitty');
          r.runFrames();
          expect(
            r.facade.widget.emulator.images.placements.isNotEmpty,
            kept,
            reason: 'a kitty image under graphics $graphics',
          );
        }
        final r = Rig();
        r.configure({...asked, 'graphics': 'kitty'});
        r.write('\x1b[?25l$sixel');
        r.runFrames();
        expect(r.facade.widget.emulator.images.placements, isEmpty);
        final s = Rig();
        s.configure({...asked, 'graphics': 'sixel'});
        s.write('\x1b[?25l$sixel');
        s.runFrames();
        expect(s.facade.widget.emulator.images.placements, isNotEmpty);
      });

      test('drop the images of the protocol left when graphics changes', () {
        const kitty = '\x1b_Ga=T,f=24,s=1,v=1;AAAA\x1b\\';
        final r = Rig();
        r.configure({...asked, 'graphics': 'kitty'});
        r.write('\x1b[?25l$kitty');
        r.runFrames();
        expect(r.facade.widget.emulator.images.placements, isNotEmpty);
        r.configure({...asked, 'graphics': 'sixel'});
        r.runFrames();
        expect(r.facade.widget.emulator.images.placements, isEmpty);
      });

      test('see the cell size the renderer has, after a font change', () {
        final r = Rig();
        r.configure({...asked, 'graphics': 'kitty'});
        r.setFont({'family': 'monospace', 'size': 22});
        final m = r.facade.widget.metrics;
        final em = r.facade.widget.emulator;
        expect(em.cellPixelWidth, m.cellWidth);
        expect(em.cellPixelHeight, m.cellHeight);
        expect(em.keepImages, isTrue);
      });
    });

    test('answers nothing until told: no version, no cell size', () {
      final r = Rig();
      r.write('\x1b[>q\x1b[16t');
      expect(r.input, isEmpty);
    });

    test('answers XTVERSION and the cell size as the page says', () {
      final r = Rig();
      r.configure(asked);
      r.write('\x1b[>q\x1b[16t');
      final m = r.facade.widget.metrics;
      expect(
        r.input.map((e) => e.$1).join(),
        '\x1bP>|twk-vscode(0.1.0)\x1b\\'
        '\x1b[6;${m.cssCellHeight.round()};${m.cssCellWidth.round()}t',
      );
      r.input.clear();
      r.configure({...asked, 'version': null, 'cellSize': false});
      r.write('\x1b[>q\x1b[16t');
      expect(r.input, isEmpty);
    });

    test(
      'denies the queries named: DECRQM is 0, DA1 and colors are silent',
      () {
        final r = Rig();
        r.configure({
          ...asked,
          'deny': [
            'synchronizedOutput',
            'graphemes',
            'colors',
            'deviceAttributes',
          ],
        });
        r.write('\x1b[?2026\$p\x1b[?2027\$p\x1b[c\x1b]11;?\x07');
        expect(r.take(), r'\e[?2026;0$y\e[?2027;0$y');
        r.configure(asked);
        r.write('\x1b[?2026\$p\x1b]11;?\x07');
        final s = r.take();
        expect(s, startsWith(r'\e[?2026;2$y'));
        expect(s, contains(r'\e]11;rgb:'), reason: 'a color answered again');
      },
    );

    test('answers a color query with the theme given', () {
      final r = Rig();
      r.configure(asked);
      r.call('setTheme', [
        <String, Object?>{
          'foreground': 0xaabbcc,
          'background': 0x112233,
          'ansi': [0xff0000, ...List.filled(15, -1)],
        }.jsify(),
      ]);
      r.write('\x1b]11;?\x07\x1b]10;?\x07\x1b]4;0;?\x07');
      expect(
        r.take(),
        '\\e]11;rgb:1111/2222/3333\x07'
        '\\e]10;rgb:aaaa/bbbb/cccc\x07'
        '\\e]4;0;rgb:ffff/0000/0000\x07',
      );
    });

    test("passes on the program's requests the page allows", () {
      final r = Rig();
      r.configure(asked);
      r.write(
        '\x1b]777;notify;title;body\x07'
        '\x1b]9;4;1;40\x07\x1b]9;4;3\x07'
        '\x1b]52;c;aGk=\x07',
      );
      expect(r.requests, [
        {'type': 'notify', 'title': 'title', 'body': 'body'},
        {'type': 'progress', 'state': 1, 'percent': 40},
        {'type': 'progress', 'state': 3, 'percent': null},
        {'type': 'clipboard', 'text': 'hi'},
      ]);
      r.requests.clear();
      r.configure({
        ...asked,
        'notifications': false,
        'progress': false,
        'clipboard': false,
      });
      r.write(
        '\x1b]777;notify;title;body\x07\x1b]9;4;1;40\x07\x1b]52;c;aGk=\x07',
      );
      expect(r.requests, isEmpty);
    });

    test('progress without a percent is null, as the xterm adapter has it', () {
      final r = Rig();
      r.configure(asked);
      r.write('\x1b]9;4;1\x07\x1b]9;4;2\x07\x1b]9;4;1;0\x07');
      expect(r.requests, [
        {'type': 'progress', 'state': 1, 'percent': null},
        {'type': 'progress', 'state': 2, 'percent': null},
        {'type': 'progress', 'state': 1, 'percent': 0},
      ]);
    });

    test(
      'kitty flags a program pushed go when the keyboard is switched off',
      () {
        final r = Rig();
        r.configure({...asked, 'kittyKeyboard': true});
        r.write('\x1b[>1u');
        expect(r.facade.widget.emulator.keyboardFlags, 1);
        r.configure({...asked, 'kittyKeyboard': false});
        r.runFrames();
        expect(r.facade.widget.emulator.keyboardFlags, 0);
      },
    );

    test('kitty keyboard switched off: no answer, flags ignored', () {
      final r = Rig();
      r.configure({...asked, 'kittyKeyboard': false});
      r.write('\x1b[>1u\x1b[?u');
      expect(r.facade.widget.emulator.keyboardFlags, 0);
      expect(r.input, isEmpty);
      r.configure(asked);
      r.write('\x1b[>1u\x1b[?u');
      expect(r.facade.widget.emulator.keyboardFlags, 1);
      expect(r.input.map((e) => e.$1).join(), '\x1b[?1u');
    });

    test(
      'the title and the working directory the program sets are passed on',
      () {
        final r = Rig();
        // no policy of the page's: they are the program's say about itself
        r.write(
          '\x1b]0;one\x07\x1b]2;two\x07\x1b]1;icon\x07'
          '\x1b]7;file://host/home/a%20b\x07\x1b]7;http://x/y\x07',
        );
        expect(r.requests, [
          {'type': 'title', 'title': 'one'},
          {'type': 'title', 'title': 'two'},
          {'type': 'cwd', 'uri': 'file://host/home/a%20b'},
        ]);
      },
    );

    test('cellAt tells a cell: text, width, colors, attributes, link', () {
      final r = Rig();
      r.write(
        '\x1b[1;31;44mA\x1b[0m\x1b[38;2;1;2;3m界\x1b[0m'
        '\x1b[4m\x1b[58;5;9mu\x1b[0m\x1b]8;;http://x\x07l\x1b]8;;\x07e\u0301',
      );
      Map<String, Object?> cell(int x, int y) =>
          Rig._dartMap(r.call('cellAt', [x.toJS, y.toJS])! as JSObject);
      final a = cell(0, 0);
      expect(a['text'], 'A');
      expect(a['width'], 1);
      expect(a['fg'], 0x2000000 | 1);
      expect(a['bg'], 0x2000000 | 4);
      expect(a['attrs'], 1);
      expect(a['link'], isNull);
      final wide = cell(1, 0);
      expect(wide['text'], '界');
      expect(wide['width'], 2);
      expect(wide['fg'], 0x1000000 | 0x010203);
      expect(cell(2, 0)['width'], 0, reason: 'the second half of a wide glyph');
      expect(cell(2, 0)['text'], '');
      final u = cell(3, 0);
      expect(u['attrs'], 8);
      expect(u['ul'], 0x2000000 | 9);
      expect(cell(4, 0)['link'], 'http://x');
      expect(cell(5, 0)['text'], 'e\u0301', reason: 'a cluster is one cell');
      expect(cell(19, 4)['text'], ' ');
      expect(r.call('cellAt', [20.toJS, 0.toJS]), isNull);
      expect(r.call('cellAt', [0.toJS, (-1).toJS]), isNull);
    });

    test('screenCells has every cell and the cursor, null where hidden', () {
      final r = Rig(columns: 4, rows: 2);
      r.write('ab\x1b[31mc');
      final all =
          (r.call('screenCells')! as JSObject).dartify()!
              as Map<Object?, Object?>;
      expect(all['columns'], 4);
      expect(all['lines'], 2);
      expect(all['cursor'], [3, 0]);
      final rows = (all['cells']! as List<Object?>).cast<List<Object?>>();
      expect(rows, hasLength(2));
      expect(rows[0], hasLength(4));
      expect(
        [for (final c in rows[0]) (c! as Map)['text']],
        [
          'a',
          'b',
          'c',
          ' ',
        ],
      );
      expect((rows[0][2]! as Map)['fg'], 0x2000000 | 1);
      r.write('\x1b[?25l');
      final hidden =
          (r.call('screenCells')! as JSObject).dartify()!
              as Map<Object?, Object?>;
      expect(hidden['cursor'], isNull);
    });

    test('frameDiff tells the cells a frame changed, as column and row', () {
      final r = Rig();
      r.write('ab');
      expect(r.diffs, isEmpty, reason: 'off until asked');
      r.call('frameDiff', [true.toJS]);
      r.write('c');
      expect(r.diffs, [
        [2, 0],
      ]);
      r.diffs.clear();
      // the same glyph in the same style is no change; one changed, and
      // one on the next row, are
      r.write('\x1b[1;1Hab\x1b[1;2HX\x1b[2;1HY');
      expect(r.diffs, [
        [1, 0, 0, 1],
      ]);
      r.diffs.clear();
      r.write('\x1b[2;1H\x1b[1mY');
      expect(r.diffs, [
        [0, 1],
      ], reason: 'a change of style alone is a change');
      r.diffs.clear();
      r.runFrames();
      r.write('');
      expect(r.diffs, isEmpty, reason: 'a frame that changed nothing');
      r.call('frameDiff', [false.toJS]);
      r.write('zzz');
      expect(r.diffs, isEmpty, reason: 'off again');
    });

    test('frameDiff says nothing of a frame that redraws everything', () {
      final r = Rig();
      r.call('frameDiff', [true.toJS]);
      r.write('abc');
      r.diffs.clear();
      r.call('resize', [10.toJS, 3.toJS]);
      r.runFrames();
      expect(r.diffs, isEmpty);
    });

    test("an OSC 9 notification has no title and is not the page's", () {
      final r = Rig();
      r.configure(asked);
      r.write('\x1b]9;hello\x07');
      expect(r.requests, isEmpty);
    });

    test('a link activated is a request for the page', () {
      final r = Rig();
      r.facade.openLink('https://example.com/');
      expect(r.requests, [
        {'type': 'openLink', 'uri': 'https://example.com/'},
      ]);
    });

    test("takes the app's keyboard flags and pointer shape away", () {
      final r = Rig();
      r.configure(asked);
      r.write('\x1b[>1u\x1b]22;pointer\x07');
      expect(r.facade.widget.emulator.keyboardFlags, 1);
      expect(r.facade.widget.canvas.style.cursor, 'pointer');
      r.configure(asked);
      r.runFrames();
      expect(r.facade.widget.emulator.keyboardFlags, 0);
      expect(r.facade.widget.canvas.style.cursor, '');
    });

    test("the pointer shape is the page's where the program may not", () {
      final r = Rig();
      r.configure({...asked, 'pointerShapes': false});
      r.write('\x1b]22;pointer\x07');
      expect(r.facade.widget.canvas.style.cursor, '');
      r.call('pointerShape', ['crosshair'.toJS]);
      expect(r.facade.widget.canvas.style.cursor, 'crosshair');
      r.call('pointerShape', [null]);
      expect(r.facade.widget.canvas.style.cursor, '');
    });
  });

  group('the policy', () {
    test('modes, DA1, colors, version and cell size follow the denied '
        'queries', () {
      final p = answersPolicyOf(
        deny: {
          'synchronizedOutput',
          'graphemes',
          'inBandResize',
          'margins',
          'colorSchemeReports',
          'colors',
          'deviceAttributes',
        },
      );
      expect(p.unrecognisedModes, {2026, 2027, 69, 2031});
      expect(p.inBandResize, isFalse);
      expect(p.deviceAttributes, isFalse);
      expect(p.colorQueries.name, 'deny');
      expect(p.version, isNull);
      expect(p.cellSize, isFalse);
      final open = answersPolicyOf(version: 'v', cellSize: true);
      expect(open.unrecognisedModes, isEmpty);
      expect(open.inBandResize, isTrue);
      expect(open.deviceAttributes, isTrue);
      expect(open.colorQueries.name, 'answer');
      expect(open.version, 'v');
      expect(open.cellSize, isTrue);
    });

    test('a pointer shape is a CSS cursor name', () {
      expect(pointerShapeOf(''), isNull);
      expect(pointerShapeOf('text'), 'text');
      expect(pointerShapeOf('ew-resize'), 'ew-resize');
      expect(pointerShapeOf('url(x)'), 'none');
    });
  });

  group('links', () {
    /// Clicks cell [column], [row]: the press and the release there.
    void click(Rig r, int column, int row) {
      r.mouse('mousedown', column, row);
      r.mouse('mouseup', column, row);
      r.runFrames();
    }

    test('a click on an OSC 8 link raises an openLink request', () {
      final r = Rig();
      r.write('\x1b]8;;https://dart.dev\x07docs\x1b]8;;\x07 end');
      click(r, 1, 0);
      expect(r.requests, [
        {'type': 'openLink', 'uri': 'https://dart.dev'},
      ]);
      click(r, 10, 0);
      expect(r.requests, hasLength(1), reason: 'no link there');
    });

    test('a click on a URL in the text raises an openLink request', () {
      final r = Rig(columns: 40);
      r.write('see https://dart.dev/x now');
      click(r, 8, 0);
      expect(r.requests, [
        {'type': 'openLink', 'uri': 'https://dart.dev/x'},
      ]);
    });

    test('a file named by an absolute path goes out as a file: URI', () {
      final r = Rig(columns: 40);
      r.write('/work/lib/a.dart:3:5 bad');
      click(r, 2, 0);
      expect(r.requests, [
        {'type': 'openLink', 'uri': 'file:///work/lib/a.dart#L3C5'},
      ]);
    });

    test('a relative or package: file goes out as openFile', () {
      final r = Rig(columns: 40, rows: 3);
      r.write('lib/a.dart:3:5\r\npackage:app/b.dart:7');
      click(r, 2, 0);
      click(r, 2, 1);
      expect(r.requests, [
        {'type': 'openFile', 'path': 'lib/a.dart', 'line': 3, 'column': 5},
        {
          'type': 'openFile',
          'path': 'package:app/b.dart',
          'line': 7,
          'column': 1,
        },
      ]);
    });
  });

  group('the screen reader mirror', () {
    test('rows are there where enabled, with the text written', () async {
      final r = Rig(screenReader: true);
      r.write('hello');
      final log = r.host.querySelector('[role=log]');
      expect(log, isNotNull);
      expect(log!.getAttribute('aria-label'), 'Terminal output');
      expect(r.host.querySelector('[aria-live=polite]'), isNotNull);
      await r.clock.elapse(const Duration(milliseconds: 200));
      expect(log.textContent, contains('hello'));
    });

    test('nothing is added to the page where not enabled', () {
      final r = Rig();
      r.write('hello');
      expect(r.host.querySelector('[role=log]'), isNull);
      expect(r.host.querySelector('[aria-live=polite]'), isNull);
    });

    test('the input is a one-line textarea with a label', () {
      final r = Rig();
      expect(r.area.getAttribute('aria-label'), 'Terminal input');
      expect(r.area.getAttribute('aria-multiline'), 'false');
    });

    test('the mirror goes with the terminal', () {
      final r = Rig(screenReader: true);
      r.call('dispose');
      expect(r.host.querySelector('[role=log]'), isNull);
    });
  });
}
