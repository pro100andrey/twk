import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_web/src/link.dart';

import 'fake_twk.dart';

Future<Terminal> _open(FakeTwk twk) => Terminal.overLink(
  TwkLink(twk),
  const TerminalOptions(probeTimeout: Duration(minutes: 1)),
);

void main() {
  test('the probe finds what the widget answers', () async {
    final twk = FakeTwk(columns: 107, rows: 27);
    final terminal = await _open(twk);
    addTearDown(terminal.close);
    final info = terminal.info;
    expect(info.answeredQueries, isTrue);
    expect(info.caps.synchronizedOutput, isTrue);
    expect(info.kittyKeyboard, isTrue);
    expect(info.colorMode, ColorMode.trueColor);
    expect((terminal.width, terminal.height), (107, 27));
  });

  test('tells what the terminal is', () {
    final twk = FakeTwk(columns: 90, rows: 30);
    final link = TwkLink(twk);
    expect(link.environment, TwkLink.twkEnvironment);
    expect(link.environment['TERM_PROGRAM'], 'twk-web');
    expect((link.columns, link.lines), (90, 30));
    expect(link.windows, isFalse);
    expect(link.eraseChar, 0x7F);
    expect(link.lineFeed, LineFeed.keepsColumn);
    final plain = TwkLink(twk, environment: const {'TERM': 'xterm'});
    expect(plain.environment, {'TERM': 'xterm'});
  });

  test('writes what the app writes to the emulator', () async {
    final twk = FakeTwk();
    final link = TwkLink(twk);
    addTearDown(link.close);
    link
      ..add(utf8.encode('hello'))
      ..add(const []);
    await link.flush();
    expect(twk.emulator.lineText(0), startsWith('hello'));
  });

  test('gives the typing, binary input as its bytes and resizes', () async {
    final twk = FakeTwk();
    final link = TwkLink(twk);
    addTearDown(link.close);
    final got = <List<int>>[];
    var resizes = 0;
    link.input.listen(got.add);
    link.resizes.listen((_) => resizes++);
    twk
      ..send('é')
      ..send('\u00ff\u0041', binary: true)
      ..resizeTo(100, 40);
    await pumpEventQueue();
    expect(got, [
      [0xC3, 0xA9],
      [0xFF, 0x41],
    ]);
    expect(resizes, 1);
    expect((link.columns, link.lines), (100, 40));
  });

  test('close removes the listeners and completes a pending flush', () async {
    final twk = FakeTwk();
    final link = TwkLink(twk);
    final sub = link.input.listen((_) {});
    final resizes = link.resizes.listen((_) {});
    expect(twk.listeners, 2);
    await link.close();
    expect(twk.listeners, 0);
    await sub.cancel();
    await resizes.cancel();
    link.add(utf8.encode('after'));
    await link.flush();
    expect(twk.emulator.lineText(0).trim(), isEmpty);
  });
}
