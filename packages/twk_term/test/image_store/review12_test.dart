// Fixes of the twelfth review of the image store: a string open when the
// protocols change is not kept, a kind left out is skipped silently, and
// the protocols read back are a view that cannot be changed.
// ignore_for_file: cascade_invocations
import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';

TerminalEmulator _term() {
  final t = TerminalEmulator(width: 20, height: 4, scrollbackLimit: 100);
  t
    ..cellPixelWidth = 8
    ..cellPixelHeight = 16
    ..keepImages = true;
  return t;
}

void main() {
  test('a kitty string open across a change to sixel is not kept', () {
    final t = _term();
    t.feedText('\x1b_Ga=T,f=24,s=1,v=1;AA');
    t.imageProtocols = {ImageProtocol.sixel};
    t.feedText('AA\x1b\\');
    expect(t.images.placements, isEmpty);
  });

  test('a sixel string open across a change to kitty is not kept', () {
    final t = _term();
    t.feedText('\x1bPq"1;1;8;16#0;2;0;0;0');
    t.imageProtocols = {ImageProtocol.kitty};
    t.feedText('~\x1b\\');
    expect(t.images.placements, isEmpty);
  });

  test('a kind left out is skipped without telling onUnsupported', () {
    final t = _term();
    final told = <UnsupportedSequence>[];
    t.onUnsupported = told.add;
    t.imageProtocols = {ImageProtocol.iterm2};
    t.feedText('\x1b_Ga=T,f=24,s=1,v=1;AAAA\x1b\\');
    t.feedText('\x1bPq"1;1;8;16#0;2;0;0;0~\x1b\\');
    expect(told, isEmpty);
    // another APC is still told
    t.feedText('\x1b_Xjunk\x1b\\');
    expect(told, hasLength(1));
  });

  test('the protocols read back cannot be changed', () {
    final t = _term();
    expect(
      () => t.imageProtocols.add(ImageProtocol.kitty),
      throwsUnsupportedError,
    );
    expect(() => t.imageProtocols.clear(), throwsUnsupportedError);
  });
}
