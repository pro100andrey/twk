import 'package:test/test.dart';
import 'package:twk_term_conformance/src/terminfo.dart';
import 'package:twk_term_conformance/src/terminfo_checks.dart';
import 'package:twk_term_conformance/src/tparm.dart';

String cap(String name, [List<Object> params = const []]) =>
    tparm(terminfoByName[name]!.value, params);

void main() {
  group('tparm', () {
    test('%i makes the first two parameters 1-based', () {
      expect(cap('cup', [0, 0]), '\x1b[1;1H');
      expect(cap('cup', [5, 10]), '\x1b[6;11H');
      expect(cap('hpa', [7]), '\x1b[8G');
    });

    test('a conditional chooses by the parameter', () {
      expect(cap('setaf', [1]), '\x1b[31m');
      expect(cap('setaf', [9]), '\x1b[91m');
      expect(cap('setaf', [200]), '\x1b[38;5;200m');
      expect(cap('setab', [7]), '\x1b[47m');
      expect(cap('setab', [15]), '\x1b[107m');
      expect(cap('setab', [16]), '\x1b[48;5;16m');
    });

    test('%m and %/ take the sign of the dividend, as C does', () {
      // Values from ncurses' tparm (tiparm probe): -7 % 4 is -3, -7 / 4 is -1.
      expect(tparm('%p1%p2%-%p3%m%d', [3, 10, 4]), '-3');
      expect(tparm('%p1%p2%-%p3%/%d', [3, 10, 4]), '-1');
      expect(tparm('%p1%p2%m%d', [-7, 3]), '-1');
      expect(tparm('%p1%p2%/%d', [-7, 2]), '-3');
      expect(tparm('%p1%p2%m%d', [7, 0]), '0');
    });

    test('%x, %X and %o print a negative value unsigned, as C does', () {
      // Values from ncurses' tparm (tiparm probe): 3 - 10 is -7.
      expect(tparm('%p1%p2%-%x', [3, 10]), 'fffffff9');
      expect(tparm('%p1%p2%-%X', [3, 10]), 'FFFFFFF9');
      expect(tparm('%p1%p2%-%o', [3, 10]), '37777777771');
      expect(tparm('%p1%p2%-%4x', [3, 10]), 'fffffff9');
      expect(tparm('%p1%x', [255]), 'ff');
    });

    test('sgr takes nine parameters', () {
      expect(
        cap('sgr', [0, 0, 0, 0, 0, 0, 0, 0, 0]),
        '\x1b(B\x1b[0m',
      );
      expect(
        cap('sgr', [1, 1, 0, 1, 0, 1, 0, 0, 1]),
        '\x1b(0\x1b[0;1;4;7;5m',
      );
    });

    test('%2.2X and arithmetic: initc', () {
      expect(
        cap('initc', [5, 1000, 0, 500]),
        '\x1b]4;5;rgb:FF/00/7F\x1b\\',
      );
    });

    test('%c and a second parameter: rep', () {
      expect(cap('rep', [0x78, 5]), 'x\x1b[4b');
    });

    test('%= and %t of XM', () {
      expect(cap('XM', [1]), '\x1b[?1006;1000h');
      expect(cap('XM', [0]), '\x1b[?1006;1000l');
    });

    test('%s takes strings', () {
      expect(cap('Ms', ['c', 'aGk=']), '\x1b]52;c;aGk=\x07');
    });

    test('padding is dropped', () {
      expect(cap('flash'), '\x1b[?5h\x1b[?5l');
    });

    test('nested conditional with else', () {
      const v = '%?%p1%{2}%<%tlow%e%p1%{4}%<%tmid%ehigh%;';
      expect(tparm(v, [1]), 'low');
      expect(tparm(v, [3]), 'mid');
      expect(tparm(v, [9]), 'high');
    });

    test('Setulc splits a color into its bytes', () {
      expect(
        tparm(
          r'\E[58:2::%p1%{65536}%/%d:%p1%{256}%/%{255}%&%d:%p1%{255}%&%dm'
              .replaceAll(r'\E', '\x1b'),
          [0xFF8001],
        ),
        '\x1b[58:2::255:128:1m',
      );
    });

    test('printf forms', () {
      expect(tparm('%p1%3d|%p1%:-3d|%p1%03d|%p1%x', [7]), '  7|7  |007|7');
      expect(tparm('%%%p1%c', [65]), '%A');
    });
  });

  group('terminfo strings', () {
    test('escapes', () {
      expect(unescapeTerminfo(r'\E[1m'), '\x1b[1m');
      expect(unescapeTerminfo('^G^H^?^['), '\x07\x08\x7f\x1b');
      expect(unescapeTerminfo(r'\n\r\t\s\\\^\,\:'), '\n\r\t \\^,:');
      expect(unescapeTerminfo(r'\200\0'), '\u0080\u0000');
    });

    test('infocmp output is parsed into capabilities', () {
      final caps = parseInfocmp(
        'xterm|x,\n\tam,\n\tcolors#0x100,\n\tcols#80,\n\tcup=\\E[%i%p1%d;%p2%dH,\n',
      );
      expect([for (final c in caps) c.name], ['am', 'colors', 'cols', 'cup']);
      expect(caps[0].kind, CapKind.boolean);
      expect(caps[1].number, 256);
      expect(caps[3].kind, CapKind.string);
      expect(caps[3].raw, r'\E[%i%p1%d;%p2%dH');
    });
  });
}
