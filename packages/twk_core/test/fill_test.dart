import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/fill.dart';
import 'package:twk_core/src/surface.dart' show kBlank;

void main() {
  test('fillU32 / fillI32 == naive loop for every length and offset', () {
    for (var len = 0; len <= 300; len++) {
      for (final start in const <int>[0, 1, 7, 33]) {
        final a = Uint32List(start + len + 5)..fillRange(0, start + len + 5, 7);
        final b = Int32List(start + len + 5)..fillRange(0, start + len + 5, 7);
        fillU32(a, start, start + len, 0xABCDEF);
        fillI32(b, start, start + len, -3);
        for (var i = 0; i < a.length; i++) {
          final inside = i >= start && i < start + len;
          expect(
            a[i],
            inside ? 0xABCDEF : 7,
            reason: 'u32 len=$len start=$start i=$i',
          );
          expect(
            b[i],
            inside ? -3 : 7,
            reason: 'i32 len=$len start=$start i=$i',
          );
        }
      }
    }
  });

  test('runEndU32 == naive scan for every start/end/run position', () {
    for (var n = 0; n <= 40; n++) {
      for (var diffAt = 0; diffAt <= n; diffAt++) {
        final a = Uint32List(n)..fillRange(0, n, 5);
        if (diffAt < n) {
          a[diffAt] = 6;
        }
        final a64 = view64(a);
        for (var start = 0; start <= n; start++) {
          for (var end = start; end <= n; end++) {
            var want = start;
            while (want < end && a[want] == 5) {
              want++;
            }
            expect(
              runEndU32(a, a64, start, end, 5),
              want,
              reason: 'n=$n diffAt=$diffAt start=$start end=$end',
            );
          }
        }
      }
    }
  });

  test('firstDiffU32 / lastDiffU32 == naive scans', () {
    for (var len = 0; len <= 40; len++) {
      for (var d1 = -1; d1 < len; d1++) {
        for (var d2 = d1; d2 < len; d2++) {
          final a = Uint32List(len + 3)..fillRange(0, len + 3, 9);
          final b = Uint32List(len + 3)..fillRange(0, len + 3, 9);
          if (d1 >= 0) {
            b[1 + d1] = 1; // differences at d1 and d2 (relative to start 1)
            b[1 + d2] = 1;
          }
          for (final start in const <int>[1, 2]) {
            final end = 1 + len;
            if (start > end) {
              continue;
            }
            var first = end;
            var last = start;
            for (var i = start; i < end; i++) {
              if (a[i] != b[i]) {
                first = first == end ? i : first;
                last = i + 1;
              }
            }
            final reason = 'len=$len d1=$d1 d2=$d2 start=$start';
            expect(
              firstDiffU32(a, view64(a), b, view64(b), start, end),
              first,
              reason: reason,
            );
            expect(
              lastDiffU32(a, view64(a), b, view64(b), start, end),
              last,
              reason: reason,
            );
          }
        }
      }
    }
  });

  test('equalRangeU32 == naive compare', () {
    for (var n = 0; n <= 24; n++) {
      for (var diffAt = -1; diffAt < n; diffAt++) {
        final a = Uint32List(n)..fillRange(0, n, 9);
        final b = Uint32List(n)..fillRange(0, n, 9);
        if (diffAt >= 0) {
          b[diffAt] = 8;
        }
        for (var start = 0; start <= n; start++) {
          for (var end = start; end <= n; end++) {
            final want = diffAt < start || diffAt >= end;
            expect(
              equalRangeU32(a, view64(a), b, view64(b), start, end),
              want,
              reason: 'n=$n diffAt=$diffAt start=$start end=$end',
            );
          }
        }
      }
    }
  });

  // The unchecked helpers against a checked loop of their own, on random
  // rows of every length 0..130, every start and end offset, equal and
  // differing rows (a difference at a random place, ties at the edges).
  group('unchecked row helpers == a plain checked loop', () {
    final rnd = Random(7);

    /// four lists of [n] cells, [b]/[d] styles, mostly equal to each other
    /// and to a small alphabet so that equal runs of every length occur
    List<Uint32List> lists(int n, {int alphabet = 3}) {
      final a = Uint32List(n);
      final b = Uint32List(n);
      final c = Uint32List(n);
      final d = Uint32List(n);
      for (var i = 0; i < n; i++) {
        a[i] = c[i] = rnd.nextInt(alphabet) == 0 ? kBlank : 0x41;
        b[i] = d[i] = rnd.nextInt(alphabet);
      }
      // a few differences
      for (var k = rnd.nextInt(3); k > 0 && n > 0; k--) {
        final i = rnd.nextInt(n);
        if (rnd.nextBool()) {
          c[i] ^= 0x100;
        } else {
          d[i] ^= 1;
        }
      }
      return [a, b, c, d];
    }

    test(
      'firstDiffCellsU32 stops at the first cell either list differs in',
      () {
        for (var n = 0; n <= 130; n++) {
          final l = lists(n);
          final v = [for (final x in l) view64(x)];
          for (var start = 0; start <= n; start++) {
            for (var end = start; end <= n; end++) {
              var want = start;
              while (want < end &&
                  l[0][want] == l[2][want] &&
                  l[1][want] == l[3][want]) {
                want++;
              }
              expect(
                firstDiffCellsU32(
                  l[0],
                  v[0],
                  l[1],
                  v[1],
                  l[2],
                  v[2],
                  l[3],
                  v[3],
                  start,
                  end,
                ),
                want,
                reason: 'n=$n start=$start end=$end',
              );
            }
          }
        }
      },
    );

    test('firstDiffU32 / lastDiffU32 / equalCellsU32 on random rows', () {
      for (var n = 0; n <= 130; n++) {
        final l = lists(n);
        final v = [for (final x in l) view64(x)];
        for (var start = 0; start <= n; start++) {
          for (var end = start; end <= n; end++) {
            var first = start;
            while (first < end && l[0][first] == l[2][first]) {
              first++;
            }
            var last = end;
            while (last > start && l[0][last - 1] == l[2][last - 1]) {
              last--;
            }
            final same =
                first == end &&
                () {
                  for (var i = start; i < end; i++) {
                    if (l[1][i] != l[3][i]) {
                      return false;
                    }
                  }
                  return true;
                }();
            final r = 'n=$n start=$start end=$end';
            expect(
              firstDiffU32(l[0], v[0], l[2], v[2], start, end),
              first,
              reason: r,
            );
            expect(
              lastDiffU32(l[0], v[0], l[2], v[2], start, end),
              last,
              reason: r,
            );
            expect(
              equalCellsU32(
                l[0],
                v[0],
                l[1],
                v[1],
                l[2],
                v[2],
                l[3],
                v[3],
                start,
                end,
              ),
              same,
              reason: r,
            );
          }
        }
      }
    });

    test('blankRunEndU32 stops at the first cell off the blank run', () {
      const s = 3;
      const f = 5;
      for (var n = 0; n <= 40; n++) {
        for (var at = -1; at < n; at += 1 + rnd.nextInt(4)) {
          final a = Uint32List(n)..fillRange(0, n, kBlank);
          final b = Uint32List(n)..fillRange(0, n, s);
          final c = Uint32List(n)..fillRange(0, n, kBlank);
          final d = Uint32List(n)..fillRange(0, n, f);
          if (at >= 0) {
            switch (rnd.nextInt(4)) {
              case 0:
                a[at] = 0x41;
              case 1:
                b[at] = s + 1;
              case 2:
                c[at] = 0x41;
              default:
                d[at] = f + 1;
            }
          }
          final v = [view64(a), view64(b), view64(c), view64(d)];
          for (var start = 0; start <= n; start++) {
            for (var end = start; end <= n; end += 1 + rnd.nextInt(3)) {
              var want = start;
              while (want < end &&
                  a[want] == kBlank &&
                  c[want] == kBlank &&
                  b[want] == s &&
                  d[want] == f) {
                want++;
              }
              final got = blankRunEndU32(
                a,
                v[0],
                b,
                v[1],
                c,
                v[2],
                d,
                v[3],
                start,
                end,
                kBlank,
                s,
                f,
              );
              // an odd start that differs stops there, as the scan does; an
              // even one may stop at the pair that holds the cell, which is
              // what the caller's scalar tail finishes
              expect(
                got,
                lessThanOrEqualTo(want),
                reason: 'n=$n at=$at start=$start end=$end',
              );
              expect(got, greaterThanOrEqualTo(start));
              for (var i = start; i < got; i++) {
                expect(
                  a[i] == kBlank && c[i] == kBlank && b[i] == s && d[i] == f,
                  isTrue,
                  reason: 'skipped a differing cell $i (n=$n at=$at)',
                );
              }
              // what remains is at most one cell of the pair to the scalar tail
              expect(
                want - got,
                lessThan(2),
                reason: 'n=$n at=$at start=$start end=$end',
              );
            }
          }
        }
      }
    });

    test('shiftCostU32 == a checked count of the shifted compare', () {
      for (final exact in const [false, true]) {
        for (var n = 1; n <= 40; n++) {
          for (var trial = 0; trial < 20; trial++) {
            final l = lists(n + 16, alphabet: 2);
            // a front that is the surface shifted, with some noise
            for (var i = 0; i < l[2].length; i++) {
              if (rnd.nextInt(4) == 0) {
                l[2][i] = rnd.nextBool() ? kBlank : 0x42;
              }
              if (rnd.nextInt(5) == 0) {
                l[3][i] = rnd.nextInt(3);
              }
            }
            final delta = rnd.nextInt(17) - 8;
            final start = delta < 0 ? -delta : 0;
            final end = n + start;
            final bestCost = 1 + rnd.nextInt(30);
            final out = Int32List(1);
            const cost = 6;
            var i = start;
            // the checked reference stops where the helper does too: a blank
            // of another style is the caller's to count
            var wantStop = end;
            var wantCost = cost;
            while (i < end && wantCost < bestCost) {
              final cell = l[0][i];
              final from = l[2][i + delta];
              if (cell != from) {
                wantCost = exact && from != kBlank ? bestCost : wantCost + 1;
              } else if (l[1][i] != l[3][i + delta]) {
                if (cell == kBlank) {
                  wantStop = i;
                  break;
                }
                wantCost = exact ? bestCost : wantCost + 1;
              }
              i++;
            }
            if (wantStop == end) {
              wantStop = i;
            }
            final got = shiftCostU32(
              l[0],
              l[1],
              l[2],
              l[3],
              start,
              end,
              delta,
              cost,
              bestCost,
              exact,
              out,
            );
            expect(
              got,
              wantStop,
              reason: 'n=$n delta=$delta exact=$exact best=$bestCost',
            );
            expect(out[0], wantCost);
          }
        }
      }
    });

    test('fillCellsU32 fills both lists for every length and offset', () {
      for (var len = 0; len <= 130; len++) {
        for (final start in const [0, 1, 5, 32, 33]) {
          final n = start + len + 3;
          final cells = Uint32List(n)..fillRange(0, n, 7);
          final sty = Uint32List(n)..fillRange(0, n, 8);
          fillCellsU32(cells, sty, start, start + len, 0xABCD, 0x1234);
          for (var i = 0; i < n; i++) {
            final inside = i >= start && i < start + len;
            expect(cells[i], inside ? 0xABCD : 7, reason: 'len=$len i=$i');
            expect(sty[i], inside ? 0x1234 : 8, reason: 'len=$len i=$i');
          }
        }
      }
    });

    test('storeWideU32 writes the two cells and nothing else', () {
      for (var i = 0; i < 6; i++) {
        final cells = Uint32List(8)..fillRange(0, 8, 1);
        final sty = Uint32List(8)..fillRange(0, 8, 2);
        storeWideU32(cells, sty, i, 0x4E2D, 0x99, 9);
        for (var j = 0; j < 8; j++) {
          expect(cells[j], j == i ? 0x4E2D : (j == i + 1 ? 0x99 : 1));
          expect(sty[j], j == i || j == i + 1 ? 9 : 2);
        }
      }
    });
  });
}
