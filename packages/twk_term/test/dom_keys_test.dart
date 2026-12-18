// The kitty encoding of keys a host tells exactly (a browser's): the key by
// its place (KeyEvent.baseChar), the lock keys' modifier bits, F13 to F24 and
// the keypad's navigation keys. The table over the extension's vectors is
// twk_web's (test/terminal/keys).
import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

String? seq(KeyEvent key, int flags) =>
    kittyKeySequence(key, flags)?.replaceAll('\x1b', r'\e');

void main() {
  test(
    'a key by its place, the layout and the shifted key after it with 4',
    () {
      const ctrlRu = KeyEvent(
        KeyCode.char,
        char: 'с',
        baseChar: 'c',
        modifiers: Mod.ctrl,
      );
      expect(seq(ctrlRu, 1), r'\e[99;5u');
      expect(seq(ctrlRu, 5), r'\e[1089::99;5u');
      const shiftRu = KeyEvent(
        KeyCode.char,
        char: 'С',
        baseChar: 'c',
        modifiers: Mod.ctrl | Mod.shift,
      );
      expect(seq(shiftRu, 5), r'\e[1089:1057:99;6u');
    },
  );

  test("a capital without Shift is Caps Lock's, not a Shift", () {
    const caps = KeyEvent(KeyCode.char, char: 'A', baseChar: 'a');
    expect(seq(caps, 12), r'\e[97u');
    expect(seq(caps, 1), 'A');
  });

  test('Caps Lock and Num Lock are modifiers with 8 only', () {
    const a = KeyEvent(KeyCode.char, char: 'a', baseChar: 'a', modifiers: 64);
    expect(seq(a, 8), r'\e[97;65u');
    expect(seq(a, 1), 'a');
    const esc = KeyEvent(KeyCode.escape, modifiers: 192);
    expect(seq(esc, 1), r'\e[27u');
  });

  test("F13 to F24 from disambiguation on, the keypad's arrows with 8", () {
    const f13 = KeyEvent(KeyCode.media, kittyCode: 57376);
    expect(seq(f13, 1), r'\e[57376u');
    expect(seq(f13, 8), r'\e[57376u');
    expect(seq(f13, 2), isNull);
    const kpLeft = KeyEvent(KeyCode.left, kittyCode: 57417);
    expect(seq(kpLeft, 8), r'\e[57417u');
    expect(seq(kpLeft, 1), r'\e[D');
  });

  test('a release of Enter with a modifier is sent with event types', () {
    const enter = KeyEvent(
      KeyCode.enter,
      modifiers: Mod.ctrl,
      kind: KeyKind.release,
    );
    expect(seq(enter, 3), r'\e[13;5:3u');
    expect(
      seq(const KeyEvent(KeyCode.enter, kind: KeyKind.release), 3),
      isNull,
    );
  });
}
