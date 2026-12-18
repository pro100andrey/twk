// levelOf of LogController.addOutput and followFile: each line's level from
// its spans, in place of the call's one level; the level filter and the
// colors follow it, after map, and a file reset is still handled.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk/log.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

LogLevel byWord(List<Span> spans) {
  final text = spans.map((s) => s.text).join();
  if (text.startsWith('ERROR')) {
    return LogLevel.error;
  }
  if (text.startsWith('WARN')) {
    return LogLevel.warning;
  }
  return LogLevel.info;
}

List<LogLevel> levels(LogController c) => [
  for (var i = 0; i < c.length; i++) c[i].level,
];

Widget view(LogController c) => Theme.terminal(
  child: LogView(
    controller: c,
    showTime: false,
    showLevel: true,
    autofocus: true,
    scrollbar: ScrollbarVisibility.never,
  ),
);

void main() {
  testTwk('addOutput: each line at the level levelOf gives it, the filter '
      'hides by it, the color follows it; none given keeps the one level', (
    t,
  ) async {
    final c = LogController();
    addTearDown(c.dispose);
    final output = StreamController<String>();
    addTearDown(output.close);
    c.addOutput(output.stream, levelOf: byWord);
    final plain = LogController();
    addTearDown(plain.dispose);
    final other = StreamController<String>();
    addTearDown(other.close);
    plain.addOutput(other.stream, level: LogLevel.warning);
    await t.pumpWidget(view(c), size: (20, 5));
    output.add('INFO a\nERROR b\nWARN c\n');
    other.add('x\n');
    await t.pump();
    expect(levels(c), [LogLevel.info, LogLevel.error, LogLevel.warning]);
    expect(levels(plain), [LogLevel.warning]);
    // the level tag at the line's start is in the level's color
    expect(t.cell(0, 1).fg, isNot(t.cell(0, 0).fg));
    c.level = LogLevel.warning;
    await t.pump();
    expect(
      [
        for (final l in t.lines)
          if (l.isNotEmpty) l,
      ],
      ['ERROR ERROR b', 'WARN  WARN c'],
    );
  });

  testTwk('levelOf sees the spans map gave back, and level is its fallback '
      'only where it is not given', (t) async {
    final c = LogController();
    addTearDown(c.dispose);
    final seen = <String>[];
    await c
        .addOutput(
          Stream.value('a\nb\n'),
          level: LogLevel.warning,
          map: (spans) => [Span('ERROR ${spans.first.text}')],
          levelOf: (spans) {
            seen.add(spans.first.text);
            return byWord(spans);
          },
        )
        .done;
    expect(seen, ['ERROR a', 'ERROR b']);
    expect(levels(c), [LogLevel.error, LogLevel.error]);
  });

  test('a blank line reaches levelOf as an empty list of spans, and the '
      'lines around it keep their levels', () async {
    final c = LogController();
    addTearDown(c.dispose);
    final lengths = <int>[];
    await c
        .addOutput(
          Stream.value('ERROR a\n\nWARN b\n'),
          levelOf: (spans) {
            lengths.add(spans.length);
            return byWord(spans);
          },
        )
        .done;
    expect(lengths, [1, 0, 1]);
    expect(levels(c), [LogLevel.error, LogLevel.info, LogLevel.warning]);
  });

  group('followFile', () {
    late Directory dir;
    late String path;
    late FakeClock clock;
    const poll = Duration(milliseconds: 200);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('twk_log_level_of');
      path = '${dir.path}${Platform.pathSeparator}app.log';
      clock = FakeClock();
    });
    tearDown(() => dir.delete(recursive: true));

    test('a level per line, also after the file is cut short', () async {
      final c = LogController();
      addTearDown(c.dispose);
      final source = clock.run(
        () => c.followFile(path, backlog: null, poll: poll, levelOf: byWord),
      );
      addTearDown(source.cancel);
      Future<void> holds(List<LogLevel> want) => waitUntil(
        () => '${levels(c)}' == '$want',
        'the levels $want, not ${levels(c)}',
        between: () => clock.elapse(poll),
      );
      File(path).writeAsStringSync('INFO a\nERROR b\n');
      await holds([LogLevel.info, LogLevel.error]);
      // cut short: read again from its start, the unended line dropped
      File(path).writeAsStringSync('WARN c\n');
      await holds([LogLevel.info, LogLevel.error, LogLevel.warning]);
      c.level = LogLevel.error;
      expect(
        [for (var i = 0; i < c.shownLength; i++) c.shownAt(i).text],
        [
          'ERROR b',
        ],
      );
    });
  });
}
