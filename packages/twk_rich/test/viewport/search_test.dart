// The search of a viewport's document: the items in view scanned at once and
// the rest in slices of the frame work, a new query or a change of the
// document that stops and starts it again, the matches moved to whole grapheme
// clusters, `n` and `N`, the row `/` opens, and a regular expression scanned in
// an isolate that is ended when it does not stop.
import 'dart:async';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

const found = Color.rgb(200, 0, 0);
const current = Color.rgb(0, 200, 0);

DocPane pane(String text, {int id = 0}) => DocPane(
  id: id,
  content: SpanDocContent([(text, const Pen())]),
  rawText: text,
);

TextDocItem line(Object key, String text) =>
    TextDocItem(key: key, panes: [pane(text)]);

/// A document of [count] lines that counts the items searched.
final class CountingDocument extends RichDocument {
  CountingDocument(this.count, {this.text = _line});

  static String _line(int i) => 'line $i';

  final int count;
  final String Function(int) text;
  var searched = 0;

  @override
  int get itemCount => count;

  @override
  int get version => 0;

  @override
  List<DocChange>? changesSince(int sinceVersion) => const [];

  @override
  DocItemKey keyAt(int index) => index;

  @override
  int? indexOfKey(DocItemKey key) =>
      key is int && key >= 0 && key < count ? key : null;

  @override
  int estimateHeight(int index, int width) => 1;

  @override
  DocItem buildItem(int index, DocBuildContext ctx) => line(index, text(index));

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) {
    final s = text(index);
    final from = startOffset < 0 ? 0 : startOffset;
    final to = endOffset > s.length ? s.length : endOffset;
    if (from < to) {
      out.write(s.substring(from, to));
    }
  }

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    searched++;
    matcher.scan(text(index), index, 0, out);
  }
}

Widget viewOf(RichDocument document, RichDocumentController controller) =>
    Theme.terminal(
      child: RichViewport(
        document: document,
        controller: controller,
        autofocus: true,
      ),
    );

RichDocumentController newController({
  Duration regexTimeout = const Duration(minutes: 10),
  bool? regexInWorker,
}) =>
    RichDocumentController(
        regexTimeout: regexTimeout,
        regexInWorker: regexInWorker,
      )
      ..matchPen = const Pen(bg: found)
      ..currentMatchPen = const Pen(bg: current);

/// The columns of row [y] drawn as a match (`m`), as the current match
/// (`c`), or not (`.`).
String marks(TwkTester t, int y, [int width = 20]) => [
  for (var x = 0; x < width; x++)
    switch (t.vt.cell(x, y).bg) {
      final bg when bg == current.value => 'c',
      final bg when bg == found.value => 'm',
      _ => '.',
    },
].join();

Future<void> settle(TwkTester t, RichDocumentController c) => waitUntil(
  () => !c.isSearchScanning,
  'the search to end scanning',
  between: () => t.pump(),
);

/// Waits for [exit] (the end of a worker isolate), pumping: what a future
/// completes in the app's zone is let go of by the pump.
Future<void> ended(TwkTester t, Future<void> exit, String what) {
  var done = false;
  unawaited(exit.then((_) => done = true));
  return waitUntil(() => done, what, between: () => t.pump());
}

void main() {
  late RichDocumentController controller;

  setUp(() => controller = newController());
  tearDown(() => controller.dispose());

  testTwk('swapping the controller of a view that is searching notifies '
      'no listener during the build, and the new one reports its matches '
      'after', (t) async {
    final other = newController();
    addTearDown(other.dispose);
    var notified = 0;
    other.addListener(() => notified++);
    await t.pumpWidget(
      viewOf(ListDocument([line(0, 'hello ab')]), controller),
      size: (24, 4),
    );
    controller.searchQuery = const DocSearchQuery('ab');
    other.searchQuery = const DocSearchQuery('ab');
    notified = 0;
    // the build would assert if a listener were told in it
    await t.pumpWidget(
      viewOf(ListDocument([line(0, 'x ab ab')]), other),
      size: (24, 4),
    );
    await t.pump();
    expect(notified, greaterThan(0));
    expect(other.matchCount, 2);
  });

  testTwk('the items in view are scanned at once and drawn as matches, '
      'the first one as the current', (t) async {
    final document = ListDocument([
      for (var i = 0; i < 100; i++) line(i, 'item $i has the 7 in it'),
    ]);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    controller.searchQuery = const DocSearchQuery('item 1');
    // nothing is waited for: the items in view are scanned by the setter
    expect(controller.matchCount, 1);
    expect(controller.currentMatchIndex, 0);
    await t.pump();
    expect(marks(t, 1, 8), 'cccccc..');
    expect(marks(t, 0, 8), '........');
    await settle(t, controller);
    // item 1, 10 to 19, 100 is not there
    expect(controller.matchCount, 11);
    expect(controller.isSearchScanning, isFalse);
  });

  testTwk('smartcase: the case counts once the pattern has a capital', (
    t,
  ) async {
    final document = ListDocument([line(0, 'Foo foo FOO')]);
    await t.pumpWidget(viewOf(document, controller), size: (24, 2));
    controller.searchQuery = const DocSearchQuery('foo');
    expect(controller.matchCount, 3);
    controller.searchQuery = const DocSearchQuery('Foo');
    expect(controller.matchCount, 1);
    controller.searchQuery = const DocSearchQuery(
      'foo',
      mode: SearchMode.caseSensitive,
    );
    expect(controller.matchCount, 1);
  });

  testTwk('100000 items are scanned in slices of the frame work, none over '
      'its budget', (t) async {
    final document = CountingDocument(100000);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    controller.searchQuery = const DocSearchQuery('line 9');
    final atOnce = document.searched;
    // the items in view, and no more, before the first frame
    expect(atOnce, lessThanOrEqualTo(4 + 4 + 1));
    var frames = 0;
    var most = 0;
    while (controller.isSearchScanning) {
      final before = document.searched;
      await t.pump();
      frames++;
      most = most < document.searched - before
          ? document.searched - before
          : most;
      expect(frames, lessThan(100), reason: 'the scan ends');
    }
    expect(document.searched, 100000);
    expect(frames, greaterThan(1), reason: 'it took more than a frame');
    // a frame's budget is 2^20 units; a one-row item costs 80
    expect(most, lessThanOrEqualTo((1 << 20) ~/ 80 + 1));
    // `line 9`, `line 9x`, `line 9xx`, `line 9xxx`, `line 9xxxx`
    expect(controller.matchCount, 1 + 10 + 100 + 1000 + 10000);
  });

  testTwk('a new query ends the scan of the old one', (t) async {
    final document = CountingDocument(100000);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    controller.searchQuery = const DocSearchQuery('line 9');
    await t.pump();
    expect(controller.isSearchScanning, isTrue);
    final binding = AppBinding.of(t.element(find.byType(RichViewport)));
    expect(binding.frameWork.pending, 1);
    controller.searchQuery = const DocSearchQuery('line 99999');
    // the old job is off the queue, a new one is on it
    expect(binding.frameWork.pending, 1);
    await settle(t, controller);
    expect(controller.matchCount, 1);
    expect(document.searched, lessThan(2 * 100000));
  });

  testTwk('cancelBackgroundWork stops the scan and keeps what it found', (
    t,
  ) async {
    final document = CountingDocument(100000);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    controller.searchQuery = const DocSearchQuery('line');
    await t.pump();
    expect(controller.isSearchScanning, isTrue);
    controller.cancelBackgroundWork();
    final kept = controller.matchCount;
    final searched = document.searched;
    expect(controller.isSearchScanning, isFalse);
    await t.pump();
    await t.pump();
    expect(document.searched, searched);
    expect(controller.matchCount, kept);
    expect(kept, greaterThan(0));
  });

  testTwk('a change rescans the items from the first changed one on only', (
    t,
  ) async {
    final document = ListDocument([
      for (var i = 0; i < 1000; i++) line(i, 'row $i'),
    ]);
    var searched = 0;
    final counted = _Counting(document, () => searched++);
    await t.pumpWidget(viewOf(counted, controller), size: (24, 4));
    controller.searchQuery = const DocSearchQuery('row');
    await settle(t, controller);
    expect(controller.matchCount, 1000);
    searched = 0;
    document.add(line(1000, 'row 1000'));
    await t.pump();
    await settle(t, controller);
    expect(controller.matchCount, 1001);
    expect(searched, lessThan(5), reason: 'the new item, not the thousand');
    searched = 0;
    document.replaceRange(990, 1, [line(990, 'gone')]);
    await t.pump();
    await settle(t, controller);
    expect(controller.matchCount, 1000);
    expect(searched, lessThan(15 + 4));
  });

  testTwk('n and N move through the matches in the order of the document, '
      'wrapping, and scroll to them', (t) async {
    final document = ListDocument([
      for (var i = 0; i < 100; i++) line(i, i % 25 == 0 ? 'hit $i' : 'row $i'),
    ]);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    controller.searchQuery = const DocSearchQuery('hit');
    await settle(t, controller);
    expect(controller.matchCount, 4);
    expect(controller.currentMatchIndex, 0);
    expect(controller.nextMatch(), isTrue);
    await t.pump();
    expect(controller.currentMatchIndex, 1);
    expect(t.lines.join('|'), contains('hit 25'));
    expect([for (var y = 0; y < 4; y++) marks(t, y, 6)].join(), contains('c'));
    controller
      ..nextMatch()
      ..nextMatch();
    expect(controller.currentMatchIndex, 3);
    await t.pump();
    expect(t.lines.join('|'), contains('hit 75'));
    controller.nextMatch();
    expect(controller.currentMatchIndex, 0);
    await t.pump();
    expect(t.lines.first, 'hit 0');
    controller.previousMatch();
    expect(controller.currentMatchIndex, 3);
    // no match, no move
    controller.searchQuery = const DocSearchQuery('absent');
    await settle(t, controller);
    expect(controller.nextMatch(), isFalse);
    expect(controller.currentMatchIndex, isNull);
  });

  testTwk('a scan from the middle of the document finds what is before it '
      'in the order of the document', (t) async {
    final document = ListDocument([
      for (var i = 0; i < 200; i++) line(i, 'x$i'),
    ]);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    controller.jumpToItem(150);
    await t.pump();
    controller.searchQuery = const DocSearchQuery('x1');
    await settle(t, controller);
    // x1, x10-x19, x100-x199
    expect(controller.matchCount, 1 + 10 + 100);
    // the first the scan met was item 150's; the number says where it is
    expect(controller.currentMatchIndex, 1 + 10 + 50);
    controller.previousMatch();
    expect(controller.currentMatchIndex, 1 + 10 + 49);
  });

  testTwk('a match that splits a grapheme cluster is widened to it', (
    t,
  ) async {
    final document = ListDocument([
      line(0, 'é áb'),
      line(1, '\u{1F468}‍\u{1F469}x'),
    ]);
    await t.pumpWidget(viewOf(document, controller), size: (24, 3));
    controller.searchQuery = const DocSearchQuery('a');
    var m = _firstMatch(controller);
    // `a` then the combining acute: both code units
    expect((m.start, m.length), (3, 2));
    controller.searchQuery = const DocSearchQuery('e');
    m = _firstMatch(controller);
    expect((m.start, m.length), (0, 2));
    // a match that ends inside a cluster, and one that starts in it
    controller.searchQuery = const DocSearchQuery('́b');
    m = _firstMatch(controller);
    expect((m.start, m.length), (3, 3));
    controller.searchQuery = const DocSearchQuery('‍');
    m = _firstMatch(controller);
    expect(m.item, 1);
    expect((m.start, m.length), (0, 5));
  });

  testTwk('a match is revealed whole where it fits the width, else by its '
      'start', (t) async {
    final text = '${'x' * 30}ab${'y' * 10}';
    final document = ListDocument([
      TextDocItem(key: 0, panes: [pane(text)]),
    ]);
    await t.pumpWidget(viewOf(document, controller), size: (10, 3));
    controller.searchQuery = const DocSearchQuery('ab');
    await settle(t, controller);
    controller.revealCurrentMatch();
    await t.pump();
    // the cells 30 and 31 end at 32: the last of ten columns is the b
    expect(controller.scrollColumn, 32 - 10);
    expect(t.lines.first, endsWith('ab'));
    // wider than the width: its start
    controller.searchQuery = const DocSearchQuery('xxxxxxxxxxxx');
    await settle(t, controller);
    controller.revealCurrentMatch();
    await t.pump();
    expect(controller.scrollColumn, 0);
    controller.searchQuery = const DocSearchQuery('abyyyyyyyyyy');
    await settle(t, controller);
    controller.revealCurrentMatch();
    await t.pump();
    expect(controller.scrollColumn, 30);
  });

  testTwk('the keys: / opens the row, typing searches, Enter keeps it, n and '
      'N move, Esc clears', (t) async {
    final document = ListDocument([
      for (var i = 0; i < 30; i++) line(i, i % 10 == 0 ? 'hit $i' : 'row $i'),
    ]);
    await t.pumpWidget(viewOf(document, controller), size: (24, 4));
    await t.press('/');
    await t.pump();
    expect(t.lines.last, startsWith('/'));
    await t.type('hit');
    await t.pump();
    expect(controller.searchQuery.pattern, 'hit');
    expect(t.lines.last, contains('1/3'));
    await t.press('enter');
    await t.pump();
    expect(t.lines.last, isNot(startsWith('/')));
    expect(controller.searchQuery.pattern, 'hit');
    await t.press('n');
    await t.pump();
    expect(controller.currentMatchIndex, 1);
    await t.press('N');
    await t.pump();
    expect(controller.currentMatchIndex, 0);
    await t.press('escape');
    await t.pump();
    expect(controller.searchQuery.isEmpty, isTrue);
    expect(controller.matchCount, 0);
  });

  group('a regular expression', () {
    testTwk('is scanned in a worker isolate that is ended with the '
        'controller', (t) async {
      final document = ListDocument([
        for (var i = 0; i < 600; i++) line(i, 'id${i % 7}-$i'),
      ]);
      await t.pumpWidget(viewOf(document, controller), size: (24, 4));
      controller.searchQuery = const DocSearchQuery(
        r'id3-\d+',
        mode: SearchMode.regex,
      );
      expect(controller.debugWorkerExited, isNull, reason: 'lazily started');
      await t.pump();
      final exited = controller.debugWorkerExited!;
      await settle(t, controller);
      // 3, 10, 17, ... below 600
      expect(controller.matchCount, 86);
      expect(controller.searchProblem, isNull);
      expect(marks(t, 0, 8), isNot(contains('m')));
      // a second regular expression reuses it
      controller.searchQuery = const DocSearchQuery(
        r'id1-\d+',
        mode: SearchMode.regex,
      );
      await settle(t, controller);
      expect(controller.matchCount, 86);
      expect(identical(controller.debugWorkerExited, exited), isTrue);
      controller.dispose();
      await ended(t, exited, 'the worker isolate to end');
      controller = newController();
    });

    testTwk('that does not end is killed at the timeout, and the controller '
        'goes on', (t) async {
      final slow = newController(regexTimeout: const Duration(seconds: 1));
      final document = ListDocument([
        line(0, 'fine'),
        line(1, '${'a' * 40}!'),
      ]);
      await t.pumpWidget(viewOf(document, slow), size: (50, 3));
      slow.searchQuery = const DocSearchQuery(
        r'(a+)+$',
        mode: SearchMode.regex,
      );
      await t.pump();
      final exited = slow.debugWorkerExited!;
      // the app's clock moves, the worker spins in real time
      await t.pump(const Duration(seconds: 2));
      expect(slow.searchProblem, SearchProblem.tooSlow);
      expect(slow.isSearchScanning, isFalse);
      await ended(t, exited, 'the worker isolate to be killed');
      expect(slow.debugWorkerExited, isNull);
      // still usable: a plain search, and a regex on a fresh worker
      slow.searchQuery = const DocSearchQuery('fine');
      expect(slow.matchCount, 1);
      expect(slow.searchProblem, isNull);
      slow.searchQuery = const DocSearchQuery('f.n+e', mode: SearchMode.regex);
      await waitUntil(
        () => !slow.isSearchScanning && slow.matchCount == 1,
        'the second worker to answer',
        between: () => t.pump(),
      );
      final second = slow.debugWorkerExited!;
      slow.dispose();
      await ended(t, second, 'the second worker to end');
    });

    testTwk('that does not parse is a problem, not an error', (t) async {
      await t.pumpWidget(viewOf(lines(3), controller), size: (24, 3));
      controller.searchQuery = const DocSearchQuery(
        '(',
        mode: SearchMode.regex,
      );
      expect(controller.searchProblem, SearchProblem.invalidPattern);
      expect(controller.matchCount, 0);
      expect(controller.debugWorkerExited, isNull);
    });

    testTwk('where there are no isolates: a nested repetition is refused, '
        'the line is cut at 2 KB, and an item is scanned a frame', (t) async {
      final inline = newController(regexInWorker: false);
      addTearDown(inline.dispose);
      final document = CountingDocument(
        50,
        text: (i) => i == 3 ? '${'x' * 3000}needle' : 'plain $i needle',
      );
      await t.pumpWidget(viewOf(document, inline), size: (24, 3));
      inline.searchQuery = const DocSearchQuery(
        r'(a+)+$',
        mode: SearchMode.regex,
      );
      expect(inline.searchProblem, SearchProblem.unsafePattern);
      inline.searchQuery = const DocSearchQuery(
        '(x*)*y',
        mode: SearchMode.regex,
      );
      expect(inline.searchProblem, SearchProblem.unsafePattern);
      inline.searchQuery = const DocSearchQuery(
        'ne+dle',
        mode: SearchMode.regex,
      );
      expect(inline.searchProblem, isNull);
      expect(inline.debugWorkerExited, isNull);
      var frames = 0;
      var last = 0;
      while (inline.isSearchScanning) {
        await t.pump();
        frames++;
        expect(inline.matchCount - last, lessThanOrEqualTo(1));
        last = inline.matchCount;
        expect(frames, lessThan(200));
      }
      expect(frames, greaterThanOrEqualTo(40), reason: 'an item a tick');
      // the needle of the 3000-unit line is past the cut
      expect(inline.matchCount, 49);
    });
  });
}

({int item, int start, int length}) _firstMatch(
  RichDocumentController controller,
) {
  final at = controller.currentMatchIndex!;
  final m = controller.matchAt(at);
  return (item: m.item, start: m.start, length: m.length);
}

/// A document that forwards to another and counts the items searched.
final class _Counting extends RichDocument {
  _Counting(this._d, this._onSearch) {
    _d.addListener(notifyListeners);
  }

  final RichDocument _d;
  final void Function() _onSearch;

  @override
  int get itemCount => _d.itemCount;

  @override
  int get version => _d.version;

  @override
  List<DocChange>? changesSince(int sinceVersion) =>
      _d.changesSince(sinceVersion);

  @override
  DocItemKey keyAt(int index) => _d.keyAt(index);

  @override
  int? indexOfKey(DocItemKey key) => _d.indexOfKey(key);

  @override
  int estimateHeight(int index, int width) => _d.estimateHeight(index, width);

  @override
  DocItem buildItem(int index, DocBuildContext ctx) => _d.buildItem(index, ctx);

  @override
  void writePlainText(
    int index,
    int startOffset,
    int endOffset,
    StringSink out, {
    int? paneId,
  }) => _d.writePlainText(index, startOffset, endOffset, out, paneId: paneId);

  @override
  void searchItem(int index, DocSearchMatcher matcher, MatchSink out) {
    _onSearch();
    _d.searchItem(index, matcher, out);
  }
}

ListDocument lines(int n) =>
    ListDocument([for (var i = 0; i < n; i++) line(i, 'line $i')]);
