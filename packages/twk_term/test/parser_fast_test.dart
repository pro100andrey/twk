// The parser reads a CSI sequence whole in one loop and skips the bodies of
// OSC-less strings (APC, PM, SOS, an ignored DCS) at once, when the bytes
// are all in the chunk. Fed a byte at a time the chunk never holds a whole
// sequence, so only the state machine runs: the two must hand the handler
// the same events.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/src/emulator/parser.dart';

/// Every call the parser makes, as a line of text.
final class Log implements VtHandler {
  final events = <String>[];

  String _params(VtParams p) => [
    for (var i = 0; i < p.length; i++)
      '${p.isSub(i) ? ':' : ';'}${p.values[i]}',
  ].join();

  @override
  int printAscii(Uint8List data, int start, int end) {
    // a run may be cut by a chunk: only the bytes count; CR and LF are
    // part of it, as the handler takes them
    var i = start;
    for (; i < end; i++) {
      final b = data[i];
      if (b == 0x0A || b == 0x0D) {
        events.add('x$b');
      } else if (b >= 0x20 && b < 0x7F) {
        events.add('c$b');
      } else {
        break;
      }
    }
    return i;
  }

  @override
  int printUtf8(Uint8List data, int start, int end) => start;

  @override
  void sgr(VtParams params) => csiDispatch(params, 0, 0, 0x6D);

  @override
  void cursorPosition(VtParams params) => csiDispatch(params, 0, 0, 0x48);

  @override
  void printText(String text) {
    for (final r in text.runes) {
      events.add('c$r');
    }
  }

  @override
  void printUnits(Uint16List units, int length) =>
      printText(String.fromCharCodes(units, 0, length));

  @override
  void execute(int byte) => events.add('x$byte');

  @override
  void escDispatch(int intermediates, int finalByte) =>
      events.add('esc $intermediates $finalByte');

  @override
  void csiDispatch(
    VtParams params,
    int prefix,
    int intermediates,
    int final_,
  ) => events.add(
    'csi ${params.length}${_params(params)} p$prefix i$intermediates f$final_',
  );

  @override
  void oscDispatch(Uint8List data, int length, {required bool bel}) =>
      events.add('osc ${data.sublist(0, length)} $bel');

  @override
  void dcsDispatch(
    VtParams params,
    int prefix,
    int intermediates,
    int final_,
    Uint8List data,
    int length,
  ) => events.add(
    'dcs ${params.length}${_params(params)} p$prefix i$intermediates '
    'f$final_ ${data.sublist(0, length)}',
  );
}

/// What [chunks] make of the parser, then a final `m` that shows its state.
List<String> run(Iterable<List<int>> chunks) {
  final log = Log();
  final parser = VtParser(log);
  for (final c in chunks) {
    parser.feed(c);
  }
  return log.events;
}

List<int> bytes(String s) => s.codeUnits;

/// [data] whole, a byte at a time, and cut in two at every point: one
/// result.
void agree(List<int> data, {String? reason}) {
  final whole = run([data]);
  expect(
    run([
      for (final b in data) [b],
    ]),
    whole,
    reason: 'bytes: $reason',
  );
  for (var cut = 1; cut < data.length; cut++) {
    expect(
      run([data.sublist(0, cut), data.sublist(cut)]),
      whole,
      reason: 'cut at $cut: $reason',
    );
  }
}

void main() {
  group('CSI read whole', () {
    final forms = <String, String>{
      'no parameters': '\x1b[m',
      'one': '\x1b[31m',
      'left out': '\x1b[;5H',
      'all left out': '\x1b[;;;m',
      'trailing separator': '\x1b[1;2;m',
      'sub-parameters': '\x1b[38:2::10:20:30m',
      'mixed': '\x1b[1;38:5:200;4:3m',
      'colon first': '\x1b[:1m',
      'private ?': '\x1b[?1049h',
      'private >': '\x1b[>4;1m',
      'private <': '\x1b[<0;10;5M',
      'private =': '\x1b[=1c',
      'a late marker': '\x1b[1?m',
      'an intermediate': '\x1b[2 q',
      'an intermediate after parameters': '\x1b[1;2\$p',
      'a second marker': '\x1b[?>1h',
      'a control inside': '\x1b[1\x08;2H',
      'CAN inside': '\x1b[1\x18Xm',
      'ESC inside': '\x1b[1\x1b[2m',
      'DEL inside': '\x1b[1\x7f2m',
      'a byte above 0x7E as final': '\x1b[1\x7e',
      'clamped': '\x1b[99999999999m',
      'at the clamp': '\x1b[65535;65536;65537m',
    };
    for (final MapEntry(key: name, value: form) in forms.entries) {
      test('$name, any cut', () {
        agree(bytes('ab${form}cd'), reason: name);
      });
    }

    test('0xFFFF clamps a parameter', () {
      expect(run([bytes('\x1b[99999999999;70000;65535m')]), [
        'csi 3;65535;65535;65535 p0 i0 f109',
      ]);
    });

    test('a sub-parameter is flagged', () {
      expect(run([bytes('\x1b[38:2::1:2:3;4m')]), [
        'csi 7;38:2:-1:1:2:3;4 p0 i0 f109',
      ]);
    });

    for (final n in [30, 31, 32, 33, 34, 40]) {
      test('$n parameters', () {
        final form = '\x1b[${List.filled(n, '7').join(';')}H';
        agree(bytes('x${form}y'), reason: '$n parameters');
        final log = run([bytes(form)]);
        expect(log, hasLength(1));
        final length = n < 32 ? n : 32;
        expect(log.single, startsWith('csi $length;7'));
      });
    }

    test('32 parameters with sub-parameters among them', () {
      final form = '\x1b[${List.generate(40, (i) => '$i').join(':')};1:2;3m';
      agree(bytes(form), reason: 'colons');
    });

    test('the state after one is the ground', () {
      // a sequence cut short by the end of a chunk goes on in the next
      final log = Log();
      VtParser(log)
        ..feed(bytes('\x1b[3'))
        ..feed(bytes('1mA'));
      expect(log.events, ['csi 1;31 p0 i0 f109', 'c65']);
    });
  });

  group('skipped strings', () {
    final strings = <String, String>{
      'APC': '\x1b_Gf=24;AAAA\x1b\\',
      'APC ended by BEL': '\x1b_abc\x07',
      'PM': '\x1b^private\x1b\\',
      'SOS': '\x1bXstart\x1b\\',
      'DCS with a bad parameter': '\x1bP1\x3a2\$q-body\x1b\\',
      'DCS ignored by a late marker': '\x1bP1?2 body\x1b\\',
      'ESC inside, not a terminator': '\x1b_ab\x1bcd\x1b\\',
      'CAN inside': '\x1b_ab\x18cd',
      'SUB inside': '\x1b_ab\x1acd',
      'BEL inside': '\x1b_ab\x07cd',
      'ST then more': '\x1b_x\x1b\\\x1b[1mz',
      'UTF-8 inside': '\x1b_héllo 中\x1b\\',
      'empty': '\x1b_\x1b\\',
    };
    for (final MapEntry(key: name, value: s) in strings.entries) {
      test('$name, any cut', () {
        agree(bytes('ab${s}cd'), reason: name);
      });
      test('$name, in three pieces', () {
        final data = bytes('<$s>');
        final whole = run([data]);
        for (var a = 1; a < data.length; a++) {
          for (var b = a; b < data.length; b++) {
            expect(
              run([data.sublist(0, a), data.sublist(a, b), data.sublist(b)]),
              whole,
              reason: '$a, $b',
            );
          }
        }
      });
    }

    test('a skipped body prints nothing', () {
      expect(run([bytes('\x1b_hello\x1b\\!')]), ['c33']);
    });
  });

  group('fuzzed', () {
    // pieces that hit every branch of the fast paths
    const pieces = [
      '\x1b[',
      '\x1b',
      '[',
      ';',
      ':',
      '?',
      '>',
      '<',
      '=',
      ' ',
      r'$',
      '!',
      '0',
      '1',
      '38',
      '999999',
      'm',
      'H',
      'h',
      'q',
      'A',
      '~',
      '\x18',
      '\x1a',
      '\x07',
      '\x08',
      '\x7f',
      '\n',
      '\x1b\\',
      '\x1b_',
      '\x1bP',
      '\x1b^',
      '\x1bX',
      '\x1b]0;t\x07',
      'é',
      '中',
      'x',
      ' ',
      '\x9b',
    ];
    test('one write, a byte at a time and random chunks agree', () {
      final random = Random(2024);
      for (var n = 0; n < 4000; n++) {
        final data = <int>[];
        final count = 1 + random.nextInt(24);
        for (var k = 0; k < count; k++) {
          final piece = pieces[random.nextInt(pieces.length)];
          data.addAll(utf8.encode(piece));
        }
        final whole = run([data]);
        expect(
          run([
            for (final b in data) [b],
          ]),
          whole,
          reason: '$data',
        );
        final chunks = <List<int>>[];
        for (var i = 0; i < data.length;) {
          final end = min(data.length, i + 1 + random.nextInt(9));
          chunks.add(data.sublist(i, end));
          i = end;
        }
        expect(run(chunks), whole, reason: '$data in $chunks');
      }
    });

    test('a long body of a skipped string in chunks of every size', () {
      final data = bytes('\x1b_${'x' * 300}\x07tail\x1b^${'y' * 70}\x1b\\z');
      final whole = run([data]);
      for (var size = 1; size < 80; size++) {
        final chunks = [
          for (var i = 0; i < data.length; i += size)
            data.sublist(i, min(data.length, i + size)),
        ];
        expect(run(chunks), whole, reason: 'size $size');
      }
    });
  });
}
