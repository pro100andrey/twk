// Fixes of the eleventh review of the image store: switching the protocols
// kept drops the images of the others, and a protocol not kept is skipped by
// the parser, its string never buffered.
// ignore_for_file: cascade_invocations
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';
import 'package:twk_term/src/emulator/parser.dart';

const _kitty = '\x1b_Ga=T,f=24,s=1,v=1;AAAA\x1b\\';
const _sixel = '\x1bPq"1;1;8;16#0;2;0;0;0~\x1b\\';

TerminalEmulator _term() {
  final t = TerminalEmulator(width: 20, height: 4, scrollbackLimit: 100);
  t
    ..cellPixelWidth = 8
    ..cellPixelHeight = 16
    ..keepImages = true;
  return t;
}

final class _Handler implements VtHandler {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('switching the protocol drops the images of the one left', () {
    final t = _term();
    t.feedText(_kitty);
    expect(t.images.placements, hasLength(1));
    t.imageProtocols = {ImageProtocol.sixel};
    expect(t.images.placements, isEmpty);
    t.feedText(_sixel);
    expect(t.images.placements, hasLength(1));
  });

  test('setting the same protocols again keeps the images', () {
    final t = _term();
    t.feedText(_kitty);
    t.imageProtocols = {...ImageProtocol.values};
    expect(t.images.placements, hasLength(1));
  });

  group('the parser skips a kind not asked for', () {
    for (final (name, kind, bytes) in [
      ('kitty', VtParser.imageKitty, [0x1b, 0x5f, 0x47]),
      ('sixel', VtParser.imageSixel, [0x1b, 0x50, 0x71]),
      (
        'iterm2',
        VtParser.imageIterm2,
        [0x1b, 0x5d, ...'1337;File='.codeUnits],
      ),
    ]) {
      test(name, () {
        final told = <int>[];
        final p = VtParser(_Handler())
          ..imageLimit = 4 << 20
          ..imageKinds = VtParser.imageAll & ~kind
          ..onImageString = (k, params, data, length, truncated) => told.add(k);
        final big = Uint8List(3 << 20)..fillRange(0, 3 << 20, 0x41);
        p.feed([...bytes, ...big, 0x1b, 0x5c]);
        expect(told, isEmpty);
        expect(p.stringCapacity, lessThanOrEqualTo(VtParser.maxString));
        // and asked for, it is told
        p.imageKinds = kind;
        p.feed([...bytes, 0x41, 0x1b, 0x5c]);
        expect(told, hasLength(1));
      });
    }
  });
}
