// The rows as indices into a pool of lines, and the cursor's row the print
// loop keeps from a line feed that scrolled: a region turned by k rows at
// once (SU, SD, IL, DL), the ring wrapping round its end on the alternate
// screen, the reads unchecked in the rows but checked at the emulator's
// door, and ASCII text after line feeds in every margin as a plain list of
// rows would show it.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

TerminalEmulator alt(int width, int height) {
  final t = TerminalEmulator(width: width, height: height, strict: true)
    ..feedText('\x1b[?1049h\x1b[2J');
  return t;
}

List<String> rowsOf(TerminalEmulator t) => [
  for (var y = 0; y < t.height; y++) t.lineText(y),
];

/// Labels each row `r<y>`, then makes the full-screen line feeds that turn
/// the ring [turns] places, each row keeping its label by rewriting.
void label(TerminalEmulator t, int turns) {
  // the ring turns: LF at the bottom of the whole screen
  t.feedText('\x1b[${t.height};1H${'\n' * turns}');
  for (var y = 0; y < t.height; y++) {
    t.feedText('\x1b[${y + 1};1H\x1b[2Kr$y');
  }
}

void main() {
  group('a region turned by k rows', () {
    const height = 7;
    for (final turns in [0, 1, 3, height - 1, height + 2]) {
      test('every margin, op and k, the ring turned $turns places first', () {
        for (var top = 0; top < height - 1; top++) {
          for (var bottom = top + 2; bottom <= height; bottom++) {
            for (var k = 1; k <= height + 1; k++) {
              for (final op in ['S', 'T', 'L', 'M']) {
                final t = alt(5, height);
                label(t, turns);
                // the model: a list of the labels
                final m = [for (var y = 0; y < height; y++) 'r$y'];
                var at = top;
                t.feedText('\x1b[${top + 1};${bottom}r');
                if (op == 'L' || op == 'M') {
                  at = top + (k % (bottom - top));
                }
                t.feedText('\x1b[${at + 1};1H\x1b[$k$op');
                final n = min(
                  k,
                  op == 'S' || op == 'T' ? bottom - top : bottom - at,
                );
                switch (op) {
                  case 'S':
                    m
                      ..removeRange(top, top + n)
                      ..insertAll(bottom - n, List.filled(n, ''));
                  case 'T':
                    m
                      ..removeRange(bottom - n, bottom)
                      ..insertAll(top, List.filled(n, ''));
                  case 'L':
                    m
                      ..removeRange(bottom - n, bottom)
                      ..insertAll(at, List.filled(n, ''));
                  default:
                    m
                      ..removeRange(at, at + n)
                      ..insertAll(bottom - n, List.filled(n, ''));
                }
                final reason =
                    'turns $turns, margins $top..$bottom, $op by $k at $at';
                expect(rowsOf(t), m, reason: reason);
                expect(t.debugAssertInvariants(), isTrue, reason: reason);
              }
            }
          }
        }
      });
    }

    test('the primary screen with history, the ring grown and full', () {
      final t = TerminalEmulator(
        width: 6,
        height: 5,
        scrollbackLimit: 8,
        strict: true,
      );
      // more lines than the history keeps: the ring is full and turns
      for (var i = 0; i < 40; i++) {
        t.feedText('l$i\r\n');
        if (i % 7 == 3) {
          t.feedText('\x1b[2;4r\x1b[${1 + i % 3}S\x1b[2L\x1b[r');
        }
        expect(t.debugAssertInvariants(), isTrue, reason: 'after line $i');
      }
      expect(t.scrollbackLength, 8);
      // history lines are still the lines that left the top, in order
      final seen = [
        for (var i = 0; i < t.scrollbackLength; i++)
          t.scrollbackLine(i).text(t.glyphs),
      ];
      expect(seen.every((s) => s.startsWith('l')), isTrue, reason: '$seen');
      expect(seen, orderedEquals(<String>[...seen]..sort(_byNumber)));
    });

    test('lines are moved, not copied: a rotation keeps each line object', () {
      final t = alt(4, 6)..feedText('\x1b[1;4r');
      final before = [for (var y = 0; y < 6; y++) t.line(y)];
      t.feedText('\x1b[2S');
      final after = [for (var y = 0; y < 6; y++) t.line(y)];
      // rows 0..3 are a turn by two of the old rows 0..3, blanked as they
      // go round; rows 4 and 5 are untouched
      expect(after[0], same(before[2]));
      expect(after[1], same(before[3]));
      expect(after[2], same(before[0]));
      expect(after[3], same(before[1]));
      expect(after[4], same(before[4]));
      expect(after[5], same(before[5]));
    });
  });

  group('the rows are unchecked inside and checked at the door', () {
    test('line() and scrollbackLine() refuse an index off their range', () {
      final t = TerminalEmulator(width: 4, height: 3, scrollbackLimit: 5)
        ..feedText('a\r\nb\r\nc\r\nd\r\n');
      expect(t.scrollbackLength, 2);
      expect(() => t.line(-1), throwsRangeError);
      expect(() => t.line(3), throwsRangeError);
      expect(() => t.scrollbackLine(-1), throwsRangeError);
      expect(() => t.scrollbackLine(2), throwsRangeError);
      expect(t.line(2), isNotNull);
      expect(t.scrollbackLine(1).text(t.glyphs), 'b');
    });
  });

  group('the cursor row after a line feed', () {
    const margins = ['', '\x1b[2;5r', '\x1b[1;4r', '\x1b[3;8r', '\x1b[4;5r'];
    for (final m in margins) {
      for (final screen in ['primary', 'alternate']) {
        test(
          'text after line feeds in margins "${m.replaceAll('\x1b', r'\e')}" '
          'on the $screen screen is where a list of rows has it',
          () {
            final random = Random(m.length * 7 + screen.length);
            final t = TerminalEmulator(
              width: 7,
              height: 8,
              scrollbackLimit: 20,
              strict: true,
            );
            if (screen == 'alternate') {
              t.feedText('\x1b[?1049h');
            }
            t.feedText(m);
            final top = switch (m) {
              '\x1b[2;5r' => 1,
              '\x1b[3;8r' => 2,
              '\x1b[4;5r' => 3,
              _ => 0,
            };
            final bottom = switch (m) {
              '\x1b[2;5r' => 5,
              '\x1b[1;4r' => 4,
              '\x1b[4;5r' => 5,
              _ => 8,
            };
            // the model: rows of strings, the cursor on one
            final rows = List.filled(8, '', growable: true);
            var y = m.isEmpty ? 0 : top;
            t.feedText('\x1b[${y + 1};1H');
            for (var step = 0; step < 200; step++) {
              // several lines in one write, so that the print loop keeps its
              // row across the line feeds in it
              final chunk = StringBuffer();
              for (var line = random.nextInt(4); line >= 0; line--) {
                final len = 1 + random.nextInt(6); // never wraps (7 columns)
                final text = String.fromCharCodes([
                  for (var i = 0; i < len; i++) 0x61 + random.nextInt(26),
                ]);
                final feeds = random.nextInt(3); // 0..2 line feeds after it
                chunk
                  ..write('\r')
                  ..write(text)
                  ..write('\n' * feeds);
                final old = rows[y];
                rows[y] = text + (old.length > len ? old.substring(len) : '');
                for (var f = 0; f < feeds; f++) {
                  if (y == bottom - 1) {
                    rows
                      ..removeAt(top)
                      ..insert(bottom - 1, '');
                  } else if (y < 7) {
                    y++;
                  }
                }
              }
              t.feed(Uint8List.fromList(utf8.encode('$chunk')));
              expect(rowsOf(t), rows, reason: 'step $step');
              expect(t.cursorY, y, reason: 'step $step');
            }
            expect(t.debugAssertInvariants(), isTrue);
          },
        );
      }
    }

    test('a wrap at the bottom margin and the text after it', () {
      final t = TerminalEmulator(width: 4, height: 3, strict: true)
        ..feedText('abcdefghijklmnop');
      expect(rowsOf(t), ['efgh', 'ijkl', 'mnop']);
      t.feedText('\r\nxy\r\n\r\nz');
      expect(rowsOf(t), ['xy', '', 'z']);
      expect(t.debugAssertInvariants(), isTrue);
    });

    test('whole, and byte by byte, give the same screen', () {
      for (var seed = 0; seed < 40; seed++) {
        final random = Random(seed);
        final pieces = [
          'ab\r\n',
          'xyz\n',
          '\n',
          '\r',
          'hello world ',
          'q' * 9,
          '\x1b[2;4r',
          '\x1b[r',
          '\x1b[3;1H',
          '\x1b[2S',
          '\x1b[1T',
          '\x1b[1L',
          '\x1b[2M',
          '\x1b[?1049h',
          '\x1b[?1049l',
          '\x1b[?7l',
          '\x1b[?7h',
          '\x1bD',
          '\x1bM',
          '\x1b[20h',
          '\x1b[20l',
        ];
        final text = [
          for (var i = 0; i < 120; i++) pieces[random.nextInt(pieces.length)],
        ].join();
        final a = TerminalEmulator(
          width: 5,
          height: 6,
          scrollbackLimit: 7,
          strict: true,
        );
        final b = TerminalEmulator(
          width: 5,
          height: 6,
          scrollbackLimit: 7,
          strict: true,
        );
        final data = Uint8List.fromList(utf8.encode(text));
        a.feed(data);
        for (var i = 0; i < data.length; i++) {
          b.feed(Uint8List.sublistView(data, i, i + 1));
        }
        expect(rowsOf(a), rowsOf(b), reason: 'seed $seed');
        expect([a.cursorX, a.cursorY], [b.cursorX, b.cursorY]);
        expect(a.scrollbackLength, b.scrollbackLength);
        expect(a.debugAssertInvariants(), isTrue);
      }
    });
  });
}

int _byNumber(String a, String b) =>
    int.parse(a.substring(1)).compareTo(int.parse(b.substring(1)));
