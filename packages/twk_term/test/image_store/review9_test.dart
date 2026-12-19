// Fixes of the ninth review of the image store: the sixel's DCS parameters
// kept for the host's decode, ED 3 from the alternate screen, and the string
// buffer's size after an image string.
// ignore_for_file: cascade_invocations
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';
import 'package:twk_term/src/emulator/parser.dart';

TerminalEmulator _term({int width = 20, int height = 4, int scrollback = 100}) {
  final t = TerminalEmulator(
    width: width,
    height: height,
    scrollbackLimit: scrollback,
  );
  t
    ..cellPixelWidth = 8
    ..cellPixelHeight = 16
    ..keepImages = true;
  return t;
}

String _sixel(int w, int h, [String params = '']) =>
    '\x1bP${params}q"1;1;$w;$h#0;2;0;0;0~\x1b\\';

final class _Handler implements VtHandler {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test('a sixel keeps its DCS parameters, P2 among them', () {
    final t = _term();
    t.feedText(_sixel(8, 16, '0;1;0'));
    expect(t.images.images.single.params, [0, 1, 0]);
  });

  test('kitty and iTerm2 images have no parameters', () {
    final t = _term();
    t.feedText('\x1b_Ga=T,f=24,s=1,v=1,i=5;AAAA\x1b\\');
    expect(t.images.images.single.params, isEmpty);
  });

  test("ED 3 on the alternate screen clears the primary's history", () {
    final t = _term();
    t.feedText(_sixel(8, 16));
    t.feedText('\n\n\n\n\n\n'); // scrolled into the scrollback
    expect(t.images.placements, hasLength(1));
    t.feedText('\x1b[?1049h\x1b[3J');
    t.feedText('\x1b[?1049l');
    expect(t.images.placements, isEmpty);
  });

  test('the string buffer after a large image string is maxString', () {
    final p = VtParser(_Handler())
      ..imageLimit = 4 << 20
      ..onImageString = (kind, params, data, length, truncated) {};
    final big = Uint8List(3 << 20)..fillRange(0, 3 << 20, 0x41);
    p.feed([0x1b, 0x5f, 0x47, ...big, 0x1b, 0x5c]);
    expect(p.stringCapacity, VtParser.maxString);
  });
}
