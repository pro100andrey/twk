// GlyphTable: clusters interned, their ids swept when no root marks them
// and given out again, the lowest first; what a freed id reads with
// asserts on; U+FFFD, not an error, past the ids a cell has room for.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/cell_words.dart';
import 'package:twk_core/src/surface.dart';

void main() {
  test('a sweep frees what no root marks, ignoring code points and flags, '
      'and gives the ids out again, the lowest first', () {
    final t = GlyphTable();
    final a = t.intern('é', 0, 2);
    final b = t.intern('ö', 0, 2);
    final c = t.intern('🇺🇦', 0, 4);
    expect((t.length, t.live, t.sweeps), (3, 3, 0));
    // a cell's word: the id with its flags; a code point marks nothing
    t.sweepWordRows((row) {
      row(Uint64List.fromList([b | kWide | kUncertain, 0x41]));
    });
    expect((t.length, t.live, t.sweeps), (3, 1, 1));
    expect(t.stringOf(b), 'ö');
    expect(t.intern('ö', 0, 2), b, reason: 'kept, found again');
    final d = t.intern('â', 0, 2);
    final e = t.intern('ũ', 0, 2);
    expect([d, e], [a, c]);
    expect(t.stringOf(d), 'â');
    expect(t.bytesOf(e), utf8.encode(t.stringOf(e)));
    expect(t.maxWidthOf(e), 1);
    expect(t.length, 3, reason: 'no new id while one was free');
  });

  test(
    'sweepWordRows marks the glyphs in the low halves, whatever the high '
    'halves hold, and the freed ids are given out again, the lowest first',
    () {
      final t = GlyphTable();
      final ids = [
        for (final s in ['é', 'ö', '🇺🇦', 'â', 'ũ']) t.intern(s, 0, s.length),
      ];
      // the style ids in the high halves are not glyph ids
      int word(int glyph, int style) => glyph | style << 32;
      final rows = [
        Uint64List.fromList([
          word(ids[1] | kWide, 3),
          word(0x41, 0x1234),
          word(ids[1], kFirstInterned + 2),
        ]),
        Uint64List(0),
        // an id past the table marks nothing
        Uint64List.fromList([
          word(ids[4] | kUncertain, 7),
          word(kFirstInterned + 99, 1),
          word(kBlank, ids[2]),
        ]),
      ];
      t.sweepWordRows(rows.forEach);
      expect((t.length, t.live, t.sweeps), (5, 2, 1));
      expect(t.stringOf(ids[1]), 'ö');
      expect(t.stringOf(ids[4]), 'ũ');
      // the freed ones are given out again, the lowest first
      final again = [
        for (final s in ['x\u0301', 'y\u0301', 'z\u0301']) t.intern(s, 0, 2),
      ];
      expect(again, [ids[0], ids[2], ids[3]]);
    },
  );

  test('internUnits is intern of the same text, a String only for a new '
      'cluster', () {
    final t = GlyphTable();
    final clusters = [
      'é', // e + combining acute
      '🇺🇦',
      '👨\u200D👩\u200D👧',
      'ab',
      'a\u0301\u0302\u0303',
      '\uD83D', // a lone surrogate
    ];
    for (final s in clusters) {
      final u = Uint16List.fromList(s.codeUnits);
      // padded: only [start, end) counts
      final padded = Uint16List(u.length + 4)
        ..fillRange(0, u.length + 4, 0x41)
        ..setRange(2, 2 + u.length, u);
      final byUnits = t.internUnits(padded, 2, 2 + u.length);
      expect(byUnits, t.intern(s, 0, s.length), reason: s.codeUnits.join(','));
      expect(t.internUnits(padded, 2, 2 + u.length), byUnits, reason: 'again');
      expect(t.stringOf(byUnits), s);
    }
    final before = t.length;
    final e = Uint16List.fromList('é'.codeUnits);
    t.internUnits(e, 0, e.length);
    expect(t.length, before, reason: 'interned already: no new id');
  });

  test('with asserts, a freed id read before a cluster has it again fails', () {
    final t = GlyphTable();
    final gone = t.intern('é', 0, 2);
    t.sweepWordRows((_) {});
    expect(() => t.stringOf(gone), throwsA(isA<AssertionError>()));
    expect(() => t.bytesOf(gone), throwsA(isA<AssertionError>()));
    t.intern('ö', 0, 2);
    expect(t.stringOf(gone), 'ö');
  });
}
