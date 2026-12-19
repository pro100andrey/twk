// The controller's order: composition, the host's hook, the clipboard keys,
// the key table; text, IME commits and paste, against a real emulator.
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show KeyKind;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/input/clipboard_keys.dart';
import 'package:twk_web/src/terminal/input/dom_key.dart';
import 'package:twk_web/src/terminal/input/input_controller.dart';

final class Rig {
  Rig({bool mac = false, bool Function(DomKey)? hook}) {
    term.onOutput = out.addAll;
    controller = InputController(
      term,
      mac: mac,
      beforeKey: hook,
      onClipboard: actions.add,
      onPreedit: preedits.add,
    );
  }

  final term = TerminalEmulator(width: 20, height: 4);
  final out = <int>[];
  final actions = <ClipboardAction>[];
  final preedits = <String>[];
  late final InputController controller;

  String take() {
    final s = utf8.decode(out).replaceAll('\x1b', r'\e');
    out.clear();
    return s;
  }
}

DomKey k(
  String key,
  String code, {
  bool ctrl = false,
  bool shift = false,
  bool meta = false,
  KeyKind type = KeyKind.press,
  bool composing = false,
}) => DomKey(
  key: key,
  code: code,
  ctrl: ctrl,
  shift: shift,
  meta: meta,
  type: type,
  composing: composing,
);

void main() {
  test("a key is the key table's, taken, and sent as the modes ask", () {
    final r = Rig();
    expect(r.controller.keyEvent(k('a', 'KeyA')), KeyOutcome.taken);
    expect(r.controller.keyEvent(k('ArrowUp', 'ArrowUp')), KeyOutcome.taken);
    r.term.feedText('\x1b[?1h');
    r.controller.keyEvent(k('ArrowUp', 'ArrowUp'));
    expect(r.take(), r'a\e[A\eOA');
  });

  test('a key the table has no meaning for is left to the browser', () {
    final r = Rig();
    expect(r.controller.keyEvent(k('Dead', 'Quote')), KeyOutcome.ignored);
    expect(
      r.controller.keyEvent(k('p', 'KeyP', meta: true)),
      KeyOutcome.ignored,
    );
    expect(
      r.controller.keyEvent(k('a', 'KeyA', composing: true)),
      KeyOutcome.ignored,
    );
    expect(r.take(), '');
  });

  test('a release is taken, and sent only when the program asked', () {
    final r = Rig();
    expect(
      r.controller.keyEvent(k('a', 'KeyA', type: KeyKind.release)),
      KeyOutcome.taken,
    );
    expect(r.take(), '');
    r.term.feedText('\x1b[>11u');
    r.controller.keyEvent(k('a', 'KeyA', type: KeyKind.release));
    expect(r.take(), r'\e[97;1:3u');
  });

  test('the hook sees a key first: true leaves it alone, nothing is sent', () {
    final seen = <String>[];
    final r = Rig(
      hook: (key) {
        seen.add(key.code);
        return key.code == 'F5' && key.ctrl;
      },
    );
    expect(
      r.controller.keyEvent(k('F5', 'F5', ctrl: true)),
      KeyOutcome.ignored,
    );
    expect(r.controller.keyEvent(k('F5', 'F5')), KeyOutcome.taken);
    expect(seen, ['F5', 'F5']);
    expect(r.take(), r'\e[15~');
  });

  test('clipboard keys go to the host, are taken and send nothing', () {
    final r = Rig();
    expect(
      r.controller.keyEvent(k('C', 'KeyC', ctrl: true, shift: true)),
      KeyOutcome.taken,
    );
    r.controller.keyEvent(k('V', 'KeyV', ctrl: true, shift: true));
    // Ctrl+C stays the program's
    r.controller.keyEvent(k('c', 'KeyC', ctrl: true));
    expect(r.actions, [ClipboardAction.copy, ClipboardAction.paste]);
    expect(r.take(), '\x03');

    final mac = Rig(mac: true);
    mac.controller.keyEvent(k('v', 'KeyV', meta: true));
    expect(mac.actions, [ClipboardAction.paste]);
  });

  group('composition', () {
    test('keys inside it are not sent; the commit is, as text', () {
      final r = Rig();
      r.controller.compositionStart();
      expect(r.controller.composing, isTrue);
      expect(r.controller.keyEvent(k('Process', 'KeyN')), KeyOutcome.ignored);
      expect(r.controller.keyEvent(k('n', 'KeyN')), KeyOutcome.ignored);
      r.controller.compositionUpdate('に');
      expect(r.controller.preedit, 'に');
      r.controller.compositionUpdate('日本');
      expect(r.take(), '');
      r.controller.compositionEnd('日本');
      expect(r.controller.composing, isFalse);
      expect(r.controller.preedit, '');
      expect(r.preedits, ['に', '日本', '']);
      expect(r.take(), '日本');
      // keys are the widget's again
      expect(r.controller.keyEvent(k('a', 'KeyA')), KeyOutcome.taken);
    });

    test('a dead key: the composed character is sent once', () {
      final r = Rig();
      expect(r.controller.keyEvent(k('Dead', 'Quote')), KeyOutcome.ignored);
      r.controller.compositionStart();
      r.controller.compositionUpdate('´');
      r.controller.keyEvent(k('é', 'KeyE', composing: true));
      r.controller.compositionEnd('é');
      // the browser reports the commit again as input
      r.controller.input('é');
      expect(r.take(), 'é');
    });

    test('an input outside a composition is sent as typed', () {
      final r = Rig();
      r.controller.input('привет');
      r.controller.input('');
      expect(r.take(), 'привет');
      r.controller.compositionStart();
      r.controller.input('x');
      expect(r.take(), '');
    });

    test(
      'the same text typed again after a key is not the commit repeated',
      () {
        final r = Rig();
        r.controller.compositionEnd('é');
        r.controller.keyEvent(k('Dead', 'Quote'));
        r.controller.input('é');
        expect(r.take(), 'éé');
      },
    );

    test('an empty commit (cancelled) sends nothing', () {
      final r = Rig();
      r.controller.compositionStart();
      r.controller.compositionUpdate('か');
      r.controller.compositionEnd('');
      expect(r.take(), '');
      expect(r.controller.preedit, '');
    });
  });

  group('paste', () {
    test('as typed, lines ended with CR', () {
      final r = Rig();
      r.controller.paste('a\nb');
      expect(r.take(), 'a\rb');
    });

    test('bracketed where the program set 2004, the end marker taken out', () {
      final r = Rig();
      r.term.feedText('\x1b[?2004h');
      r.controller.paste('x\x1b[201~y');
      expect(r.take(), r'\e[200~xy\e[201~');
    });

    test('nothing for an empty text', () {
      final r = Rig();
      r.term.feedText('\x1b[?2004h');
      r.controller.paste('');
      expect(r.take(), '');
    });
  });

  group('releases of presses the widget did not send', () {
    for (final flags in [2, 10]) {
      test('a clipboard key with flags $flags has no release sent', () {
        final r = Rig();
        r.term.feedText('\x1b[>${flags}u');
        r.out.clear();
        final press = k('V', 'KeyV', ctrl: true, shift: true);
        expect(r.controller.keyEvent(press), KeyOutcome.taken);
        r.controller.keyEvent(
          k('V', 'KeyV', ctrl: true, shift: true, type: KeyKind.release),
        );
        expect(r.actions, hasLength(1));
        expect(r.take(), '');
      });
    }

    test('the release of a key the composition took sends nothing', () {
      final r = Rig();
      r.term.feedText('\x1b[>10u');
      r.out.clear();
      r.controller.compositionStart();
      expect(r.controller.keyEvent(k('Enter', 'Enter')), KeyOutcome.ignored);
      r.controller.compositionEnd('x');
      r.out.clear();
      r.controller.keyEvent(k('Enter', 'Enter', type: KeyKind.release));
      expect(r.take(), '');
    });

    test('a lost keyup does not swallow the release of a later sent press', () {
      final r = Rig();
      r.term.feedText('\x1b[>2u');
      r.out.clear();
      r.controller.keyEvent(k('V', 'KeyV', ctrl: true, shift: true));
      // the keyup went to another window; later a plain v is pressed
      r.controller.keyEvent(k('v', 'KeyV'));
      r.out.clear();
      r.controller.keyEvent(k('v', 'KeyV', type: KeyKind.release));
      expect(r.take(), contains(':3u'));
    });

    test('blur forgets the releases waited for', () {
      final r = Rig();
      r.term.feedText('\x1b[>2u');
      r.out.clear();
      r.controller.keyEvent(k('V', 'KeyV', ctrl: true, shift: true));
      r.controller.blur();
      r.controller.keyEvent(
        k('V', 'KeyV', ctrl: true, shift: true, type: KeyKind.release),
      );
      expect(r.take(), contains(':3u'));
    });

    test('the release of a sent press is sent while composing', () {
      final r = Rig();
      r.term.feedText('\x1b[>2u');
      r.out.clear();
      r.controller.keyEvent(k('a', 'KeyA'));
      r.controller.compositionStart();
      r.out.clear();
      r.controller.keyEvent(k('a', 'KeyA', type: KeyKind.release));
      expect(r.take(), contains(':3u'));
    });

    test('a pair the widget sent is sent both ways', () {
      final r = Rig();
      r.term.feedText('\x1b[>2u');
      r.out.clear();
      r.controller.keyEvent(k('a', 'KeyA'));
      r.controller.keyEvent(k('a', 'KeyA', type: KeyKind.release));
      expect(r.take(), contains(':3u'));
    });
  });
}
