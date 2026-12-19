// The class tables of lib/memory.dart: what bin/alloc_memory
// reports a screen costs is made of these.
import 'package:test/test.dart';
import 'package:twk_alloc/memory.dart';

void main() {
  const before = <String, ({int bytes, int count, bool vm})>{
    'Text': (bytes: 80, count: 1, vm: false),
    '_List': (bytes: 100, count: 4, vm: false),
    'Code': (bytes: 1000, count: 10, vm: true),
    'Gone': (bytes: 16, count: 1, vm: false),
  };
  const after = <String, ({int bytes, int count, bool vm})>{
    'Text': (bytes: 240, count: 3, vm: false),
    '_List': (bytes: 100, count: 4, vm: false),
    'Code': (bytes: 1500, count: 12, vm: true),
    'RenderParagraph': (bytes: 960, count: 2, vm: false),
  };

  test(
    'growth is after less before, the biggest first, unchanged left out',
    () {
      final g = growth(before, after);
      expect(
        [for (final r in g) r.name],
        ['RenderParagraph', 'Code', 'Text', 'Gone'],
      );
      expect(g.first.bytes, 960);
      expect(g.last, (name: 'Gone', bytes: -16, count: -1, vm: false));
    },
  );

  test('the program is summed apart from the VM', () {
    final g = growth(before, after);
    expect(bytesOf(g, vm: false), 160 + 960 - 16);
    expect(bytesOf(g, vm: true), 500);
  });

  test('groupBytes takes the program classes a test accepts', () {
    final g = growth(before, after);
    final r = groupBytes(g, (n) => n.startsWith('Render'));
    expect(r, (bytes: 960, count: 2));
    // the VM's Code is never in a group
    expect(groupBytes(g, (n) => n == 'Code'), (bytes: 0, count: 0));
  });

  test('bare drops generic arguments', () {
    expect(bare('ParentDataElement<FlexParentData>'), 'ParentDataElement');
    expect(bare('Text'), 'Text');
  });
}
