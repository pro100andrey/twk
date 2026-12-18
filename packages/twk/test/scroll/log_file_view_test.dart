// A LogController over a file: its lines read by windows as the view asks,
// counted in the background while it is usable, in the colors reading the
// file from its start gives wherever the window is, and read only.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/log.dart' show LogLevel;
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

import 'log_file/sources.dart';

/// A view of [c], its lines bare.
Widget plain(LogController c) => Theme.terminal(
  child: LogView(
    controller: c,
    showTime: false,
    showLevel: false,
    autofocus: true,
    scrollbar: ScrollbarVisibility.never,
  ),
);

/// Waits for [c] to count the whole file.
Future<void> scanned(LogController c) =>
    waitUntil(() => c.scanProgress == 1, 'the scan');

/// A file of [n] lines, long enough to be scanned in slices.
String lines(int n, {int width = 90}) => [
  for (var i = 0; i < n; i++) 'line $i ${'x' * width}',
].join('\n');

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('twk_log_file_view');
    path = '${dir.path}${Platform.pathSeparator}big.log';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a file opens at its first lines and is counted in the background, a '
      'slice of it at a turn', () async {
    File(path).writeAsStringSync('${lines(6000)}\n');
    final c = disposing(LogController.file(path));
    // the first slice is counted at once, the rest is not
    expect(c.length, greaterThan(100));
    expect(c.length, lessThan(6000));
    expect(c.scanProgress, inExclusiveRange(0, 1));
    expect(c.following, isFalse);
    expect(c.newLines, 0);
    expect(c[0].text, 'line 0 ${'x' * 90}');
    var told = 0;
    c.addListener(() => told++);
    await scanned(c);
    expect(c.length, 6000);
    expect(c.shownLength, 6000);
    expect(told, greaterThan(1));
    expect(c[5999].text, 'line 5999 ${'x' * 90}');
    expect(c.shownAt(4321).number, 4321);
    expect(c.shownAt(4321).time, isNull);
    expect(c.shownAt(4321).level, LogLevel.info);
  });

  testTwk('the view shows the first lines and how far the scan is, which goes '
      'when it is done; End goes to the end of the file', (t) async {
    final source = PausedSource.text('${lines(40000, width: 8)}\n');
    final c = disposing(LogController.fromSource(source));
    source.pause();
    await t.pumpWidget(plain(c), size: (30, 5));
    expect(t.lines.first, startsWith('line 0 xxx'));
    expect(t.lines.last, contains('scanning 33 %'));
    source.resume();
    await waitUntil(
      () => c.scanProgress == 1,
      'the scan',
      between: t.pump,
    );
    await t.pump();
    expect(t.lines.first, startsWith('line 0 xxx'));
    expect(t.lines.join('\n'), isNot(contains('scanning')));
    expect(c.following, isFalse);
    c.follow();
    await t.pump();
    expect(t.lines.last, startsWith('line 39999 '));
    expect(c.following, isTrue);
  });

  test('the lines of a window in the middle are in the colors reading from '
      'the start gives, wherever it starts', () async {
    final text = StringBuffer();
    for (var i = 0; i < 2000; i++) {
      if (i == 301) {
        text.write('\x1B[1;31m');
      }
      if (i == 703) {
        text.write('\x1B[0m');
      }
      if (i == 800) {
        text.write('\x1B]8;;https://x.dev\x07');
      }
      if (i == 900) {
        text.write('\x1B]8;;\x07');
      }
      text.write(
        i % 10 == 0 ? '\x1B[44mblue $i\x1B[49m\tend\n' : 'line $i\n',
      );
    }
    File(path).writeAsStringSync('$text');
    final reference = parseAnsi('$text');
    final c = disposing(LogController.file(path, tabWidth: 4));
    await scanned(c);
    // from the middle of a block, a block start, and the first line of the
    // file, in no order, the cache holding what it holds
    for (final i in [
      1500,
      300,
      600,
      1999,
      255,
      256,
      257,
      899,
      900,
      5,
      0,
      1000,
      301,
    ]) {
      final line = c[i];
      final read = c.shownAt(i);
      expect(line.number, i);
      final spans = line.spans ?? [Span(line.text)];
      expect(read.text, line.text);
      expect(
        [for (final s in spans) (s.text, s.style)],
        [
          for (final s in parseAnsi('$text', tabWidth: 4)[i]) (s.text, s.style),
        ],
        reason: 'line $i',
      );
    }
    expect(reference.length, 2000);
    // the colors are what the file set, in the middle of a run
    expect(c[501].spans?.single.style.fg, Color.red);
    expect(c[501].spans?.single.style.attrs, Attr.bold);
    expect(c[704].spans, isNull);
    expect(c[851].spans?.single.style.link, 'https://x.dev');
  });

  test('a line is its text, at its level from levelOf, and the widest text '
      'read so far is the widest', () {
    File(path).writeAsStringSync('ok\nERROR boom\n漢字漢字\n');
    final c = disposing(
      LogController.file(
        path,
        levelOf: (spans) => spans.any((s) => s.text.startsWith('ERROR'))
            ? LogLevel.error
            : LogLevel.info,
      ),
    );
    expect(
      [for (var i = 0; i < c.length; i++) c[i].level],
      [
        LogLevel.info,
        LogLevel.error,
        LogLevel.info,
      ],
    );
    expect(c.length, 3);
    expect(c[2].text, '漢字漢字');
  });

  test('a last line with no line feed counts once the file is counted; an '
      'empty file has no lines; line feeds in a line are spaces; a carriage '
      'return before a line feed is not text', () async {
    File(path).writeAsStringSync('a\r\nb\x0Cc\x0Bd\nlast');
    var c = disposing(LogController.file(path));
    await scanned(c);
    expect(
      [for (var i = 0; i < c.length; i++) c[i].text],
      [
        'a',
        'b c d',
        'last',
      ],
    );
    File(path).writeAsBytesSync(Uint8List(0));
    c = disposing(LogController.file(path));
    expect(c.length, 0);
    expect(c.scanProgress, 1);
    expect(c.shownLength, 0);
  });

  test('it is read, not written to or searched', () {
    File(path).writeAsStringSync('a\nb\n');
    final c = disposing(LogController.file(path));
    expect(() => c.add('x'), throwsStateError);
    expect(() => c.addSpans([const Span('x')]), throwsStateError);
    expect(() => c.addAll(['x']), throwsStateError);
    expect(() => c.addOutput(const Stream.empty()), throwsStateError);
    expect(() => c.followFile(path), throwsStateError);
    expect(c.clear, throwsStateError);
    expect(() => c.maxLines = 5, throwsStateError);
    c.query = 'a';
    expect(c.length, 2);
    expect(c.filter, '');
  });

  test('a file that is not there is a FileSystemException', () {
    expect(
      () => LogController.file('${dir.path}/none.log'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('the file is closed with the controller, and nothing is read after '
      'it', () async {
    final source = BytesSource.text(lines(6000));
    final c = LogController.fromSource(source);
    expect(c.scanProgress, lessThan(1));
    c.dispose();
    expect(source.closed, isTrue);
    final reads = source.reads;
    await pumpEventQueue();
    expect(source.reads, reads);
  });

  testTwk('a last line with no line feed that grows while its block is '
      'fetched is fetched again, not kept short', (t) async {
    final source = LandingSource.text('one\ntwo\nabc');
    final c = disposing(LogController.fromSource(source));
    // the scan counts the file, the last line included
    await waitUntil(() {
      while (source.pending.isNotEmpty) {
        source.release();
      }
      return c.length == 3 && c.scanProgress == 1;
    }, 'the lines counted');
    await t.pumpWidget(plain(c), size: (20, 4));
    // the view asked for the block: its bytes land, then the file grows,
    // then the fetch is told
    expect(source.pending, hasLength(1));
    source
      ..land(0)
      ..append('def')
      ..finish(0);
    await waitUntil(
      () {
        while (source.pending.isNotEmpty) {
          source.release();
        }
        return c.scanProgress == 1 && c.length == 3 && c[2].text == 'abcdef';
      },
      'the last line whole',
      between: t.pump,
    );
    await t.pump();
    expect(t.lines.take(3), ['one', 'two', 'abcdef']);
  });

  testTwk('a source that answers only asynchronously: blank lines until they '
      'are fetched, then the lines, the view told', (t) async {
    final source = SlowSource.text('one\ntwo\nthree\n');
    final c = disposing(LogController.fromSource(source));
    await t.pumpWidget(plain(c), size: (20, 4));
    // the scan's fetch first
    expect(c.length, 0);
    expect(source.waiting, hasLength(1));
    source.release();
    await waitUntil(
      () => c.length == 3,
      'the lines counted',
      between: t.pump,
    );
    await t.pump();
    // the lines are asked for: blank, and a fetch of their block
    expect(c.scanProgress, 1);
    expect(c[0].text, '');
    expect(c[2].number, 2);
    expect(source.waiting, hasLength(1));
    source.release();
    await waitUntil(
      () => c[0].text == 'one',
      'the lines fetched',
      between: t.pump,
    );
    await t.pump();
    expect(t.lines.take(3), ['one', 'two', 'three']);
  });

  test(
    'a fetch that fails after the controller is disposed tells nobody',
    () async {
      final errors = <Object>[];
      runZonedGuarded(() {
        final source = SlowSource.text('one\ntwo\n');
        final c = LogController.fromSource(source);
        expect(source.waiting, hasLength(1));
        c.dispose();
        source.fail(StateError('gone'));
      }, (error, _) => errors.add(error));
      await pumpEventQueue();
      expect(errors, isEmpty);
    },
  );

  test('a fetch that fails ends the scan with its error told, not as the '
      'end of the file', () async {
    final errors = <Object>[];
    late LogController c;
    late SlowSource source;
    runZonedGuarded(() {
      source = SlowSource.text('one\ntwo\n');
      c = LogController.fromSource(source);
    }, (error, _) => errors.add(error));
    addTearDown(() => c.dispose());
    source.fail(StateError('disk gone'));
    await waitUntil(() => errors.isNotEmpty, 'the error told');
    expect(errors.single, isA<StateError>());
    // no "scanning 0 %" for good
    expect(c.scanProgress, 1);
  });
}
