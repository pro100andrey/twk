import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show TextPainter;
import 'package:twk_rich/twk_rich.dart';

TextDocItem line(String key, String text, {int pane = 0}) => TextDocItem(
  key: key,
  panes: [
    DocPane(
      id: pane,
      content: SpanDocContent([(text, const Pen())]),
      rawText: text,
    ),
  ],
);

ListDocument docOf(List<String> keys) =>
    ListDocument([for (final k in keys) line(k, 'text $k')]);

String plain(RichDocument d, int i, int s, int e, {int? paneId}) {
  final out = StringBuffer();
  d.writePlainText(i, s, e, out, paneId: paneId);
  return out.toString();
}

void main() {
  group('change ring', () {
    test('keeps the changes since a version, null once they overflow', () {
      final d = ListDocument([], logCapacity: 4);
      for (var i = 0; i < 4; i++) {
        d.add(line('k$i', 'x'));
      }
      expect(d.version, 4);
      expect(d.changesSince(4), isEmpty);
      final all = d.changesSince(0)!;
      expect([for (final c in all) c.version], [1, 2, 3, 4]);
      expect(all.last.fromIndex, 3);
      expect(all.last.oldCount, 0);
      expect(all.last.newCount, 1);
      d.add(line('k4', 'x'));
      expect(d.changesSince(0), isNull, reason: 'change 1 left the ring');
      expect([for (final c in d.changesSince(1)!) c.version], [2, 3, 4, 5]);
      expect(d.changesSince(99), isNull, reason: 'from the future');
    });

    test('a reset is a null, and notifies', () {
      final d = docOf(['a', 'b']);
      var notified = 0;
      d.addListener(() => notified++);
      final before = d.version;
      d.reset([line('c', 'c')]);
      expect(notified, 1);
      expect(d.changesSince(before), isNull);
      expect(d.indexOfKey('a'), isNull);
      expect(d.indexOfKey('c'), 0);
      d.removeRange(0, 1);
      expect(d.changesSince(before + 1)!.single.oldCount, 1);
    });

    test('indexOfKey follows inserts and removals', () {
      final d = docOf(['a', 'b', 'c']);
      expect(d.indexOfKey('c'), 2);
      d.insertAll(0, [line('x', 'x')]);
      expect(d.indexOfKey('c'), 3);
      d.removeRange(1, 1);
      expect(d.indexOfKey('c'), 2);
      expect(d.keyAt(0), 'x');
    });
  });

  group('DocPosition', () {
    test('follows its item through inserts and removals before it', () {
      final d = docOf(['a', 'b', 'c']);
      const p = DocPosition('c', 2, 0, 3);
      d.insertAll(0, [line('x', 'xx'), line('y', 'yy')]);
      expect(p.resolve(d), const DocPosition('c', 4, 0, 3));
      d.removeRange(0, 3);
      expect(p.resolve(d), const DocPosition('c', 1, 0, 3));
    });

    test('goes to the nearest item when its own is removed', () {
      final d = docOf(['a', 'b', 'c', 'd']);
      const p = DocPosition('b', 1, 0, 3);
      final v = d.version;
      d.removeRange(1, 1);
      // 'c' is now where 'b' was, with or without the changes
      expect(p.resolve(d), const DocPosition('c', 1, 0, 0));
      expect(p.resolve(d, sinceVersion: v), const DocPosition('c', 1, 0, 0));
    });

    test('uses the changes to carry the hint of a removed item', () {
      final d = docOf(['a', 'b', 'c', 'd']);
      const p = DocPosition('d', 3, 0, 2);
      final v = d.version;
      d
        ..insertAll(0, [line('x', 'x')])
        ..removeRange(4, 1); // d itself
      expect(
        p.resolve(d, sinceVersion: v),
        const DocPosition('c', 3, 0, 'text c'.length),
        reason: 'hint 3 became 4, past the end: the last item, at its end',
      );
    });

    test('past the end it is the end of the last item; null if empty', () {
      final d = docOf(['a', 'b']);
      const p = DocPosition('z', 5, 0, 1);
      expect(p.resolve(d), const DocPosition('b', 1, 0, 6));
      d.removeRange(0, 2);
      expect(p.resolve(d), isNull);
    });

    test('snaps to the start of the cluster it is in', () {
      final d = ListDocument([line('a', 'xáy')]);
      // inside the a + combining acute
      expect(
        const DocPosition('a', 0, 0, 2).resolve(d)!.offset,
        1,
        reason: 'between a and its accent',
      );
      expect(const DocPosition('a', 0, 0, 3).resolve(d)!.offset, 3);
      const family = '\u{1F468}‍\u{1F469}‍\u{1F467}';
      final e = ListDocument([line('e', 'q${family}q')]);
      for (var at = 2; at < 1 + family.length; at++) {
        expect(
          DocPosition('e', 0, 0, at).resolve(e)!.offset,
          1,
          reason: 'offset $at is inside the family',
        );
      }
      expect(
        const DocPosition('e', 0, 0, 1 + family.length).resolve(e)!.offset,
        1 + family.length,
      );
    });

    test('snapToCluster on a precomposed letter and CRLF', () {
      expect(DocPosition.snapToCluster('áb', 1), 1);
      expect(DocPosition.snapToCluster('a\r\nb', 2), 1);
      expect(DocPosition.snapToCluster('ab', 9), 2);
      expect(DocPosition.snapToCluster('ab', -1), 0);
    });

    test('is ordered by item, pane and offset', () {
      const a = DocPosition('a', 0, 0, 9);
      const b = DocPosition('b', 1, 0, 0);
      const c = DocPosition('b', 1, 1, 0);
      expect(a.compareTo(b), lessThan(0));
      expect(b.compareTo(c), lessThan(0));
      expect(c.compareTo(c), 0);
      expect(() => a.compareTo(const TextAnchor(1)), throwsArgumentError);
    });
  });

  group('writePlainText', () {
    final item = TextDocItem(
      key: 'k',
      panes: [
        DocPane(
          id: 1,
          content: const SpanDocContent([('a\tb', Pen())]),
          rawText: 'a\tb',
        ),
        DocPane(
          id: 2,
          content: const SpanDocContent([('cd', Pen())]),
          rawText: 'cd',
        ),
      ],
    );
    final d = ListDocument([item]);

    test('a range of a pane keeps tabs', () {
      expect(plain(d, 0, 0, 3, paneId: 1), 'a\tb');
      expect(plain(d, 0, 1, 2, paneId: 1), '\t');
      expect(plain(d, 0, 1, 99, paneId: 2), 'd');
      expect(plain(d, 0, 0, 3, paneId: 7), '');
    });

    test('without a pane, the panes with the separator between', () {
      expect(plain(d, 0, 0, 99), 'a\tb\tcd');
      expect(plain(d, 0, 2, 5), 'b\tc');
    });

    test('a widget item has no text', () {
      final w = ListDocument([
        const WidgetDocItem(key: 'w', widget: _NoWidget()),
      ]);
      expect(plain(w, 0, 0, 9), '');
    });
  });

  group('DocPane', () {
    test('content and rawText must hold the same characters', () {
      expect(
        () => DocPane(
          id: 0,
          content: const SpanDocContent([('ab', Pen())]),
          rawText: 'ac',
        ),
        throwsA(isA<AssertionError>()),
      );
      final pane = DocPane(
        id: 0,
        content: const SpanDocContent([('a', Pen()), ('b', Pen())]),
        rawText: 'ab',
      );
      expect(pane.content.text, 'ab');
      final packed = PackedDocContent(
        'let x',
        Uint32List.fromList([(3 << 8) | 1]),
        const [Pen(), Pen(fg: Color.green)],
      );
      expect(
        DocPane(id: 0, content: packed, rawText: 'let x').content.text,
        'let x',
      );
      final painter = TextPainter(const []);
      packed.applyTo(painter);
      expect(painter.spans.map((s) => s.$1), ['let', ' x']);
    });
  });

  group('MatchBuffer', () {
    test('grows by doubling and keeps what was written', () {
      final m = MatchBuffer(initialCapacity: 1);
      expect(m.capacity, 1);
      for (var i = 0; i < 9; i++) {
        m.add(i, i + 1, i + 2, i + 3);
      }
      expect(m.length, 9);
      expect(m.capacity, 16);
      expect(m.itemAt(8), 8);
      expect(m.paneAt(8), 9);
      expect(m.startAt(0), 2);
      expect(m.lengthAt(5), 8);
      m.clear();
      expect(m.length, 0);
      expect(m.capacity, 16);
    });
  });

  group('search', () {
    List<(int, int)> hits(String text, DocSearchQuery q) {
      final m = MatchBuffer();
      DocSearchMatcher(q).scan(text, 3, 4, m);
      return [for (var i = 0; i < m.length; i++) (m.startAt(i), m.lengthAt(i))];
    }

    test('smartcase is insensitive until the pattern has a capital', () {
      expect(hits('Foo foo FOO', const DocSearchQuery('foo')), [
        (0, 3),
        (4, 3),
        (8, 3),
      ]);
      expect(hits('Foo foo FOO', const DocSearchQuery('Foo')), [(0, 3)]);
      expect(DocSearchMatcher(const DocSearchQuery('Foo')).caseSensitive, true);
      expect(
        DocSearchMatcher(const DocSearchQuery('foo')).caseSensitive,
        false,
      );
    });

    test('explicit modes ignore the pattern case', () {
      const sens = SearchMode.caseSensitive;
      const insens = SearchMode.caseInsensitive;
      expect(hits('Ab ab', const DocSearchQuery('ab', mode: sens)), [(3, 2)]);
      expect(hits('Ab ab', const DocSearchQuery('AB', mode: insens)), [
        (0, 2),
        (3, 2),
      ]);
    });

    test('matches do not overlap, non-ASCII folds', () {
      expect(hits('aaaa', const DocSearchQuery('aa')), [(0, 2), (2, 2)]);
      expect(hits('ÄÖ äö', const DocSearchQuery('äö')), [(0, 2), (3, 2)]);
      expect(hits('abc', DocSearchQuery.empty), isEmpty);
    });

    test('regex is a type: the matcher does not scan it', () {
      final m = DocSearchMatcher(
        const DocSearchQuery('a+', mode: SearchMode.regex),
      );
      expect(m.isRegex, true);
      expect(
        () => m.scan('aa', 0, 0, MatchBuffer()),
        throwsUnsupportedError,
      );
    });

    test('searchItem searches every pane of an item, not a widget', () {
      final d = ListDocument([
        TextDocItem(
          key: 'k',
          panes: [
            DocPane(
              id: 5,
              content: const SpanDocContent([('xx', Pen())]),
              rawText: 'xx',
            ),
            DocPane(
              id: 6,
              content: const SpanDocContent([('axa', Pen())]),
              rawText: 'axa',
            ),
          ],
        ),
        const WidgetDocItem(key: 'w', widget: _NoWidget()),
      ]);
      final m = MatchBuffer();
      final q = DocSearchMatcher(const DocSearchQuery('x'));
      d
        ..searchItem(0, q, m)
        ..searchItem(1, q, m);
      expect(
        [
          for (var i = 0; i < m.length; i++)
            [m.itemAt(i), m.paneAt(i), m.startAt(i), m.lengthAt(i)],
        ],
        [
          [0, 5, 0, 1],
          [0, 5, 1, 1],
          [0, 6, 1, 1],
        ],
      );
    });
  });
}

class _NoWidget extends StatelessWidget {
  const _NoWidget();

  @override
  Widget build(BuildContext context) => throw UnimplementedError();
}
