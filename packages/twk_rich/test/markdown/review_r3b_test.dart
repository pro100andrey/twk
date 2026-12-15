import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/markdown/markdown_document.dart';
import 'package:twk_rich/twk_rich.dart';

List<bool> _tight(List<MdBlock> bs) {
  final out = <bool>[];
  void walk(List<MdBlock> bs) {
    for (final b in bs) {
      if (b is MdList) {
        out.add(b.tight);
        for (final i in b.items) {
          walk(i.children);
        }
      }
      if (b is MdBlockQuote) {
        walk(b.children);
      }
    }
  }

  walk(bs);
  return out;
}

void main() {
  final seg = TextSegmenter();
  final options = MarkdownRenderOptions(
    theme: MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
  );

  group('keys while a tight list turns loose', () {
    for (final parts in [
      ['- a\n- b\n- c\n', '\n- d'],
      ['1. a\n2. b\n3. c\n', '\n4. d'],
    ]) {
      test(parts.join('|').replaceAll('\n', r'\n'), () {
        final st = MarkdownStream();
        final d = MarkdownDocument();
        void show() => d.updateFrom(
          st,
          options: options,
          segmenter: seg,
          marks: ThemeMarks.ofObject(null, seg),
          madeWith: 1,
        );
        List<Object> keys() => [
          for (var i = 0; i < d.itemCount; i++) d.keyAt(i),
        ];
        String text(int i) {
          final o = StringBuffer();
          d.writePlainText(i, 0, 1 << 20, o);
          return '$o';
        }

        st.add(parts[0]);
        show();
        final before = {
          for (var i = 0; i < d.itemCount; i++) text(i): d.keyAt(i),
        };
        st.add(parts[1]);
        show();
        final now = keys();
        expect(now.toSet().length, now.length);
        for (var i = 0; i < d.itemCount; i++) {
          final t = text(i);
          if (t.contains('b') || t.contains('c')) {
            expect(
              d.keyAt(i),
              before.entries
                  .firstWhere(
                    (e) => e.key.contains(t.trim().split(' ').last),
                  )
                  .value,
            );
          }
        }
      });
    }
  });

  group('blank quoted line in a list', () {
    test('tightness', () {
      expect(_tight(parseMarkdown('> - a\n>\n> - b')), [false]);
      expect(_tight(parseMarkdown('> - a\n> - b')), [true]);
      expect(_tight(parseMarkdown('> > - a\n> >\n> > - b')), [false]);
      expect(_tight(parseMarkdown('- a\n\n- b')), [false]);
    });
    test('rendered blank row', () {
      final lines = markdownLines(seg, '> - a\n>\n> - b', 20);
      expect(lines.length, 3);
    });
  });

  test('reference-style image goes through imageBuilder', () {
    for (final md in ['![a][r]\n\n[r]: x.png', '![a][]\n\n[a]: x.png']) {
      final o = MarkdownRenderOptions(
        theme: MarkdownTheme.from(const ThemeData.terminal(Brightness.dark)),
        imageBuilder: (s, a, t) => Text('IMG $s'),
      );
      final st = MarkdownStream(md, SettlePolicy.block, MarkdownSyntax.gfm)
        ..close();
      final d = MarkdownDocument()
        ..updateFrom(
          st,
          options: o,
          segmenter: seg,
          marks: ThemeMarks.ofObject(null, seg),
          madeWith: 1,
        );
      final it = d.buildItem(0, DocBuildContext(width: 40, segmenter: seg));
      expect(it, isA<WidgetDocItem>(), reason: md);
    }
  });

  test('an image in a link keeps the link', () {
    final lines = markdownLines(
      seg,
      '[![alt](http://img/p.png)](http://target/)',
      80,
      syntax: MarkdownSyntax.gfm,
    );
    final links = {
      for (final l in lines)
        for (final s in l)
          if (s.text.trim().isNotEmpty) '${s.style.link}',
    };
    expect(links, {'http://target/'});
  });
}
