/// A key as the browser tells it, as plain values: what layer 4 copies out
/// of a `KeyboardEvent`.
library;

import 'package:twk_core/twk_core.dart' show KeyKind;

/// What of a `KeyboardEvent` the widget's key table needs.
///
/// The fields are those of the extension's `KeyPress`
/// (`editors/vscode/src/core/kitty_keyboard.ts`); the shared golden of the
/// table, `test/terminal/keys.golden.json`, holds one per vector.
final class DomKey {
  /// A key as `KeyboardEvent` has it: [key] and [code], the modifiers held.
  const DomKey({
    required this.key,
    required this.code,
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.meta = false,
    this.type = KeyKind.press,
    this.location = 0,
    this.capsLock = false,
    this.numLock = false,
    this.altGraph = false,
    this.composing = false,
  });

  /// A key from the golden's JSON object.
  factory DomKey.fromJson(Map<String, Object?> json) => DomKey(
    key: json['key']! as String,
    code: json['code']! as String,
    ctrl: json['ctrl'] == true,
    alt: json['alt'] == true,
    shift: json['shift'] == true,
    meta: json['meta'] == true,
    type: switch (json['type']) {
      'repeat' => KeyKind.repeat,
      'release' => KeyKind.release,
      _ => KeyKind.press,
    },
    location: (json['location'] as int?) ?? 0,
    capsLock: json['capsLock'] == true,
    numLock: json['numLock'] == true,
    altGraph: json['altGraph'] == true,
    composing: json['composing'] == true,
  );

  /// What the key types (`a`, `A`, `!`) or its name (`Escape`, `Enter`):
  /// `KeyboardEvent.key`.
  final String key;

  /// The key on the keyboard (`KeyA`, `Digit1`, `Escape`), whatever the
  /// layout: `KeyboardEvent.code`.
  final String code;

  /// Ctrl is held.
  final bool ctrl;

  /// Alt (Option on macOS) is held.
  final bool alt;

  /// Shift is held.
  final bool shift;

  /// Meta (Cmd, Windows) is held.
  final bool meta;

  /// Down ([KeyKind.press]), held down and repeating ([KeyKind.repeat], a
  /// `keydown` with `repeat`), or up ([KeyKind.release], a `keyup`).
  final KeyKind type;

  /// `KeyboardEvent.location`: 3 for the numeric keypad.
  final int location;

  /// Caps Lock is on.
  final bool capsLock;

  /// Num Lock is on.
  final bool numLock;

  /// AltGr is down (`getModifierState('AltGraph')`): where a layout reports
  /// it as Ctrl+Alt, it is neither, but the key types its character.
  final bool altGraph;

  /// The key is part of an input method's composition (a dead key, an IME):
  /// `isComposing`, or `key` `Process` or `Dead`.
  final bool composing;

  /// This key as [type] says it, the rest as it is.
  DomKey withType(KeyKind type) => DomKey(
    key: key,
    code: code,
    ctrl: ctrl,
    alt: alt,
    shift: shift,
    meta: meta,
    type: type,
    location: location,
    capsLock: capsLock,
    numLock: numLock,
    altGraph: altGraph,
    composing: composing,
  );

  @override
  String toString() =>
      'DomKey($key, $code${ctrl ? ' ctrl' : ''}${alt ? ' alt' : ''}'
      '${shift ? ' shift' : ''}${meta ? ' meta' : ''} ${type.name})';
}
