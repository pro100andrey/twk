// The keyed items a ListView takes to their new indexes when the list is
// rearranged: each keeps its State (and so its identity) and the list shows
// them in the new order, whatever the walk over the live items that finds
// them by key.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_test/twk_test.dart';

import 'list_view_test.dart' show Tally;

void main() {
  testTwk('a rearranged keyed list keeps every item that stays, in the new '
      'order, and builds only those that are new', (t) async {
    final log = <String>[];
    final keys = [for (var i = 0; i < 6; i++) 'k$i'];
    Widget view() => ListView.builder(
      itemCount: keys.length,
      itemBuilder: (_, i) => Tally(keys[i], log, key: ValueKey(keys[i])),
    );
    await t.pumpWidget(view(), size: (20, 6));
    expect(t.lines, keys);
    expect(log, [for (final k in keys) '+$k']);
    log.clear();

    // reversed: every item moves
    keys.setAll(0, keys.reversed.toList());
    await t.pumpWidget(view());
    expect(t.lines, ['k5', 'k4', 'k3', 'k2', 'k1', 'k0']);
    expect(log, isEmpty);

    // rotated, one scrolled out (kept) and one new among them
    keys
      ..removeAt(2)
      ..add(keys.removeAt(0))
      ..insert(1, 'new');
    await t.pumpWidget(view());
    expect(t.lines, ['k4', 'new', 'k2', 'k1', 'k0', 'k5']);
    expect(log, ['+new']);
    log.clear();

    // swapped ends: the keys of the first and the last trade places
    final first = keys.first;
    keys
      ..[0] = keys.last
      ..[keys.length - 1] = first;
    await t.pumpWidget(view());
    expect(t.lines, ['k5', 'new', 'k2', 'k1', 'k0', 'k4']);
    expect(log, isEmpty);
  });

  testTwk('an item of no key does not take the place of a keyed one that '
      'moved', (t) async {
    final log = <String>[];
    final keys = <String?>['a', null, 'b', null, 'c'];
    Widget view() => ListView.builder(
      itemCount: keys.length,
      itemBuilder: (_, i) => Tally(
        keys[i] ?? 'n$i',
        log,
        key: keys[i] == null ? null : ValueKey(keys[i]),
      ),
    );
    await t.pumpWidget(view(), size: (20, 5));
    expect(log, ['+a', '+n1', '+b', '+n3', '+c']);
    log.clear();
    keys.setAll(0, ['c', null, 'a', null, 'b']);
    await t.pumpWidget(view());
    expect(t.lines, ['c', 'n1', 'a', 'n3', 'b']);
    expect(log, isEmpty);
  });

  testTwk(
    'uniform +1 and -1 shifts reuse shifted keyed items without rebuilds',
    (
      t,
    ) async {
      final log = <String>[];
      var keys = [for (var i = 0; i < 8; i++) 'k$i'];
      Widget view() => ListView.builder(
        cacheExtent: 0,
        maxKept: 0,
        itemCount: keys.length,
        itemBuilder: (_, i) => Tally(keys[i], log, key: ValueKey(keys[i])),
      );
      await t.pumpWidget(view(), size: (20, 8));
      expect(t.lines, keys);
      log.clear();

      // Fixed-cap shift: oldest dropped, newest appended (`shiftHint == -1`).
      keys = [...keys.skip(1), 'k8'];
      await t.pumpWidget(view());
      expect(t.lines, keys);
      expect(log, ['+k8', '-k0']);
      log.clear();

      // Prepend at front keeping window size: shifts k1..k7 down by +1.
      keys = ['pre', ...keys.take(7)];
      await t.pumpWidget(view());
      expect(t.lines, keys);
      expect(log, ['+pre', '-k8']);
    },
  );

  testTwk('shift lock falls back to unclaimed lookup on mid-window reorder', (
    t,
  ) async {
    final log = <String>[];
    var keys = [for (var i = 0; i < 12; i++) 'k$i'];
    Widget view() => ListView.builder(
      maxKept: 0,
      itemCount: keys.length,
      itemBuilder: (_, i) => Tally(keys[i], log, key: ValueKey(keys[i])),
    );
    await t.pumpWidget(view(), size: (20, 12));
    log.clear();

    // Uniform -1 shift on head (`k1..k5`), then reorder mid-window, insert,
    // and drop.
    keys = ['k1', 'k2', 'k3', 'k4', 'k5', 'k9', 'ins', 'k7', 'k8', 'k6', 'k10'];
    await t.pumpWidget(view());
    expect(t.lines.take(11).toList(), keys);
    expect(log, ['+ins', '-k0', '-k11']);
  });

  testTwk('small unclaimed tail (<= 4) handles both hit and miss without map', (
    t,
  ) async {
    final log = <String>[];
    var keys = [for (var i = 0; i < 10; i++) 'k$i'];
    Widget view() => ListView.builder(
      maxKept: 0,
      itemCount: keys.length,
      itemBuilder: (_, i) => Tally(keys[i], log, key: ValueKey(keys[i])),
    );
    await t.pumpWidget(view(), size: (20, 10));
    log.clear();

    // Keep 7 in place, leaving 3 unclaimed (`<= 4`), and swap two of them.
    keys = ['k0', 'k1', 'k2', 'k3', 'k4', 'k5', 'k6', 'k9', 'k8', 'fresh'];
    await t.pumpWidget(view());
    expect(t.lines, keys);
    expect(log, ['+fresh', '-k7']);
  });

  testTwk('viewports wider than 512 items still match moved keys via map', (
    t,
  ) async {
    final log = <String>[];
    var keys = [for (var i = 0; i < 520; i++) 'k$i'];
    Widget view() => ListView.builder(
      cacheExtent: 0,
      itemCount: keys.length,
      itemBuilder: (_, i) => Tally(keys[i], log, key: ValueKey(keys[i])),
    );
    await t.pumpWidget(view(), size: (20, 520));
    log.clear();

    keys = keys.reversed.toList();
    await t.pumpWidget(view());
    expect(t.lines.first, 'k519');
    expect(t.lines.last, 'k0');
    expect(log, isEmpty);
  });

  testTwk('GlobalKey rescue and itemCount shrink keep bounds coherent', (
    t,
  ) async {
    final log = <String>[];
    final rescued = GlobalKey();
    var moveOut = false;
    var count = 6;
    Widget buildTree() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (moveOut) Tally('k2', log, key: rescued),
        Expanded(
          child: ListView.builder(
            maxKept: 0,
            itemCount: count,
            itemBuilder: (_, i) => Tally(
              'k$i',
              log,
              key: i == 2 && !moveOut ? rescued : ValueKey('k$i'),
            ),
          ),
        ),
      ],
    );

    await t.pumpWidget(buildTree(), size: (20, 8));
    log.clear();

    // Reparent k2 out of the ListView via GlobalKey (`_lost` / `removeElement`).
    moveOut = true;
    await t.pumpWidget(buildTree());
    expect(t.lines.first, 'k2');

    // Shrink itemCount partially, then to 0 (`trimTo` / `clear`).
    count = 3;
    await t.pumpWidget(buildTree());
    count = 0;
    await t.pumpWidget(buildTree());
    expect(t.lines.first, 'k2');
  });
}
