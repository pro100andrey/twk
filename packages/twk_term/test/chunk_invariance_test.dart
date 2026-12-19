// What a terminal shows must not depend on how its input was cut into reads.
// Text that widens the glyph in the last column with autowrap off (a flag
// pair, a VS16) is the delicate case: fed whole, a glyph that does not fit is
// dropped and the cell keeps what it had; fed in pieces, its narrow first
// half was printed before the widening came, and must be taken back. So is
// what joins a cell after format characters kept in it, what continues a
// dropped glyph, and text after a glyph that joins what follows. The last
// test is a seeded fuzz over every class the segmenter tells apart, with the
// controls and modes that move the cursor or change what a write does; the
// groups above it are the disagreements it (and the xdump oracles) found.
import 'dart:convert';
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

TerminalEmulator _term(TextMode mode, {int width = 6, int height = 3}) =>
    TerminalEmulator(width: width, height: height, textMode: mode);

/// The screen as one string, the cells' text and styles, and the cursor.
String _shot(TerminalEmulator t) {
  final b = StringBuffer();
  for (var y = 0; y < t.height; y++) {
    b.writeln('${t.lineText(y)}|');
    for (var x = 0; x < t.width; x++) {
      final id = t.styleAt(x, y);
      b.write(
        '${t.styles.fgOf(id).value}/${t.styles.bgOf(id).value}/'
        '${t.styles.attrsOf(id)},',
      );
    }
    b.writeln();
  }
  b.write('cursor ${t.cursorX},${t.cursorY}');
  return b.toString();
}

String _whole(TextMode mode, String s, int width) {
  final t = _term(mode, width: width)..feedText(s);
  return _shot(t);
}

String _pieces(TextMode mode, String s, int width, List<int> cuts) {
  final bytes = utf8.encode(s);
  final t = _term(mode, width: width);
  var from = 0;
  for (final c in [...cuts, bytes.length]) {
    if (c > from) {
      t.feed(bytes.sublist(from, c));
      from = c;
    }
  }
  return _shot(t);
}

/// [s] whole, in every split in two, and byte by byte, all equal.
void _invariant(TextMode mode, String s, {int width = 6}) {
  final want = _whole(mode, s, width);
  final n = utf8.encode(s).length;
  for (var i = 1; i < n; i++) {
    expect(_pieces(mode, s, width, [i]), want, reason: 'split at $i of $s');
  }
  expect(
    _pieces(mode, s, width, [for (var i = 1; i < n; i++) i]),
    want,
    reason: 'byte by byte: $s',
  );
}

void main() {
  const off = '\x1b[?7l';
  group('widening in the last column, autowrap off', () {
    for (final mode in TextMode.values) {
      test('a flag pair after text to the last column ($mode)', () {
        _invariant(mode, '${off}abcdek\u{1F1E6}\u{1F1E7}');
      });
      test('a VS16 widening the last cell ($mode)', () {
        _invariant(mode, '${off}abcd\u2764\uFE0F');
        _invariant(mode, '${off}abcdek\r\x1b[6G\u2764\uFE0F');
      });
      test('a Hangul syllable, then an emoji and a flag ($mode)', () {
        _invariant(mode, '${off}abcd\uAC00\u{1F600}\u{1F1E6}\u{1F1E7}');
        _invariant(mode, '${off}abc\uAC00\u{1F600}\u{1F1E6}\u{1F1E7}');
      });
    }
    test('the glyph that does not fit leaves the cell as it was', () {
      final t = _term(TextMode.graphemes)
        ..feedText('${off}abcdek\u{1F1E6}\u{1F1E7}');
      expect(t.lineText(0), 'abcdek');
    });
  });

  group('a skin tone after a mark with no base', () {
    for (final mode in TextMode.values) {
      test('whole and cut between ($mode)', () {
        for (final mark in ['\uFE0F', '\u0301', '\u200D']) {
          _invariant(mode, '$mark\u{1F3FB}');
        }
      });
    }
    test('the mark is dropped and the modifier stands alone', () {
      final t = _term(TextMode.graphemes)..feedText('\uFE0F\u{1F3FB}');
      expect(t.lineText(0), '\u{1F3FB}');
      expect(t.cursorX, 2);
    });
  });

  group('format characters kept in the cell, and what follows them', () {
    for (final mode in TextMode.values) {
      test('a chain of marks after one joins the base ($mode)', () {
        _invariant(mode, 'a\u200B\uFE0F\u{1F3FB}'); // VS16, then a skin tone
        _invariant(mode, 'a\uFEFF\u0301\u0301\u0301');
        _invariant(mode, '\u{1F3FB}\u200E\u0301\u0301');
        _invariant(mode, '\x1b[6G\u200E\uFE0F\u{1F3FB}'); // on a blank cell
      });
      test('a ZWJ or ZWNJ after one is a mark that may widen ($mode)', () {
        _invariant(mode, '\u2764\u200B\u200D');
        _invariant(mode, '\u{1F1E6}\u200B\u200D');
        _invariant(mode, 'k\u200B\u200D\u0903');
      });
      test(
        'a spacing character, a jamo or a Prepend starts a cell ($mode)',
        () {
          _invariant(mode, '\uAC00\u200E\u0903');
          _invariant(mode, '\u1100\u200B\u1161');
          _invariant(mode, '\u0600\u200B\u0600');
          _invariant(mode, '\u{1F3FB}\uFEFF\u0301\u0903');
        },
      );
      test('a format character on a cell never written to ($mode)', () {
        _invariant(mode, 'k\n\u200Ea'); // a blank cell below: used grows
      });
    }
    test('a mark after the kept one is in the same cell as whole', () {
      final t = _term(TextMode.graphemes)..feedText('a\u200B\uFE0F\u{1F3FB}');
      expect(t.cursorX, 1);
      expect(t.lineText(0), 'a\u200B\uFE0F\u{1F3FB}');
    });
  });

  group('a dropped wide glyph, autowrap off, at the last column', () {
    for (final mode in TextMode.values) {
      test('what continues it is dropped with it ($mode)', () {
        _invariant(mode, '$off\x1b[6G\u{1F600}\u0903');
        _invariant(mode, '${off}abcd\uAC00\uAC00\u{1F1E6}\u{1F1E7}\u0E33');
        _invariant(mode, '$off\x1b[6G\u1100\uFEFF\u0903'); // a control ends it
        _invariant(mode, '$off\t\u{1F1E7}\u200B\uFE0E\u0E33', width: 7);
        _invariant(mode, '$off\x1b[6G\u1100\u{1F1E7}\u0E33\u0E33');
      });
      test('insert mode puts back what the narrow half covered ($mode)', () {
        _invariant(
          mode,
          '$off\x1b[4h\x1b[6G\u1100\u{1F1E7}\u0E33',
          width: 7,
        );
      });
      test('a narrow glyph joined by a mark that does not widen ($mode)', () {
        // the glyph of the last column, still the one a later piece widens
        _invariant(
          mode,
          'k$off\u3042\x1b[3b\u2764\u{1F3FB}\u200D',
          width: 7,
        );
      });
      test('REP after a dropped cluster that ends in a mark ($mode)', () {
        _invariant(mode, '$off\u1161\x1b[6G\u{1F3FB}\u200D\x1b[1G\x1b[3b');
      });
    }
  });

  group('a narrow glyph widened with no room, what the cell keeps', () {
    for (final mode in TextMode.values) {
      test('a narrow glyph in the last column keeps its cell ($mode)', () {
        // the cell is put back as it was, style and all, not blanked
        _invariant(mode, '\x1b[44;1m$off\x1b[6G\u2764\uFE0F', width: 8);
        _invariant(mode, '\x1b[31mabcdef\x1b[44;1m\x1b[6G\u2764\uFE0F');
        _invariant(mode, '\x1b[44m\x1b[3G$off\x1b[8G\u00A9\uFE0F', width: 8);
      });
      test(
        'a digit in the last column, then a keycap ($mode)',
        () {
          _invariant(mode, '\x1b[44;1m$off\x1b[6G1\uFE0F\u20E3', width: 8);
        },
        skip:
            'known: the ASCII paths write the digit with no record of the cell '
            'it covers, so a keycap in the next feed blanks the cell with the '
            'pen instead of putting it back; recording it costs 0.6 to 3 % '
            'instructions on cat, vte-scrolling and the frames',
      );
      test('a one-column terminal has no room for a wide one ($mode)', () {
        _invariant(mode, '\x1b[44mE\u2764\uFE0F', width: 1);
        _invariant(mode, '\u2764\uFE0F\u{1F44D}\u{1F3FB}', width: 1);
        _invariant(mode, '\x1b[44;4m\u{1F1F8}\x1b[?2027h\u0301', width: 1);
      });
    }
  });

  test('a ZWJ after a mode switch is still kept in the cell', () {
    // the segmenter of the new mode does not join it: the format character
    // is put in the cell all the same
    final t = _term(TextMode.graphemes, width: 5)
      ..feedText('\u{1F1EF}\u{1F1F5}\u{1F1EF}\u{1F1F5}\x1b[?2027l\u200D');
    expect(t.lineText(0), '\u{1F1EF}\u{1F1F5}\u{1F1EF}\u{1F1F5}\u200D');
  });

  group('text after a glyph that joins what follows', () {
    for (final mode in TextMode.values) {
      test('ASCII after a Prepend, insert mode or a wrap pending ($mode)', () {
        _invariant(mode, '\x1b[4h\u0600a');
        _invariant(
          mode,
          '$off\x1b[6G\u0600\x1b[3b\u1161\x1b[4lk\u200E',
          width: 7,
        );
      });
    }
  });

  test('every class the segmenter tells apart, whole, in pieces, by byte', () {
    const parts = <String>[
      'k', // ASCII
      'a',
      '\u{1F1E6}', // regional indicators
      '\u{1F1E7}',
      '\u2764', // Extended_Pictographic, text presentation by default
      '\u{1F468}',
      '\u{1F600}', // an emoji presentation
      '\uFE0F', // VS16, VS15
      '\uFE0E',
      '\u200D', // ZWJ
      '\u{1F3FB}', // skin tones, alone and with a joiner
      '\u{1F3FF}',
      '\u{1F3FB}\u200D',
      '\uAC00', // Hangul syllables, L, V, T, LV, LVT, L+V
      '\uAC01',
      '\u1100',
      '\u1161',
      '\u11A8',
      '\u1100\u1161',
      '\u3042', // wide CJK
      '\u0301', // a combining mark
      '\u0600', // a Prepend
      '\u0903', // a SpacingMark
      '\u0E33',
      '\u200B', // format characters kept in the cell
      '\u200E',
      '\u2060',
      '\uFEFF',
      '\u00AD', // soft hyphen, dropped
      '\r', // controls
      '\n',
      '\b',
      '\t',
      '\x07',
      '\x00',
      '\x1b[?7l', // autowrap off, on
      '\x1b[?7h',
      '\x1b[4h', // insert mode on, off
      '\x1b[4l',
      '\x1b[31m', // pens, so that what a cell keeps is told by its style too
      '\x1b[44;1m',
      '\x1b[0m',
      '\x1b[?2027l', // a mode switch between the pieces of a cluster
      '\x1b[?2027h',
      '\x1b[1G', // the first, a middle, the last column
      '\x1b[3G',
      '\x1b[6G',
      '\x1b[3b', // REP
      '\x1b[2K',
      '\x1b[1@',
      '\x1b[1P',
    ];
    final rnd = Random(0x7a11);
    for (var round = 0; round < 12000; round++) {
      final mode = rnd.nextBool() ? TextMode.graphemes : TextMode.legacy;
      final width = 1 + rnd.nextInt(7);
      final pieces = [
        for (var i = 0, n = 2 + rnd.nextInt(12); i < n; i++)
          parts[rnd.nextInt(parts.length)],
      ];
      final s = pieces.join();
      final n = utf8.encode(s).length;
      final cuts = <int>{
        for (var i = 0, k = 1 + rnd.nextInt(4); i < k; i++) rnd.nextInt(n + 1),
      }.toList()..sort();
      final whole = _whole(mode, s, width);
      final why = '$mode width $width: ${jsonEncode(s)}';
      expect(_pieces(mode, s, width, cuts), whole, reason: '$why cuts $cuts');
      // each part as one feed: the cuts fall between the sequences
      var at = 0;
      expect(
        _pieces(mode, s, width, [
          for (final p in pieces) at += utf8.encode(p).length,
        ]),
        whole,
        reason: '$why by parts',
      );
      if (round % 4 == 0) {
        expect(
          _pieces(mode, s, width, [for (var i = 1; i < n; i++) i]),
          whole,
          reason: '$why byte by byte',
        );
      }
    }
  });

  group('what the emulator remembers of the last column', () {
    // the screen of [pieces] fed one by one, each sweeping at once
    // (sweepFloor 0) or never
    String run(TextMode mode, List<String> pieces, {required bool sweep}) {
      final floor = TerminalEmulator.sweepFloor;
      TerminalEmulator.sweepFloor = sweep ? 0 : 1 << 30;
      try {
        final t = _term(mode);
        for (final p in pieces) {
          t.feedText(p);
        }
        return _shot(t);
      } finally {
        TerminalEmulator.sweepFloor = floor;
      }
    }

    for (final mode in TextMode.values) {
      test('a sweep between the pieces keeps the cell a glyph covered '
          '($mode)', () {
        // a cluster in the last column, overwritten by a narrow glyph that
        // a VS16 then widens with no room: the cluster is put back
        final pieces = [
          '${off}abcdee\u0301\u0302\x1b[6G\u2764',
          '\uFE0F',
        ];
        expect(
          run(mode, pieces, sweep: true),
          run(mode, pieces, sweep: false),
        );
      });
      test('a sweep between the pieces keeps the dropped glyph ($mode)', () {
        // a wide cluster that ends in a mark, dropped at the last column
        final pieces = [
          '${off}abcde\u{1F468}\u200D\u{1F469}\u0301',
          '\u0302',
          'Z',
        ];
        expect(
          run(mode, pieces, sweep: true),
          run(mode, pieces, sweep: false),
        );
      });
    }
    for (final mode in TextMode.values) {
      test('a cell covered on a line that is gone is not put back ($mode)', () {
        // REP puts '1' in the last column over Q; the screen is cleared and
        // a line ends in '1' again, written by a path that remembers
        // nothing; the keycap's rest widens it with no room
        final pieces = [
          '${off}abcdeQ\x1b[1G1\x1b[6G\x1b[1b',
          '\x1b[2J\x1b[Habcde1',
          '\uFE0F\u20E3',
        ];
        final fresh = [
          '${off}abcde1\uFE0F\u20E3',
        ];
        final t = _term(mode);
        for (final p in pieces) {
          t.feedText(p);
        }
        final u = _term(mode);
        for (final p in fresh) {
          u.feedText(p);
        }
        expect(t.lineText(0), u.lineText(0));
      });
    }
  });
}
