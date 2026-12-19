// The scroll search's inner scan, against the checked loop it replaced.
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/presenter.dart';

/// (gain, top, bottom) as `_detectScroll` kept them before the scan was a
/// function of its own; gain [bestGain] and rows (-1, -1) where nothing beat
/// it.
(int, int, int) reference(
  Int64List hb,
  Int64List hf,
  Uint8List used,
  int h,
  int s,
  int dir,
  int bestGain,
) {
  var best = bestGain;
  var top = -1;
  var bottom = -1;
  var runStart = -1;
  var gain = 0;
  final yFrom = dir > 0 ? 0 : s;
  final yTo = dir > 0 ? h - s : h;
  for (var y = yFrom; y <= yTo; y++) {
    final src = y + dir * s;
    final match = y < yTo && used[y] == 0 && used[src] == 0 && hb[y] == hf[src];
    if (match) {
      if (runStart < 0) {
        runStart = y;
        gain = 0;
      }
      if (hb[y] != hf[y]) {
        gain++;
      }
    } else if (runStart >= 0) {
      if (gain > best) {
        best = gain;
        if (dir > 0) {
          top = runStart;
          bottom = y + s;
        } else {
          top = runStart - s;
          bottom = y;
        }
      }
      runStart = -1;
    }
  }
  return (best, top, bottom);
}

void check(
  Int64List hb,
  Int64List hf,
  Uint8List used,
  int h,
  int s,
  int dir,
  int bestGain,
) {
  final run = Int64List(2)..[0] = -1;
  run[1] = -1;
  final got = bestRun(hb, hf, used, h, s, dir, bestGain, run);
  final want = reference(hb, hf, used, h, s, dir, bestGain);
  final at = 'h=$h s=$s dir=$dir bestGain=$bestGain';
  expect((got, run[0], run[1]), want, reason: at);
}

void main() {
  group('bestRun', () {
    test('a run of the first row to the last takes all of them', () {
      // back[y] == front[y + 1] for every y < h - 1: content moved up by 1
      const h = 6;
      final hf = Int64List.fromList([for (var y = 0; y < h; y++) 100 + y]);
      final hb = Int64List.fromList([for (var y = 0; y < h; y++) 101 + y]);
      final run = Int64List(2);
      final gain = bestRun(hb, hf, Uint8List(h), h, 1, 1, 0, run);
      // the last back row (106) matches nothing: rows [0, 5) match, and the
      // run's rows reach the front's [1, 6)
      expect(gain, 5);
      expect((run[0], run[1]), (0, 6));
      check(hb, hf, Uint8List(h), h, 1, 1, 0);
    });

    test('content moved down reaches row h - 1 and starts at row 0', () {
      const h = 6;
      final hf = Int64List.fromList([for (var y = 0; y < h; y++) 100 + y]);
      final hb = Int64List.fromList([for (var y = 0; y < h; y++) 99 + y]);
      final run = Int64List(2);
      final gain = bestRun(hb, hf, Uint8List(h), h, 1, -1, 0, run);
      expect(gain, 5);
      expect((run[0], run[1]), (0, 6));
      check(hb, hf, Uint8List(h), h, 1, -1, 0);
    });

    test('a gain that only ties the best so far does not replace it', () {
      const h = 6;
      final hf = Int64List.fromList([for (var y = 0; y < h; y++) 100 + y]);
      final hb = Int64List.fromList([for (var y = 0; y < h; y++) 101 + y]);
      final run = Int64List.fromList([-7, -9]);
      expect(bestRun(hb, hf, Uint8List(h), h, 1, 1, 5, run), 5);
      expect(run, [-7, -9]);
      check(hb, hf, Uint8List(h), h, 1, 1, 5);
      expect(bestRun(hb, hf, Uint8List(h), h, 1, 1, 4, run), 5);
      expect((run[0], run[1]), (0, 6));
    });

    test('rows already used split a run and are never part of one', () {
      const h = 8;
      final hf = Int64List.fromList([for (var y = 0; y < h; y++) 100 + y]);
      final hb = Int64List.fromList([for (var y = 0; y < h; y++) 101 + y]);
      final used = Uint8List(h)..[3] = 1;
      check(hb, hf, used, h, 1, 1, 0);
      final run = Int64List(2);
      // row 3 and the row above it (its source is row 3) are out: rows 0..1
      // gain 2, rows 4..6 gain 3, and the front's rows [4, 8) are theirs
      expect(bestRun(hb, hf, used, h, 1, 1, 0, run), 3);
      expect((run[0], run[1]), (4, 8));
    });

    test('rows that did not change do not count as gain', () {
      const h = 6;
      final same = Int64List.fromList([for (var y = 0; y < h; y++) 5]);
      final run = Int64List(2);
      expect(bestRun(same, same, Uint8List(h), h, 2, 1, 0, run), 0);
      check(same, same, Uint8List(h), h, 2, 1, 0);
    });

    test('matches the checked loop on random hashes, shifts and edges', () {
      final rnd = Random(7);
      for (var n = 0; n < 4000; n++) {
        final h = 2 + rnd.nextInt(30);
        final hf = Int64List(h);
        final hb = Int64List(h);
        // few distinct values so runs, ties and false matches are common
        final values = 1 + rnd.nextInt(6);
        for (var y = 0; y < h; y++) {
          hf[y] = rnd.nextInt(values);
          hb[y] = rnd.nextInt(values);
        }
        if (rnd.nextBool()) {
          final s = 1 + rnd.nextInt(h - 1);
          final from = rnd.nextBool() ? 0 : rnd.nextInt(h);
          for (var y = from; y + s < h; y++) {
            hb[y] = hf[y + s];
          }
        }
        final used = Uint8List(h + rnd.nextInt(3));
        for (var k = rnd.nextInt(4); k > 0; k--) {
          used[rnd.nextInt(used.length)] = 1;
        }
        final s = 1 + rnd.nextInt(h - 1);
        for (final dir in [1, -1]) {
          check(hb, hf, used, h, s, dir, rnd.nextInt(4));
        }
      }
    });
  });
}
