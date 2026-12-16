import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

TextDocItem _it(Object k, String text, {TextWrap? wrap}) => TextDocItem(
  key: k,
  panes: [
    DocPane(
      id: 0,
      content: SpanDocContent([(text, const Pen())]),
      rawText: text,
    ),
  ],
  wrap: wrap ?? TextWrap.none,
);

final class _FreshKeys extends ListDocument {
  _FreshKeys(super.items);
  var built = 0;
  @override
  DocItem buildItem(int index, DocBuildContext ctx) {
    built++;
    return super.buildItem(index, ctx);
  }

  @override
  DocItemKey keyAt(int index) => ('k', super.keyAt(index));

  @override
  int? indexOfKey(DocItemKey key) =>
      super.indexOfKey((key as (String, Object)).$2);
}

void main() {
  testTwk('two viewports sharing a pool both keep their rows', (t) async {
    final a = ListDocument([
      for (var i = 0; i < 100; i++) _it('a$i', 'A line $i'),
    ]);
    final b = ListDocument([
      for (var i = 0; i < 100; i++) _it('b$i', 'B line $i'),
    ]);
    final pool = PainterPool();
    await t.pumpWidget(
      Row(
        children: [
          Expanded(
            child: RichViewport(document: a, pool: pool),
          ),
          Expanded(
            child: RichViewport(document: b, pool: pool),
          ),
        ],
      ),
      size: (40, 40),
    );
    for (var i = 0; i < 40; i++) {
      expect(t.lines[i], contains('A line $i'), reason: 'row $i');
      expect(t.lines[i], contains('B line $i'), reason: 'row $i');
    }
  });

  testTwk('inline: fresh keys are measured once', (t) async {
    final doc = _FreshKeys([
      for (var i = 0; i < 200; i++)
        _it(i, 'line $i some text', wrap: TextWrap.grapheme),
    ]);
    await t.pumpWidget(
      RichViewport(document: doc, mode: RichScrollMode.inline),
      size: (20, 10),
    );
    final first = doc.built;
    doc.replaceRange(199, 1, [_it(1000, 'x', wrap: TextWrap.grapheme)]);
    await t.pump();
    // the replaced item is built again, the others are not measured again
    expect(doc.built - first, lessThan(20));
  });

  testTwk('the horizontal extent follows an edit of the widest line', (
    t,
  ) async {
    final doc = ListDocument([
      _it(0, 'short'),
      _it(1, 'x' * 100),
      _it(2, 'short'),
    ]);
    final c = RichDocumentController();
    addTearDown(c.dispose);
    await t.pumpWidget(
      RichViewport(document: doc, controller: c),
      size: (20, 5),
    );
    expect(c.horizontalPosition!.maxScrollExtent, 80);
    doc.removeRange(1, 1);
    await t.pump();
    await t.pump();
    expect(c.horizontalPosition!.maxScrollExtent, 0);
    doc.insertAll(1, [_it(7, 'y' * 50)]);
    await t.pump();
    await t.pump();
    expect(c.horizontalPosition!.maxScrollExtent, 30);
    doc.replaceRange(1, 1, [_it(8, 'z' * 25)]);
    await t.pump();
    await t.pump();
    expect(c.horizontalPosition!.maxScrollExtent, 5);
  });

  testTwk('an edit away from the widest line keeps the extent', (t) async {
    final doc = ListDocument([
      _it(0, 'short'),
      _it(1, 'x' * 100),
      _it(2, 'short'),
    ]);
    final c = RichDocumentController();
    addTearDown(c.dispose);
    await t.pumpWidget(
      RichViewport(document: doc, controller: c),
      size: (20, 5),
    );
    doc.removeRange(0, 1);
    await t.pump();
    await t.pump();
    expect(c.horizontalPosition!.maxScrollExtent, 80);
  });

  testTwk('a label does not end in half a surrogate pair', (t) async {
    // 399 units, then a pair that the 400-unit limit cuts in two
    final text = '${'a' * 399}\u{1F600}';
    final doc = ListDocument([_it(0, text, wrap: TextWrap.grapheme)]);
    late BuildContext context;
    await t.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return RichViewport(document: doc);
        },
      ),
      size: (20, 3),
    );
    final labels = <String>[];
    void walk(SemanticsNode n) {
      if (n.label != null) {
        labels.add(n.label!);
      }
      n.children.forEach(walk);
    }

    SemanticsNode.of(context).children.forEach(walk);
    expect(labels, ['a' * 399]);
  });
}
