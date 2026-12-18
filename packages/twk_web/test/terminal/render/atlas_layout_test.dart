import 'package:test/test.dart';
import 'package:twk_web/src/terminal/render/atlas_layout.dart';

void main() {
  test('slots are handed out in order and found again', () {
    final a = AtlasLayout(4, 2);
    expect(a.add(10, 1), 0);
    expect(a.add(11, 1), 1);
    expect(a.find(10), 0);
    expect(a.find(11), 1);
    expect(a.find(12), -1);
    expect(a.used, 2);
    expect(a.length, 2);
  });

  test('a pair of slots never crosses the end of a row', () {
    final a = AtlasLayout(4, 2)
      ..add(1, 1)
      ..add(2, 1)
      ..add(3, 1);
    // one slot is left in the row: the pair starts the next
    expect(a.add(4, 2), 4);
    expect(a.columnOf(4), 0);
    expect(a.rowOf(4), 1);
    expect(a.used, 6);
  });

  test('a full atlas says -1, and clear gives the slots again', () {
    final a = AtlasLayout(2, 1);
    expect(a.add(1, 1), 0);
    expect(a.add(2, 1), 1);
    expect(a.add(3, 1), -1);
    expect(a.add(4, 2), -1);
    a.clear();
    expect(a.find(1), -1);
    expect(a.add(9, 2), 0);
  });

  test('many keys: found after the table grows, and 0 is a key', () {
    final a = AtlasLayout(256, 256);
    for (var k = 0; k < 5000; k++) {
      expect(a.add(k * 7919, 1), k);
    }
    for (var k = 0; k < 5000; k++) {
      expect(a.find(k * 7919), k, reason: 'key $k');
    }
    expect(a.find(1), -1);
    expect(a.find(0), 0);
  });
}
