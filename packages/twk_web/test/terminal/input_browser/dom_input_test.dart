// The browser's side of the input, in Chrome:
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/terminal/input_browser
//
// keydown and keyup, an input method's composition, a dead key and paste
// through the hidden textarea, as events a page dispatches, against a real
// emulator.
// A sequence of events reads better as statements than as a cascade.
// ignore_for_file: cascade_invocations
@TestOn('browser')
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/dom/dom_input.dart';
import 'package:twk_web/src/terminal/input/clipboard_keys.dart';
import 'package:twk_web/src/terminal/input/dom_key.dart';
import 'package:twk_web/src/terminal/input/input_controller.dart';
import 'package:web/web.dart' as web;

final class Rig {
  Rig({bool Function(DomKey)? hook}) {
    term.onOutput = out.addAll;
    controller = InputController(
      term,
      beforeKey: hook,
      onClipboard: actions.add,
      onPreedit: preedits.add,
    );
    input = DomInput(host, controller);
    web.document.body!.append(host);
  }

  final host = web.HTMLDivElement();
  final term = TerminalEmulator(width: 20, height: 4);
  final out = <int>[];
  final actions = <ClipboardAction>[];
  final preedits = <String>[];
  late final InputController controller;
  late final DomInput input;

  web.HTMLTextAreaElement get area => input.textarea;

  String take() {
    final s = utf8.decode(out).replaceAll('\x1b', r'\e');
    out.clear();
    return s;
  }

  /// Dispatches a keyboard event of [type]; returns whether the page left
  /// it alone (not `preventDefault`ed).
  bool key(
    String type,
    String key,
    String code, {
    bool ctrl = false,
    bool shift = false,
    bool alt = false,
    bool meta = false,
    bool repeat = false,
    bool composing = false,
    int location = 0,
  }) => area.dispatchEvent(
    web.KeyboardEvent(
      type,
      web.KeyboardEventInit(
        key: key,
        code: code,
        ctrlKey: ctrl,
        shiftKey: shift,
        altKey: alt,
        metaKey: meta,
        repeat: repeat,
        isComposing: composing,
        location: location,
        bubbles: true,
        cancelable: true,
      ),
    ),
  );

  void composition(String type, String data) => area.dispatchEvent(
    web.CompositionEvent(type, web.CompositionEventInit(data: data)),
  );

  void inputEvent(String data, {bool composing = false}) {
    area.value = data;
    area.dispatchEvent(
      web.InputEvent(
        'input',
        web.InputEventInit(
          data: data,
          isComposing: composing,
          inputType: composing ? 'insertCompositionText' : 'insertText',
        ),
      ),
    );
  }

  void dispose() {
    input.dispose();
    host.remove();
  }
}

void main() {
  late Rig r;
  setUp(() => r = Rig());
  tearDown(() => r.dispose());

  test('the textarea is in the host, hidden, and takes the focus', () {
    expect(r.host.contains(r.area), isTrue);
    expect(r.area.style.opacity, '0');
    r.input.focus();
    expect(web.document.activeElement, r.area);
    r.input.moveTo(40, 20, 8, 16);
    expect(r.area.style.left, '40px');
    expect(r.area.style.height, '16px');
  });

  group('keydown and keyup', () {
    test('a key is sent and prevented; a text key too', () {
      expect(r.key('keydown', 'a', 'KeyA'), isFalse);
      expect(r.key('keydown', 'ArrowUp', 'ArrowUp'), isFalse);
      expect(r.key('keydown', 'c', 'KeyC', ctrl: true), isFalse);
      expect(r.take(), 'a\\e[A\x03');
    });

    test('the key by its place, on a Russian layout', () {
      r.key('keydown', 'с', 'KeyC', ctrl: true);
      expect(r.take(), '\x03');
      r.term.feedText('\x1b[>5u');
      r.key('keydown', 'с', 'KeyC', ctrl: true);
      expect(r.take(), r'\e[1089::99;5u');
    });

    test(
      'a repeat is a repeat, a keyup a release, where the program asked',
      () {
        r.term.feedText('\x1b[>3u');
        r.key('keydown', 'c', 'KeyC', ctrl: true);
        r.key('keydown', 'c', 'KeyC', ctrl: true, repeat: true);
        r.key('keyup', 'c', 'KeyC', ctrl: true);
        expect(r.take(), r'\e[99;5u\e[99;5:2u\e[99;5:3u');
      },
    );

    test('modifier keys alone and the lock states, with all keys', () {
      r.term.feedText('\x1b[>11u');
      r.key('keydown', 'Shift', 'ShiftLeft', shift: true);
      r.key('keyup', 'Shift', 'ShiftLeft');
      expect(r.take(), r'\e[57441;2u\e[57441;1:3u');
    });

    test('the keypad: with Num Lock off an arrow is its own key', () {
      r.term.feedText('\x1b[>8u');
      r.key('keydown', 'ArrowLeft', 'Numpad4', location: 3);
      expect(r.take(), r'\e[57417u');
    });

    test('Meta keys are left alone for the browser and VS Code', () {
      expect(r.key('keydown', 'p', 'KeyP', meta: true), isTrue);
      expect(r.take(), '');
    });

    test('the hook sees a key first and leaves it to VS Code', () {
      r.dispose();
      final seen = <String>[];
      r = Rig(
        hook: (k) {
          seen.add(k.code);
          return k.code == 'F5' && k.ctrl;
        },
      );
      expect(r.key('keydown', 'F5', 'F5', ctrl: true), isTrue);
      expect(r.take(), '');
      expect(r.key('keydown', 'F6', 'F6'), isFalse);
      expect(seen, ['F5', 'F6']);
    });

    test('clipboard keys go to the host and are prevented', () {
      expect(r.key('keydown', 'V', 'KeyV', ctrl: true, shift: true), isFalse);
      expect(r.key('keydown', 'Insert', 'Insert', ctrl: true), isFalse);
      expect(r.actions, [ClipboardAction.paste, ClipboardAction.copy]);
      expect(r.take(), '');
    });
  });

  group('composition', () {
    test(
      'an IME: keys in it are not sent, the commit is, the textarea cleared',
      () {
        expect(r.key('keydown', 'Process', 'KeyN', composing: true), isTrue);
        r.composition('compositionstart', '');
        r.composition('compositionupdate', 'に');
        r.inputEvent('に', composing: true);
        r.composition('compositionupdate', '日本');
        expect(r.controller.preedit, '日本');
        expect(r.take(), '');
        r.composition('compositionend', '日本');
        r.inputEvent('日本');
        expect(r.take(), '日本');
        expect(r.area.value, '');
        expect(r.preedits, ['に', '日本', '']);
      },
    );

    test('a dead key: the composed character once', () {
      expect(r.key('keydown', 'Dead', 'Quote', composing: true), isTrue);
      r.composition('compositionstart', '');
      r.composition('compositionupdate', '´');
      expect(r.key('keydown', 'e', 'KeyE', composing: true), isTrue);
      r.composition('compositionend', 'é');
      r.inputEvent('é');
      expect(r.take(), 'é');
    });

    test("a key after the composition is the widget's again", () {
      r.composition('compositionstart', '');
      r.composition('compositionend', 'x');
      expect(r.key('keydown', 'a', 'KeyA'), isFalse);
      expect(r.take(), 'xa');
    });

    test('text typed without a key (a virtual keyboard) is sent', () {
      r.inputEvent('привет');
      expect(r.take(), 'привет');
      expect(r.area.value, '');
    });
  });

  group('paste', () {
    web.ClipboardEvent paste(String text) {
      final data = web.DataTransfer()..setData('text/plain', text);
      return web.ClipboardEvent(
        'paste',
        web.ClipboardEventInit(
          clipboardData: data,
          bubbles: true,
          cancelable: true,
        ),
      );
    }

    test('the event is prevented and the text sent once', () {
      final e = paste('a\nb');
      expect(r.area.dispatchEvent(e), isFalse);
      expect(r.take(), 'a\rb');
      expect(r.area.value, '');
    });

    test('bracketed where the program set 2004', () {
      r.term.feedText('\x1b[?2004h');
      r.area.dispatchEvent(paste('hi'));
      expect(r.take(), r'\e[200~hi\e[201~');
    });
  });
}
