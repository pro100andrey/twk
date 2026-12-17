// The numeric keypad's keys as the input parser decodes them: the
// application keypad's (DECKPAM) SS3 forms and the kitty keyboard
// protocol's codes 57399 to 57416 and 57427, each a key with
// [KeyEvent.keypad] set, equal to the key of the same code and character.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/src/input/events.dart';
import 'package:twk_core/src/input/parser.dart';

List<InputEvent> parse(String s) {
  final p = InputParser();
  return [...p.feed(utf8.encode(s)), ...p.flush()];
}

KeyEvent only(String s) {
  final events = parse(s);
  expect(events, hasLength(1), reason: s);
  return events.single as KeyEvent;
}

void main() {
  const ss3 = {
    'p': '0',
    'q': '1',
    'r': '2',
    's': '3',
    't': '4',
    'u': '5',
    'v': '6',
    'w': '7',
    'x': '8',
    'y': '9',
    'j': '*',
    'k': '+',
    'l': ',',
    'm': '-',
    'n': '.',
    'o': '/',
    'X': '=',
  };

  group('Alt with an application keypad key', () {
    test('ESC ESC O p is Alt+0 and stays a keypad key', () {
      final key = only('\x1b\x1bOp');
      expect(key.char, '0');
      expect(key.modifiers, Mod.alt);
      expect(key.keypad, isTrue);
    });

    test('ESC ESC O M is Alt+Enter of the keypad', () {
      final key = only('\x1b\x1bOM');
      expect(key.code, KeyCode.enter);
      expect(key.modifiers, Mod.alt);
      expect(key.keypad, isTrue);
    });

    test('a key of the main block with Alt is no keypad key', () {
      expect(only('\x1b\x1b[A').keypad, isFalse);
    });
  });

  group('application keypad (SS3)', () {
    for (final MapEntry(key: f, value: char) in ss3.entries) {
      test('ESC O $f is the keypad $char', () {
        final key = only('\x1bO$f');
        expect(key.code, KeyCode.char);
        expect(key.char, char);
        expect(key.keypad, isTrue);
        expect(key, KeyEvent(KeyCode.char, char: char));
      });
    }

    test('Enter and Begin, with and without modifiers', () {
      final enter = only('\x1bOM');
      expect(enter.code, KeyCode.enter);
      expect(enter.keypad, isTrue);
      final begin = only('\x1bOE');
      expect(begin.code, KeyCode.begin);
      expect(begin.keypad, isTrue);
      // `SS3 m x`: the modifier parameter keeps the key, its character
      // and its keypad
      final ctrl5 = only('\x1bO5q');
      expect(ctrl5.char, '1');
      expect(ctrl5.keypad, isTrue);
      expect(ctrl5.modifiers, Mod.ctrl);
      expect(only('\x1bO2M').modifiers, Mod.shift);
      expect(only('\x1bO2M').keypad, isTrue);
    });

    test("the keys that are not the keypad's are not marked", () {
      expect(only('\x1bOA').keypad, isFalse);
      expect(only('\x1bOP').keypad, isFalse);
      expect(only('5').keypad, isFalse);
      expect(only('\r').keypad, isFalse);
      expect(only('\x1b[E').code, KeyCode.begin);
      expect(only('\x1b[E').keypad, isFalse);
      expect(only('\x1b[1;5E').modifiers, Mod.ctrl);
    });

    test('an SS3 final that is no keypad key stays unknown', () {
      expect(parse('\x1bOz').single, isA<UnknownSequence>());
      expect(parse('\x1bOi').single, isA<UnknownSequence>());
    });
  });

  group('kitty keypad codes', () {
    const text = '0123456789./*-+=,';
    for (var i = 0; i < text.length; i++) {
      final code = i < 15 ? 57399 + i : (i == 15 ? 57415 : 57416);
      test('CSI $code u is the keypad ${text[i]}', () {
        final key = only('\x1b[${code}u');
        expect(key.code, KeyCode.char);
        expect(key.char, text[i]);
        expect(key.keypad, isTrue);
      });
    }

    test('KP_ENTER and KP_BEGIN, with a modifier and an event type', () {
      final enter = only('\x1b[57414;5:3u');
      expect(enter.code, KeyCode.enter);
      expect(enter.keypad, isTrue);
      expect(enter.modifiers, Mod.ctrl);
      expect(enter.kind, KeyKind.release);
      final begin = only('\x1b[57427u');
      expect(begin.code, KeyCode.begin);
      expect(begin.keypad, isTrue);
    });

    test("the keypad's arrows are the arrows, not marked", () {
      final left = only('\x1b[57417u');
      expect(left.code, KeyCode.left);
      expect(left.keypad, isFalse);
    });
  });

  test('keypad is no part of ==, hashCode or a shortcut match', () {
    const a = KeyEvent(KeyCode.enter, keypad: true);
    const b = KeyEvent(KeyCode.enter);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a.keypad, isTrue);
    expect(b.keypad, isFalse);
    expect(a.toString(), contains('keypad'));
    // the kitty code above it is not disturbed by the flag
    const m = KeyEvent(
      KeyCode.modifier,
      kittyCode: KittyKey.leftShift,
      keypad: true,
    );
    expect(m.kittyCode, KittyKey.leftShift);
  });

  test('a kitty code above 65535 is refused, as it would set keypad', () {
    expect(
      () => KeyEvent(KeyCode.media, kittyCode: 0x10000),
      throwsA(isA<AssertionError>()),
    );
  });
}
