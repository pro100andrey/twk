// The key table over the shared golden: every vector of the extension's
// kitty_keyboard.test.ts (core/kitty_keyboard.ts) and clipboard_keys.test.ts,
// run against a real emulator's sendKey, and the legacy keys a plain key
// sends where the extension leaves the key to xterm.js.
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart' show KeyEvent;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/input/clipboard_keys.dart';
import 'package:twk_web/src/terminal/input/dom_key.dart';
import 'package:twk_web/src/terminal/input/key_table.dart';

/// The bytes [event] makes an emulator with kitty [flags] pushed send, or
/// null where it sends nothing.
String? sent(KeyEvent? event, int flags) {
  if (event == null) {
    return null;
  }
  final out = <int>[];
  final term = TerminalEmulator(width: 20, height: 4)..onOutput = out.addAll;
  if (flags != 0) {
    term.feedText(
      '\x1b[>$flags'
      'u',
    );
  }
  expect(term.keyboardFlags, flags, reason: 'the flags are in force');
  return term.sendKey(event) ? utf8.decode(out) : null;
}

String shown(String? s) =>
    s == null ? 'null' : s.replaceAll('\x1b', r'\e').replaceAll('\r', r'\r');

void main() {
  final golden = jsonDecode(
    File('test/terminal/keys.golden.json').readAsStringSync(),
  ) as Map<String, Object?>;
  final keys = (golden['keys']! as List).cast<Map<String, Object?>>();

  group("the extension's kitty vectors, through sendKey", () {
    for (final c in keys) {
      final flags = c['flags']! as int;
      final key = DomKey.fromJson((c['key']! as Map).cast<String, Object?>());
      final expected = c['expected'] as String?;
      test('${c['name']} under flags $flags', () {
        final bytes = sent(keyEventOf(key, flags: flags), flags);
        if (expected != null) {
          expect(shown(bytes), shown(expected));
        } else if (c['legacy'] != null) {
          // the extension leaves it to xterm.js: the widget sends the key
          expect(shown(bytes), shown(c['legacy']! as String));
        }
      });
    }
  });

  test('the golden holds the whole of kitty_keyboard.test.ts', () {
    expect(keys.length, greaterThan(200));
    expect(keys.where((c) => c['expected'] != null).length, greaterThan(150));
  });

  group('clipboard keys', () {
    final cases = (golden['clipboard']! as List).cast<Map<String, Object?>>();
    for (final c in cases) {
      final k = (c['key']! as Map).cast<String, Object?>();
      final mac = c['mac']! as bool;
      test(
        '${mac ? 'mac ' : ''}${k['code']} ${k['ctrl'] == true ? 'ctrl ' : ''}'
        '${k['alt'] == true ? 'alt ' : ''}${k['shift'] == true ? 'shift ' : ''}'
        '${k['meta'] == true ? 'meta' : ''}',
        () {
          final action = clipboardAction(
            code: k['code']! as String,
            ctrl: k['ctrl']! as bool,
            alt: k['alt']! as bool,
            shift: k['shift']! as bool,
            meta: k['meta']! as bool,
            mac: mac,
          );
          expect(action?.name, c['action']);
        },
      );
    }
  });
}
