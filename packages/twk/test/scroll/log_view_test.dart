// A LogView in an app: it follows the end as lines are added, stops when
// scrolled up, counting the lines that came, and goes back on End; keeps at
// most the cap of lines; filters by level and text as the filter is typed,
// lines added while filtered too; finds the query with n and N; wraps or
// scrolls across; a line added while following is a hardware scroll and a
// row, at a million lines too; shows a scrollbar of the lines shown; a drag
// past its edge scrolls on, selecting the lines it scrolls through, copied
// and highlighted when they are out of view.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk/log.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

/// `line <from>` to `line <to - 1>`.
List<String> lines(int from, int to) => [
  for (var i = from; i < to; i++) 'line $i',
];

/// The bytes the app wrote since frame [from].
int bytesSince(TwkTester t, int from) => [
  for (final f in t.terminal.frames.skip(from)) f.length,
].fold(0, (a, b) => a + b);

/// A view of [c], its lines bare, focused, with no scrollbar unless
/// [scrollbar].
Widget plain(
  LogController c, {
  bool wrap = false,
  ScrollbarVisibility scrollbar = ScrollbarVisibility.never,
}) => LogView(
  controller: c,
  showTime: false,
  showLevel: false,
  autofocus: true,
  wrap: wrap,
  scrollbar: scrollbar,
);

/// What the app copied last since frame [from] (OSC 52); null for nothing.
String? copiedSince(TwkTester t, int from) {
  final found = RegExp(
    r'\x1b\]52;c;([A-Za-z0-9+/=]*)',
  ).allMatches(t.written(since: from));
  if (found.isEmpty) {
    return null;
  }
  return utf8.decode(base64.decode(found.last[1]!));
}

/// The rows 0 to [rows] - 1 of the view with the selection's background
/// in [theme], as `x`, and without, as `.`, as their first cell has it.
String selectedRows(TwkTester t, int rows, ThemeData theme) => [
  for (var y = 0; y < rows; y++)
    if (t.cell(0, y).bg == theme.selection.bg) 'x' else '.',
].join();

/// The cells of column [x], rows 0 to [rows] - 1: `#` where the thumb is
/// whole (reverse video), its glyph where it covers part of the cell, `.`
/// on the bare track.
String bar(TwkTester t, int x, int rows) => [
  for (var y = 0; y < rows; y++)
    switch (t.cell(x, y)) {
      final c when c.attrs & Attr.reverse != 0 => '#',
      final c when c.text.trim().isEmpty => '.',
      final c => c.text,
    },
].join();

/// Adds `line <from>` to `line <to - 1>` to [c].
void addLines(LogController c, int from, int to) => c.addAll(lines(from, to));

void main() {
  test('a where that throws leaves the controller as it was', () {
    final c = disposing(LogController(where: (line) => line.text != 'b'))
      ..addAll(['a', 'b', 'c']);
    expect(c.shownLength, 2);
    final before = c.where;
    expect(
      () => c.where = (line) => throw StateError('boom'),
      throwsStateError,
    );
    expect(c.where, same(before));
    expect(c.shownLength, 2);
    // later lines are tested by the test it was left with
    c.add('d');
    expect(c.shownLength, 3);
  });

  test('an error telling the listeners leaves the change made whole', () {
    final c = LogController()
      ..add('a')
      ..add('b', level: LogLevel.error)
      ..dispose();
    // a disposed controller asserts as it notifies, after the lines are
    // refiltered: the level and the lines shown are of the same change
    expect(() => c.level = LogLevel.error, throwsA(isA<AssertionError>()));
    expect(c.level, LogLevel.error);
    expect(c.shownLength, 1);
  });

  test('a level that makes where throw leaves the controller as it was', () {
    final c =
        disposing(
            LogController(
              level: LogLevel.info,
              where: (line) =>
                  line.text == 'boom' ? throw StateError('x') : true,
            ),
          )
          ..addAll(['a', 'b'])
          ..add('boom', level: LogLevel.debug);
    var told = 0;
    c.addListener(() => told++);
    expect(() => c.level = LogLevel.debug, throwsStateError);
    expect(c.level, LogLevel.info);
    expect(c.shownLength, 2);
    expect(told, 0);
    // a later line is tested under the level it was left with
    c.add('c', level: LogLevel.debug);
    expect(c.shownLength, 2);
    c.add('d');
    expect(c.shownLength, 3);
  });

  test('a filter that makes where throw leaves the controller as it was', () {
    final c = disposing(
      LogController(
        filter: 'a',
        where: (line) => line.text == 'boom' ? throw StateError('x') : true,
      ),
    )..addAll(['a1', 'a2', 'boom']);
    expect(c.shownLength, 2);
    var told = 0;
    c.addListener(() => told++);
    expect(() => c.filter = '', throwsStateError);
    expect(c.filter, 'a');
    expect(c.shownLength, 2);
    expect(told, 0);
    c.add('b');
    expect(c.shownLength, 2);
    c.add('a3');
    expect(c.shownLength, 3);
  });

  testTwk('follows the end as lines are added; scrolled up it stays, '
      'counting the lines that came; End goes back and follows', (t) async {
    final c = disposing(LogController());
    addLines(c, 0, 10);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    expect(t.lines, lines(5, 10));
    expect(c.following, isTrue);

    c.add('line 10');
    await t.pump();
    expect(t.lines, lines(6, 11));

    await t.press('up');
    await t.pump();
    await t.pump();
    expect(c.following, isFalse);
    expect(t.lines, lines(5, 10));

    addLines(c, 11, 14);
    await t.pump();
    expect(c.newLines, 3);
    expect(t.lines.take(4), lines(5, 9));
    expect(t.lines.last, startsWith('line 9'));
    expect(t.lines.last, endsWith('↓ 3 new lines'));

    await t.press('end');
    await t.pump();
    await t.pump();
    expect(c.following, isTrue);
    expect(c.newLines, 0);
    expect(t.lines, lines(9, 14));

    c.add('line 14');
    await t.pump();
    expect(t.lines, lines(10, 15));
  });

  testTwk('a disposed controller drops its hosts: the grace of two views on '
      'it ends with it, no mistake is logged after', (t) async {
    final c = LogController()..add('a');
    await t.pumpWidget(
      Column(
        children: [
          Expanded(child: plain(c)),
          Expanded(child: plain(c)),
        ],
      ),
      size: (10, 4),
    );
    c.dispose();
    await t.pump(const Duration(seconds: 5));
    expect(t.takeErrors(), isEmpty);
  });

  testTwk('a click on the indicator, or follow(), goes back to the end', (
    t,
  ) async {
    final c = disposing(LogController());
    addLines(c, 0, 10);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    await t.press('pageup');
    await t.pump();
    await t.pump();
    c.add('line 10');
    await t.pump();
    expect(t.lines.last, endsWith('↓ 1 new line'));
    await t.click(29, 4);
    await t.pump();
    await t.pump();
    expect(t.lines, lines(6, 11));
    expect(c.following, isTrue);

    await t.press('home');
    await t.pump();
    await t.pump();
    expect(c.following, isFalse);
    c.follow();
    await t.pump();
    await t.pump();
    expect(t.lines, lines(6, 11));
    expect(c.following, isTrue);
  });

  testTwk('keeps at most maxLines lines, the oldest dropped; scrolled up, '
      'it stays on the lines it shows', (t) async {
    final c = disposing(LogController(maxLines: 20));
    addLines(c, 0, 25);
    expect(c.length, 20);
    expect(c[0].text, 'line 5');
    expect(c[0].number, 5);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    expect(t.lines, lines(20, 25));

    // following, the lines move up as the oldest are dropped
    c.add('line 25');
    await t.pump();
    expect(t.lines, lines(21, 26));
    expect(c.length, 20);

    await t.press('pageup');
    await t.pump();
    await t.pump();
    expect(t.lines, lines(16, 21));
    addLines(c, 26, 30);
    await t.pump();
    expect(c[0].text, 'line 10');
    expect(t.lines.take(4), lines(16, 20));

    // the lines it showed dropped: it shows the oldest kept
    addLines(c, 30, 40);
    await t.pump();
    expect(c[0].text, 'line 20');
    expect(t.lines.take(4), lines(20, 24));

    c.maxLines = 3;
    await t.press('end');
    await t.pump();
    await t.pump();
    expect([for (var i = 0; i < c.length; i++) c[i].text], lines(37, 40));
    expect(t.lines.take(3), lines(37, 40));
  });

  testTwk('filters by level and by text as it is typed, lines added while '
      'filtered too', (t) async {
    final c = disposing(LogController())
      ..add('starting', level: LogLevel.debug)
      ..add('listening on 8080')
      ..add('slow request', level: LogLevel.warning)
      ..add('request failed', level: LogLevel.error)
      ..add('request done');
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 6));
    expect(t.lines.take(5), [
      'starting',
      'listening on 8080',
      'slow request',
      'request failed',
      'request done',
    ]);

    c.level = LogLevel.warning;
    await t.pump();
    expect(t.lines.take(3), ['slow request', 'request failed', '']);

    c.level = LogLevel.info;
    for (final filter in ['r', 're', 'req', 'requ']) {
      c.filter = filter;
    }
    await t.pump();
    expect(t.lines.take(4), [
      'slow request',
      'request failed',
      'request done',
      '',
    ]);
    // all in lower case, it ignores the case; else it heeds it
    c.filter = 'REQ';
    await t.pump();
    expect(t.lines.first, '');
    c
      ..filter = 'req'
      ..add('REQUEST again')
      ..add('nothing')
      ..add('debug request', level: LogLevel.debug);
    await t.pump();
    expect(c.shownLength, 4);
    expect(t.lines.take(5), [
      'slow request',
      'request failed',
      'request done',
      'REQUEST again',
      '',
    ]);

    c.filter = '';
    await t.pump();
    expect(c.shownLength, 6);
  });

  testTwk('where shows the lines it keeps, lines added too; set, the view '
      'stays on the lines it shows, scrolled up', (t) async {
    final c = disposing(LogController());
    for (var i = 0; i < 80; i++) {
      c.add(i.isEven ? 'req $i' : 'poll $i');
    }
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    for (var i = 0; i < 4; i++) {
      await t.press('pageup');
      await t.pump();
    }
    await t.pump();
    expect(t.lines, ['poll 55', 'req 56', 'poll 57', 'req 58', 'poll 59']);

    // the first line it showed is left out: it stays on the next one kept
    c.where = (line) => line.text.startsWith('req');
    await t.pump();
    expect(t.lines, ['req 56', 'req 58', 'req 60', 'req 62', 'req 64']);
    expect(c.shownLength, 40);
    expect(c.following, isFalse);

    c
      ..add('poll 80')
      ..add('req 81');
    expect(c.shownLength, 41);

    c.where = null;
    await t.pump();
    expect(c.shownLength, 82);
    expect(t.lines.first, 'req 56');
  });

  test('where set again to the same function tests the lines again', () {
    final kinds = {'req', 'poll'};
    bool shown(LogLine line) => kinds.any(line.text.startsWith);
    final c = disposing(LogController(where: shown))
      ..add('req 1')
      ..add('poll 2');
    expect(c.shownLength, 2);
    kinds.remove('poll');
    var told = 0;
    c
      ..addListener(() => told++)
      ..where = shown;
    expect(c.shownLength, 1);
    expect(told, 1);
  });

  test('a where that throws adds no line of its own, the lines before it '
      'added and the listeners told', () {
    var told = 0;
    final c = disposing(
      LogController(
        maxLines: 2,
        where: (line) => line.text == 'bad' ? throw StateError('bad') : true,
      ),
    )..addListener(() => told++);
    expect(() => c.addAll(['a', 'b', 'c', 'bad', 'd']), throwsStateError);
    expect([for (var i = 0; i < c.length; i++) c[i].text], ['b', 'c']);
    expect(
      [for (var i = 0; i < c.shownLength; i++) c.shownAt(i).text],
      ['b', 'c'],
    );
    expect(told, 1);
    expect(() => c.add('bad'), throwsStateError);
    c.add('e');
    expect([for (var i = 0; i < c.length; i++) c[i].text], ['c', 'e']);
    expect(c.shownLength, 2);
  });

  testTwk('w turns the wrapping over, the view on the line at its top, '
      'hinted; the widget built with another wrap sets it again', (t) async {
    final c = disposing(LogController());
    for (var i = 0; i < 40; i++) {
      c.add('line $i ${'word ' * (i.isEven ? 6 : 1)}');
    }
    Widget view({required bool wrap}) =>
        Theme.terminal(child: plain(c, wrap: wrap));
    await t.pumpWidget(view(wrap: false), size: (20, 5));
    expect(
      t.binding.focusManager.activeKeys.map((k) => k.hint),
      contains('wrap'),
    );
    for (var i = 0; i < 4; i++) {
      await t.press('pageup');
      await t.pump();
    }
    await t.pump();
    const cut = ['line 15 word', 'line 16 word word wo', 'line 17 word'];
    expect(t.lines.take(3), cut);

    await t.press('w');
    await t.pump();
    await t.pump();
    expect(t.lines.take(3), [
      'line 15 word',
      'line 16 word word',
      'word word word word',
    ]);

    await t.press('w');
    await t.pump();
    await t.pump();
    expect(t.lines.take(3), cut);

    // turned over in the view, then the widget's own wrap again
    await t.press('w');
    await t.pump();
    await t.pumpWidget(view(wrap: true), size: (20, 5));
    await t.pumpWidget(view(wrap: false), size: (20, 5));
    await t.pump();
    expect(t.lines[1], 'line 16 word word wo');
  });

  testTwk('scrolled up to the middle of a wrapped line, lines dropped past '
      'the cap above the window move nothing', (t) async {
    final c = disposing(LogController(maxLines: 10));
    for (var i = 0; i < 10; i++) {
      c.add('L$i ${'wordwo ' * 8}');
    }
    await t.pumpWidget(
      Theme.terminal(child: plain(c, wrap: true)),
      size: (20, 6),
    );
    await t.press('up');
    await t.press('up');
    await t.pump();
    // the indicator of the new lines takes the last row
    final shown = t.lines.take(5).toList();
    expect(shown.first, isNot(startsWith('L')), reason: 'within a line');
    for (var i = 10; i < 13; i++) {
      c.add('L$i ${'wordwo ' * 8}');
      await t.pump();
      expect(t.lines.take(5), shown);
    }
  });

  testTwk('scrolled across, cleared: the lines added next show from their '
      'start', (t) async {
    final c = disposing(LogController())..add('x' * 100);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (20, 3));
    for (var i = 0; i < 10; i++) {
      await t.press('right');
    }
    await t.pump();
    expect(t.lines.first, 'x' * 20);
    c
      ..clear()
      ..add('short');
    await t.pump();
    expect(t.lines.first, 'short');
  });

  testTwk('n and N go to the next and the previous match, round past the '
      'ends, scrolling to it; what the query finds is highlighted', (
    t,
  ) async {
    final c = disposing(LogController());
    for (var i = 0; i < 30; i++) {
      c.add(i % 10 == 3 ? 'line $i hit' : 'line $i');
    }
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    expect(t.lines, lines(25, 30));
    c.query = 'hit';
    await t.pump();
    await t.press('n');
    await t.pump();
    await t.pump();
    // from the top of the window: line 25 on, round to line 3
    expect(c.match?.text, 'line 3 hit');
    expect(t.lines.first, 'line 3 hit');
    final row = t.lines.indexOf('line 3 hit');
    // the current match on the accent's fill, bold
    expect(t.cell(7, row), hasBg(Color.magenta));
    expect(t.cell(7, row).attrs & Attr.bold, Attr.bold);
    expect(t.cell(2, row), isNot(hasBg(Color.magenta)));

    await t.press('n');
    await t.pump();
    expect(c.match?.text, 'line 13 hit');
    expect(t.lines, contains('line 13 hit'));
    await t.press('N');
    await t.press('N');
    await t.pump();
    expect(c.match?.text, 'line 23 hit');
    expect(t.lines, contains('line 23 hit'));
    // the other matches in view are highlighted, not bold
    await t.press('N');
    await t.pump();
    expect(c.match?.text, 'line 13 hit');
    final other = t.lines.indexOf('line 3 hit');
    if (other >= 0) {
      expect(t.cell(7, other).attrs & Attr.bold, 0);
    }

    c.query = 'nothing like it';
    expect(c.nextMatch(), isFalse);
    expect(c.match, isNull);
  });

  testTwk("the hidden cursor rests on the current match's line as n and N "
      "move it, on the view's first cell without one", (t) async {
    final c = disposing(LogController());
    for (var i = 0; i < 30; i++) {
      c.add(i % 10 == 3 ? 'line $i hit' : 'line $i');
    }
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    c.query = 'hit';
    await t.pump();
    await t.press('n');
    await t.pump();
    await t.pump();
    expect(t.cursorVisible, isFalse);
    expect(t.cursor, (0, t.lines.indexOf('line 3 hit')));
    await t.press('n');
    await t.pump();
    final row = t.lines.indexOf('line 13 hit');
    expect(row, greaterThan(0));
    expect(t.cursor, (0, row));
    c.query = '';
    await t.pump();
    expect(t.cursor, (0, 0));
  });

  testTwk('wraps a long line onto the rows below, or cuts it and scrolls '
      'across with Left and Right', (t) async {
    final c = disposing(LogController())
      ..add('short')
      ..add('a long line that goes past the window');
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (20, 4));
    expect(t.lines.take(2), ['short', 'a long line that goe']);

    await t.press('right');
    await t.pump();
    expect(t.lines.take(2), ['t', 'ng line that goes pa']);
    await t.press('right right right right right right');
    await t.pump();
    // as far as the widest line
    expect(t.lines[1], 'goes past the window');
    await t.press('left');
    await t.pump();
    expect(t.lines[1], 'hat goes past the wi');

    await t.pumpWidget(Theme.terminal(child: plain(c, wrap: true)));
    expect(t.lines.take(3), [
      'short',
      'a long line that',
      'goes past the window',
    ]);
  });

  testTwk('a line shows its time, muted, and its level in its color', (
    t,
  ) async {
    final c = disposing(LogController())
      ..add('up', time: DateTime(2026, 1, 1, 9, 5, 7, 42))
      ..add('bad', level: LogLevel.error);
    const dark = ThemeData.dark;
    await t.pumpWidget(
      Theme.terminal(
        child: Theme(
          data: dark,
          child: LogView(controller: c),
        ),
      ),
      size: (40, 3),
    );
    expect(t.lines.take(2), ['09:05:07.042 INFO  up', 'ERROR bad']);
    expect(t.cell(0, 0).fg, dark.muted.fg);
    expect(t.cell(13, 0).fg, dark.info.fg);
    expect(t.cell(19, 0).fg, dark.text.fg);
    expect(t.cell(0, 1).fg, dark.error.fg);
    expect(t.cell(6, 1).fg, dark.text.fg);
  });

  testTwk('lines are selected with the mouse and copied on release; the '
      'selection stays on its line as lines are added and dropped', (
    t,
  ) async {
    final c = disposing(LogController(maxLines: 3));
    addLines(c, 0, 3);
    const dark = ThemeData.dark;
    await t.pumpWidget(
      Theme.terminal(
        child: Theme(data: dark, child: plain(c)),
      ),
      size: (20, 3),
    );
    final from = t.terminal.frames.length;
    await t.mouse(MouseKind.down, 0, 1);
    await t.mouse(MouseKind.drag, 5, 2);
    await t.mouse(MouseKind.up, 5, 2);
    await t.pump();
    expect(
      t.written(since: from),
      contains('\x1b]52;c;${base64.encode(utf8.encode('line 1\nline 2'))}'),
    );
    expect(
      [for (var y = 0; y < 3; y++) t.cell(0, y).bg],
      [
        dark.background.bg,
        dark.selection.bg,
        dark.selection.bg,
      ],
    );

    c.add('line 3');
    await t.pump();
    expect(t.lines, lines(1, 4));
    expect(
      [for (var y = 0; y < 3; y++) t.cell(0, y).bg],
      [
        dark.selection.bg,
        dark.selection.bg,
        dark.background.bg,
      ],
    );
  });

  testTwk('shows a scrollbar at its right, its thumb the window of the '
      'lines shown, filtered or not, at the end while it follows', (t) async {
    final c = disposing(LogController());
    addLines(c, 0, 20);
    await t.pumpWidget(
      Theme.terminal(child: plain(c, scrollbar: ScrollbarVisibility.always)),
      size: (20, 8),
    );
    expect(bar(t, 19, 8), '....▂###');
    expect(t.lines.first, 'line 12');
    addLines(c, 20, 40);
    await t.pump();
    expect(bar(t, 19, 8), '......▅#');

    c.filter = 'line 1';
    await t.pump();
    expect(c.shownLength, 11);
    expect(bar(t, 19, 8), '..▇#####');

    c.filter = 'line 3';
    await t.pump();
    expect(c.shownLength, 11);
    expect(bar(t, 19, 8), '..▇#####');
    expect(t.lines.first, 'line 32');
    c.filter = 'line 39';
    await t.pump();
    expect(bar(t, 19, 8), '........', reason: 'nothing to scroll');
    expect(t.lines.first, 'line 39');
  });

  testTwk('a selection copies a line as it reads, its time and level too; '
      'in a line wrapped, from the row and column pressed, the indent under '
      "the level its row's start", (t) async {
    final c = disposing(LogController())
      ..add('up', time: DateTime(2026, 1, 1, 9, 5, 7, 42))
      ..add('a long line that goes on', level: LogLevel.warning);
    await t.pumpWidget(
      Theme.terminal(
        child: LogView(
          controller: c,
          scrollbar: ScrollbarVisibility.never,
        ),
      ),
      size: (20, 4),
    );
    expect(t.lines, [
      '09:05:07.042 INFO',
      'up',
      'WARN  a long line',
      '      that goes on',
    ]);
    var from = t.terminal.frames.length;
    await t.mouse(MouseKind.down, 0, 0);
    await t.mouse(MouseKind.drag, 7, 2);
    await t.mouse(MouseKind.up, 7, 2);
    await t.pump();
    expect(copiedSince(t, from), '09:05:07.042 INFO  up\nWARN  a ');

    await t.pump(const Duration(milliseconds: 400));
    from = t.terminal.frames.length;
    await t.mouse(MouseKind.down, 8, 3);
    await t.mouse(MouseKind.drag, 19, 3);
    await t.mouse(MouseKind.up, 19, 3);
    await t.pump();
    expect(copiedSince(t, from), 'at goes on');

    await t.pump(const Duration(milliseconds: 400));
    from = t.terminal.frames.length;
    await t.mouse(MouseKind.down, 2, 3);
    await t.mouse(MouseKind.drag, 19, 3);
    await t.mouse(MouseKind.up, 19, 3);
    await t.pump();
    expect(copiedSince(t, from), 'that goes on');
  });

  testTwk('its surface maps offsets into the text it copies to its places '
      'and back', (t) async {
    final c = disposing(LogController());
    addLines(c, 0, 20);
    await t.pumpWidget(plain(c), size: (20, 5));
    SelectableSurface? surface;
    void visit(RenderObject o) {
      if (o is SelectableSurface) {
        surface = o;
        return;
      }
      o.visitChildren(visit);
    }

    visit(t.renderObject<RenderObject>(find.byType(LogView)));
    final s = surface!;
    // 'line 0' and its break are 7 code units
    final at = s.anchorAtOffset(7 + 3);
    expect(s.offsetOfAnchor(at), 10);
    expect(s.offsetOfAnchor(s.anchorAtOffset(0)), 0);
    final out = StringBuffer();
    s.writeSelectedText(
      SurfaceSelection(s.anchorAtOffset(2), s.anchorAtOffset(7 + 4)),
      out,
      trimTrailingBlanks: false,
    );
    expect(out.toString(), 'ne 0\nline');
    final end = s.lastSelectionAnchor!;
    expect(s.anchorAtOffset(1 << 20), end);
    expect(s.anchorAtOffset(-5), s.firstSelectionAnchor);
  });

  group('a drag past its edge', () {
    testTwk('at the bottom scrolls on, selecting the lines it scrolls '
        'through; copied all, those out of view too', (t) async {
      final c = disposing(LogController());
      addLines(c, 0, 20);
      const dark = ThemeData.dark;
      await t.pumpWidget(
        Theme.terminal(
          child: Theme(data: dark, child: plain(c)),
        ),
        size: (20, 5),
      );
      await t.press('home');
      await t.pump();
      await t.pump();
      expect(t.lines.first, 'line 0');
      final from = t.terminal.frames.length;
      await t.mouse(MouseKind.down, 0, 1);
      // the last row of the screen: one past the view's end
      await t.mouse(MouseKind.drag, 3, 4);
      await t.pump();
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(t.lines.first, 'line 6');
      await t.mouse(MouseKind.drag, 3, 3);
      await t.mouse(MouseKind.up, 3, 3);
      await t.pump();
      expect(copiedSince(t, from), [...lines(1, 9), 'line'].join('\n'));
      expect(selectedRows(t, 5, dark), 'xxxx.');

      // scrolled back, the lines it selected are highlighted
      await t.press('home');
      await t.pump();
      await t.pump();
      expect(t.lines.first, 'line 0');
      expect(selectedRows(t, 5, dark), '.xxxx');
    });

    testTwk('at the top scrolls up, the view no longer following; lines '
        'added meanwhile leave the selection where it is', (t) async {
      final c = disposing(LogController());
      addLines(c, 0, 20);
      const dark = ThemeData.dark;
      await t.pumpWidget(
        Theme.terminal(
          child: Theme(data: dark, child: plain(c)),
        ),
        size: (20, 5),
      );
      expect(t.lines.first, 'line 15');
      final from = t.terminal.frames.length;
      await t.mouse(MouseKind.down, 6, 3);
      await t.mouse(MouseKind.drag, 2, 0);
      await t.pump();
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(c.following, isFalse);
      expect(t.lines.first, 'line 10');
      await t.mouse(MouseKind.drag, 2, 1);
      await t.mouse(MouseKind.up, 2, 1);
      await t.pump();
      expect(
        copiedSince(t, from),
        ['ne 11', ...lines(12, 18), 'line 18'].join('\n'),
      );

      addLines(c, 20, 25);
      await t.pump();
      expect(t.lines.first, 'line 10');
      expect(selectedRows(t, 5, dark), '..xxx');
      expect(c.newLines, 5);
    });

    testTwk('while it follows: the lines added move the selection up with '
        'them, and the drag goes on from them', (t) async {
      final c = disposing(LogController());
      addLines(c, 0, 10);
      await t.pumpWidget(Theme.terminal(child: plain(c)), size: (20, 5));
      expect(t.lines.first, 'line 5');
      final from = t.terminal.frames.length;
      await t.mouse(MouseKind.down, 0, 2);
      await t.mouse(MouseKind.drag, 3, 3);
      addLines(c, 10, 12);
      await t.pump();
      expect(t.lines.first, 'line 7');
      await t.mouse(MouseKind.drag, 2, 2);
      await t.mouse(MouseKind.up, 2, 2);
      await t.pump();
      // from line 7, where it was pressed, to the end of line 9
      expect(copiedSince(t, from), 'line 7\nline 8\nlin');
    });
  });

  testTwk('of a million lines, a line added while it follows is a hardware '
      'scroll and a row; one added scrolled up writes nothing', (t) async {
    final c = disposing(LogController(maxLines: 1000000));
    addLines(c, 0, 1000000);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (40, 10));
    expect(t.lines, lines(999990, 1000000));

    var from = t.terminal.frames.length;
    c.add('line 1000000');
    await t.pump();
    expect(t.lines, lines(999991, 1000001));
    final written = t.written(since: from);
    expect(written, contains('\x1b[S'));
    expect(written, contains('line 1000000'));
    expect(written, isNot(contains('line 999999')));
    expect(bytesSince(t, from), lessThan(80));

    await t.press('up');
    await t.pump();
    await t.pump();
    from = t.terminal.frames.length;
    c.add('line 1000001');
    await t.pump();
    // the indicator, once
    expect(t.written(since: from), isNot(contains('line 10')));
    expect(t.written(since: from), contains('1 new line'));
    from = t.terminal.frames.length;
    c.add('line 1000002');
    await t.pump();
    expect(t.written(since: from), isNot(contains('line 10')));
  });

  testTwk('costs a ListView of a million lines what it costs to add a line, '
      'a row up and a window up, at its cap too', (t) async {
    final c = disposing(LogController(maxLines: 2000000));
    addLines(c, 0, 1000000);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (80, 24));
    final log = await costs(t, () => c.add('line 1000000'));
    // at the cap, each line added drops one
    c.maxLines = c.length;
    await t.press('end');
    await t.pump();
    await t.pump();
    final capped = await costs(t, () => c.add('line 1000001'));

    var count = 1000000;
    Widget list() => ListView.builder(
      itemCount: count,
      stickToBottom: true,
      autofocus: true,
      itemExtent: 1,
      itemBuilder: (_, i) => Text('line $i'),
    );
    await t.pumpWidget(
      Theme.terminal(
        child: SizedBox(key: UniqueKey(), child: list()),
      ),
    );
    final listed = await costs(t, () {
      count++;
      t.binding.attachRootWidget(SizedBox(child: list()));
    });
    for (var i = 0; i < 3; i++) {
      expect(log[i], lessThanOrEqualTo(listed[i] + 16));
      expect(capped[i], lessThanOrEqualTo(listed[i] + 16));
    }
  });

  testTwk('clear drops every line and the match; the view, scrolled up '
      'before, follows the lines added next', (t) async {
    final c = disposing(LogController(query: 'line 3'));
    addLines(c, 0, 10);
    await t.pumpWidget(Theme.terminal(child: plain(c)), size: (30, 5));
    await t.press('pageup');
    await t.pump();
    await t.pump();
    expect(c.nextMatch(), isTrue);
    expect(c.following, isFalse);

    var told = 0;
    c
      ..addListener(() => told++)
      ..clear();
    expect(told, 1);
    expect(c.length, 0);
    expect(c.shownLength, 0);
    expect(c.match, isNull);
    expect(c.following, isTrue);
    expect(c.newLines, 0);
    await t.pump();
    expect(t.lines, ['', '', '', '', '']);

    addLines(c, 10, 17);
    await t.pump();
    expect(t.lines, lines(12, 17));
  });

  test('a controller reads back the cap, the level and the filter it was '
      'made with and given since', () {
    final c = disposing(
      LogController(
        maxLines: 5,
        level: LogLevel.warning,
        filter: 'disk',
      ),
    );
    expect((c.maxLines, c.level, c.filter), (5, LogLevel.warning, 'disk'));
    c
      ..maxLines = 2
      ..level = LogLevel.error
      ..filter = '';
    expect((c.maxLines, c.level, c.filter), (2, LogLevel.error, ''));
  });

  test('a line says its number, level and text in its toString', () {
    final c = disposing(LogController())
      ..add('booted')
      ..add('disk full', level: LogLevel.error);
    expect('${c[1]}', 'LogLine(1, error, disk full)');
  });
}

/// The bytes [t] writes for each of: a line added while it follows, Up,
/// PageUp; [add] adds the line.
Future<List<int>> costs(TwkTester t, void Function() add) async {
  final out = <int>[];
  var from = t.terminal.frames.length;
  add();
  await t.pump();
  out.add(bytesSince(t, from));
  for (final key in ['up', 'pageup']) {
    from = t.terminal.frames.length;
    await t.press(key);
    await t.pump();
    await t.pump();
    out.add(bytesSince(t, from));
  }
  return out;
}
