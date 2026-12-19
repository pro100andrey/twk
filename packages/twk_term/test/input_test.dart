import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart';
import 'package:twk_term/twk_term.dart';

import 'support.dart';

void main() {
  group('keys', () {
    String? key(
      KeyCode code, {
      String char = '',
      int mods = 0,
      bool cursorKeys = false,
      bool newLine = false,
    }) => keySequence(
      KeyEvent(code, char: char, modifiers: mods),
      cursorKeys: cursorKeys,
      newLine: newLine,
    )?.replaceAll('\x1b', r'\e');

    test('characters as typed, with Ctrl and Alt', () {
      expect(key(KeyCode.char, char: 'é'), 'é');
      expect(key(KeyCode.char, char: 'c', mods: Mod.ctrl), '\x03');
      expect(key(KeyCode.char, char: 'C', mods: Mod.ctrl), '\x03');
      expect(key(KeyCode.char, char: ' ', mods: Mod.ctrl), '\x00');
      expect(key(KeyCode.char, char: '[', mods: Mod.ctrl), r'\e');
      expect(key(KeyCode.char, char: '/', mods: Mod.ctrl), '\x1f');
      expect(key(KeyCode.char, char: '?', mods: Mod.ctrl), '\x7f');
      expect(key(KeyCode.char, char: 'x', mods: Mod.alt), r'\ex');
      expect(key(KeyCode.char, char: 'x', mods: Mod.alt | Mod.ctrl), '\\e\x18');
      expect(key(KeyCode.char, char: '1', mods: Mod.ctrl), '1');
      // Shift with a letter, as the kitty protocol reports it
      expect(key(KeyCode.char, char: 'a', mods: Mod.shift), 'A');
      expect(key(KeyCode.char, char: '1', mods: Mod.shift), '1');
    });

    test('Ctrl and a letter of another layout is the control character of '
        'the key on a US layout', () {
      String? ctrl(String char, String base) => keySequence(
        KeyEvent(KeyCode.char, char: char, modifiers: Mod.ctrl, baseChar: base),
      );
      expect(ctrl('с', 'c'), '\x03');
      expect(ctrl('я', 'z'), '\x1a');
      // a Latin layout keeps what it types, wherever the key is
      expect(ctrl('c', 'j'), '\x03');
    });

    test('Enter, Tab, Backspace and Escape', () {
      expect(key(KeyCode.enter), '\r');
      expect(key(KeyCode.enter, newLine: true), '\r\n');
      expect(key(KeyCode.enter, mods: Mod.alt), '\\e\r');
      expect(key(KeyCode.tab), '\t');
      expect(key(KeyCode.tab, mods: Mod.shift), r'\e[Z');
      expect(key(KeyCode.backspace), '\x7f');
      expect(key(KeyCode.backspace, mods: Mod.ctrl), '\x08');
      expect(key(KeyCode.backspace, mods: Mod.alt), '\\e\x7f');
      expect(key(KeyCode.escape), r'\e');
    });

    test('cursor keys, in normal and application mode, with modifiers', () {
      expect(key(KeyCode.up), r'\e[A');
      expect(key(KeyCode.up, cursorKeys: true), r'\eOA');
      expect(key(KeyCode.left, mods: Mod.ctrl), r'\e[1;5D');
      expect(key(KeyCode.right, mods: Mod.shift, cursorKeys: true), r'\e[1;2C');
      expect(key(KeyCode.home), r'\e[H');
      expect(key(KeyCode.end, cursorKeys: true), r'\eOF');
    });

    test('editing and function keys', () {
      expect(key(KeyCode.insert), r'\e[2~');
      expect(key(KeyCode.delete, mods: Mod.alt), r'\e[3;3~');
      expect(key(KeyCode.pageUp), r'\e[5~');
      expect(key(KeyCode.pageDown), r'\e[6~');
      expect(key(KeyCode.f1), r'\eOP');
      expect(key(KeyCode.f4, mods: Mod.shift), r'\e[1;2S');
      expect(key(KeyCode.f5), r'\e[15~');
      expect(key(KeyCode.f12, mods: Mod.ctrl), r'\e[24;5~');
    });

    test('a release sends nothing', () {
      expect(
        keySequence(const KeyEvent(KeyCode.up, kind: KeyKind.release)),
        isNull,
      );
    });

    test('the emulator sends keys in the modes the program set', () {
      final r = Rig();
      expect(r.t.sendKey(const KeyEvent(KeyCode.up)), isTrue);
      r.feed(r'\e[?1h');
      r.t.sendKey(const KeyEvent(KeyCode.up));
      r.t.sendText('hé');
      expect(r.takeSent(), r'\e[A\eOAhé');
    });
  });

  group('keypad keys', () {
    // every keypad key: the application keypad's SS3 form, the character
    // typed without it, the kitty code
    const keys = <(String, String, String, int)>[
      ('0', 'p', '0', 57399),
      ('1', 'q', '1', 57400),
      ('2', 'r', '2', 57401),
      ('3', 's', '3', 57402),
      ('4', 't', '4', 57403),
      ('5', 'u', '5', 57404),
      ('6', 'v', '6', 57405),
      ('7', 'w', '7', 57406),
      ('8', 'x', '8', 57407),
      ('9', 'y', '9', 57408),
      ('.', 'n', '.', 57409),
      ('/', 'o', '/', 57410),
      ('*', 'j', '*', 57411),
      ('-', 'm', '-', 57412),
      ('+', 'k', '+', 57413),
      ('=', 'X', '=', 57415),
      (',', 'l', ',', 57416),
    ];

    KeyEvent kp(String char, {int mods = 0}) =>
        KeyEvent(KeyCode.char, char: char, modifiers: mods, keypad: true);

    List<InputEvent> decode(String s) {
      final p = InputParser();
      return [...p.feed(utf8.encode(s)), ...p.flush()];
    }

    test('the emulator sends them as the program set the keypad (DECKPAM)', () {
      final r = Rig();
      const five = KeyEvent(KeyCode.char, char: '5', keypad: true);
      r.t.sendKey(five);
      r.feed(r'\e=');
      r.t.sendKey(five);
      r.t.sendKey(const KeyEvent(KeyCode.enter, keypad: true));
      r.feed(r'\e>');
      r.t.sendKey(five);
      // the soft reset puts the keypad back to normal
      r.feed(r'\e=\e[!p');
      r.t.sendKey(five);
      expect(r.takeSent(), r'5\eOu\eOM55');
    });

    test('under DECKPAM they are SS3 sequences, else what they type', () {
      for (final (char, f, _, _) in keys) {
        expect(keySequence(kp(char), keypad: true), '\x1bO$f', reason: char);
        expect(keySequence(kp(char)), char, reason: char);
        // a key of the main block types the same in either mode
        expect(
          keySequence(KeyEvent(KeyCode.char, char: char), keypad: true),
          char,
          reason: char,
        );
      }
      const enter = KeyEvent(KeyCode.enter, keypad: true);
      const begin = KeyEvent(KeyCode.begin, keypad: true);
      expect(keySequence(enter, keypad: true), '\x1bOM');
      expect(keySequence(enter), '\r');
      expect(keySequence(enter, newLine: true), '\r\n');
      expect(keySequence(const KeyEvent(KeyCode.enter), keypad: true), '\r');
      expect(keySequence(begin, keypad: true), '\x1bOE');
      expect(keySequence(begin), '\x1b[E');
      expect(
        keySequence(const KeyEvent(KeyCode.begin), keypad: true),
        '\x1b[E',
      );
    });

    test('with modifiers the parameter goes between O and the final', () {
      expect(keySequence(kp('5', mods: Mod.ctrl), keypad: true), '\x1bO5u');
      expect(keySequence(kp('+', mods: Mod.shift), keypad: true), '\x1bO2k');
      expect(
        keySequence(
          const KeyEvent(KeyCode.enter, modifiers: Mod.alt, keypad: true),
          keypad: true,
        ),
        '\x1bO3M',
      );
      expect(
        keySequence(
          const KeyEvent(KeyCode.begin, modifiers: Mod.ctrl, keypad: true),
        ),
        '\x1b[1;5E',
      );
    });

    test('the kitty protocol: the text, or its own code as an escape', () {
      for (final (char, _, _, code) in keys) {
        expect(kittyKeySequence(kp(char), 1), char, reason: char);
        expect(kittyKeySequence(kp(char), 8), '\x1b[${code}u', reason: char);
        expect(
          kittyKeySequence(kp(char), 8 | 16),
          '\x1b[$code;;${char.runes.single}u',
          reason: char,
        );
        expect(
          kittyKeySequence(kp(char, mods: Mod.ctrl), 1),
          '\x1b[$code;5u',
          reason: char,
        );
        // not the keypad's: the character's own code
        expect(
          kittyKeySequence(KeyEvent(KeyCode.char, char: char), 8),
          '\x1b[${char.runes.single}u',
          reason: char,
        );
      }
      const enter = KeyEvent(KeyCode.enter, keypad: true);
      expect(kittyKeySequence(enter, 1), '\r');
      expect(kittyKeySequence(enter, 8), '\x1b[57414u');
      expect(
        kittyKeySequence(
          const KeyEvent(KeyCode.enter, modifiers: Mod.ctrl, keypad: true),
          1,
        ),
        '\x1b[57414;5u',
      );
      expect(kittyKeySequence(const KeyEvent(KeyCode.enter), 8), '\x1b[13u');
      expect(
        kittyKeySequence(const KeyEvent(KeyCode.begin, keypad: true), 1),
        '\x1b[57427u',
      );
      expect(
        kittyKeySequence(const KeyEvent(KeyCode.begin), 1),
        '\x1b[E',
      );
    });

    test('what is sent is what the input parser reads back, keypad kept', () {
      final all = [
        for (final (char, _, _, _) in keys) kp(char),
        const KeyEvent(KeyCode.enter, keypad: true),
        const KeyEvent(KeyCode.begin, keypad: true),
        kp('7', mods: Mod.ctrl),
        const KeyEvent(KeyCode.enter, modifiers: Mod.shift, keypad: true),
      ];
      for (final key in all) {
        final app = decode(keySequence(key, keypad: true)!);
        expect(app, [key], reason: '$key DECKPAM');
        expect((app.single as KeyEvent).keypad, isTrue, reason: '$key');
        final kitty = decode(kittyKeySequence(key, 8)!);
        expect(kitty, [key], reason: '$key kitty');
        expect((kitty.single as KeyEvent).keypad, isTrue, reason: '$key');
      }
    });
  });

  group('kitty keys', () {
    String? key(
      int flags,
      KeyCode code, {
      String char = '',
      int mods = 0,
      KeyKind kind = KeyKind.press,
      int kitty = 0,
    }) => kittyKeySequence(
      KeyEvent(code, char: char, modifiers: mods, kind: kind, kittyCode: kitty),
      flags,
    )?.replaceAll('\x1b', r'\e');

    test('modifier, lock and media keys are CSI u with flag 8 only', () {
      const shift = KittyKey.leftShift;
      expect(
        key(8, KeyCode.modifier, mods: Mod.shift, kitty: shift),
        r'\e[57441;2u',
      );
      expect(key(1, KeyCode.modifier, mods: Mod.shift, kitty: shift), isNull);
      expect(key(0, KeyCode.modifier, mods: Mod.shift, kitty: shift), isNull);
      // a release needs flag 2 too, and says so
      expect(
        key(8, KeyCode.modifier, kind: KeyKind.release, kitty: shift),
        isNull,
      );
      expect(
        key(10, KeyCode.modifier, kind: KeyKind.release, kitty: shift),
        r'\e[57441;1:3u',
      );
      expect(
        key(10, KeyCode.lock, kind: KeyKind.repeat, kitty: 57358),
        r'\e[57358;1:2u',
      );
      expect(
        key(8, KeyCode.media, kitty: KittyKey.mediaPlayPause),
        r'\e[57430u',
      );
      // no code, no sequence
      expect(key(8, KeyCode.media), isNull);
    });

    test('xterm sends nothing for them', () {
      for (final code in [KeyCode.modifier, KeyCode.lock, KeyCode.media]) {
        expect(
          keySequence(KeyEvent(code, kittyCode: KittyKey.leftShift)),
          isNull,
        );
      }
    });

    test('disambiguated: text as typed, modified keys as CSI u', () {
      expect(key(1, KeyCode.char, char: 'a'), 'a');
      expect(key(1, KeyCode.char, char: 'A'), 'A');
      expect(key(1, KeyCode.char, char: 'a', mods: Mod.shift), 'A');
      expect(key(1, KeyCode.char, char: 'a', mods: Mod.ctrl), r'\e[97;5u');
      expect(key(1, KeyCode.char, char: 'A', mods: Mod.ctrl), r'\e[97;6u');
      expect(key(1, KeyCode.char, char: 'x', mods: Mod.alt), r'\e[120;3u');
      expect(key(1, KeyCode.char, char: 'é', mods: Mod.superKey), r'\e[233;9u');
      expect(key(1, KeyCode.escape), r'\e[27u');
      expect(key(1, KeyCode.enter), '\r');
      expect(key(1, KeyCode.enter, mods: Mod.ctrl), r'\e[13;5u');
      expect(key(1, KeyCode.tab), '\t');
      expect(key(1, KeyCode.tab, mods: Mod.shift), r'\e[9;2u');
      expect(key(1, KeyCode.backspace), '\x7f');
      expect(key(1, KeyCode.backspace, mods: Mod.alt), r'\e[127;3u');
    });

    test('functional keys keep their legacy forms, F3 its own', () {
      expect(key(1, KeyCode.up), r'\e[A');
      expect(key(1, KeyCode.up, mods: Mod.ctrl), r'\e[1;5A');
      expect(key(1, KeyCode.home), r'\e[H');
      expect(key(1, KeyCode.delete), r'\e[3~');
      expect(key(1, KeyCode.pageDown, mods: Mod.shift), r'\e[6;2~');
      expect(key(1, KeyCode.f1), r'\e[P');
      expect(key(1, KeyCode.f3), r'\e[13~');
      expect(key(1, KeyCode.f12), r'\e[24~');
    });

    test('event types: repeats and releases', () {
      expect(key(1, KeyCode.char, char: 'a', kind: KeyKind.release), isNull);
      expect(key(3, KeyCode.char, char: 'a', kind: KeyKind.repeat), 'a');
      expect(
        key(3, KeyCode.char, char: 'a', kind: KeyKind.release),
        r'\e[97;1:3u',
      );
      expect(
        key(3, KeyCode.char, char: 'a', mods: Mod.ctrl, kind: KeyKind.repeat),
        r'\e[97;5:2u',
      );
      expect(key(3, KeyCode.up, kind: KeyKind.release), r'\e[1;1:3A');
      expect(key(3, KeyCode.enter, kind: KeyKind.release), isNull);
      expect(key(11, KeyCode.enter, kind: KeyKind.release), r'\e[13;1:3u');
    });

    test('all keys as escape codes, with alternates and text', () {
      expect(key(8, KeyCode.char, char: 'a'), r'\e[97u');
      expect(key(8, KeyCode.enter), r'\e[13u');
      expect(key(8, KeyCode.escape), r'\e[27u');
      expect(key(12, KeyCode.char, char: 'A'), r'\e[97:65;2u');
      expect(key(24, KeyCode.char, char: 'a'), r'\e[97;;97u');
      expect(key(28, KeyCode.char, char: 'A'), r'\e[97:65;2;65u');
      expect(key(24, KeyCode.char, char: 'a', mods: Mod.ctrl), r'\e[97;5u');
    });

    test('the program pushes, sets, asks for and pops its flags', () {
      final r = Rig();
      void press(KeyEvent key) => r.t.sendKey(key);
      press(const KeyEvent(KeyCode.escape));
      r.feed(r'\e[?u\e[>1u\e[?u');
      press(const KeyEvent(KeyCode.escape));
      r.feed(r'\e[=8;2u\e[?u');
      press(const KeyEvent(KeyCode.char, char: 'a'));
      r.feed(r'\e[=1;3u\e[?u\e[<u\e[?u');
      press(const KeyEvent(KeyCode.escape));
      expect(
        r.takeSent(),
        r'\e\e[?0u\e[?1u\e[27u\e[?9u\e[97u\e[?8u\e[?0u\e',
      );
    });

    test('each screen has flags of its own, which a reset clears', () {
      final r = Rig()..feed(r'\e[>1u\e[?1049h');
      expect(r.t.keyboardFlags, 0);
      r.feed(r'\e[>3u\e[>8u');
      expect(r.t.keyboardFlags, 8);
      r.feed(r'\e[<5u');
      expect(r.t.keyboardFlags, 0);
      r.feed(r'\e[>3u\e[?1049l');
      expect(r.t.keyboardFlags, 1);
      r.feed(r'\ec');
      expect(r.t.keyboardFlags, 0);
      // the stack keeps the newest 16
      for (var i = 0; i < 20; i++) {
        r.feed('\x1b[>${i % 2 + 1}u');
      }
      r.feed(r'\e[<15u');
      expect(r.t.keyboardFlags, 1);
      r.feed(r'\e[<u');
      expect(r.t.keyboardFlags, 0);
    });
  });

  group('mouse', () {
    String? report(
      MouseEvent e,
      MouseProtocol p, [
      MouseEncoding enc = MouseEncoding.sgr,
    ]) {
      final bytes = mouseSequence(e, p, enc);
      return bytes == null
          ? null
          : String.fromCharCodes(bytes).replaceAll('\x1b', r'\e');
    }

    const down = MouseEvent(MouseKind.down, 4, 2);
    const up = MouseEvent(MouseKind.up, 4, 2);

    test('SGR reports with modifiers and releases', () {
      expect(report(down, MouseProtocol.buttons), r'\e[<0;5;3M');
      expect(report(up, MouseProtocol.buttons), r'\e[<0;5;3m');
      expect(
        report(
          const MouseEvent(
            MouseKind.down,
            0,
            0,
            button: 2,
            modifiers: Mod.ctrl,
          ),
          MouseProtocol.buttons,
        ),
        r'\e[<18;1;1M',
      );
      expect(
        report(
          const MouseEvent(MouseKind.wheelUp, 0, 0),
          MouseProtocol.buttons,
        ),
        r'\e[<64;1;1M',
      );
      expect(
        report(
          const MouseEvent(MouseKind.down, 0, 0, button: 8),
          MouseProtocol.buttons,
        ),
        r'\e[<128;1;1M',
      );
    });

    test('the wheel across, Shift and Alt; a button it has no code for '
        'reports nothing', () {
      MouseEvent at(MouseKind kind, {int button = 0, int modifiers = 0}) =>
          MouseEvent(kind, 0, 0, button: button, modifiers: modifiers);
      expect(
        report(at(MouseKind.wheelLeft), MouseProtocol.buttons),
        r'\e[<66;1;1M',
      );
      expect(
        report(
          at(MouseKind.wheelRight, modifiers: Mod.shift),
          MouseProtocol.buttons,
        ),
        r'\e[<71;1;1M',
      );
      expect(
        report(at(MouseKind.down, modifiers: Mod.alt), MouseProtocol.buttons),
        r'\e[<8;1;1M',
      );
      expect(
        report(at(MouseKind.down, button: 3), MouseProtocol.buttons),
        isNull,
      );
    });

    test('motion only as the protocol asks', () {
      const drag = MouseEvent(MouseKind.drag, 1, 1);
      const move = MouseEvent(MouseKind.move, 1, 1);
      expect(report(drag, MouseProtocol.buttons), isNull);
      expect(report(drag, MouseProtocol.drags), r'\e[<32;2;2M');
      expect(report(move, MouseProtocol.drags), isNull);
      expect(report(move, MouseProtocol.motion), r'\e[<35;2;2M');
      expect(report(up, MouseProtocol.x10), isNull);
      expect(
        report(
          const MouseEvent(MouseKind.down, 0, 0, modifiers: Mod.shift),
          MouseProtocol.x10,
        ),
        r'\e[<0;1;1M',
        reason: 'no modifiers in X10',
      );
    });

    test('SGR-Pixels: the cell origin and the offset, clamped to the cell; '
        'only in SGR', () {
      const e = MouseEvent(MouseKind.down, 3, 1, offsetX: 4, offsetY: 5);
      List<int>? pix(MouseEvent e, MouseEncoding enc) => mouseSequence(
        e,
        MouseProtocol.buttons,
        enc,
        cellWidth: 8,
        cellHeight: 16,
      );
      expect(
        String.fromCharCodes(pix(e, MouseEncoding.sgr)!),
        '\x1b[<0;29;22M',
      );
      expect(
        String.fromCharCodes(
          pix(
            const MouseEvent(MouseKind.down, 0, 0, offsetX: 99, offsetY: -3),
            MouseEncoding.sgr,
          )!,
        ),
        '\x1b[<0;8;1M',
      );
      expect(
        pix(e, MouseEncoding.urxvt),
        mouseSequence(e, MouseProtocol.buttons, MouseEncoding.urxvt),
      );
    });

    test('X10, UTF-8 and urxvt encodings', () {
      expect(
        mouseSequence(down, MouseProtocol.buttons, MouseEncoding.x10),
        [0x1B, 0x5B, 0x4D, 32, 37, 35],
      );
      expect(report(up, MouseProtocol.buttons, MouseEncoding.x10), r'\e[M#%#');
      expect(
        mouseSequence(
          const MouseEvent(MouseKind.down, 300, 0),
          MouseProtocol.buttons,
          MouseEncoding.x10,
        ),
        isNull,
      );
      expect(
        mouseSequence(
          const MouseEvent(MouseKind.down, 300, 0),
          MouseProtocol.buttons,
          MouseEncoding.utf8,
        ),
        [0x1B, 0x5B, 0x4D, 32, 0xC5, 0x8D, 33],
      );
      expect(
        report(down, MouseProtocol.buttons, MouseEncoding.urxvt),
        r'\e[32;5;3M',
      );
    });

    test('the emulator reports only what the program asked for', () {
      final r = Rig();
      expect(r.t.sendMouse(down), isFalse);
      r.feed(r'\e[?1000;1006h');
      expect(r.t.sendMouse(down), isTrue);
      expect(r.takeSent(), r'\e[<0;5;3M');
    });

    test('the wheel goes as arrow keys on the alternate screen (1007)', () {
      final r = fed(r'\e[?1007h');
      const wheel = MouseEvent(MouseKind.wheelDown, 0, 0);
      expect(r.t.sendMouse(wheel), isFalse);
      r.feed(r'\e[?1049h\e[?1h');
      expect(r.t.sendMouse(wheel), isTrue);
      expect(r.takeSent(), r'\eOB');
    });
  });

  group('paste and focus', () {
    test('line breaks become CR, bracketed when asked', () {
      expect(pasteSequence('a\nb\r\nc', bracketed: false), 'a\rb\rc');
      expect(
        pasteSequence('x\x1b[201~y', bracketed: true),
        '\x1b[200~xy\x1b[201~',
      );
      final r = Rig();
      r.t.sendPaste('a\n');
      r
        ..feed(r'\e[?2004h')
        ..t.sendPaste('b');
      expect(r.takeSent(), 'a\r\\e[200~b\\e[201~');
    });

    test('focus changes go when the program asked for them', () {
      final r = Rig();
      expect(r.t.sendFocus(focused: true), isFalse);
      r.feed(r'\e[?1004h');
      r.t
        ..sendFocus(focused: true)
        ..sendFocus(focused: false);
      expect(r.takeSent(), r'\e[I\e[O');
    });
  });
}
