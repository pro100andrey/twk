import 'package:test/test.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

/// One query, the reply of the default policy (what the emulator has always
/// said) and the reply of the policy that denies it.
typedef _Row = ({
  String name,
  String query,
  String byDefault,
  AnswersPolicy denying,
  String denied,
});

const _version = r'\eP>|twk_term 0.5.0\e\';

final _rows = <_Row>[
  (
    name: 'DECRQM 2026',
    query: r'\e[?2026$p',
    byDefault: r'\e[?2026;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {2026}),
    denied: r'\e[?2026;0$y',
  ),
  (
    name: 'DECRQM 2027',
    query: r'\e[?2027$p',
    byDefault: r'\e[?2027;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {2027}),
    denied: r'\e[?2027;0$y',
  ),
  (
    name: 'DECRQM 2031',
    query: r'\e[?2031$p',
    byDefault: r'\e[?2031;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {2031}),
    denied: r'\e[?2031;0$y',
  ),
  (
    name: 'DECRQM 2048',
    query: r'\e[?2048$p',
    byDefault: r'\e[?2048;0$y',
    denying: const AnswersPolicy(inBandResize: true),
    denied: r'\e[?2048;2$y', // here the policy turns it on
  ),
  (
    name: 'DECRQM 69',
    query: r'\e[?69$p',
    byDefault: r'\e[?69;0$y',
    denying: const AnswersPolicy(unrecognisedModes: {69}),
    denied: r'\e[?69;0$y',
  ),
  (
    name: 'DECRQM 47 denied is unknown',
    query: r'\e[?47$p',
    byDefault: r'\e[?47;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {47}),
    denied: r'\e[?47;0$y',
  ),
  (
    name: 'DECRQM 1047 denied is unknown',
    query: r'\e[?1047$p',
    byDefault: r'\e[?1047;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {1047}),
    denied: r'\e[?1047;0$y',
  ),
  (
    name: 'DECRQM 1048 denied is unknown',
    query: r'\e[?1048$p',
    byDefault: r'\e[?1048;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {1048}),
    denied: r'\e[?1048;0$y',
  ),
  (
    name: 'DECRQM 1049 is not touched by a denial of others',
    query: r'\e[?1049$p',
    byDefault: r'\e[?1049;2$y',
    denying: const AnswersPolicy(unrecognisedModes: {2026, 2027}),
    denied: r'\e[?1049;2$y',
  ),
  (
    name: 'DA1',
    query: r'\e[c',
    byDefault: r'\e[?62;22;52c',
    denying: const AnswersPolicy(deviceAttributes: false),
    denied: '',
  ),
  (
    name: 'DA1 with 0',
    query: r'\e[0c',
    byDefault: r'\e[?62;22;52c',
    denying: const AnswersPolicy(deviceAttributes: false),
    denied: '',
  ),
  (
    name: 'DECID',
    query: r'\eZ',
    byDefault: r'\e[?62;22;52c',
    denying: const AnswersPolicy(deviceAttributes: false),
    denied: '',
  ),
  (
    name: 'DA2 stays under a DA1 denial',
    query: r'\e[>c',
    byDefault: r'\e[>1;10;0c',
    denying: const AnswersPolicy(deviceAttributes: false),
    denied: r'\e[>1;10;0c',
  ),
  (
    name: 'XTVERSION',
    query: r'\e[>q',
    byDefault: _version,
    denying: const AnswersPolicy(version: null),
    denied: '',
  ),
  (
    name: 'XTVERSION named',
    query: r'\e[>0q',
    byDefault: _version,
    denying: const AnswersPolicy(version: 'twk-vscode(0.1.0)'),
    denied: r'\eP>|twk-vscode(0.1.0)\e\',
  ),
  (
    name: 'CSI 16 t',
    query: r'\e[16t',
    byDefault: r'\e[6;20;4t',
    denying: const AnswersPolicy(cellSize: false),
    denied: '',
  ),
  (
    name: 'CSI 14 t, the window in pixels, is the cell size times the cells',
    query: r'\e[14t',
    byDefault: r'\e[4;80;40t',
    denying: const AnswersPolicy(cellSize: false),
    denied: '',
  ),
  (
    name: 'DSR 996, the color scheme',
    query: r'\e[?996n',
    byDefault: r'\e[?997;1n',
    denying: const AnswersPolicy(unrecognisedModes: {2031}),
    denied: '',
  ),
  (
    name: 'OSC 10',
    query: r'\e]10;?^G',
    byDefault:
        r'\e]10;rgb:e5e5/e5e5/e5e5'
        '\x07',
    denying: const AnswersPolicy(colorQueries: ColorQueries.deny),
    denied: '',
  ),
  (
    name: 'OSC 11 ended by ST',
    query: r'\e]11;?\e\',
    byDefault: r'\e]11;rgb:0000/0000/0000\e\',
    denying: const AnswersPolicy(colorQueries: ColorQueries.deny),
    denied: '',
  ),
  (
    name: 'OSC 12',
    query: r'\e]12;?^G',
    byDefault:
        r'\e]12;rgb:e5e5/e5e5/e5e5'
        '\x07',
    denying: const AnswersPolicy(colorQueries: ColorQueries.deny),
    denied: '',
  ),
  (
    name: 'kitty keyboard query',
    query: r'\e[?u',
    byDefault: r'\e[?0u',
    denying: const AnswersPolicy(kittyKeyboard: false),
    denied: '',
  ),
  (
    name: 'OSC 4',
    query: r'\e]4;1;?^G',
    byDefault:
        r'\e]4;1;rgb:cdcd/0000/0000'
        '\x07',
    denying: const AnswersPolicy(colorQueries: ColorQueries.deny),
    denied: '',
  ),
];

Rig _rig([AnswersPolicy? policy]) {
  final r = Rig(answers: policy ?? const AnswersPolicy());
  r.t
    ..cellPixelWidth = 4
    ..cellPixelHeight = 20;
  return r;
}

void main() {
  group('the default policy answers as the emulator always has', () {
    for (final row in _rows) {
      test(row.name, () {
        final r = _rig()..feed(row.query);
        expect(r.takeSent().replaceAll('\x07', '^G'), _norm(row.byDefault));
      });
    }

    test('the default is the policy a new emulator has', () {
      final a = TerminalEmulator().answers;
      expect(a.unrecognisedModes, isEmpty);
      expect(a.inBandResize, isFalse);
      expect(a.deviceAttributes, isTrue);
      expect(a.colorQueries, ColorQueries.answer);
      expect(a.version, 'twk_term 0.5.0');
      expect(a.cellSize, isTrue);
      expect(a.kittyKeyboard, isTrue);
    });
  });

  group('without the kitty keyboard protocol', () {
    const policy = AnswersPolicy(kittyKeyboard: false);

    test('a push, set and pop change nothing and nothing is asked', () {
      final r = Rig(answers: policy)
        ..feed(r'\e[>1u\e[=3;1u')
        ..feed(r'\e[?u');
      expect(r.t.keyboardFlags, 0);
      expect(r.takeSent(), '');
      r.feed(r'\e[<u');
      expect(r.t.keyboardFlags, 0);
    });

    test('with it a push is honoured and the query says so', () {
      final r = Rig()..feed(r'\e[>1u\e[?u');
      expect(r.t.keyboardFlags, 1);
      expect(r.takeSent(), r'\e[?1u');
    });
  });

  group('a policy that denies', () {
    for (final row in _rows) {
      test(row.name, () {
        final r = _rig(row.denying)..feed(row.query);
        expect(r.takeSent().replaceAll('\x07', '^G'), _norm(row.denied));
      });
    }
  });

  group('a denied mode is not recognised', () {
    test('DECSET and DECRST leave it alone and the census counts them', () {
      final seen = <UnsupportedSequence>[];
      final r = Rig(
        answers: const AnswersPolicy(unrecognisedModes: {2027}),
        strict: false,
      );
      r.t.onUnsupported = seen.add;
      r
        ..feed(r'\e[?2027h\e[?2027$p')
        ..feed(r'\e[?2026h');
      expect(r.takeSent(), r'\e[?2027;0$y');
      expect(r.t.mode(TerminalMode.graphemeClustering), isFalse);
      expect(r.t.mode(TerminalMode.synchronizedOutput), isTrue);
      expect(seen.where((s) => s.private && s.number == 2027), hasLength(1));
    });

    test('denying synchronized output makes 2026 a no-op', () {
      final r = Rig(
        answers: const AnswersPolicy(unrecognisedModes: {2026}),
        strict: false,
      )..feed(r'\e[?2026h');
      expect(r.t.mode(TerminalMode.synchronizedOutput), isFalse);
      expect(r.events.whereType<ModeChanged>(), isEmpty);
    });

    test('the policy may change while the program runs', () {
      final r = Rig()
        ..feed(r'\e[?2027$p')
        ..t.answers = const AnswersPolicy(unrecognisedModes: {2027})
        ..feed(r'\e[?2027$p');
      expect(r.takeSent(), r'\e[?2027;2$y\e[?2027;0$y');
    });
  });

  group('color queries left to the host', () {
    const policy = AnswersPolicy(colorQueries: ColorQueries.event);

    test('OSC 10, 11 and 12 and OSC 4 are events, the emulator is silent', () {
      final r = Rig(answers: policy)
        ..feed(r'\e]10;?^G\e]11;?\e\\e]12;?^G\e]4;1;?^G\e]4;2;?;3;?\e\');
      expect(r.takeSent(), '');
      final asked = r.events.whereType<ColorQueryRequested>().toList();
      expect(
        [for (final q in asked) (q.code, q.index, q.terminator)],
        [
          (10, null, '\x07'),
          (11, null, '\x1b\\'),
          (12, null, '\x07'),
          (4, 1, '\x07'),
          (4, 2, '\x1b\\'),
          (4, 3, '\x1b\\'),
        ],
      );
    });

    test('a query chained over OSC 10 asks each color after it', () {
      final r = Rig(answers: policy)..feed(r'\e]10;?;?^G');
      expect(
        [
          for (final q in r.events.whereType<ColorQueryRequested>()) q.code,
        ],
        [10, 11],
      );
    });

    test('answerColorQuery says what the host gives, ended as asked', () {
      final r = Rig(answers: policy)..feed(r'\e]11;?\e\\e]4;5;?^G\e]12;?^G');
      final asked = r.events.whereType<ColorQueryRequested>().toList();
      r.t
        ..answerColorQuery(asked[0], 0x1E1E1E)
        ..answerColorQuery(asked[1], 0xFF8000)
        ..answerColorQuery(asked[2], 0x010203);
      expect(
        r.takeSent(),
        r'\e]11;rgb:1e1e/1e1e/1e1e\e\'
        '\\e]4;5;rgb:ffff/8080/0000\x07'
        '\\e]12;rgb:0101/0202/0303\x07',
      );
    });

    test('setting a color is not a query and is not an event', () {
      final r = Rig(answers: policy)..feed(r'\e]10;#102030^G\e]4;1;#abcdef^G');
      expect(r.events.whereType<ColorQueryRequested>(), isEmpty);
      expect(r.events.whereType<ColorsChanged>(), isNotEmpty);
    });
  });
}

/// `^G` for BEL in the rows' text.
String _norm(String s) => s.replaceAll('\x07', '^G');
