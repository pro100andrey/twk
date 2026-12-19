import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

const _on = AnswersPolicy(inBandResize: true);

void main() {
  group('DEC 2048, in-band resize', () {
    test('unknown unless the policy says: a program that sets it hears '
        'nothing', () {
      final r = Rig(strict: false)..feed(r'\e[?2048h\e[?2048$p');
      expect(r.takeSent(), r'\e[?2048;0$y');
      r.t.resize(20, 6);
      expect(r.takeSent(), '');
    });

    test('DECRQM says reset, set, reset', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048$p\e[?2048h\e[?2048$p\e[?2048l\e[?2048$p');
      // setting it reports the size before the next query is answered
      expect(
        r.takeSent(),
        r'\e[?2048;2$y\e[48;4;10;0;0t\e[?2048;1$y\e[?2048;2$y',
      );
    });

    test('setting it reports the size at once, in cells and pixels', () {
      final r = Rig(answers: _on, width: 80, height: 24);
      r.t
        ..cellPixelWidth = 9
        ..cellPixelHeight = 18;
      r.feed(r'\e[?2048h');
      expect(r.takeSent(), r'\e[48;24;80;432;720t');
    });

    test('the pixels are 0 where the cell size is not known', () {
      final r = Rig(answers: _on, width: 80, height: 24)..feed(r'\e[?2048h');
      expect(r.takeSent(), r'\e[48;24;80;0;0t');
    });

    test('the pixels are 0 where the policy holds the cell size back', () {
      final r = Rig(
        answers: const AnswersPolicy(inBandResize: true, cellSize: false),
        width: 80,
        height: 24,
      );
      r.t
        ..cellPixelWidth = 9
        ..cellPixelHeight = 18;
      r.feed(r'\e[?2048h');
      expect(r.takeSent(), r'\e[48;24;80;0;0t');
      r.t.resize(30, 7);
      expect(r.takeSent(), r'\e[48;7;30;0;0t');
    });

    test('setting it again reports nothing', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048h')
        ..takeSent()
        ..feed(r'\e[?2048h');
      expect(r.takeSent(), '');
    });

    test('a resize reports the new size once', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048h')
        ..takeSent()
        ..t.resize(30, 7);
      expect(r.takeSent(), r'\e[48;7;30;0;0t');
      r.t.resize(30, 7);
      expect(r.takeSent(), '', reason: 'the same size is no resize');
    });

    test('the cell size in the report follows the host', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048h')
        ..takeSent()
        ..t.cellPixelWidth = 8
        ..t.cellPixelHeight = 16
        ..t.resize(12, 5);
      expect(r.takeSent(), r'\e[48;5;12;80;96t');
    });

    test('reset, a resize says nothing', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048h\e[?2048l')
        ..takeSent()
        ..t.resize(30, 7);
      expect(r.takeSent(), '');
    });

    test('a soft or hard reset turns it off', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048h\ec')
        ..takeSent()
        ..t.resize(30, 7);
      expect(r.takeSent(), '');
    });

    test('the mode is told as an event', () {
      final r = Rig(answers: _on)..feed(r'\e[?2048h\e[?2048l');
      expect(
        [
          for (final e in r.events.whereType<ModeChanged>())
            (e.mode, e.enabled),
        ],
        [
          (TerminalMode.inBandResize, true),
          (TerminalMode.inBandResize, false),
        ],
      );
    });

    test('a policy taken away stops the reports', () {
      final r = Rig(answers: _on)
        ..feed(r'\e[?2048h')
        ..takeSent()
        ..t.answers = const AnswersPolicy()
        ..t.resize(30, 7);
      expect(r.takeSent(), '');
    });
  });
}
