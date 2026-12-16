// The rows of a screen are a window that moves into a buffer of twice the
// length, so that scrolling the whole screen up costs no copy of the rows.
// What the window shows must be what a plain list of rows would: through
// scrolls of the whole screen and of a region, inserted and deleted lines,
// the alternate screen and resizes, over many screenfuls (the rows are
// moved back to the buffer's start once per screenful).
import 'dart:math';

import 'package:test/test.dart';

import 'support.dart';

/// A screen of plain strings, one per row, that does what the emulator's
/// rows are to do.
final class Model {
  Model(this.height)
    : primary = List.filled(height, '', growable: true),
      alternate = List.filled(height, '', growable: true);

  final int height;
  List<String> primary;
  List<String> alternate;
  final history = <String>[];
  var inAlternate = false;
  var top = 0;
  var bottom = 0; // 0: the whole screen, as set up

  List<String> get rows => inAlternate ? alternate : primary;
  int get _bottom => bottom == 0 ? height : bottom;

  void scrollUp(int n) {
    for (var i = 0; i < n && i < _bottom - top; i++) {
      final gone = rows.removeAt(top);
      if (top == 0 && !inAlternate) {
        history.add(gone);
      }
      rows.insert(_bottom - 1, '');
    }
  }

  void scrollDown(int n) {
    for (var i = 0; i < n && i < _bottom - top; i++) {
      rows
        ..removeAt(_bottom - 1)
        ..insert(top, '');
    }
  }

  void insertLines(int y, int n) {
    if (y < top || y >= _bottom) {
      return;
    }
    for (var i = 0; i < n && i < _bottom - y; i++) {
      rows
        ..removeAt(_bottom - 1)
        ..insert(y, '');
    }
  }

  void deleteLines(int y, int n) {
    if (y < top || y >= _bottom) {
      return;
    }
    for (var i = 0; i < n && i < _bottom - y; i++) {
      rows
        ..removeAt(y)
        ..insert(_bottom - 1, '');
    }
  }
}

void main() {
  group('rows as a window', () {
    for (final (width, height) in [(6, 1), (6, 2), (7, 5), (9, 24)]) {
      test('${width}x$height, many scrolls against a list of rows', () {
        final random = Random(width * 100 + height);
        final rig = Rig(width: width, height: height, scrollback: 100000);
        final m = Model(height);
        var counter = 0;
        for (var step = 0; step < 3000; step++) {
          // the cursor goes to a row, column 1, before every operation
          final y = random.nextInt(height);
          var s = '\x1b[${y + 1};1H';
          switch (random.nextInt(10)) {
            case 0 || 1 || 2:
              // text on a row
              final text = 'r${counter++}';
              s += '\x1b[2K$text';
              m.rows[y] = text;
            case 3 || 4:
              // a line feed at the bottom margin scrolls the margins
              final bottom = m._bottom;
              s = '\x1b[$bottom;1H\n';
              m.scrollUp(1);
            case 5:
              final n = 1 + random.nextInt(height + 1);
              s += '\x1b[${n}S';
              m.scrollUp(n);
            case 6:
              final n = 1 + random.nextInt(height + 1);
              s += '\x1b[${n}T';
              m.scrollDown(n);
            case 7:
              final n = 1 + random.nextInt(3);
              s += '\x1b[${n}L';
              m.insertLines(y, n);
            case 8:
              final n = 1 + random.nextInt(3);
              s += '\x1b[${n}M';
              m.deleteLines(y, n);
            default:
              if (random.nextInt(4) == 0) {
                // the alternate screen, blank on entry; the primary kept
                if (m.inAlternate) {
                  s = '\x1b[?1049l';
                  m.inAlternate = false;
                } else {
                  s = '\x1b[?1049h\x1b[2J';
                  m
                    ..alternate = List.filled(height, '', growable: true)
                    ..inAlternate = true;
                }
              } else if (height > 1 && random.nextInt(3) == 0) {
                // margins, or the whole screen again
                final a = random.nextInt(height - 1);
                final b = a + 2 + random.nextInt(height - a - 1);
                if (random.nextBool()) {
                  s = '\x1b[${a + 1};${b}r';
                  m
                    ..top = a
                    ..bottom = b;
                } else {
                  s = '\x1b[r';
                  m
                    ..top = 0
                    ..bottom = 0;
                }
              }
          }
          rig.feed(s);
          expect(rig.rows, m.rows.map((r) => r), reason: 'step $step: $s');
        }
        expect(rig.history, m.history);
      });
    }

    test('whole-screen scrolls do not copy: the rows are the same lines', () {
      // a row kept by reference through a scroll is the one a row above
      final rig = Rig(width: 5, height: 3, scrollback: 0)..feed('a\r\nb\r\nc');
      final b = rig.t.line(1);
      rig.feed('\r\n');
      expect(rig.t.line(0), same(b));
    });
  });

  group('rows through resizes', () {
    test('the lines written stay, in order, whatever the size does', () {
      final random = Random(9);
      final rig = Rig(width: 12, height: 5, scrollback: 100000);
      final written = <String>[];
      for (var n = 0; n < 400; n++) {
        written.add('line$n');
        rig.feed('line$n\r\n');
        if (n % 7 == 0) {
          rig.t.resize(8 + random.nextInt(10), 1 + random.nextInt(9));
        }
        if (n % 50 == 49) {
          // the alternate screen is cut or padded; the primary is not
          rig.feed('\x1b[?1049h');
          rig.t.resize(8 + random.nextInt(10), 1 + random.nextInt(9));
          rig
            ..feed('alt\r\nalt\r\nalt')
            ..feed('\x1b[?1049l');
        }
      }
      final lines = logicalLines(rig.t);
      while (lines.isNotEmpty && lines.last.isEmpty) {
        lines.removeLast();
      }
      expect(lines, written);
    });
  });
}
