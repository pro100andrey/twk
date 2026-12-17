import 'package:test/test.dart';
import 'package:twk_core/src/cell_pixels.dart';
import 'package:twk_core/twk_core.dart' as api;

void main() {
  test('a cell size is above 0 and at most 0xffff', () {
    expect(maxCellPixels, 0xffff);
    expect(isCellPixels(0), isFalse);
    expect(isCellPixels(-1), isFalse);
    expect(isCellPixels(1), isTrue);
    expect(isCellPixels(0xffff), isTrue);
    expect(isCellPixels(0x10000), isFalse);
    expect(api.isCellPixels(7), isTrue);
  });

  test('cellPixelsOver divides, and gives 0 for no cell size', () {
    expect(cellPixelsOver(800, 80), 10);
    expect(cellPixelsOver(79, 80), 0);
    expect(cellPixelsOver(0x10000 * 2, 2), 0);
    expect(cellPixelsOver(0xffff * 2, 2), 0xffff);
  });

  test('the notifier tells a size once, and nothing once closed', () async {
    final n = CellPixelsNotifier();
    final told = <(int, int)?>[];
    final sub = n.changes.listen(told.add);
    n
      ..start((1, 2))
      ..tell((1, 2), closed: false)
      ..tell((3, 4), closed: false)
      ..tell((3, 4), closed: false)
      ..tell(null, closed: true)
      ..tell((5, 6), closed: false);
    await pumpEventQueue();
    expect(told, [(3, 4), (5, 6)]);
    await n.close();
    await sub.cancel();
  });
}
