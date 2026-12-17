import 'package:test/test.dart';
import 'package:twk_term_conformance/src/check.dart';
import 'package:twk_term_conformance/src/terminfo.dart';
import 'package:twk_term_conformance/src/terminfo_checks.dart';
import 'package:twk_term_conformance/src/terminfo_extras.dart';
import 'package:twk_term_conformance/src/terminfo_known.dart';
import 'package:twk_term_conformance/src/terminfo_report.dart';
import 'package:twk_term_conformance/src/terminfo_table.dart';

void main() {
  group('the table', () {
    test('is xterm-256color of a recorded ncurses', () {
      expect(terminfoName, 'xterm-256color');
      expect(terminfoNcurses, startsWith('ncurses '));
      expect(terminfoTable.length, greaterThan(280));
    });

    test('has a check or a reason for every capability', () {
      expect(
        [
          for (final c in terminfoTable)
            if (!terminfoChecks.containsKey(c.name)) c.name,
        ],
        isEmpty,
      );
      expect(
        [
          for (final c in terminfoExtras)
            if (!terminfoExtraChecks.containsKey(c.name)) c.name,
        ],
        isEmpty,
      );
    });

    test('has no check of a capability it does not list', () {
      final names = {for (final c in terminfoTable) c.name};
      expect(
        [
          for (final n in terminfoChecks.keys)
            if (!names.contains(n)) n,
        ],
        isEmpty,
      );
      expect(
        [
          for (final n in terminfoKnown.keys)
            if (!names.contains(n)) n,
        ],
        isEmpty,
      );
    });

    test('lists each capability once', () {
      final names = [for (final c in terminfoTable) c.name];
      expect(names.toSet().length, names.length);
    });
  });

  group('the checks', () {
    final rows = runTerminfoChecks();
    final extras = runExtraChecks();

    test('find nothing that is not known', () {
      expect(gateFailures([...rows, ...extras]), isEmpty);
    });

    test('count every capability', () {
      final n = countVerdicts(rows);
      expect(n.values.fold(0, (a, b) => a + b), terminfoTable.length);
      expect(n[Verdict.pass], greaterThan(240));
    });

    test('the document is the same twice', () {
      expect(terminfoDocument(rows, extras), terminfoDocument(rows, extras));
    });

    // A check that cannot fail checks nothing: each of these capabilities,
    // with a value that does something else, must fail its check.
    final mutants = <String, String>{
      'cub1': r'\E[C',
      'cuf': r'\E[%p1%dD',
      'cup': r'\E[%i%p2%d;%p1%dH',
      'sgr0': r'\E[m',
      'sgr': r'\E[0%?%p6%t;2%;m',
      'setaf': r'\E[%?%p1%{8}%<%t3%p1%d%e%p1%{16}%<%t9%p1%{8}%-%d%e38;5;%p1%{1}%+%d%;m',
      'ed': r'\E[K',
      'el1': r'\E[K',
      'ech': r'\E[%p1%dP',
      'il': r'\E[%p1%dM',
      'ich': r'\E[%p1%d@\E[C',
      'csr': r'\E[%p1%d;%p2%dr',
      'kcuu1': r'\E[A',
      'kf5': r'\E[16~',
      'kDC5': r'\E[3;6~',
      'smcup': r'\E[?47h',
      'bold': r'\E[2m',
      'smkx': r'\E=',
      'smacs': r'\E(B',
      'dch': r'\E[%p1%dX',
      'ri': r'\E[A',
      'sc': r'\E[H',
      'initc': r'\E]4;%p1%d;rgb:00/00/00\E\\',
      'hts': r'\E[g',
      'indn': r'\E[%p1%dT',
      'E3': r'\E[2J',
      'Ss': r'\E[%p1%d q\E[2 q',
      'BE': r'\E[?2004l',
    };
    for (final MapEntry(key: name, value: raw) in mutants.entries) {
      test('fail for a wrong $name', () {
        final cap = Cap(name, CapKind.string, raw);
        final r = run(cap, terminfoChecks[name]!);
        expect(r.status, Status.fail, reason: '$name = $raw');
      });
    }

    test('pass for the right ones the mutants are of', () {
      for (final name in [
        for (final n in terminfoChecks.keys)
          if (terminfoChecks[n]!.check != null && !terminfoKnown.containsKey(n))
            n,
      ]) {
        final r = run(terminfoByName[name]!, terminfoChecks[name]!);
        expect(r.status, Status.pass, reason: '$name: ${r.failures}');
      }
    });
  });
}
