// The opaque run of Canvas's row placer, and the range its entries check.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/canvas.dart';
import 'package:twk_core/src/style.dart';
import 'package:twk_core/src/surface.dart';

void main() {
  group('placeOpaque', () {
    // Reference: the checked loop it replaced.
    int reference(
      Uint32List g,
      int j,
      int lim,
      Uint32List cells,
      Uint32List sty,
      int c,
      int opaque,
    ) {
      var k = j;
      var x = c;
      while (k < lim) {
        final glyph = g[k];
        if ((glyph & kWide) != 0 || (cells[x] & (kWide | kCont)) != 0) {
          break;
        }
        sty[x] = opaque;
        cells[x] = glyph;
        x++;
        k++;
      }
      return k;
    }

    final g = Uint32List.fromList([0x61, 0x62, 0x63, 0x64]);

    void both(
      String what,
      Uint32List start,
      int j,
      int lim,
      int c,
      int expectStop,
    ) {
      final ca = Uint32List.fromList(start);
      final cb = Uint32List.fromList(start);
      final sa = Uint32List(start.length);
      final sb = Uint32List(start.length);
      final a = placeOpaque(g, j, lim, ca, sa, c, 7);
      final b = reference(g, j, lim, cb, sb, c, 7);
      expect(a, expectStop, reason: '$what: stop');
      expect(a, b, reason: '$what: stop as the reference');
      expect(ca, cb, reason: '$what: cells');
      expect(sa, sb, reason: '$what: styles');
    }

    test('writes narrow glyphs up to the limit', () {
      both('all', Uint32List(6), 0, 4, 1, 4);
      both('from the middle', Uint32List(6), 2, 4, 0, 4);
      both('empty', Uint32List(6), 2, 2, 0, 2);
    });

    test('stops at the right half of a wide glyph in the cells', () {
      final cells = Uint32List(6)..[2] = 0x4F60 | kWide;
      cells[3] = kCont;
      both('on the half', cells, 0, 4, 1, 1);
      final cont = Uint32List(6)..[1] = kCont;
      both('first cell', cont, 0, 4, 1, 0);
    });

    test('stops at a wide glyph of the run, leaving its cell alone', () {
      final wide = Uint32List.fromList([0x61, 0x4F60 | kWide, 0x63, 0x64]);
      final ca = Uint32List(6);
      final sa = Uint32List(6);
      final stop = placeOpaque(wide, 0, 4, ca, sa, 0, 7);
      expect(stop, 1);
      expect(ca.sublist(0, 3), [0x61, 0, 0]);
      expect(sa.sublist(0, 3), [7, 0, 0]);
    });

    test('writes the last column of the row', () {
      final cells = Uint32List(4);
      final sty = Uint32List(4);
      expect(placeOpaque(g, 0, 4, cells, sty, 0, 7), 4);
      expect(cells, g);
      expect(sty, [7, 7, 7, 7]);
      expect(placeOpaque(g, 3, 4, cells, sty, 3, 9), 4);
      expect(sty[3], 9);
    });
  });

  group('a run of a buffer', () {
    late Canvas cv;
    late Uint32List g;
    late int style;
    setUp(() {
      final styles = StyleTable();
      cv = Canvas(Surface(10, 2), styles, GlyphTable());
      g = cv.shape('abcd').glyphs;
      style = styles.pen(const Pen(fg: Color.red));
    });

    // The range is checked by the entries for real, not by an assert: the
    // loop below them reads without checks, and asserts are gone in release.
    test('runRange with an out-of-range start or end throws a RangeError', () {
      expect(() => cv.runRange(0, 0, g, -1, 2, style), throwsRangeError);
      expect(
        () => cv.runRange(0, 0, g, 0, g.length + 1, style),
        throwsRangeError,
      );
      expect(() => cv.runRange(0, 0, g, 3, 2, style), throwsRangeError);
      expect(
        () => cv.runRange(0, 0, g, g.length + 1, g.length + 1, style),
        throwsRangeError,
      );
    });

    test('runRangeStyled with an out-of-range start or end throws as well', () {
      const id = StyleId.base;
      expect(() => cv.runRangeStyled(0, 0, g, -1, 2, id), throwsRangeError);
      expect(
        () => cv.runRangeStyled(0, 0, g, 0, g.length + 1, id),
        throwsRangeError,
      );
      expect(() => cv.runRangeStyled(0, 0, g, 3, 2, id), throwsRangeError);
    });

    test('a range outside the clip rows is checked too', () {
      expect(
        () => cv.runRange(0, 5, g, 0, g.length + 1, style),
        throwsRangeError,
      );
    });
  });
}
