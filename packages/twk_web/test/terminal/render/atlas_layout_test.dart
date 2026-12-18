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

  group('atlasSideFor', () {
    test('keeps 2048 where a screen of distinct glyphs fits it', () {
      // 8 x 16: 256 x 128 slots, for 200 x 60 cells
      expect(atlasSideFor(8, 16, 200 * 60, 16384), 2048);
    });

    test('doubles until every cell of the screen can hold its own glyph', () {
      // 24 x 48 (a ratio of 3): 85 x 42 = 3570 slots at 2048
      expect(atlasSideFor(24, 48, 200 * 60, 16384), 4096);
      expect(atlasSideFor(24, 48, 400 * 120, 16384), 8192);
    });

    test('stops at the largest texture, and at 2048 where that is less', () {
      expect(atlasSideFor(24, 48, 400 * 120, 4096), 4096);
      expect(atlasSideFor(24, 48, 10, 1024), 1024);
    });

    test('gives the cells a margin for the decorations drawn beside them', () {
      // exactly as many slots as cells is not enough
      final side = atlasSideFor(32, 64, 64 * 32, 16384);
      expect((side ~/ 32) * (side ~/ 64), greaterThanOrEqualTo(64 * 32 + 64));
    });
  });
}
