import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

List<UnsupportedSequence> census(String input) {
  final seen = <UnsupportedSequence>[];
  TerminalEmulator(onUnsupported: seen.add).feedText(input);
  return seen;
}

void main() {
  group('onUnsupported', () {
    test('an ESC by its intermediates and final', () {
      final s = census('\x1b(\$a').single;
      expect(s.kind, UnsupportedKind.esc);
      expect(s.intermediates, r'($');
      expect(s.key, r'ESC ($a');
    });

    test('a CSI by its marker, intermediates and final, with its params', () {
      final seen = census('\x1b[1;2!z\x1b[?5;6Z\x1b[>1;2z\x1b[;3z');
      expect(seen.map((s) => s.key), [
        'CSI !z',
        'CSI ?Z',
        'CSI >z',
        'CSI z',
      ]);
      expect(seen[0].params, [1, 2]);
      expect(seen[0].intermediates, '!');
      expect(seen[1].prefix, '?');
      expect(seen[3].params, [-1, 3]);
    });

    test('a space among the intermediates is written SP in the key', () {
      final s = census('\x1b[> q').single;
      expect(s.key, 'CSI >SPq');
      expect(s.intermediates, ' ');
    });

    test('a stream cut anywhere tells the same sequences', () {
      const input =
          '\x1b[?9999h\x1b]9999;x\x07\x1b_Gi=1;AAAA\x1b\\\x1bPzq\x1b\\'
          '\x1b[1;2!z\x1b[> q\x1bPq#0\x1b\\';
      final whole = census(input).map((s) => s.key).toList();
      final seen = <String>[];
      final term = TerminalEmulator(onUnsupported: (s) => seen.add(s.key));
      for (final unit in input.codeUnits) {
        term.feedText(String.fromCharCode(unit));
      }
      expect(seen, whole);
      expect(whole, hasLength(7));
    });

    test('a mode number, DEC private or not, set or reset', () {
      final seen = census('\x1b[?9999;8888l\x1b[?7777h');
      expect(seen.map((s) => s.key), [
        'CSI ? 9999 l',
        'CSI ? 8888 l',
        'CSI ? 7777 h',
      ]);
      expect(seen.every((s) => s.kind == UnsupportedKind.mode), isTrue);
      expect(seen.last.private && seen.last.set, isTrue);
      expect(seen.first.number, 9999);
    });

    test('an OSC by its number, or by its text without one', () {
      final seen = census('\x1b]9999;x\x07\x1b]abc\x07');
      expect(seen[0].key, 'OSC 9999');
      expect(seen[0].number, 9999);
      expect(seen[1].key, 'OSC (no number)');
      expect(seen[1].text, 'abc');
    });

    test('a string skipped whole: APC, PM, SOS and a sixel, by their body', () {
      final seen = census(
        '\x1b_Gi=1;AAAA\x1b\\\x1b^private\x1b\\\x1bXs\x1b\\'
        '\x1bPq#0;2;0;0;0\x1b\\\x1b_\x1b\\',
      );
      expect(seen.map((s) => s.key), [
        'APC G',
        'PM p',
        'SOS s',
        'DCS q',
        'APC',
      ]);
      expect(seen.every((s) => s.kind == UnsupportedKind.string), isTrue);
    });

    test('a string skipped whole is no error under strict', () {
      TerminalEmulator(strict: true).feedText('\x1b_Gi=1;AAAA\x1b\\');
    });

    test('a DCS by its final byte', () {
      expect(census('\x1bPzq\x1b\\').single.key, 'DCS z');
    });

    test('what the emulator knows or leaves reset on purpose is not one', () {
      expect(
        census('\x1b[1;2Z\x1b[5h\x1b[?3h\x1b[?2026h\x1b]0;t\x07\x1b[2J'),
        isEmpty,
      );
    });

    test('the sequence is ignored: the text around it is drawn', () {
      final term = TerminalEmulator(width: 10, height: 2, onUnsupported: (_) {})
        ..feedText('a\x1b[?9999hb');
      expect(term.lineText(0), 'ab');
    });

    test('with none set and not strict, nothing is told or thrown', () {
      TerminalEmulator().feedText('\x1b[?9999h\x1b]9999;x\x07');
    });
  });

  group('strict', () {
    String message(String input) {
      try {
        TerminalEmulator(strict: true).feedText(input);
      } on FormatException catch (e) {
        return e.message;
      }
      return '';
    }

    test('throws the lines it always did', () {
      expect(message('\x1b(\$a'), r'unsupported sequence: ESC ($a');
      expect(message('\x1b[1;2!z'), 'unsupported sequence: CSI ;1;2!z');
      expect(message('\x1b[?5;6Z'), 'unsupported sequence: CSI ?;5;6 Z');
      expect(message('\x1b[?9999h'), 'unsupported sequence: CSI ? 9999 h');
      expect(message('\x1b]9999;x\x07'), 'unsupported sequence: OSC 9999');
      expect(message('\x1b]abc\x07'), 'unsupported sequence: OSC abc');
      expect(message('\x1bPzq\x1b\\'), 'unsupported sequence: DCS z');
    });

    test('tells the hook first, then throws', () {
      final seen = <UnsupportedSequence>[];
      final term = TerminalEmulator(strict: true, onUnsupported: seen.add);
      expect(() => term.feedText('\x1b[?9999h'), throwsFormatException);
      expect(seen.single.key, 'CSI ? 9999 h');
    });

    test('a feed that threw leaves the next one working', () {
      final term = TerminalEmulator(strict: true);
      expect(() => term.feedText('ab\x1b[?9999hcd'), throwsFormatException);
      term.feedText('xyz');
      expect(term.text, contains('xyz'));
    });

    test('a callback that threw leaves the next feed working', () {
      var throwing = true;
      final term = TerminalEmulator(
        onOutput: (_) {
          if (throwing) {
            throw StateError('callback');
          }
        },
      );
      expect(() => term.feedText('\x1b[5n'), throwsStateError);
      throwing = false;
      term.feedText('abc');
    });
  });
}
