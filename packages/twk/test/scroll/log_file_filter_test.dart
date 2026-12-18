// A LogController over a file, filtered, searched and levelled: a scan in the
// background that keeps the numbers of the lines shown, usable while it
// runs, and a search from the window to the first hit. What a plain filter
// matches is the text the lines have without their escape sequences, as the
// lines of a log in memory are matched.
@TestOn('vm')
library;

import 'dart:math';

import 'package:test/test.dart';
import 'package:twk/log.dart' show LogLevel;
import 'package:twk/src/scroll/log_file/byte_query.dart';
import 'package:twk/src/scroll/log_file/file_line_store.dart';
import 'package:twk/src/scroll/log_file/line_list.dart';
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

/// The numbers of the lines [c] shows.
List<int> shown(LogController c) => [
  for (var i = 0; i < c.shownLength; i++) c.shownAt(i).number,
];

/// Waits for [c]'s scans to end.
Future<void> scanned(LogController c) =>
    waitUntil(() => c.scanProgress == 1, 'the scans');

/// The numbers of the lines a log in memory shows of the lines of [text] at
/// [filter]: what a file's are held to.
Future<List<int>> inMemory(String text, String filter) async {
  final c = LogController(maxLines: 1 << 20);
  addTearDown(c.dispose);
  c.addOutput(Stream.value(text));
  await pumpEventQueue();
  c.filter = filter;
  return shown(c);
}

bool _marked(int i, int every) => i >= 0 && i % every == 0;

/// [n] lines, every [every]th one containing `needle` at its end.
String needles(int n, {int every = 1000, int from = 100}) => [
  for (var i = 0; i < n; i++)
    'line $i ${'x' * 60}${_marked(i - from, every) ? ' needle' : ''}',
].join('\n');

void main() {
  group('a filter', () {
    test('is a scan in the background, the lines shown usable while it '
        'runs, then the lines that contain it', () async {
      final c = disposing(
        LogController.fromSource(
          BytesSource.text('${needles(20000, every: 7, from: 0)}\n'),
        ),
      );
      await scanned(c);
      c.filter = 'needle';
      // the first slice is looked through at once, the rest is not
      expect(c.shownLength, greaterThan(10));
      expect(c.shownLength, lessThan(2857));
      expect(c.scanProgress, lessThan(1));
      final first = c.shownAt(0);
      expect(first.number, 0);
      expect(first.text, endsWith(' needle'));
      var told = 0;
      c.addListener(() => told++);
      await scanned(c);
      expect(told, greaterThan(1));
      expect(c.shownLength, 2858);
      expect(shown(c), [for (var i = 0; i < 20000; i += 7) i]);
      expect(c.length, 20000);
      // the index of a number among the lines shown
      expect(c.shownAt(2857).number, 19999);
      c.filter = '';
      expect(c.shownLength, 20000);
      expect(c.shownAt(5).number, 5);
    });

    test('ignores the case while it is all in lower case, heeds it '
        'otherwise', () async {
      final c = disposing(
        LogController.fromSource(
          BytesSource.text('Needle\nneedle\nNEEDLE\nnee dle\n'),
        ),
      );
      await scanned(c);
      c.filter = 'needle';
      await scanned(c);
      expect(shown(c), [0, 1, 2]);
      c.filter = 'Needle';
      await scanned(c);
      expect(shown(c), [0]);
    });

    test('a new filter cancels the scan of the last', () async {
      final c =
          disposing(
              LogController.fromSource(
                BytesSource.text('${needles(20000, every: 3, from: 0)}\n'),
              ),
            )
            ..filter = 'needle'
            ..filter = 'line 1999';
      await scanned(c);
      expect(shown(c), [1999, ...List.generate(10, (i) => 19990 + i)]);
    });

    test('is matched against the text, not the bytes: across a color '
        'change, a link, and a line of a long run', () async {
      final text = [
        'ab\x1B[31mcd\x1B[0m',
        'a\x1B[1;4;38;5;196mb\x1B[mc',
        'ab \x1B]8;;https://x.dev\x07cd\x1B]8;;\x07',
        'ab\x1B]8;;https://x.dev\x1B\\cd',
        'abXcd',
        '${'x' * 300000}ab\x1B[32mcd',
      ].join('\n');
      final c = disposing(LogController.fromSource(BytesSource.text(text)));
      await scanned(c);
      c.filter = 'abcd';
      await scanned(c);
      expect(shown(c), [0, 3, 5]);
      c.filter = 'abc';
      await scanned(c);
      expect(shown(c), [0, 1, 3, 5]);
      c.filter = 'b c';
      await scanned(c);
      expect(shown(c), [2]);
      c.filter = 'abXc';
      await scanned(c);
      expect(shown(c), [4]);
      c.filter = 'ab cd';
      await scanned(c);
      expect(shown(c), [2]);
    });

    test('of text that is not plain ASCII, with a tab, a carriage return, '
        'a CRLF', () async {
      const text =
          'café au lait\n'
          'a\tb\n'
          'abc\rX\n'
          'one\r\ntwo\r\n'
          '\x1B[2Kgone\n';
      final c = disposing(LogController.fromSource(BytesSource.text(text)));
      await scanned(c);
      for (final (filter, lines) in [
        ('café', [0]),
        ('CAFé', <int>[]),
        ('a b', <int>[]),
        ('a   ', [1]),
        ('Xbc', [2]),
        ('Xc', <int>[]),
        ('abc', <int>[]),
        ('one', [3, 5]),
        ('two', [4]),
        ('gone', [5]),
      ]) {
        c.filter = filter;
        await scanned(c);
        expect(shown(c), lines, reason: filter);
      }
    });

    test('shows the lines a log in memory shows, over lines of every kind '
        'of escape, control and tab', () async {
      final random = Random(7);
      const pieces = [
        'ab',
        'cd',
        'AB',
        ' ',
        ' ',
        '\t',
        '\r',
        '\x1B[31m',
        '\x1B[0m',
        '\x1B[K',
        '\x1B[2K',
        '\x1B]8;;u\x07',
        '\x1B]8;;\x1B\\',
        'é',
        '\x07',
        'x',
        'z',
        'k',
        'K',
        '\x1B(B',
        '\x1B[1;5m',
        '\x08',
      ];
      final text = [
        for (var i = 0; i < 12000; i++)
          [
            for (var k = random.nextInt(9); k > 0; k--)
              pieces[random.nextInt(pieces.length)],
          ].join(),
      ].join('\n');
      final c = disposing(LogController.fromSource(BytesSource.text(text)));
      await scanned(c);
      for (final filter in [
        'ab',
        'AB',
        'abcd',
        'b c',
        'ab cd',
        'ABab',
        'k',
        'K z',
        'é',
        'x z',
        'cdab',
      ]) {
        c.filter = filter;
        await scanned(c);
        final expected = await inMemory(text, filter);
        expect(expected, isNotEmpty, reason: 'a filter that finds: $filter');
        expect(shown(c), expected, reason: filter);
      }
    });

    test('is looked for in the lines as they grow: one with no line feed '
        'shows when it matches, and goes when it is not whole', () async {
      final source = BytesSource.text('one\ntwo\nthree needl');
      final c = disposing(LogController.fromSource(source))..filter = 'needle';
      await scanned(c);
      expect(shown(c), isEmpty);
      source.append('e\n');
      await waitUntil(() => c.shownLength == 1, 'the line whole');
      expect(c.shownAt(0).text, 'three needle');
      source.append('four needle');
      await waitUntil(() => c.shownLength == 2, 'a line with no feed');
      expect(c.shownAt(1).text, 'four needle');
      source.append('s and more\nfive\nsix needle\n');
      await waitUntil(() => c.shownLength == 3, 'the lines after it');
      await scanned(c);
      expect(shown(c), [2, 3, 5]);
      expect(c.shownAt(1).text, 'four needles and more');
    });

    test('is looked for again when the file starts over', () async {
      final source = BytesSource.text(needles(3000, every: 100, from: 0));
      final c = disposing(LogController.fromSource(source))..filter = 'needle';
      await scanned(c);
      expect(c.shownLength, 30);
      source.replace('a\nneedle\nb needle\nc\n');
      await waitUntil(() => c.length == 4, 'the new file');
      await scanned(c);
      expect(shown(c), [1, 2]);
      source.append('needle\n');
      await waitUntil(() => c.shownLength == 3, 'the grown file');
      expect(shown(c), [1, 2, 4]);
    });

    test('with the level and where of a log in memory', () async {
      final text = [
        for (var i = 0; i < 3000; i++)
          '${i % 10 == 0 ? 'ERROR' : 'INFO'} line $i ${i % 3 == 0 ? 'x' : 'y'}',
      ].join('\n');
      final c = disposing(
        LogController.fromSource(
          BytesSource.text(text),
          levelOf: (spans) => spans.first.text.startsWith('ERROR')
              ? LogLevel.error
              : LogLevel.info,
        ),
      );
      await scanned(c);
      c.level = LogLevel.error;
      await scanned(c);
      expect(shown(c), [for (var i = 0; i < 3000; i += 10) i]);
      expect(c.shownAt(3).level, LogLevel.error);
      c.filter = ' x';
      await scanned(c);
      expect(shown(c), [for (var i = 0; i < 3000; i += 30) i]);
      c.where = (line) => line.number >= 1500;
      await scanned(c);
      expect(shown(c), [for (var i = 1500; i < 3000; i += 30) i]);
      c
        ..level = LogLevel.debug
        ..filter = '';
      await scanned(c);
      expect(shown(c), [for (var i = 1500; i < 3000; i++) i]);
      c.where = null;
      await scanned(c);
      expect(c.shownLength, 3000);
    });

    test('a level above the one of the lines shows none, with no scan, '
        'and the one of the lines shows all', () async {
      final c = disposing(
        LogController.fromSource(BytesSource.text(needles(5000))),
      );
      await scanned(c);
      c.level = LogLevel.warning;
      expect(c.shownLength, 0);
      expect(c.scanProgress, 1);
      c.level = LogLevel.info;
      expect(c.shownLength, 5000);
      c
        ..level = LogLevel.error
        ..filter = 'needle';
      expect(c.shownLength, 0);
    });

    test('a where that throws leaves the lines as they were', () async {
      final c = disposing(
        LogController.fromSource(BytesSource.text('a\nb\nc\n')),
      );
      await scanned(c);
      c.filter = 'b';
      expect(shown(c), [1]);
      expect(() => c.where = (_) => throw StateError('no'), throwsStateError);
      expect(c.where, isNull);
      expect(shown(c), [1]);
    });
  });

  test('a source that answers only asynchronously is scanned for the lines '
      'shown by its fetches', () async {
    final source = SlowSource.text('one\nneedle\nthree needle\n');
    final c = disposing(LogController.fromSource(source));
    source.release();
    await waitUntil(() => c.length == 3, 'the lines counted');
    c.filter = 'needle';
    expect(c.shownLength, 0);
    expect(source.waiting, hasLength(1));
    source.release();
    await waitUntil(() => c.shownLength == 2, 'the lines found');
    expect(shown(c), [1, 2]);
    expect(c.scanProgress, 1);
  });

  group('the numbers of the lines shown', () {
    test('are kept in chunks, in order', () {
      final list = LineList();
      for (var i = 0; i < 100000; i++) {
        list.add(i * 3);
      }
      expect(list.length, 100000);
      expect(list[0], 0);
      expect(list[99999], 299997);
      expect(list[54321], 54321 * 3);
      expect(list.lowerBound(0), 0);
      expect(list.lowerBound(4), 2);
      expect(list.lowerBound(299997), 99999);
      expect(list.lowerBound(299998), 100000);
      list.removeLast();
      expect(list.length, 99999);
      expect(list.last, 299994);
      list.clear();
      expect(list.length, 0);
      expect(list.lowerBound(5), 0);
    });
  });

  group('a search', () {
    late LogController c;
    late String text;

    setUp(() async {
      text = needles(3000, every: 1400);
      c = disposing(LogController.fromSource(BytesSource.text(text)));
      await scanned(c);
    });

    test('goes from the top to the first hit, then on, round, and back', () {
      c.query = 'needle';
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 100);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 1500);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 2900);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 100);
      expect(c.previousMatch(), isTrue);
      expect(c.match!.number, 2900);
      expect(c.previousMatch(), isTrue);
      expect(c.match!.number, 1500);
    });

    test('with no current match goes back from the end', () {
      c.query = 'needle';
      expect(c.previousMatch(), isTrue);
      expect(c.match!.number, 2900);
    });

    test('that finds nothing says so, and the case is smart', () {
      c.query = 'NEEDLE';
      expect(c.nextMatch(), isFalse);
      expect(c.match, isNull);
      c.query = 'needl3';
      expect(c.previousMatch(), isFalse);
      c.query = 'NEEDLE'.toLowerCase();
      expect(c.nextMatch(), isTrue);
    });

    test('is among the lines shown', () async {
      c
        ..query = 'needle'
        ..where = (line) => line.number != 1500;
      await scanned(c);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 100);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 2900);
      c.filter = 'line 29';
      await scanned(c);
      c.where = null;
      await scanned(c);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 2900);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 2900);
    });

    test('of text across a color change, in a line of a long file', () async {
      final colored = disposing(
        LogController.fromSource(
          BytesSource.text('a\nb\nwarn\x1B[31ming\x1B[0m here\nc\n'),
        ),
      );
      await scanned(colored);
      colored.query = 'warning';
      expect(colored.nextMatch(), isTrue);
      expect(colored.match!.number, 2);
    });

    test('over more of the file than it looks through at once goes on in '
        'turns of the event loop, and a new one ends it', () async {
      final saved = FileLineStore.searchSlice;
      FileLineStore.searchSlice = 2048;
      addTearDown(() => FileLineStore.searchSlice = saved);
      c
        ..query = 'needle'
        ..nextMatch();
      expect(c.match!.number, 100);
      c.nextMatch();
      expect(c.match!.number, 100, reason: 'not yet found');
      var told = 0;
      c.addListener(() => told++);
      await waitUntil(() => c.match!.number == 1500, 'the next match');
      expect(told, greaterThan(0));
      // a search that a query ends
      c
        ..nextMatch()
        ..query = 'line 2';
      await pumpEventQueue();
      expect(c.match, isNull);
      expect(c.nextMatch(), isTrue);
      expect(c.match!.number, 2);
    });

    test('is ended by a change of what is shown: its place was one among '
        'other lines', () async {
      final saved = FileLineStore.searchSlice;
      FileLineStore.searchSlice = 2048;
      addTearDown(() => FileLineStore.searchSlice = saved);
      c
        ..query = 'needle'
        ..nextMatch();
      expect(c.match!.number, 100);
      c
        ..nextMatch()
        ..filter = 'line 29';
      await scanned(c);
      await pumpEventQueue(times: 50);
      expect(c.match!.number, 100, reason: 'the search of the old lines');
      c.filter = '';
      await pumpEventQueue(times: 50);
      expect(c.match!.number, 100);
    });
  });

  testTwk('a search starts from the window of the view, and the view shows '
      'the line found', (t) async {
    final c = disposing(
      LogController.fromSource(
        BytesSource.text('${needles(3000, every: 1400)}\n'),
      ),
    );
    await scanned(c);
    await t.pumpWidget(plain(c), size: (100, 6));
    c.query = 'line 1000 ';
    expect(c.nextMatch(), isTrue);
    await t.pump();
    expect(t.lines.join('\n'), contains('line 1000 xxx'));
    c.query = 'needle';
    expect(c.nextMatch(), isTrue);
    await t.pump();
    expect(c.match!.number, 1500);
    expect(t.lines.join('\n'), contains('line 1500 xxx'));
    expect(c.previousMatch(), isTrue);
    expect(c.match!.number, 100);
    c.query = 'line 1000 ';
    expect(c.nextMatch(), isTrue);
    await t.pump();
    c.query = 'needle';
    expect(c.previousMatch(), isTrue);
    expect(c.match!.number, 100);
  });

  group('a filter over a source that answers late', () {
    /// A store over [source], its lines counted.
    Future<FileLineStore> counted(
      SlowSource source,
      int lines, {
      int scanSlice = 4096,
      int maxBlockBytes = 8 << 20,
    }) async {
      final store = FileLineStore(
        source,
        scanSlice: scanSlice,
        maxBlockBytes: maxBlockBytes,
      );
      addTearDown(store.dispose);
      await waitUntil(() {
        while (source.waiting.isNotEmpty) {
          source.release();
        }
        return store.length == lines && store.scanProgress == 1;
      }, 'the lines counted');
      return store;
    }

    Future<void> drainLanding(LandingSource source, bool Function() done) =>
        waitUntil(() {
          while (source.pending.isNotEmpty) {
            source.release();
          }
          return done();
        }, 'the scan');

    /// A store over [source], its lines counted.
    Future<FileLineStore> lands(LandingSource source, int lines) async {
      final store = FileLineStore(source, scanSlice: 4096);
      addTearDown(store.dispose);
      await drainLanding(
        source,
        () => store.length == lines && store.scanProgress == 1,
      );
      return store;
    }

    /// Lets the fetches that come complete until [done].
    Future<void> drain(SlowSource source, bool Function() done) =>
        waitUntil(() {
          while (source.waiting.isNotEmpty) {
            source.release();
          }
          return done();
        }, 'the scan');

    bool ends(LogLine line) => line.text.endsWith('needle');

    for (final bytes in [false, true]) {
      final how = bytes ? 'by the bytes' : 'decoded';
      ByteQuery? query() => bytes ? ByteQuery.of(Smartcase('needle')) : null;

      test('does not take the bytes of a fetch of the filter it replaced '
          '($how)', () async {
        final source = LandingSource.text(
          '${needles(1000, every: 7, from: 0)}\n',
        );
        final store = await lands(source, 1000);
        store.showWhere(ends, query: query());
        expect(source.pending, hasLength(1));
        source.release();
        await waitUntil(() => source.pending.length == 1, 'the second fetch');
        // the filter that replaces it reads the file from its start
        store.showWhere(ends, query: query());
        expect(source.pending, hasLength(2));
        // the new filter's bytes are in, then those of the old one, and the
        // new one is told
        source
          ..land(1)
          ..land(0)
          ..finish(1)
          ..finish(0);
        await drainLanding(source, () => store.scanProgress == 1);
        expect(
          [
            for (var i = 0; i < store.shownLength; i++) store.shownNumberAt(i),
          ],
          [for (var i = 0; i < 1000; i += 7) i],
        );
      });

      test('looks through the lines of every block of a chunk longer than '
          'a block may be read ($how)', () async {
        final source = SlowSource.text('${needles(1000, every: 7, from: 0)}\n');
        final store = await counted(
          source,
          1000,
          scanSlice: 100000,
          maxBlockBytes: 20000,
        );
        store.showWhere(ends, query: query());
        await drain(source, () => store.scanProgress == 1);
        expect(
          [
            for (var i = 0; i < store.shownLength; i++) store.shownNumberAt(i),
          ],
          [for (var i = 0; i < 1000; i += 7) i],
        );
      });
    }

    test(
      'tests again a last line that grew while its bytes were read',
      () async {
        final source = SlowSource.text('a\nb\nERR');
        final store = await counted(source, 3);
        store.showWhere((line) => line.text.contains('ERROR'));
        await waitUntil(() => source.waiting.length == 1, 'the fetch');
        source
          ..append('OR: boom\n')
          ..release();
        await drain(source, () => store.scanProgress == 1 && store.length == 3);
        await drain(source, () => store.shownLength == 1);
        expect(store.shownNumberAt(0), 2);
      },
    );
  });
}
