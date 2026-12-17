// Sequences of the feature table (tool/term_conformance/lib/src/features_table.dart)
// that no other test of the package held by itself.
import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

void main() {
  group('features', () {
    test(
      'IND moves down, scrolling at the bottom margin; NEL also returns',
      () {
        final r = fed(r'a\eDb');
        expect(r.rows.take(2), ['a', ' b']);
        expect(fed(r'ab\eEc').rows.take(2), ['ab', 'c']);
        final s = fed('1\r\n2\r\n3\r\n4\x1bDx');
        expect(s.history, ['1']);
        expect(s.rows.last, ' x');
        final n = fed('1\r\n2\r\n3\r\n4\x1bEx');
        expect(n.history, ['1']);
        expect(n.rows.last, 'x');
      },
    );

    test('LS2 and LS3 lock G2 and G3 into GL', () {
      expect(fed(r'\e*0\enqq').rows.first, '──');
      expect(fed(r'\e+0\eoqq').rows.first, '──');
    });

    test('DSR 15, 25 and 26 are told: no printer, UDKs locked, a keyboard', () {
      final r = fed(r'\e[?15n\e[?25n\e[?26n');
      expect(r.takeSent(), r'\e[?13n\e[?21n\e[?27;1;0;0n');
    });

    test('OSC 111 gives back the default background', () {
      final r = fed(r'\e]11;rgb:10/20/30\e\\');
      r.events.clear();
      r.feed(r'\e]111\e\\');
      expect(r.events.whereType<ColorsChanged>(), hasLength(1));
    });

    test('DECSCNM is a mode the host paints, and DECRQM tells it', () {
      final r = fed(r'\e[?5h');
      expect(r.t.mode(TerminalMode.reverseVideo), isTrue);
      r.feed(r'\e[?5$p');
      expect(r.takeSent(), r'\e[?5;1$y');
      r.feed(r'\e[?5l');
      expect(r.t.mode(TerminalMode.reverseVideo), isFalse);
    });

    test('synchronized output (2026) is a mode the host acts on', () {
      final r = fed(r'\e[?2026h');
      expect(r.t.mode(TerminalMode.synchronizedOutput), isTrue);
      expect(
        r.events.whereType<ModeChanged>().map((e) => e.mode),
        contains(TerminalMode.synchronizedOutput),
      );
      r.feed(r'\e[?2026l');
      expect(r.t.mode(TerminalMode.synchronizedOutput), isFalse);
    });

    test(
      'sequences left without effect on purpose are no unknown sequence',
      () {
        // DECSCA, DECSACE, DECLL, DECREQTPARM, XTMODKEYS, ESC # 3 to 6,
        // the controls NUL, ENQ and DEL
        final r = fed('a');
        final seen = <UnsupportedSequence>[];
        r.t.onUnsupported = seen.add;
        r.feed(
          '\x00\x05\x7f\\e[1"q\\e[2*x\\e[0q\\e[1x\\e[>4;2m\\e#3\\e#4\\e#5\\e#6',
        );
        expect(seen, isEmpty);
        expect(r.rows.first, 'a');
      },
    );
  });
}
