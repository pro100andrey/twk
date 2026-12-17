import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/fill.dart';
import 'package:twk_core/src/surface.dart' show kBlank, packCell;

void main() {
  test('fillI32 == naive loop for every length and offset', () {
    for (var len = 0; len <= 300; len++) {
      for (final start in const <int>[0, 1, 7, 33]) {
        final b = Int32List(start + len + 5)..fillRange(0, start + len + 5, 7);
        fillI32(b, start, start + len, -3);
        for (var i = 0; i < b.length; i++) {
          final inside = i >= start && i < start + len;
          expect(b[i], inside ? -3 : 7, reason: 'len=$len start=$start i=$i');
        }
      }
    }
  });

  test('fillU64 == naive loop for every length and offset', () {
    final word = packCell(0x89ABCD, 0x12345);
    for (var len = 0; len <= 300; len++) {
      for (final start in const <int>[0, 1, 7, 33]) {
        final a = Uint64List(start + len + 5)..fillRange(0, start + len + 5, 7);
        fillU64(a, start, start + len, word);
        for (var i = 0; i < a.length; i++) {
          final inside = i >= start && i < start + len;
          expect(a[i], inside ? word : 7, reason: 'len=$len start=$start i=$i');
        }
      }
    }
  });

  // The unchecked helpers against a checked loop of their own, on random
  // rows of every length 0..130, every start and end offset, equal and
  // differing rows (a difference at a random place, ties at the edges).
  group('unchecked word helpers == a plain checked loop', () {
    final rnd = Random(7);

    /// two lists of [n] cell words, mostly equal, over a small alphabet so
    /// that equal runs of every length occur
    (Uint64List, Uint64List) lists(int n, {int alphabet = 3}) {
      final a = Uint64List(n);
      final c = Uint64List(n);
      for (var i = 0; i < n; i++) {
        final glyph = rnd.nextInt(alphabet) == 0 ? kBlank : 0x41;
        a[i] = c[i] = packCell(glyph, rnd.nextInt(alphabet));
      }
      for (var k = rnd.nextInt(3); k > 0 && n > 0; k--) {
        final i = rnd.nextInt(n);
        c[i] ^= rnd.nextBool() ? 0x100 : 1 << 32;
      }
      return (a, c);
    }

    test('firstDiffW / lastDiffW / equalRangeW on random rows', () {
      for (var n = 0; n <= 130; n++) {
        final (a, c) = lists(n);
        for (var start = 0; start <= n; start++) {
          for (var end = start; end <= n; end++) {
            var first = start;
            while (first < end && a[first] == c[first]) {
              first++;
            }
            var last = end;
            while (last > start && a[last - 1] == c[last - 1]) {
              last--;
            }
            final why = 'n=$n start=$start end=$end';
            expect(firstDiffW(a, c, start, end), first, reason: why);
            expect(lastDiffW(a, c, start, end), last, reason: why);
            expect(equalRangeW(a, c, start, end), first == end, reason: why);
          }
        }
      }
    });

    test('blankRunEndW stops at the first cell off the blank run', () {
      final wa = packCell(kBlank, 2);
      final wc = packCell(kBlank, 5);
      for (var n = 0; n <= 70; n++) {
        for (final at in <int>[-1, 0, n ~/ 2, n - 1]) {
          final a = Uint64List(n)..fillRange(0, n, wa);
          final c = Uint64List(n)..fillRange(0, n, wc);
          if (at >= 0 && at < n) {
            (rnd.nextBool() ? a : c)[at] ^= 1;
          }
          for (var start = 0; start <= n; start++) {
            for (var end = start; end <= n; end++) {
              var want = start;
              while (want < end && a[want] == wa && c[want] == wc) {
                want++;
              }
              expect(
                blankRunEndW(a, c, start, end, wa, wc),
                want,
                reason: 'n=$n at=$at start=$start end=$end',
              );
            }
          }
        }
      }
    });

    test('shiftCostW == a checked count of the shifted compare', () {
      final out = Int32List(1);
      for (var n = 1; n <= 40; n++) {
        for (var round = 0; round < 12; round++) {
          final (a, c) = lists(n + 8, alphabet: 2 + rnd.nextInt(3));
          for (final delta in const <int>[-3, -1, 0, 1, 4]) {
            for (final exact in const <bool>[false, true]) {
              const start = 3;
              final end = start + n;
              final best = 1 + rnd.nextInt(n + 2);
              final from = rnd.nextInt(2);
              // the plain loop
              var i = start;
              var cost = from;
              while (i < end && cost < best) {
                final wa = a[i];
                final wc = c[i + delta];
                if (wa != wc) {
                  final cell = wa & 0xFFFFFFFF;
                  final src = wc & 0xFFFFFFFF;
                  if (cell != src) {
                    cost = exact && src != kBlank ? best : cost + 1;
                  } else if (cell == kBlank) {
                    break;
                  } else {
                    cost = exact ? best : cost + 1;
                  }
                }
                i++;
              }
              final stop = shiftCostW(
                a,
                c,
                start,
                end,
                delta,
                from,
                best,
                exact,
                out,
              );
              final why = 'n=$n delta=$delta exact=$exact best=$best';
              expect(stop, i, reason: why);
              expect(out[0], cost, reason: why);
            }
          }
        }
      }
    });

    test('storeWideW writes the two cells and nothing else', () {
      final a = Uint64List(6)..fillRange(0, 6, 9);
      storeWideW(a, 2, 0x4F60, 0x2000, 5);
      expect(a.toList(), [
        9,
        9,
        packCell(0x4F60, 5),
        packCell(0x2000, 5),
        9,
        9,
      ]);
    });

    test('fillGlyphW sets the glyph and keeps the style', () {
      final a = Uint64List.fromList([
        for (var i = 0; i < 8; i++) packCell(i, i),
      ]);
      fillGlyphW(a, 2, 6, 0x41);
      expect(a.toList(), [
        for (var i = 0; i < 8; i++) packCell(i >= 2 && i < 6 ? 0x41 : i, i),
      ]);
    });

    test('styleRunEndW stops at the first cell of another style', () {
      for (var n = 0; n <= 40; n++) {
        for (final at in <int>[-1, 0, n ~/ 2, n - 1]) {
          final a = Uint64List.fromList([
            for (var i = 0; i < n; i++) packCell(0x41 + i, 5),
          ]);
          if (at >= 0 && at < n) {
            a[at] = packCell(0x41 + at, 6);
          }
          for (var start = 0; start <= n; start++) {
            for (var end = start; end <= n; end++) {
              var want = start;
              while (want < end && a[want] >>> 32 == 5) {
                want++;
              }
              expect(
                styleRunEndW(a, start, end, 5),
                want,
                reason: 'n=$n at=$at start=$start end=$end',
              );
            }
          }
        }
      }
    });

    test('fillStylesW sets the styles of a range and keeps the glyphs', () {
      for (var n = 0; n <= 40; n++) {
        final a = Uint64List.fromList([
          for (var i = 0; i < n + 6; i++) packCell(0x41 + i, i),
        ]);
        fillStylesW(a, 2, 2 + n, 0xFFFFFF);
        for (var i = 0; i < n + 6; i++) {
          final inside = i >= 2 && i < 2 + n;
          expect(a[i] & 0xFFFFFFFF, 0x41 + i, reason: 'n=$n glyph $i');
          expect(a[i] >>> 32, inside ? 0xFFFFFF : i, reason: 'n=$n style $i');
        }
      }
    });

    test('copyStylesOutW and copyStylesInW move the styles and no glyphs', () {
      for (var n = 0; n <= 40; n++) {
        final words = Uint64List.fromList([
          for (var i = 0; i < n + 6; i++) packCell(0x41 + i, 10 + i),
        ]);
        final out = Uint32List(n + 6);
        copyStylesOutW(words, 2, out, 1, n);
        for (var i = 0; i < n + 6; i++) {
          expect(out[i], i >= 1 && i < 1 + n ? 10 + i + 1 : 0, reason: '$n $i');
        }
        final dst = Uint64List.fromList([
          for (var i = 0; i < n + 6; i++) packCell(0x61 + i, 0),
        ]);
        copyStylesInW(dst, 3, out, 1, n);
        for (var i = 0; i < n + 6; i++) {
          expect(dst[i] & 0xFFFFFFFF, 0x61 + i, reason: 'n=$n glyph $i');
          expect(dst[i] >>> 32, i >= 3 && i < 3 + n ? 10 + i - 3 + 2 : 0);
        }
      }
    });

    test('splitWordsOutW and joinWordsInW move whole cells', () {
      for (var n = 0; n <= 40; n++) {
        final words = Uint64List.fromList([
          for (var i = 0; i < n + 6; i++) packCell(0x41 + i, 10 + i),
        ]);
        final glyphs = Uint32List(n + 6);
        final styles = Uint32List(n + 6);
        splitWordsOutW(words, 2, glyphs, styles, 1, n);
        for (var i = 0; i < n + 6; i++) {
          final inside = i >= 1 && i < 1 + n;
          expect(glyphs[i], inside ? 0x41 + i + 1 : 0, reason: 'n=$n $i');
          expect(styles[i], inside ? 10 + i + 1 : 0, reason: 'n=$n $i');
        }
        final dst = Uint64List(n + 6);
        joinWordsInW(dst, 3, glyphs, styles, 1, n);
        for (var i = 0; i < n + 6; i++) {
          final inside = i >= 3 && i < 3 + n;
          expect(
            dst[i],
            inside ? packCell(0x41 + i - 3 + 2, 10 + i - 3 + 2) : 0,
            reason: 'n=$n $i',
          );
        }
      }
    });
  });
}
