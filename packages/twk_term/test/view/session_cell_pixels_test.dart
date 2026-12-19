import 'dart:async';

import 'package:test/test.dart';
import 'package:twk/twk.dart' show SizedBox;
import 'package:twk_term/twk_term.dart';
import 'package:twk_test/twk_test.dart';

void main() {
  group('the size of a cell in pixels', () {
    late StreamController<List<int>> output;
    late List<(int, int, int, int)> resizes;
    late List<int> sent;
    late TerminalSession session;

    setUp(() {
      output = StreamController<List<int>>();
      resizes = [];
      sent = [];
      session = TerminalSession(
        output: output.stream,
        input: (b) => sent.addAll(b),
        onResize: (w, h, cw, ch) => resizes.add((w, h, cw, ch)),
        width: 20,
        height: 5,
      );
      addTearDown(() async {
        session.dispose();
        await output.close();
      });
    });

    String answer(String query) {
      sent.clear();
      session.emulator.feedText(query);
      return String.fromCharCodes(sent).replaceAll('\x1b', r'\e');
    }

    test('are unknown until the host says: CSI 14 t and 16 t stay '
        'unanswered', () {
      session.resize(20, 5);
      expect(answer('\x1b[14t\x1b[16t'), isEmpty);
    });

    test('given with a resize, they answer CSI 14 t and 16 t', () {
      session.resize(30, 6, cellPixels: (9, 18));
      expect(resizes, [(30, 6, 9, 18)]);
      expect(answer('\x1b[14t'), r'\e[4;108;270t');
      expect(answer('\x1b[16t'), r'\e[6;18;9t');
    });

    test('a change of the cell alone is told to the program as a resize', () {
      session.resize(20, 5, cellPixels: (9, 18));
      expect(
        resizes,
        [(20, 5, 9, 18)],
        reason: 'the first size in pixels, carried',
      );
      session.resize(20, 5, cellPixels: (9, 18));
      expect(resizes, hasLength(1), reason: 'nothing changed');
      session.resize(20, 5, cellPixels: (10, 20));
      expect(resizes, hasLength(2), reason: 'a font change');
      expect(resizes.last, (20, 5, 10, 20));
      session.resize(20, 5);
      expect(resizes, hasLength(2), reason: 'not known now: it stays');
      expect(answer('\x1b[16t'), r'\e[6;20;10t');
    });

    test('a size no program could be told is taken as none', () {
      session.resize(20, 5, cellPixels: (9, 18));
      for (final pixels in [(70000, 18), (9, 65536), (-1, 18)]) {
        session.resize(20, 5, cellPixels: pixels);
      }
      expect(resizes, [(20, 5, 9, 18)], reason: 'none of them told');
      expect(answer('\x1b[16t'), r'\e[6;18;9t');
    });
  });

  testTwk("a TerminalView gives its session the app's cell size", (t) async {
    final output = StreamController<List<int>>();
    final session = TerminalSession(output: output.stream, input: (_) {});
    addTearDown(() async {
      session.dispose();
      await output.close();
    });
    await t.pumpWidget(
      TerminalView(session: session),
      size: (30, 5),
      cellPixels: (9, 18),
      pixelMouse: true, // what makes the test terminal report them
    );
    expect(session.emulator.cellPixelWidth, 9);
    expect(session.emulator.cellPixelHeight, 18);
  });

  testTwk('in an app that does not know them it tells the session none', (
    t,
  ) async {
    final output = StreamController<List<int>>();
    final session = TerminalSession(output: output.stream, input: (_) {});
    addTearDown(() async {
      session.dispose();
      await output.close();
    });
    await t.pumpWidget(TerminalView(session: session), size: (30, 5));
    expect(session.emulator.cellPixelWidth, 0);
    expect(session.emulator.cellPixelHeight, 0);
  });

  testTwk('a cell size that arrives after layout reaches the session', (
    t,
  ) async {
    final output = StreamController<List<int>>();
    final session = TerminalSession(output: output.stream, input: (_) {});
    addTearDown(() async {
      session.dispose();
      await output.close();
    });
    await t.pumpWidget(
      TerminalView(session: session),
      size: (30, 5),
      cellPixels: (9, 18),
      pixelMouse: true,
    );
    expect(session.emulator.cellPixelWidth, 9);
    // the host's reply to a re-ask, a font zoom: no window resize
    t.terminal.input('\x1b[48;5;30;100;300t'.codeUnits);
    await t.pump();
    expect(session.emulator.cellPixelWidth, 10);
    expect(session.emulator.cellPixelHeight, 20);
  });

  testTwk('a view that left stops following the terminal', (t) async {
    final output = StreamController<List<int>>();
    final session = TerminalSession(output: output.stream, input: (_) {});
    addTearDown(() async {
      session.dispose();
      await output.close();
    });
    await t.pumpWidget(
      TerminalView(session: session),
      size: (30, 5),
      cellPixels: (9, 18),
      pixelMouse: true,
    );
    await t.pumpWidget(const SizedBox(width: 1, height: 1));
    t.terminal.input('\x1b[48;5;30;100;300t'.codeUnits);
    await t.pump();
    expect(session.emulator.cellPixelWidth, 9);
  });
}
