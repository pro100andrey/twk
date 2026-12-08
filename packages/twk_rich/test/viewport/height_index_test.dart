import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_rich/src/viewport/height_index.dart';

int _estimate(int item, int width) => 1 + (item * 7 + width) % 9;

/// The O(N) model: a list of heights.
final class _Naive {
  _Naive(int count, this.width)
    : heights = [for (var i = 0; i < count; i++) _estimate(i, width)];

  List<int> heights;
  int width;

  int get total => heights.fold(0, (a, b) => a + b);

  int rowOf(int item) => heights.take(item).fold(0, (a, b) => a + b);

  ({int item, int rowInItem}) itemAtRow(int row) {
    if (row < 0) {
      return (item: 0, rowInItem: 0);
    }
    var rest = row;
    for (var i = 0; i < heights.length; i++) {
      if (rest < heights[i]) {
        return (item: i, rowInItem: rest);
      }
      rest -= heights[i];
    }
    return (item: heights.length - 1, rowInItem: heights.last - 1);
  }

  void splice(int from, int oldCount, int newCount) {
    heights = [
      ...heights.take(from),
      for (var k = 0; k < newCount; k++) _estimate(from + k, width),
      ...heights.skip(from + oldCount),
    ];
  }
}

void _expectSame(ItemHeightIndex index, _Naive naive, Random random) {
  expect(index.count, naive.heights.length);
  expect(index.totalRows, naive.total);
  if (naive.heights.isEmpty) {
    return;
  }
  for (var n = 0; n < 12; n++) {
    final item = random.nextInt(naive.heights.length);
    expect(index.rowOf(item), naive.rowOf(item), reason: 'rowOf($item)');
    expect(index.heightOf(item), naive.heights[item]);
    final row = random.nextInt(naive.total);
    expect(index.itemAtRow(row), naive.itemAtRow(row), reason: 'row $row');
  }
  expect(index.rowOf(naive.heights.length), naive.total);
  expect(index.itemAtRow(naive.total + 5), naive.itemAtRow(naive.total));
}

void main() {
  test('matches a naive model under random measures and edits', () {
    for (final seed in [1, 2, 3, 4, 5]) {
      final random = Random(seed);
      final naive = _Naive(random.nextInt(1500), 40);
      final index = ItemHeightIndex(
        count: naive.heights.length,
        estimateHeight: _estimate,
        width: 40,
      );
      _expectSame(index, naive, random);
      for (var step = 0; step < 300; step++) {
        switch (random.nextInt(5)) {
          case 0 || 1 when naive.heights.isNotEmpty:
            final item = random.nextInt(naive.heights.length);
            final h = 1 + random.nextInt(30);
            index.setMeasured(item, h);
            naive.heights[item] = h;
          case 2:
            final from = random.nextInt(naive.heights.length + 1);
            final n = random.nextInt(700);
            index.splice(from, 0, n);
            naive.splice(from, 0, n);
          case 3 when naive.heights.isNotEmpty:
            final from = random.nextInt(naive.heights.length);
            final n = random.nextInt(naive.heights.length - from + 1);
            index.splice(from, n, 0);
            naive.splice(from, n, 0);
          case 4 when naive.heights.isNotEmpty:
            final from = random.nextInt(naive.heights.length);
            final old = random.nextInt(
              min(300, naive.heights.length - from) + 1,
            );
            final n = random.nextInt(300);
            index.splice(from, old, n);
            naive.splice(from, old, n);
          default:
        }
        _expectSame(index, naive, random);
      }
    }
  });

  test('small edits (replace in place, append, trim) match a naive model', () {
    for (final seed in [11, 12, 13]) {
      final random = Random(seed);
      final naive = _Naive(700, 40);
      final index = ItemHeightIndex(
        count: naive.heights.length,
        estimateHeight: _estimate,
        width: 40,
      );
      for (var step = 0; step < 1500; step++) {
        final len = naive.heights.length;
        switch (random.nextInt(5)) {
          case 0 when len > 0:
            final from = random.nextInt(len);
            final n = 1 + random.nextInt(min(4, len - from));
            index.splice(from, n, n);
            naive.splice(from, n, n);
          case 1:
            index.splice(len, 0, 1 + random.nextInt(3));
            naive.splice(len, 0, index.count - len);
          case 2 when len > 0:
            final item = random.nextInt(len);
            final h = 1 + random.nextInt(30);
            index.setMeasured(item, h);
            naive.heights[item] = h;
          case 3 when len > 0:
            index.splice(len - 1, 1, 1);
            naive.splice(len - 1, 1, 1);
          case 4 when len > 3:
            index.splice(len - 2, 2, 0);
            naive.splice(len - 2, 2, 0);
          default:
        }
        _expectSame(index, naive, random);
      }
    }
  });

  test('a splice that keeps the chunks does not rebuild the tree', () {
    for (final n in [1000, 4000, 16000]) {
      final index = ItemHeightIndex(
        count: n,
        estimateHeight: _estimate,
        width: 40,
      );
      final before = index.rebuiltChunks;
      for (var i = 0; i < 20; i++) {
        index
          ..splice(n - 1, 1, 1)
          ..setMeasured(n - 1, 5 + i);
      }
      // the last chunk has room unless n is a multiple of the chunk size
      index.splice(index.count, 0, 1);
      expect(index.rebuiltChunks, before, reason: '$n items');
    }
  });

  test('a width change estimates everything afresh', () {
    final index =
        ItemHeightIndex(
            count: 1000,
            estimateHeight: _estimate,
            width: 40,
          )
          ..setMeasured(10, 99)
          ..setWidth(80);
    final naive = _Naive(1000, 80);
    expect(index.width, 80);
    expect(index.totalRows, naive.total);
    expect(index.heightOf(10), naive.heights[10]);
  });

  test('an empty index and one grown from nothing', () {
    final index = ItemHeightIndex(
      count: 0,
      estimateHeight: _estimate,
      width: 10,
    );
    expect(index.totalRows, 0);
    expect(index.itemAtRow(3), (item: 0, rowInItem: 0));
    index.splice(0, 0, 3);
    expect(index.count, 3);
    expect(index.totalRows, _Naive(3, 10).total);
  });

  group('jumpTarget', () {
    // 100 one-row headings, then 100 twenty-row paragraphs.
    int estimate(int item, int width) => item < 100 ? 1 : 20;

    test('steps back by real heights', () {
      final index = ItemHeightIndex(
        count: 200,
        estimateHeight: estimate,
        width: 40,
      );
      // 40 rows above item 150: two paragraphs.
      expect(index.jumpTarget(150, 0.5, 80), (item: 148, rowInItem: 0));
      // 30 rows: one paragraph and half of the one before.
      expect(index.jumpTarget(150, 0.5, 60), (item: 148, rowInItem: 10));
      expect(index.jumpTarget(150, 0, 80), (item: 150, rowInItem: 0));
      // Headings: 30 rows are 30 items.
      expect(index.jumpTarget(50, 0.5, 60), (item: 20, rowInItem: 0));
      // Not enough above: the document's start.
      expect(index.jumpTarget(3, 1, 80), (item: 0, rowInItem: 0));
    });

    test('lands where the average-height jump does not', () {
      final index = ItemHeightIndex(
        count: 200,
        estimateHeight: estimate,
        width: 40,
      );
      const index0 = 150;
      const viewport = 80;
      const alignment = 0.5;
      // The model of render/list.dart: the document's average height
      // converts the rows wanted into items to step back.
      final average = index.totalRows / index.count;
      final naiveItem = index0 - ((alignment * viewport) / average).round();
      final real = index.jumpTarget(index0, alignment, viewport);
      final gathered = index.rowOf(index0) - index.rowOf(real.item);
      expect(gathered - real.rowInItem, (alignment * viewport).round());
      final naiveGathered = index.rowOf(index0) - index.rowOf(naiveItem);
      // The average (10.5) steps back 4 items, which are 80 rows here.
      expect(naiveItem, isNot(real.item));
      expect(naiveGathered, isNot((alignment * viewport).round()));
    });
  });

  test('1M items build in one typed array per chunk', () {
    final index = ItemHeightIndex(
      count: 1000000,
      estimateHeight: (item, width) => 1 + item % 3,
      width: 40,
    );
    expect(index.chunkCount, (1000000 / ItemHeightIndex.chunkSize).ceil());
    final total = index.totalRows;
    expect(index.itemAtRow(total - 1).item, 999999);
    expect(index.rowOf(500000), greaterThan(0));
    index.setMeasured(3, 50);
    expect(index.totalRows, total + 50 - (1 + 3 % 3));
    index.splice(500000, 0, 10);
    expect(index.count, 1000010);
    expect(index.chunkCount, lessThan(3920));
  });

  test('a uniform run is held without an array per chunk', () {
    final index = ItemHeightIndex(
      count: 10,
      estimateHeight: (item, width) => 2,
      estimateRun: (from, count, width) => 2,
      width: 40,
    );
    expect(index.materializedChunks, 1);
    index.splice(4, 0, 100000);
    expect(index.count, 100010);
    expect(index.totalRows, 200020);
    // the two cut chunks hold arrays, the 390 of the run do not
    expect(index.materializedChunks, lessThanOrEqualTo(3));
    expect(index.rowOf(50000), 100000);
    expect(index.itemAtRow(100001), (item: 50000, rowInItem: 1));
    index.setMeasured(60000, 5);
    expect(index.materializedChunks, lessThanOrEqualTo(4));
    expect(index.totalRows, 200023);
    expect(index.heightOf(60000), 5);
    expect(index.heightOf(60001), 2);
    expect(index.rowOf(60001), 120005);
    index.splice(4, 100000, 0);
    expect(index.count, 10);
    expect(index.totalRows, 20);
  });

  test('uniform runs match a naive model under random edits', () {
    for (final seed in [1, 2, 3]) {
      final random = Random(seed);
      final index = ItemHeightIndex(
        count: random.nextInt(3000),
        estimateHeight: (item, width) => 3,
        estimateRun: (from, count, width) => 3,
        width: 40,
      );
      var heights = List.filled(index.count, 3);
      for (var step = 0; step < 60; step++) {
        if (random.nextBool() && heights.isNotEmpty) {
          final item = random.nextInt(heights.length);
          final h = 1 + random.nextInt(6);
          index.setMeasured(item, h);
          heights[item] = h;
        } else {
          final from = random.nextInt(heights.length + 1);
          final old = random.nextInt(heights.length - from + 1);
          final now = random.nextInt(1500);
          index.splice(from, old, now);
          heights = [
            ...heights.take(from),
            ...List.filled(now, 3),
            ...heights.skip(from + old),
          ];
        }
        expect(index.count, heights.length);
        expect(index.totalRows, heights.fold(0, (a, b) => a + b));
        var row = 0;
        for (var item = 0; item < heights.length; item += 97) {
          row = heights.take(item).fold(0, (a, b) => a + b);
          expect(index.rowOf(item), row, reason: 'rowOf($item)');
          expect(index.heightOf(item), heights[item]);
          expect(index.itemAtRow(row + heights[item] - 1), (
            item: item,
            rowInItem: heights[item] - 1,
          ));
        }
      }
    }
  });
}
