import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show CursorShape, TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';

import 'support.dart';

void main() {
  group('changed rows', () {
    for (final w in workloads(80, 24)) {
      test('${w.name}: the rows found equal a full compare', () {
        final em = TerminalEmulator(textMode: TextMode.graphemes);
        final view = ScreenView(em);
        // the first update is full
        expect(view.update(), isTrue);
        expect(view.full, isTrue);
        var before = liveRows(em);
        for (final frame in w.frames) {
          em.feedText(frame);
          final after = liveRows(em);
          view.update();
          expect(view.full, isFalse, reason: 'nothing swept or recolored');
          expect(
            view.changedRows.toSet(),
            differing(before, after),
            reason: 'frame ${w.frames.indexOf(frame)}',
          );
          expect(view.changedRows.toList(), [...view.changedRows]..sort());
          // the frame shown is the screen's, whatever was found
          for (var y = 0; y < 24; y++) {
            expect(view.row(y), after[y], reason: 'row $y');
          }
          before = after;
        }
      });

      test('${w.name}: updating once for all its frames finds the same', () {
        final em = TerminalEmulator(textMode: TextMode.graphemes);
        final view = ScreenView(em)..update();
        final before = liveRows(em);
        w.frames.forEach(em.feedText);
        view.update();
        expect(view.changedRows.toSet(), differing(before, liveRows(em)));
      });
    }

    test('an unchanged screen changes no row and no cursor', () {
      final em = TerminalEmulator(width: 10, height: 3)..feedText('hi');
      final view = ScreenView(em)..update();
      expect(view.update(), isFalse);
      expect(view.changedCount, 0);
      expect(view.cursorChanged, isFalse);
    });

    test('a resize reads every row, a reflow included', () {
      final em = TerminalEmulator(width: 10, height: 3)..feedText('abcdefghij');
      final view = ScreenView(em)..update();
      em.resize(6, 4);
      expect(view.update(), isTrue);
      expect(view.full, isTrue);
      expect((view.columns, view.rows), (6, 4));
      expect(view.changedCount, 4);
      expect(view.row(0), em.line(0).words);
    });

    test('a row shorter than the screen is wide shows blanks past its end', () {
      final em = TerminalEmulator(width: 12, height: 2)..feedText('wide row');
      final view = ScreenView(em)..update();
      expect(shownText(view, 0), 'wide row');
      em.feedText('\x1b[2J');
      view.update();
      expect(shownText(view, 0), '');
      expect(view.changedAt(0), 0);
    });
  });

  group('the ids a sweep gives away', () {
    late int floor;
    setUp(() {
      floor = TerminalEmulator.sweepFloor;
      TerminalEmulator.sweepFloor = 4;
    });
    tearDown(() => TerminalEmulator.sweepFloor = floor);

    test('a style id reused by a sweep does not leave the row stale', () {
      final em = TerminalEmulator(width: 20, height: 6, scrollbackLimit: 0)
        ..feedText('\x1b[31mA\x1b[0m');
      final view = ScreenView(em)..update();
      final shown = em.line(0).words[0];
      final shownGeneration = view.generation;
      // the red style is freed by a sweep, and a new style is given its id
      em.feedText('\x1b[1;1H\x1b[34mA\x1b[0m');
      for (var i = 0; i < 12; i++) {
        em.feedText('\x1b[2;1H\x1b[38;2;$i;1;1mx\x1b[0m');
      }
      em.feedText('\x1b[2;1H\x1b[K');
      var reused = false;
      for (var i = 0; i < 20 && !reused; i++) {
        em.feedText('\x1b[1;1H\x1b[38;2;1;$i;200mA\x1b[0m');
        reused = em.line(0).words[0] == shown;
      }
      expect(
        reused,
        isTrue,
        reason: 'the scenario needs the word of the cell to be what is shown',
      );
      // a plain compare of this row says it did not change
      expect(view.row(0)[0], em.line(0).words[0]);
      view.update();
      expect(view.generation, greaterThan(shownGeneration));
      expect(view.full, isTrue);
      expect(view.changedRows.toSet(), {for (var y = 0; y < 6; y++) y});
    });

    test('a swept glyph table does the same', () {
      final em = TerminalEmulator(
        width: 40,
        height: 4,
        scrollbackLimit: 0,
        textMode: TextMode.graphemes,
      );
      final view = ScreenView(em)..update();
      final generation = view.generation;
      for (var i = 0; i < 30; i++) {
        em
          ..feedText(
            '\x1b[1;1H\x1b[K${'e\u0301' * 3}\u{1F468}\u200d\u{1F469}'
            '${String.fromCharCode(0x300 + i)}',
          )
          ..feedText('\x1b[1;1H\x1b[K');
      }
      expect(em.glyphs.sweeps, greaterThan(0));
      view.update();
      expect(view.generation, greaterThan(generation));
      expect(view.full, isTrue);
    });

    test('no sweep, no new generation: a frame is not a full redraw', () {
      final em = TerminalEmulator(width: 20, height: 4)..feedText('x');
      final view = ScreenView(em)..update();
      final generation = view.generation;
      em.feedText('\x1b[31mred\x1b[0m');
      view.update();
      expect(view.generation, generation);
      expect(view.full, isFalse);
      expect(view.changedRows.toList(), [0]);
    });
  });

  group('the viewport over the scrollback', () {
    // 4 rows; lines 0..11 are written, 8 of them scrolled off the top
    TerminalEmulator filled({int limit = 100}) {
      final em = TerminalEmulator(width: 12, height: 4, scrollbackLimit: limit);
      for (var i = 0; i < 12; i++) {
        em.feedText(i == 11 ? 'line $i' : 'line $i\r\n');
      }
      return em;
    }

    test('it shows the live screen to start with', () {
      final view = ScreenView(filled())..update();
      expect(view.atBottom, isTrue);
      expect(shownRows(view), ['line 8', 'line 9', 'line 10', 'line 11']);
      expect(view.scrollbackLength, 8);
    });

    test('scrolling back shows the scrollback, and is clamped', () {
      final view = ScreenView(filled())
        ..update()
        ..scrollBy(3)
        ..update();
      expect(view.scrollOffset, 3);
      expect(shownRows(view), ['line 5', 'line 6', 'line 7', 'line 8']);
      view
        ..scrollBy(1000)
        ..update();
      expect(view.scrollOffset, 8);
      expect(shownRows(view), ['line 0', 'line 1', 'line 2', 'line 3']);
      view
        ..scrollBy(-1000)
        ..update();
      expect(view.atBottom, isTrue);
      expect(shownRows(view), ['line 8', 'line 9', 'line 10', 'line 11']);
    });

    test('a scroll finds its rows changed by the compare', () {
      final view = ScreenView(filled())
        ..update()
        ..scrollBy(1)
        ..update();
      expect(view.changedCount, 4);
    });

    test('output while scrolled back leaves what is shown where it is', () {
      final em = filled();
      final view = ScreenView(em)
        ..update()
        ..scrollBy(3)
        ..update();
      em.feedText('\r\nline 12\r\nline 13');
      final changed = view.update();
      expect(view.scrollOffset, 5);
      expect(shownRows(view), ['line 5', 'line 6', 'line 7', 'line 8']);
      expect(view.changedCount, 0);
      expect(changed, isFalse);
    });

    test('output at the bottom keeps the viewport at the bottom', () {
      final em = filled();
      final view = ScreenView(em)..update();
      em.feedText('\r\nmore');
      view.update();
      expect(view.atBottom, isTrue);
      expect(shownText(view, 3), 'more');
    });

    test('lines that leave the scrollback leave the viewport with them', () {
      final em = filled(limit: 5);
      final view = ScreenView(em)
        ..update()
        ..scrollBy(5)
        ..update();
      expect(view.scrollOffset, 5);
      em.feedText('\r\nline 12\r\nline 13\r\nline 14');
      view.update();
      expect(view.scrollOffset, 5, reason: 'at the oldest line kept');
      expect(view.scrollOffset, em.scrollbackLength);
    });

    test('the alternate screen has no scrollback and resets the viewport', () {
      final em = filled();
      final view = ScreenView(em)
        ..update()
        ..scrollBy(4)
        ..update();
      em.feedText('\x1b[?1049h');
      view.update();
      expect(view.scrollOffset, 0);
      expect(view.scrollbackLength, 0);
      view.scrollBy(3);
      expect(view.scrollOffset, 0);
      em.feedText('\x1b[?1049l');
      view.update();
      expect(view.scrollOffset, 0);
      expect(shownText(view, 3), 'line 11');
    });

    test('the cursor is hidden while scrolled back', () {
      final view = ScreenView(filled())..update();
      expect(view.cursorVisible, isTrue);
      view
        ..scrollBy(2)
        ..update();
      expect(view.cursorVisible, isFalse);
      expect(view.cursorChanged, isTrue);
      view
        ..scrollToBottom()
        ..update();
      expect(view.cursorVisible, isTrue);
    });

    test('a resize keeps the viewport within the scrollback', () {
      final em = filled();
      final view = ScreenView(em)
        ..update()
        ..scrollBy(8)
        ..update();
      em.resize(12, 6);
      view.update();
      expect(view.scrollOffset, lessThanOrEqualTo(view.scrollbackLength));
      expect(view.rows, 6);
    });
  });

  group('the cursor', () {
    test('it follows the emulator and says when it changed', () {
      final em = TerminalEmulator(width: 20, height: 5)..feedText('ab');
      final view = ScreenView(em)..update();
      expect((view.cursorX, view.cursorY), (2, 0));
      expect(view.cursorVisible, isTrue);
      em.feedText('\x1b[3;4H');
      view.update();
      expect((view.cursorX, view.cursorY), (3, 2));
      expect(view.cursorChanged, isTrue);
      expect(view.changedCount, 0, reason: 'a move is not a row');
      expect(view.update(), isFalse);
    });

    test('shape and visibility are tracked', () {
      final em = TerminalEmulator(width: 20, height: 5);
      final view = ScreenView(em)..update();
      em.feedText('\x1b[6 q');
      view.update();
      expect(view.cursorShape, CursorShape.bar);
      expect(view.cursorChanged, isTrue);
      em.feedText('\x1b[?25l');
      view.update();
      expect(view.cursorVisible, isFalse);
      expect(view.cursorChanged, isTrue);
      // while hidden, a move changes nothing seen
      em.feedText('\x1b[2;2H');
      view.update();
      expect(view.cursorChanged, isFalse);
    });
  });

  group('synchronized output', () {
    test('no frame is shown between 2026 set and reset', () {
      final em = TerminalEmulator(width: 20, height: 4)..feedText('old');
      final view = ScreenView(em)..update();
      em.feedText('\x1b[?2026h\x1b[2J\x1b[Hhalf a fra');
      expect(view.update(), isFalse);
      expect(view.held, isTrue);
      expect(view.changedCount, 0);
      expect(shownText(view, 0), 'old');
      expect(view.cursorX, 3, reason: 'the cursor is held too');
      em.feedText('me\x1b[?2026l');
      expect(view.update(), isTrue);
      expect(view.held, isFalse);
      expect(shownText(view, 0), 'half a frame');
      expect(view.changedRows.toList(), [0]);
    });

    test('a frame the program never ends is shown when the host says', () {
      final em = TerminalEmulator(width: 20, height: 4)..feedText('old');
      final view = ScreenView(em)..update();
      em.feedText('\x1b[?2026h\x1b[Hnew');
      view.update();
      expect(shownText(view, 0), 'old');
      expect(view.update(syncOverdue: true), isTrue);
      expect(view.held, isFalse);
      expect(shownText(view, 0), 'new');
    });

    test("the rows held are the ones shown, not the emulator's", () {
      final em = TerminalEmulator(width: 20, height: 4)..feedText('old');
      final view = ScreenView(em)..update();
      final shown = Uint64List.fromList(view.row(0));
      em.feedText('\x1b[?2026h\x1b[Hnew');
      view.update();
      expect(view.row(0), shown);
    });

    test('a resize is read at once', () {
      final em = TerminalEmulator(width: 20, height: 4)..feedText('old');
      final view = ScreenView(em)..update();
      em
        ..feedText('\x1b[?2026h')
        ..resize(10, 3);
      expect(view.update(), isTrue);
      expect((view.columns, view.rows), (10, 3));
    });

    test('lines scrolled in while held move the viewport after it', () {
      final em = TerminalEmulator(width: 12, height: 3, scrollbackLimit: 50);
      for (var i = 0; i < 6; i++) {
        em.feedText('l$i\r\n');
      }
      final view = ScreenView(em)
        ..update()
        ..scrollBy(2)
        ..update();
      final text = shownRows(view);
      em.feedText('\x1b[?2026hx\r\ny\r\nz\r\n');
      view.update();
      em.feedText('\x1b[?2026l');
      view.update();
      expect(shownRows(view), text);
    });
  });
}
