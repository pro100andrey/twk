// The width and segmentation tables, and the bidi class table, which
// the core keeps as two-stage tables (a block number, then the byte in the
// block) and not one byte a code point: every code point 0..U+10FFFF
// answers what the generated ranges say, found the plain way.
import 'package:test/test.dart';
import 'package:twk_core/src/unicode/bidi_data.g.dart';
import 'package:twk_core/src/unicode/tables.g.dart';
import 'package:twk_core/src/unicode/unicode.dart';

/// The value of [cp] in the flat [start, end, value] triples [ranges] by a
/// plain linear walk, 0 where no range holds it.
int plain(List<int> ranges, int cp) {
  for (var i = 0; i < ranges.length; i += 3) {
    if (cp >= ranges[i] && cp <= ranges[i + 1]) {
      return ranges[i + 2];
    }
  }
  return 0;
}

/// Calls [check] with each code point and its value by [ranges], walking
/// the ranges once instead of searching them for each.
void forEveryCodePoint(
  List<int> ranges,
  void Function(int cp, int expected) check,
) {
  var r = 0;
  for (var cp = 0; cp <= 0x10FFFF; cp++) {
    while (r < ranges.length && ranges[r + 1] < cp) {
      r += 3;
    }
    check(cp, r < ranges.length && ranges[r] <= cp ? ranges[r + 2] : 0);
  }
}

void main() {
  test('widthProperty is the width ranges at every code point', () {
    forEveryCodePoint(widthRanges, (cp, expected) {
      if (widthProperty(cp) != expected) {
        fail(
          'U+${cp.toRadixString(16)}: ${widthProperty(cp)}, not $expected',
        );
      }
    });
  });

  test(
    'segmentationProperty is the segmentation ranges at every code point',
    () {
      forEveryCodePoint(segmentationRanges, (cp, expected) {
        if (segmentationProperty(cp) != expected) {
          fail(
            'U+${cp.toRadixString(16)}: ${segmentationProperty(cp)}, '
            'not $expected',
          );
        }
      });
    },
  );

  test('codePointWidth is the width class, ambiguous as set, at every code '
      'point', () {
    forEveryCodePoint(widthRanges, (cp, expected) {
      final c = expected & 3;
      for (final ambiguous in [1, 2]) {
        final want = c == 3 ? ambiguous : c;
        if (codePointWidth(cp, ambiguous) != want) {
          fail(
            'U+${cp.toRadixString(16)} with ambiguous width $ambiguous: '
            '${codePointWidth(cp, ambiguous)}, not $want',
          );
        }
      }
    });
  });

  test('a CodePointTable of the bidi class ranges holds them at every code '
      'point', () {
    final table = CodePointTable(bidiClassRanges);
    forEveryCodePoint(bidiClassRanges, (cp, expected) {
      if (table[cp] != expected) {
        fail('U+${cp.toRadixString(16)}: ${table[cp]}, not $expected');
      }
    });
  });

  test('the direct tables are the ranges below directLimit', () {
    final widths = widthTableDirect;
    final segs = segmentationTableDirect;
    for (var cp = 0; cp < directLimit; cp += 1) {
      if (widths[cp] != widthProperty(cp) ||
          segs[cp] != segmentationProperty(cp)) {
        fail('U+${cp.toRadixString(16)}');
      }
    }
  });

  test('the walk agrees with the plain search, and the properties at the '
      'edges of every range with both', () {
    for (final (ranges, property) in [
      (widthRanges, widthProperty),
      (segmentationRanges, segmentationProperty),
    ]) {
      forEveryCodePoint(ranges, (cp, expected) {
        if (cp % 61 == 0 && plain(ranges, cp) != expected) {
          fail('the walk at U+${cp.toRadixString(16)}');
        }
      });
      for (var i = 0; i < ranges.length; i += 3) {
        for (final cp in [ranges[i] - 1, ranges[i], ranges[i + 1] + 1]) {
          if (cp >= 0 && cp <= 0x10FFFF && property(cp) != plain(ranges, cp)) {
            fail('U+${cp.toRadixString(16)}');
          }
        }
      }
    }
  });

  test('a negative code point is a RangeError, not a read below the tables '
      '(the reads of the low and block tables are unchecked)', () {
    final table = CodePointTable(bidiClassRanges);
    for (final cp in [-1, -0x4000, -0x20000, -0x7FFFFFFFFFFFFFFF]) {
      expect(() => widthProperty(cp), throwsRangeError, reason: '$cp');
      expect(() => segmentationProperty(cp), throwsRangeError, reason: '$cp');
      expect(() => table[cp], throwsRangeError, reason: '$cp');
    }
  });
}
