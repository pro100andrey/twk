// A LogController over a file that is being written: lines appended are
// counted, the line that had no line feed read again when it is whole, a
// file cut or replaced (rotated) read from its start, a view at the bottom
// staying there. The file's writes come by the system's watch or the poll,
// which the fake clock moves.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

import 'log_file/sources.dart';

const poll = Duration(milliseconds: 200);

/// The texts of [c]'s lines.
List<String> texts(LogController c) => [
  for (var i = 0; i < c.length; i++) c[i].text,
];

void main() {
  late Directory dir;
  late String path;
  late FakeClock clock;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('twk_log_file_follow');
    path = '${dir.path}${Platform.pathSeparator}app.log';
    clock = FakeClock();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// A controller over [path], its poll on the fake clock.
  LogController open() => disposing(
    clock.run(() => LogController.file(path, poll: poll)),
  );

  /// Waits for [c] to hold [lines], the poll moved on between looks.
  Future<void> holds(LogController c, List<String> lines) => waitUntil(
    () => '${texts(c)}' == '$lines',
    'the lines $lines, not ${texts(c)}',
    between: () => clock.elapse(poll),
  );

  void append(String text) =>
      File(path).writeAsStringSync(text, mode: FileMode.append);

  group('a file on disk', () {
    test('lines appended are counted, the line with no line feed is read '
        'again when it is whole, and the scan is not shown again', () async {
      File(path).writeAsStringSync('one\ntwo\nthr');
      final c = open();
      await holds(c, ['one', 'two', 'thr']);
      append('ee\nfour\n');
      await holds(c, ['one', 'two', 'three', 'four']);
      append('fi');
      await holds(c, ['one', 'two', 'three', 'four', 'fi']);
      expect(c.scanProgress, 1);
      append('ve\n');
      await holds(c, ['one', 'two', 'three', 'four', 'five']);
      expect(c.scanProgress, 1);
      expect(c[4].number, 4);
    });

    test('a file cut is read again from its start, the listeners told with '
        'the lines shown reshaped', () async {
      File(path).writeAsStringSync('old 1\nold 2\nold 3\n');
      final c = open();
      await holds(c, ['old 1', 'old 2', 'old 3']);
      var told = 0;
      c.addListener(() => told++);
      File(path).writeAsStringSync('new\n');
      await holds(c, ['new']);
      expect(told, greaterThan(0));
      expect(c[0].number, 0);
      append('more\n');
      await holds(c, ['new', 'more']);
    });

    test('a file replaced by another at the path (rotation) is read from '
        'its start, even a longer one', () async {
      File(path).writeAsStringSync('a\nb\n');
      final c = open();
      await holds(c, ['a', 'b']);
      final next = '${dir.path}${Platform.pathSeparator}next.log';
      File(next).writeAsStringSync('x\ny\nz\nw\nv\n');
      File(next).renameSync(path);
      await holds(c, ['x', 'y', 'z', 'w', 'v']);
      // the new file is the one followed
      append('u\n');
      await holds(c, ['x', 'y', 'z', 'w', 'v', 'u']);
    });

    test('a file removed empties the view, and one made again is read from '
        'its start', () async {
      File(path).writeAsStringSync('a\nb\n');
      final c = open();
      await holds(c, ['a', 'b']);
      File(path).deleteSync();
      await holds(c, []);
      File(path).writeAsStringSync('c\n');
      await holds(c, ['c']);
      append('d\n');
      await holds(c, ['c', 'd']);
    });

    test('the poll and the watch end with the controller', () async {
      File(path).writeAsStringSync('a\n');
      final c = LogController.file(path, poll: poll)..dispose();
      append('b\n');
      await clock.elapse(poll * 3);
      expect(c.length, lessThanOrEqualTo(1));
    });
  });

  group('a source that tells', () {
    test('growth is counted without a rescan, the lines kept as they were', () {
      final source = BytesSource.text('one\ntwo\n');
      final c = disposing(LogController.fromSource(source));
      expect(texts(c), ['one', 'two']);
      source.append('three\n');
      expect(texts(c), ['one', 'two', 'three']);
      source.append('fo');
      expect(texts(c), ['one', 'two', 'three', 'fo']);
      source.append('ur\n');
      expect(texts(c), ['one', 'two', 'three', 'four']);
    });

    test(
      'a reset drops what was read, a fetch begun before it ignored',
      () async {
        final source = SlowSource.text('old 1\nold 2\n');
        final c = disposing(LogController.fromSource(source));
        // the scan's fetch waits
        expect(c.length, 0);
        source.replace('new\n');
        expect(source.waiting, hasLength(2));
        // the old fetch completes first, and counts nothing
        source.release();
        await pumpEventQueue();
        expect(c.length, 0);
        source.release();
        await waitUntil(() => c.length == 1, 'the new file');
        // the line is read by a fetch of its own
        expect(texts(c), ['']);
        source.release();
        await waitUntil(() => texts(c).first == 'new', 'the new line');
      },
    );
  });

  group('the view', () {
    testTwk('at the bottom it stays there as lines come, and after a cut '
        'follows the new end', (t) async {
      final source = BytesSource.text(
        '${[for (var i = 0; i < 30; i++) 'line $i'].join('\n')}\n',
      );
      final c = disposing(LogController.fromSource(source));
      await t.pumpWidget(
        Theme.terminal(
          child: LogView(
            controller: c,
            showTime: false,
            showLevel: false,
            autofocus: true,
            scrollbar: ScrollbarVisibility.never,
          ),
        ),
        size: (30, 5),
      );
      c.follow();
      await t.pump();
      expect(t.lines.last, startsWith('line 29'));
      source.append('line 30\nline 31\n');
      await t.pump();
      expect(t.lines.last, startsWith('line 31'));
      expect(c.following, isTrue);
      source.replace('${[for (var i = 0; i < 8; i++) 'new $i'].join('\n')}\n');
      await t.pump();
      expect(t.lines.last, startsWith('new 7'));
      expect(c.following, isTrue);
      source.append('new 8\n');
      await t.pump();
      expect(t.lines.last, startsWith('new 8'));
    });

    testTwk('a line with no line feed that is completed is drawn whole', (
      t,
    ) async {
      final source = BytesSource.text('one\ntwo\nthr');
      final c = disposing(LogController.fromSource(source));
      await t.pumpWidget(
        Theme.terminal(
          child: LogView(
            controller: c,
            showTime: false,
            showLevel: false,
            autofocus: true,
            scrollbar: ScrollbarVisibility.never,
          ),
        ),
        size: (30, 6),
      );
      await t.pump();
      expect(t.lines.take(3), ['one', 'two', 'thr']);
      source.append('ee\nfour\n');
      await t.pump();
      await t.pump();
      expect(t.lines.take(4), ['one', 'two', 'three', 'four']);
    });

    testTwk('away from the bottom it stays on its line as lines come', (
      t,
    ) async {
      final source = BytesSource.text(
        '${[for (var i = 0; i < 30; i++) 'line $i'].join('\n')}\n',
      );
      final c = disposing(LogController.fromSource(source));
      await t.pumpWidget(
        Theme.terminal(
          child: LogView(
            controller: c,
            showTime: false,
            showLevel: false,
            autofocus: true,
            scrollbar: ScrollbarVisibility.never,
          ),
        ),
        size: (30, 5),
      );
      expect(c.following, isFalse);
      source.append('line 30\n');
      await t.pump();
      expect(t.lines.first, startsWith('line 0'));
      expect(c.following, isFalse);
    });
  });
}
