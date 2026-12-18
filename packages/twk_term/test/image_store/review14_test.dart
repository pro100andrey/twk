// Fixes of the fourteenth review of the image store: only a sixel DCS gets the
// image cap (not DECRQSS or XTGETTCAP), the buffer shrinks at a string's end
// whether or not the hook is still set, and the transitions of sixel and
// iTerm2 File strings.
// ignore_for_file: cascade_invocations
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/src/emulator/parser.dart';

final class _Handler implements VtHandler {
  final oscs = <int>[];
  final dcs = <int>[];

  @override
  void oscDispatch(Uint8List data, int length, {required bool bel}) =>
      oscs.add(length);

  @override
  void dcsDispatch(
    VtParams params,
    int prefix,
    int intermediates,
    int finalByte,
    Uint8List data,
    int length,
  ) => dcs.add(length);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final _big = Uint8List(3 << 20)..fillRange(0, 3 << 20, 0x41);
final List<int> _file = '1337;File='.codeUnits;

void main() {
  for (final (name, intro) in [
    ('DECRQSS', [0x1b, 0x50, 0x24, 0x71]),
    ('XTGETTCAP', [0x1b, 0x50, 0x2b, 0x71]),
  ]) {
    test('a $name string is cut at maxString with keepImages on', () {
      final h = _Handler();
      final told = <int>[];
      final p = VtParser(h)
        ..imageLimit = 4 << 20
        ..onImageString = (k, params, data, length, truncated) => told.add(k);
      p.feed([...intro, ..._big]);
      expect(p.stringCapacity, lessThanOrEqualTo(VtParser.maxString));
      p.feed([0x1b, 0x5c]);
      expect(told, isEmpty);
      expect(h.dcs, [VtParser.maxString]);
    });
  }

  group('a sixel', () {
    test('left out at its start stays skipped when switched on mid-string', () {
      final told = <int>[];
      final p = VtParser(_Handler())
        ..imageKinds = VtParser.imageAll & ~VtParser.imageSixel
        ..onImageString = (k, params, data, length, truncated) => told.add(k);
      p.feed([0x1b, 0x50, 0x71, 0x41]);
      p.imageKinds = VtParser.imageAll;
      p.feed([0x41, 0x1b, 0x5c]);
      expect(told, isEmpty);
      p.feed([0x1b, 0x50, 0x71, 0x41, 0x1b, 0x5c]);
      expect(told, [0x50]);
    });

    test('ending with the hook unset shrinks the buffer, tells nothing', () {
      final h = _Handler();
      final told = <int>[];
      final p = VtParser(h)
        ..imageLimit = 4 << 20
        ..onImageString = (k, params, data, length, truncated) => told.add(k);
      p.feed([0x1b, 0x50, 0x71, ..._big]);
      expect(p.stringCapacity, greaterThan(VtParser.maxString));
      p.onImageString = null;
      p.feed([0x1b, 0x5c]);
      expect(told, isEmpty);
      expect(h.dcs, isEmpty);
      expect(p.stringCapacity, lessThanOrEqualTo(VtParser.maxString));
    });
  });

  group('an iTerm2 File string', () {
    test('left out is not dispatched anywhere', () {
      final h = _Handler();
      final told = <int>[];
      final p = VtParser(h)
        ..imageKinds = VtParser.imageAll & ~VtParser.imageIterm2
        ..onImageString = (k, params, data, length, truncated) => told.add(k);
      p.feed([0x1b, 0x5d, ..._file, 0x41, 0x07]);
      expect(told, isEmpty);
      expect(h.oscs, isEmpty);
    });

    test('left out, switched on mid-string, is told at its end', () {
      // it was collected up to maxString all along, so it is whole
      final told = <int>[];
      final p = VtParser(_Handler())
        ..imageKinds = VtParser.imageAll & ~VtParser.imageIterm2
        ..onImageString = (k, params, data, length, truncated) => told.add(k);
      p.feed([0x1b, 0x5d, ..._file, 0x41]);
      p.imageKinds = VtParser.imageAll;
      p.feed([0x41, 0x07]);
      expect(told, [0x5D]);
    });

    test('ending with the hook unset shrinks the buffer', () {
      final h = _Handler();
      final p = VtParser(h)
        ..imageLimit = 4 << 20
        ..onImageString = (k, params, data, length, truncated) {};
      p.feed([0x1b, 0x5d, ..._file, ..._big]);
      expect(p.stringCapacity, greaterThan(VtParser.maxString));
      p.onImageString = null;
      p.feed([0x07]);
      expect(h.oscs, hasLength(1));
      expect(p.stringCapacity, lessThanOrEqualTo(VtParser.maxString));
    });
  });
}
