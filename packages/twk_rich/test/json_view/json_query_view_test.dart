// A JsonView's filter and search going through a big document a slice a
// frame (the first one at once), JSONPath as a search and as a filter, a
// text that starts with $ and is not one, and a regular expression of a
// JSONPath that does not end, killed at the timeout.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

import 'big_json.dart';

String bigText() => utf8.decode(bigJson(3 << 20));

Future<void> settled(TwkTester t, JsonController c) => waitUntil(
  () => !c.isQuerying,
  'the query to end',
  between: () => t.pump(),
);

void main() {
  group('on a big document', () {
    late String text;
    setUpAll(() => text = bigText());

    testTwk('a filter goes on a slice a frame and keeps what matches', (
      t,
    ) async {
      final c = JsonController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        JsonView.parse(text, controller: c),
        size: (60, 12),
      );
      c.filter = 'bio';
      // the first slice was now, and the document is not through
      expect(c.isQuerying, isTrue);
      var frames = 0;
      while (c.isQuerying) {
        await t.pump();
        frames++;
        expect(frames, lessThan(100));
      }
      expect(frames, greaterThan(0));
      expect(c.queryProblem, isNull);
      expect(c.selectedPath, matches(r'^\$\[\d+\]\.bio$'));
    });

    testTwk('a text search opens the ways to its matches when it is '
        'through the document', (t) async {
      final c = JsonController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        JsonView.parse(text, controller: c),
        size: (60, 12),
      );
      c.searchQuery = const DocSearchQuery('user_1000@');
      expect(c.isQuerying, isTrue);
      expect(c.isExpanded(r'$[1000]'), isFalse);
      await settled(t, c);
      await t.pump();
      expect(c.isExpanded(r'$[1000]'), isTrue);
      expect(c.matchCount, 1);
    });

    testTwk('a JSONPath search selects values, the ways to them opened', (
      t,
    ) async {
      final c = JsonController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        JsonView.parse(text, controller: c),
        size: (60, 12),
      );
      c.searchQuery = const DocSearchQuery(r'$[?@.id == 1000 && @.rank > 0]');
      await settled(t, c);
      await t.pump();
      expect(c.queryProblem, isNull);
      expect(c.pathError, isNull);
      expect(c.isExpanded(r'$[1000]'), isFalse);
      expect(c.matchCount, 1);
      expect(c.matchAt(0).item, greaterThan(0));
      c.searchQuery = const DocSearchQuery(r'$[1000].address.city');
      await settled(t, c);
      await t.pump();
      expect(c.isExpanded(r'$[1000]'), isTrue);
      expect(c.matchCount, 1);
    });
  });

  group('on a small one', () {
    const value = {
      'price': r'$5',
      'items': [
        {'id': 1, 'tag': 'a'},
        {'id': 2, 'tag': 'b'},
        {'id': 3, 'tag': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!'},
      ],
    };

    testTwk(
      'a text that starts with a dollar and is no JSONPath is searched as '
      'text, and says why it is none',
      (t) async {
        final c = JsonController();
        addTearDown(c.dispose);
        await t.pumpWidget(
          JsonView(value: value, controller: c),
          size: (40, 12),
        );
        c.searchQuery = const DocSearchQuery(r'$5');
        await settled(t, c);
        await t.pump();
        expect(c.pathError, isA<FormatException>());
        expect(c.matchCount, 1);
      },
    );

    testTwk('a JSONPath filter keeps what it selects and the ways to it', (
      t,
    ) async {
      final c = JsonController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        JsonView(value: value, controller: c),
        size: (40, 12),
      );
      c.filter = r'$.items[?@.id >= 2].tag';
      await settled(t, c);
      await t.pump();
      expect(c.isExpanded(r'$.items'), isTrue);
      expect(c.selectedPath, r'$.items[1].tag');
      final screen = t.lines.join('\n');
      expect(screen, contains('"b"'));
      expect(screen, isNot(contains('"price"')));
    });

    testTwk('a regular expression of a JSONPath that does not end is '
        'killed at the timeout, and the view goes on', (t) async {
      final c = JsonController(regexTimeout: const Duration(seconds: 1));
      addTearDown(c.dispose);
      await t.pumpWidget(
        JsonView(value: value, controller: c),
        size: (40, 12),
      );
      c.searchQuery = const DocSearchQuery(r'$.items[?@.tag =~ /(a+)+$/]');
      await t.pump();
      expect(c.isQuerying, isTrue);
      // the app's clock moves, the worker spins in real time
      await t.pump(const Duration(seconds: 2));
      expect(c.queryProblem, SearchProblem.tooSlow);
      expect(c.isQuerying, isFalse);
      // the next one runs on a fresh worker
      c.searchQuery = const DocSearchQuery(r'$.items[?@.tag =~ /^b/]');
      await waitUntil(
        () => !c.isQuerying && c.queryProblem == null,
        'the second pass to answer',
        between: () => t.pump(),
      );
      await t.pump();
      expect(c.matchCount, 1);
    });

    testTwk('where there are no isolates a nested repetition is refused', (
      t,
    ) async {
      final c = JsonController(regexInWorker: false);
      addTearDown(c.dispose);
      await t.pumpWidget(
        JsonView(value: value, controller: c),
        size: (40, 12),
      );
      c.searchQuery = const DocSearchQuery(r'$.items[?@.tag =~ /(a+)+$/]');
      await t.pump();
      expect(c.queryProblem, SearchProblem.unsafePattern);
      c.searchQuery = const DocSearchQuery(r'$.items[?@.tag =~ /^a+!$/]');
      await settled(t, c);
      await t.pump();
      expect(c.queryProblem, isNull);
      expect(c.matchCount, 1);
    });
  });

  group('a regular expression of a JSONPath is matched as the engine does', () {
    const value = {
      'items': [
        {'c': '\u{1F600}'},
        {'c': 'ab'},
        {'c': '\u00e9'},
      ],
    };

    for (final inWorker in [true, false]) {
      testTwk('(${inWorker ? 'in the worker' : 'in the isolate'}): a dot '
          r'matches a character, and \p{L} a letter', (t) async {
        final c = JsonController(regexInWorker: inWorker);
        addTearDown(c.dispose);
        await t.pumpWidget(
          JsonView(value: value, controller: c),
          size: (40, 12),
        );
        Future<int> count(String query) async {
          c.searchQuery = DocSearchQuery(query);
          await settled(t, c);
          await t.pump();
          expect(c.queryProblem, isNull);
          expect(c.pathError, isNull);
          return c.matchCount;
        }

        // one character of two code units: `^.$` holds for it
        expect(await count(r'$.items[?match(@.c, "^.$")]'), 2);
        expect(await count(r'$.items[?search(@.c, "\\p{L}")]'), 2);
        expect(await count(r'$.items[?@.c =~ /^.$/]'), 2);
      });
    }
  });
}
