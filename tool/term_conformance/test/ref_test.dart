import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_term_conformance/src/ref/alacritty_convert.dart';
import 'package:twk_term_conformance/src/ref/alacritty_run.dart';
import 'package:twk_term_conformance/src/ref/libvterm_dsl.dart';
import 'package:twk_term_conformance/src/ref/libvterm_run.dart';
import 'package:twk_term_conformance/src/ref/ref_known.dart';
import 'package:twk_term_conformance/src/ref/ref_paths.dart';
import 'package:twk_term_conformance/src/ref/ref_report.dart';

void main() {
  group('the imported data', () {
    test('is of the commits THIRD_PARTY.md names', () {
      final third = File(
        '${refRoot()}/../THIRD_PARTY.md',
      ).readAsStringSync();
      for (final MapEntry(:key, :value) in upstream().entries) {
        expect(third, contains('${value['commit']}'), reason: key);
        expect(third, contains('${value['repo']}'), reason: key);
      }
    });

    test('has the licence texts', () {
      expect(
        File('${refRoot()}/alacritty/LICENSE-APACHE').readAsStringSync(),
        contains('Apache License'),
      );
      expect(
        File('${refRoot()}/libvterm/LICENSE').readAsStringSync(),
        contains('MIT License'),
      );
    });

    test('is what the upstream has: 45 cases, 43 files', () {
      expect(alacrittyCases(), hasLength(45));
      expect(libvtermFiles(), hasLength(43));
    });

    test('is small', () {
      var bytes = 0;
      for (final f in Directory(refRoot()).listSync(recursive: true)) {
        if (f is File) {
          bytes += f.lengthSync();
        }
      }
      expect(bytes, lessThan(3 * 1024 * 1024));
    });
  });

  group('the runs', () {
    final run = runAll();

    test('find nothing that is not allowed', () {
      expect(gateFailures(run), isEmpty);
    });

    test('are not mostly allowed failures', () {
      final pass = run.rows.where((r) => r.verdict == Verdict.pass).length;
      expect(pass, greaterThan(180));
    });

    test('have a reason and, for a bug, a task, for every allowed failure', () {
      for (final k in [...alacrittyKnown.values, ...libvtermKnown.values]) {
        expect(k.reason, isNotEmpty);
        expect(k.task != null, k.why == Why.bug);
        if (k.task != null) {
          expect(k.task, startsWith('term-bug-'));
        }
      }
    });

    test('are written in doc/internals/terminal/ref-tests.md', () {
      final doc = File(
        '${repoRoot()}doc/internals/terminal/ref-tests.md',
      ).readAsStringSync();
      expect(doc, refDocument(run));
    });
  });

  group('a run that cannot fail checks nothing:', () {
    test('an Alacritty case whose program wrote one more letter fails', () {
      final r = runAlacritty('sgr', mutate: (b) => [...b, 0x58]);
      expect(r.ok, isFalse);
      expect(r.kinds, contains(Kind.text));
    });

    test('one whose program wrote in color at the end fails in the color', () {
      final r = runAlacritty(
        'csi_rep',
        mutate: (b) => [...b, ...utf8.encode('\x1b[31;44;1m\x1b[HZZ')],
      );
      expect(r.kinds, containsAll([Kind.fg, Kind.bg, Kind.attrs]));
    });

    test('one whose program scrolled once more fails', () {
      final r = runAlacritty(
        'll',
        mutate: (b) => [...b, ...utf8.encode('\x1b[999;1H\n\n\n')],
      );
      expect(r.ok, isFalse);
    });

    test('one fed unchanged passes', () {
      expect(runAlacritty('sgr').ok, isTrue);
    });

    test('a libvterm block with a wrong cursor, row, reply or pen fails', () {
      const script = r'''
INIT
WANTSTATE
WANTSCREEN

!right
RESET
PUSH "AB\e[5n"
  output "\e[0n"
  ?cursor = 0,2
  ?screen_row 0 = "AB"
  ?pen bold = off

!wrong cursor
RESET
PUSH "AB"
  ?cursor = 0,3

!wrong row
RESET
PUSH "AB"
  ?screen_row 0 = "AC"

!wrong reply
RESET
PUSH "\e[5n"
  output "\e[3n"

!no reply expected
RESET
PUSH "\e[5n"

!wrong pen
RESET
PUSH "\e[1m"
  ?pen bold = off
''';
      final r = {
        for (final b in runLibvtermText('t', script)) b.name: b.ok,
      };
      expect(r, {
        'right': true,
        'wrong cursor': false,
        'wrong row': false,
        'wrong reply': false,
        'no reply expected': false,
        'wrong pen': false,
      });
    });
  });

  group('the readers', () {
    test('perl strings: escapes, concatenation and repetition', () {
      expect(perlBytes(r'"A\e[1m\x41\x{1}"'), [
        0x41, 0x1b, 0x5b, 0x31, 0x6d, 0x41, 1, //
      ]);
      expect(perlBytes(r'"e" . "\xCC\x81" x 2'), [
        0x65,
        0xcc,
        0x81,
        0xcc,
        0x81,
      ]);
      expect(perlBytes(r'"\n"x3'), [10, 10, 10]);
      expect(() => perlBytes('"a" b'), throwsFormatException);
    });

    test(r'$SEQ and $REP expand', () {
      final ls = parseLines(
        '\$SEQ 1 3: PUSH "\\e[\\#A"\n\$REP 2: PUSH "x"\n# no\n\n!h\n',
      );
      expect(ls.whereType<Command>().map((c) => c.arg), [
        r'"\e[1A"',
        r'"\e[2A"',
        r'"\e[3A"',
        '"x"',
        '"x"',
      ]);
      expect(ls.last, isA<Heading>());
    });

    test("Alacritty's grid is written as runs and read back", () {
      Map<String, Object?> cell(String c, [String flags = '']) => {
        'c': c,
        'fg': {'Named': 'Foreground'},
        'bg': {'Indexed': 4},
        'flags': flags,
        'extra': null,
      };
      Map<String, Object?> row(List<Map<String, Object?>> cs) => {
        'inner': cs,
        'occ': 0,
      };
      final json = jsonEncode({
        'raw': {
          'inner': [
            row([cell('b'), cell(' '), cell(' ', 'BOLD')]),
            row([cell('a'), cell('a'), cell('x')]),
          ],
          'zero': 0,
        },
      });
      final g = RefGrid.decode(encodeGrid(json, cols: 3, lines: 1, limit: 5));
      // stored bottom to top: the second row is the first
      expect(g.history, 1);
      expect(g.rows[0].map((r) => (r.n, r.c)), [(2, 'a'), (1, 'x')]);
      expect(g.rows[1].map((r) => (r.n, r.c, r.flags)), [
        (1, 'b', ''),
        (1, ' ', ''),
        (1, ' ', 'BOLD'),
      ]);
      expect(g.rows[1].first.bg, 'i4');
      expect(g.limit, 5);
    });
  });
}
