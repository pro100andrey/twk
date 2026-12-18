// Fixes of the thirteenth review of the image store: an image string skipped
// at its end (its kind left out while it was open) shrinks the buffer, an
// iTerm2 File string is skipped at its end without a dispatch, and the
// transitions of the strings of a kind left out.
// ignore_for_file: cascade_invocations
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/src/emulator/parser.dart';

final class _Handler implements VtHandler {
  final oscs = <int>[];

  @override
  void oscDispatch(Uint8List data, int length, {required bool bel}) =>
      oscs.add(length);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final _big = Uint8List(3 << 20)..fillRange(0, 3 << 20, 0x41);

void main() {
  test('a sixel skipped at its end shrinks the buffer', () {
    final told = <int>[];
    final p = VtParser(_Handler())
      ..imageLimit = 4 << 20
      ..onImageString = (k, params, data, length, truncated) => told.add(k);
    p.feed([0x1b, 0x50, 0x71, ..._big]);
    expect(p.stringCapacity, greaterThan(VtParser.maxString));
    p.imageKinds = VtParser.imageAll & ~VtParser.imageSixel;
    p.feed([0x1b, 0x5c]);
    expect(told, isEmpty);
    expect(p.stringCapacity, lessThanOrEqualTo(VtParser.maxString));
  });

  test('an iTerm2 File string skipped at its end is not dispatched', () {
    final h = _Handler();
    final told = <int>[];
    final p = VtParser(h)
      ..imageLimit = 4 << 20
      ..onImageString = (k, params, data, length, truncated) => told.add(k);
    p.feed([0x1b, 0x5d, ...'1337;File='.codeUnits, ..._big]);
    expect(p.stringCapacity, greaterThan(VtParser.maxString));
    p.imageKinds = VtParser.imageAll & ~VtParser.imageIterm2;
    p.feed([0x07]);
    expect(told, isEmpty);
    expect(h.oscs, isEmpty);
    expect(p.stringCapacity, lessThanOrEqualTo(VtParser.maxString));
    // another OSC is still dispatched
    p.feed([0x1b, 0x5d, ...'0;t'.codeUnits, 0x07]);
    expect(h.oscs, [3]);
  });

  group('with kitty left out', () {
    late List<int> told;
    late List<(int, int)> ignored;
    late VtParser p;

    setUp(() {
      told = [];
      ignored = [];
      p = VtParser(_Handler())
        ..imageKinds = VtParser.imageAll & ~VtParser.imageKitty
        ..onImageString = (k, params, data, length, truncated) {
          told.add(k);
        }
        ..onIgnoredString = (i, f) => ignored.add((i, f));
    });

    test('an empty APC is told as ignored', () {
      p.feed([0x1b, 0x5f, 0x1b, 0x5c]);
      expect(ignored, [(0x5F, 0x1B)]);
      expect(told, isEmpty);
    });

    test('an APC of another kind is told as ignored', () {
      p.feed([0x1b, 0x5f, 0x58, 0x41, 0x1b, 0x5c]);
      expect(ignored, [(0x5F, 0x58)]);
      expect(told, isEmpty);
    });

    test('a kitty APC is skipped silently', () {
      p.feed([0x1b, 0x5f, 0x47, 0x41, 0x1b, 0x5c]);
      expect(ignored, isEmpty);
      expect(told, isEmpty);
    });

    test('kitty switched on mid-string stays skipped to its end', () {
      p.feed([0x1b, 0x5f, 0x47, 0x41]);
      p.imageKinds = VtParser.imageAll;
      p.feed([0x41, 0x1b, 0x5c]);
      expect(told, isEmpty);
      expect(ignored, isEmpty);
      // and the next one is kept
      p.feed([0x1b, 0x5f, 0x47, 0x41, 0x1b, 0x5c]);
      expect(told, [0x5F]);
    });
  });
}
