// The pager of example/pager.dart over a file in a temporary directory: the
// file read by windows and counted, the filter and the search typed in the
// field under it, the level chosen with a key, the file followed as it is
// written to, the poll on the tester's fake clock.
@TestOn('vm')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_test/twk_test.dart';

import '../../example/pager.dart';

const size = (80, 12);
const poll = Duration(milliseconds: 200);

late Directory dir;
late String path;

/// 2000 lines, every 100th a warning and every 500th an error.
String lines() => [
  for (var i = 0; i < 2000; i++)
    'line $i ${switch (i) {
      _ when i % 500 == 0 => 'ERROR disk failed',
      _ when i % 100 == 0 => 'WARN slow',
      _ => 'ok',
    }}',
].map((l) => '$l\n').join();

Future<void> start(TwkTester t) async {
  await t.pumpWidget(
    Pager(path: path, poll: poll),
    size: size,
  );
  await t.pump(const Duration(milliseconds: 50));
}

/// The screen, its rows joined.
String screen(TwkTester t) => t.lines.join('\n');

void main() {
  setUp(() {
    dir = Directory.systemTemp.createTempSync('twk_pager');
    path = '${dir.path}${Platform.pathSeparator}app.log';
    File(path).writeAsStringSync(lines());
  });
  tearDown(() => dir.deleteSync(recursive: true));

  testTwk('opens at the first line with the file counted', (t) async {
    await start(t);
    expect(screen(t), contains('line 0 ERROR disk failed'));
    expect(screen(t), contains('2000 of 2000 lines'));
  });

  testTwk('End goes to the last line', (t) async {
    await start(t);
    await t.press('end');
    await t.pump();
    expect(screen(t), contains('line 1999 ok'));
  });

  testTwk('a filter typed keeps the lines with it in', (t) async {
    await start(t);
    await t.press('f');
    await t.pump();
    await t.type('WARN');
    await t.press('enter');
    await t.pump(const Duration(milliseconds: 50));
    expect(screen(t), contains('line 100 WARN slow'));
    expect(screen(t), isNot(contains('line 1 ok')));
    expect(screen(t), contains('16 of 2000 lines'));
  });

  testTwk('the level key shows warnings and errors, then errors', (t) async {
    await start(t);
    await t.press('l');
    await t.pump(const Duration(milliseconds: 50));
    expect(screen(t), contains('warning+'));
    expect(screen(t), contains('20 of 2000 lines'));
    await t.press('l');
    await t.pump(const Duration(milliseconds: 50));
    expect(screen(t), contains('4 of 2000 lines'));
  });

  testTwk('a search finds a line far from the window', (t) async {
    await start(t);
    await t.press('/');
    await t.pump();
    await t.type('line 1500 ');
    await t.pump(const Duration(milliseconds: 50));
    expect(screen(t), contains('line 1500 ERROR disk failed'));
  });

  testTwk('lines written to the file are counted', (t) async {
    await start(t);
    File(path).writeAsStringSync('line 2000 ok\n', mode: FileMode.append);
    await waitUntil(
      () => screen(t).contains('2001 of 2001'),
      'the new line counted',
      between: () => t.pump(poll),
    );
  });
}
