import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/src/emulator/tcap_table.dart';
import 'package:twk_term/src/pty/pty.dart' show ptyEnvironment;
import 'package:twk_term/twk_term.dart';

import 'support.dart';

String hex(String s) => [
  for (final u in s.codeUnits)
    u.toRadixString(16).toUpperCase().padLeft(2, '0'),
].join();

/// The reply to XTGETTCAP asked for [names].
String tcap(List<String> names) =>
    fed('\x1bP+q${names.map(hex).join(';')}\x1b\\').takeSent();

void main() {
  group('device attributes', () {
    test('DA1 says VT220, ANSI color and the clipboard; DECID the same', () {
      expect(fed(r'\e[c').takeSent(), r'\e[?62;22;52c');
      expect(fed(r'\e[0c').takeSent(), r'\e[?62;22;52c');
      expect(fed(r'\eZ').takeSent(), r'\e[?62;22;52c');
      // a parameter that is not 0 asks for nothing
      expect(fed(r'\e[1c').takeSent(), '');
    });

    test('22: the 8 ANSI colors, bright ones, 256 and 24 bit', () {
      // 8 colors and 256 and 24-bit are held by emulator_test.dart,
      // 'SGR: 16, 256 and 24-bit colors in both notations'
      final r = fed(r'\e[31;42ma\e[97mb\e[38;5;200mc\e[38;2;1;2;3md');
      expect((r.fg(0, 0), r.bg(0, 0)), (Color.red, Color.green));
      expect(r.fg(1, 0), Color.brightWhite);
      expect(r.fg(2, 0), const Color.indexed(200));
      expect(r.fg(3, 0), const Color.rgb(1, 2, 3));
    });

    test('52: OSC 52 writes, reads and is answered by the host', () {
      final r = fed(r'\e]52;c;aGVsbG8=^G\e]52;c;?^G');
      expect(r.events.whereType<ClipboardWrite>().single.text, 'hello');
      expect(r.events.whereType<ClipboardRead>(), hasLength(1));
      r.t.answerClipboard('c', 'hi');
      expect(r.takeSent(), r'\e]52;c;aGk=\e\');
    });

    test('not claimed, and not done: columns, sixel, rectangles, '
        'selective erase', () {
      // 1 (132 columns): setting DECCOLM resizes nothing
      final r = fed(r'\e[?3h');
      expect(r.events.whereType<ResizeRequested>(), isEmpty);
      expect(r.t.width, 10);
      // 28 (rectangular editing) and 6 (selective erase): DECSCA is taken
      // and ignored, the erase takes every cell
      final s = fed(r'\e[1"qabc\e[1;1H\e[?2K');
      expect(s.rows.first, '');
    });

    test('DA2 and DA3 and the version', () {
      expect(fed(r'\e[>c').takeSent(), r'\e[>1;10;0c');
      expect(fed(r'\e[>0c').takeSent(), r'\e[>1;10;0c');
      expect(fed(r'\e[=c').takeSent(), r'\eP!|00000000\e\');
      expect(
        fed(r'\e[>q').takeSent(),
        r'\eP>|twk_term '
        '$twkTermVersion'
        r'\e\',
      );
      expect(
        fed(r'\e[>0q').takeSent(),
        r'\eP>|twk_term '
        '$twkTermVersion'
        r'\e\',
      );
    });
  });

  group('DECRQM', () {
    test('every mode the emulator has: reset, set, reset', () {
      // in-band resize (2048) is unknown unless the policy says (below, and
      // in_band_resize_test.dart)
      for (final m in TerminalMode.values.where(
        (m) => m != TerminalMode.inBandResize,
      )) {
        const e = r'\e';
        final prefix = m.ansi ? '$e[' : '$e[?';
        final q = '$prefix${m.code}\$p';
        String answer(Rig r) {
          r.feed(q);
          return r.takeSent();
        }

        final r = Rig();
        final on = r.t.mode(m);
        expect(answer(r), '$prefix${m.code};${on ? 1 : 2}\$y', reason: '$m');
        final h = '$prefix${m.code}h';
        final l = '$prefix${m.code}l';
        r.feed(h);
        expect(answer(r), '$prefix${m.code};1\$y', reason: '$m set');
        r.feed(l);
        expect(answer(r), '$prefix${m.code};2\$y', reason: '$m reset');
      }
    });

    test('the screens: 47, 1047, 1049 follow the alternate screen; 1048 is '
        'ready', () {
      final r = fed(r'\e[?1049h');
      for (final code in [47, 1047, 1049]) {
        r.feed('\\e[?$code\$p');
      }
      expect(r.takeSent(), r'\e[?47;1$y\e[?1047;1$y\e[?1049;1$y');
      r.feed(r'\e[?1049l\e[?47$p\e[?1048$p');
      expect(r.takeSent(), r'\e[?47;2$y\e[?1048;2$y');
    });

    test('unknown modes are 0', () {
      // DECLRMM (69) is not spoken, nor is in-band resize (2048)
      final r = Rig();
      for (final code in [0, 69, 2048, 9999]) {
        r.feed('\\e[?$code\$p');
      }
      r.feed(r'\e[3$p\e[99$p');
      expect(
        r.takeSent(),
        r'\e[?0;0$y\e[?69;0$y\e[?2048;0$y\e[?9999;0$y'
        r'\e[3;0$y\e[99;0$y',
      );
    });

    test('permanently reset (4): told, and setting them changes nothing', () {
      for (final code in [
        3, 4, 18, 19, 35, 40, 42, 45, 60, 67, //
        1001, 1034, 1035, 1036, 1037, 1039, 1042, 1043, 1070,
      ]) {
        final r = Rig()
          ..feed('\\e[?$code\$p\\e[?${code}h\\e[?$code\$p\\e[?${code}l');
        expect(
          r.takeSent(),
          '\\e[?$code;4\$y\\e[?$code;4\$y',
          reason: 'mode $code',
        );
        expect(r.events, isEmpty, reason: 'mode $code is no event');
        expect(r.rows, ['', '', '', '']);
      }
    });

    test('3, 40: 132 columns are never asked for; 45: no reverse wrap', () {
      final r = fed('\\e[?40h\\e[?3hab\\e[?45h\r\x08cd');
      expect(r.events.whereType<ResizeRequested>(), isEmpty);
      expect((r.t.width, r.t.height), (10, 4));
      // BS at column 0 stays, though reverse wraparound was asked for
      expect(r.rows.first, 'cd');
      expect(r.cursor, (2, 0));
    });

    test('4: scrolling is a jump, never smooth', () {
      final r = fed('\\e[?4h${'\n' * 6}x');
      expect(r.rows.last, 'x');
      expect(r.events, isEmpty);
    });

    test('42: no national replacement set; # and { stay ASCII', () {
      final r = fed(r'\e[?42h#{|}~');
      expect(r.rows.first, '#{|}~');
    });

    test('67: Backspace sends DEL, with the mode asked for or not', () {
      final r = fed(r'\e[?67h');
      expect(r.takeSent(), '');
      expect(
        keySequence(const KeyEvent(KeyCode.backspace)),
        '\x7f',
        reason: 'DECBKM reset: DEL',
      );
    });

    test('18, 19, 35, 60 change nothing on the screen', () {
      final r = fed(r'ab\e[?18h\e[?19h\e[?35h\e[?60hcd');
      expect(r.rows.first, 'abcd');
    });

    test('ANSI modes of no use here (4): KAM, SRM and the forms and '
        'printer modes', () {
      final codes = [1, 2, 5, 7, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19];
      final r = Rig();
      for (final c in codes) {
        r.feed('\\e[$c\$p\\e[${c}h\\e[$c\$p\\e[${c}l');
      }
      expect(
        r.takeSent(),
        [
          for (final c in codes) '\\e[$c;4\$y\\e[$c;4\$y',
        ].join().replaceAll(r'\e', '\x1b').replaceAll('\x1b', r'\e'),
      );
      expect(r.events, isEmpty);
      // KAM set would lock the keyboard: keys are still sent
      r.feed(r'\e[2h');
      expect(keySequence(const KeyEvent(KeyCode.enter)), '\r');
      // SRM: no local echo, whatever is asked
      r.feed(r'\e[12lab');
      expect(r.rows.first, 'ab');
      expect(r.takeSent(), '');
    });
  });

  group('XTGETTCAP', () {
    test('TN, Co and RGB', () {
      expect(
        tcap(['TN']),
        '\\eP1+r${hex('TN')}=${hex('xterm-256color')}\\e\\',
      );
      expect(tcap(['Co']), '\\eP1+r${hex('Co')}=${hex('256')}\\e\\');
      expect(tcap(['RGB']), '\\eP1+r${hex('RGB')}=${hex('8/8/8')}\\e\\');
    });

    test('TN is the TERM of the pseudo-terminal; 256 is the palette; RGB is '
        'what SGR 38;2 sets', () {
      expect(ptyEnvironment({}, null)['TERM'], 'xterm-256color');
      final r = fed(r'\e[38;2;255;128;1mx\e[48;2;1;2;254m \e[38;5;255my');
      expect(r.fg(0, 0), const Color.rgb(255, 128, 1));
      expect(r.bg(1, 0), const Color.rgb(1, 2, 254));
      expect(r.fg(2, 0), const Color.indexed(255));
    });

    test('a string, a number, a flag, the termcap name of a key', () {
      expect(tcap(['kcuu1']), '\\eP1+r${hex('kcuu1')}=${hex('\x1bOA')}\\e\\');
      expect(tcap(['ku']), '\\eP1+r${hex('ku')}=${hex('\x1bOA')}\\e\\');
      expect(tcap(['colors']), '\\eP1+r${hex('colors')}=${hex('256')}\\e\\');
      expect(tcap(['bce']), '\\eP1+r${hex('bce')}\\e\\');
      expect(
        tcap(['kf13']),
        '\\eP1+r${hex('kf13')}=${hex('\x1b[1;2P')}\\e\\',
      );
      expect(tcap(['F1']), tcap(['kf11']).replaceAll(hex('kf11'), hex('F1')));
      expect(
        tcap(['Smulx']),
        '\\eP1+r${hex('Smulx')}=${hex('\x1b[4:%p1%dm')}\\e\\',
      );
    });

    test('a name in lower case hex is as good', () {
      expect(
        fed('\x1bP+q${hex('TN').toLowerCase()}\x1b\\').takeSent(),
        tcap(['TN']),
      );
    });

    test('several names, one answer each, in order', () {
      expect(
        tcap(['TN', 'nosuchcap', 'Co']),
        '${tcap(['TN'])}\\eP0+r\\e\\${tcap(['Co'])}',
      );
    });

    test('what fails its check is unknown: margins, DA2 and XTVERSION '
        'replies, size', () {
      for (final n in [
        'mgc', 'smglr', 'rv', 'xr', 'RV', 'XR', // the checks that fail
        'cols', 'lines', 'co', 'li', // the screen's size is not a capability
        'pairs', 'mc5i', // not applicable to an emulator
      ]) {
        expect(tcap([n]), r'\eP0+r\e\', reason: n);
      }
    });

    test('a bad body is unknown, and never echoed', () {
      expect(fed(r'\eP+q\e\').takeSent(), r'\eP0+r\e\');
      expect(fed(r'\eP+q544e\e\').takeSent(), tcap(['TN']));
      for (final bad in ['5', 'zz', '54 4e', 'FF', '80', ';;']) {
        final r = fed('\x1bP+q$bad\x1b\\').takeSent();
        expect(r, startsWith(r'\eP0+r\e\'), reason: bad);
        expect(r, isNot(contains(bad)), reason: bad);
      }
      // the reply goes to the program's input: a body of control characters
      // (^U, CR) would be typed to its line editor
      final r = fed('\x1bP+q\x15touch pwned\r\x1b\\');
      expect(r.takeSent(), r'\eP0+r\e\');
    });

    test('at most 256 names are answered of one query', () {
      final r = fed('\x1bP+q${List.filled(300, hex('TN')).join(';')}\x1b\\');
      expect(RegExp(r'\\eP1\+r').allMatches(r.takeSent()), hasLength(256));
    });

    test('every entry of the table, by its name', () {
      for (final e in tcapEntries) {
        final eq = e.indexOf('=');
        final name = eq < 0 ? e : e.substring(0, eq);
        final want = eq < 0
            ? '\\eP1+r${hex(name)}\\e\\'
            : '\\eP1+r${hex(name)}=${hex(e.substring(eq + 1))}\\e\\';
        expect(tcap([name]), want, reason: name);
      }
    });

    test('every alias of the table answers as what it stands for', () {
      for (final a in tcapAliases) {
        final eq = a.indexOf('=');
        final alias = a.substring(0, eq);
        final target = a.substring(eq + 1);
        expect(
          tcap([alias]).replaceAll(hex(alias), hex(target)),
          tcap([target]),
          reason: alias,
        );
      }
    });
  });
}
