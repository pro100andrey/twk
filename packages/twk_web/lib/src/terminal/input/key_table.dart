/// The key table: a [DomKey] to the [KeyEvent] the emulator's `sendKey`
/// encodes as the program's modes ask (legacy, application cursor keys and
/// keypad, kitty flags 1 to 31).
library;

import 'package:twk_core/twk_core.dart' show KeyCode, KeyEvent, KittyKey, Mod;

import 'dom_key.dart';

/// The modifier bits of kitty's protocol for Caps Lock and Num Lock, which
/// `Mod` leaves out: they ride in [KeyEvent.modifiers] and the encoder
/// reports them with "all keys as escape codes" (flag 8) only.
const capsLockBit = 64;

/// See [capsLockBit].
const numLockBit = 128;

/// The flag of kitty's protocol that reports every key as an escape code.
const _allKeys = 8;

/// The [KeyEvent] for [key] under the kitty [flags] in force
/// (`TerminalEmulator.keyboardFlags`), or null where the widget does not
/// send it: a key in an input method's composition (a dead key, an IME's
/// `Process`), a key with Meta (Cmd), which VS Code and the browser keep,
/// and a key of no meaning.
///
/// The table is `kitty_keyboard.ts`'s, re-derived from `KeyboardEvent.code`
/// and `key`:
///
/// * a key that types text is that text ([KeyEvent.char]) with the key's
///   place ([KeyEvent.baseChar]: the letter, digit or space a US layout has
///   there), so Ctrl and Alt shortcuts work on any layout and, with flag 4,
///   the base-layout key goes after the alternates (`CSI 1089 : : 99 ; 5 u`);
/// * AltGr, which a layout may report as Ctrl+Alt, is neither;
/// * Caps Lock and Num Lock are among the modifiers with flag 8 only;
/// * the keypad's keys are [KeyEvent.keypad], its navigation keys (Num Lock
///   off) too;
/// * F13 to F24, the modifier keys, the lock keys and the media keys are
///   kitty's codes ([KeyEvent.kittyCode]).
KeyEvent? keyEventOf(DomKey key, {required int flags}) {
  if (key.composing || key.meta || _ignored.contains(key.key)) {
    return null;
  }
  var ctrl = key.ctrl;
  var alt = key.alt;
  if (key.altGraph && ctrl && alt) {
    // AltGr arrives as Ctrl+Alt (Windows, some Linux layouts): the key types
    // its character, with neither
    ctrl = false;
    alt = false;
  }
  var mods = (key.shift ? Mod.shift : 0) | (alt ? Mod.alt : 0);
  mods |= ctrl ? Mod.ctrl : 0;
  if (flags & _allKeys != 0) {
    mods |= (key.capsLock ? capsLockBit : 0) | (key.numLock ? numLockBit : 0);
  }
  final kind = key.type;
  final name = key.key;

  final lone = _loneKey(key);
  if (lone != null) {
    return KeyEvent(lone.$1, modifiers: mods, kind: kind, kittyCode: lone.$2);
  }
  final keypad = key.location == 3;
  final code = _named[name];
  if (code != null) {
    return KeyEvent(
      code,
      modifiers: mods,
      kind: kind,
      keypad: keypad && code == KeyCode.enter,
      // the keypad's navigation keys, which only flag 8 tells from the main
      // ones: the encoder sends their kitty code then
      kittyCode: keypad ? _keypadNavigation[name] ?? 0 : 0,
    );
  }
  if (keypad && name == 'Clear') {
    return KeyEvent(KeyCode.begin, modifiers: mods, kind: kind, keypad: true);
  }
  final fn = _functionKey.firstMatch(name);
  if (fn != null) {
    // F13 to F24: kitty's 57376 and on, no legacy form
    return KeyEvent(
      KeyCode.media,
      modifiers: mods,
      kind: kind,
      kittyCode: 57376 + int.parse(fn[1]!) - 13,
    );
  }
  if (name.runes.length != 1) {
    return null; // a key of no character: Dead, Unidentified, Compose
  }
  return KeyEvent(
    KeyCode.char,
    char: name,
    modifiers: mods,
    kind: kind,
    baseChar: _positionKey(key),
    keypad: keypad,
  );
}

/// The keys the widget never sends: the input method's and Meta's.
const _ignored = {'Dead', 'Unidentified', 'Process', 'Compose', 'Meta'};

/// The keys by name that are a [KeyCode] of their own.
const _named = <String, KeyCode>{
  'Enter': KeyCode.enter,
  'Tab': KeyCode.tab,
  'Backspace': KeyCode.backspace,
  'Escape': KeyCode.escape,
  'ArrowUp': KeyCode.up,
  'ArrowDown': KeyCode.down,
  'ArrowLeft': KeyCode.left,
  'ArrowRight': KeyCode.right,
  'Home': KeyCode.home,
  'End': KeyCode.end,
  'PageUp': KeyCode.pageUp,
  'PageDown': KeyCode.pageDown,
  'Insert': KeyCode.insert,
  'Delete': KeyCode.delete,
  'F1': KeyCode.f1,
  'F2': KeyCode.f2,
  'F3': KeyCode.f3,
  'F4': KeyCode.f4,
  'F5': KeyCode.f5,
  'F6': KeyCode.f6,
  'F7': KeyCode.f7,
  'F8': KeyCode.f8,
  'F9': KeyCode.f9,
  'F10': KeyCode.f10,
  'F11': KeyCode.f11,
  'F12': KeyCode.f12,
};

/// The keypad's navigation keys (Num Lock off), which a browser names by
/// what they do.
const _keypadNavigation = <String, int>{
  'ArrowLeft': 57417,
  'ArrowRight': 57418,
  'ArrowUp': 57419,
  'ArrowDown': 57420,
  'PageUp': 57421,
  'PageDown': 57422,
  'Home': 57423,
  'End': 57424,
  'Insert': 57425,
  'Delete': 57426,
};

final _functionKey = RegExp(r'^F(1[3-9]|2[0-4])$');

/// The modifier keys by `code`.
const _modifierKeys = <String, int>{
  'ShiftLeft': KittyKey.leftShift,
  'ControlLeft': KittyKey.leftControl,
  'AltLeft': KittyKey.leftAlt,
  'ShiftRight': KittyKey.rightShift,
  'ControlRight': KittyKey.rightControl,
  'AltRight': KittyKey.rightAlt,
};

/// The lock and media keys, by `key` and else `code`.
const _otherKeys = <String, (KeyCode, int)>{
  'CapsLock': (KeyCode.lock, KittyKey.capsLock),
  'ScrollLock': (KeyCode.lock, KittyKey.scrollLock),
  'NumLock': (KeyCode.lock, KittyKey.numLock),
  'PrintScreen': (KeyCode.media, 57361),
  'Pause': (KeyCode.media, 57362),
  'ContextMenu': (KeyCode.media, 57363),
  'MediaPlayPause': (KeyCode.media, KittyKey.mediaPlayPause),
  'MediaStop': (KeyCode.media, KittyKey.mediaStop),
  'MediaTrackNext': (KeyCode.media, KittyKey.mediaTrackNext),
  'MediaTrackPrevious': (KeyCode.media, KittyKey.mediaTrackPrevious),
  'AudioVolumeDown': (KeyCode.media, KittyKey.lowerVolume),
  'AudioVolumeUp': (KeyCode.media, KittyKey.raiseVolume),
  'AudioVolumeMute': (KeyCode.media, KittyKey.muteVolume),
};

/// A modifier, lock or media key: its [KeyCode] and kitty code, or null.
(KeyCode, int)? _loneKey(DomKey key) {
  if (key.key == 'AltGraph') {
    return (KeyCode.modifier, KittyKey.isoLevel3Shift);
  }
  final modifier = _modifierKeys[key.code];
  if (modifier != null) {
    return (KeyCode.modifier, modifier);
  }
  return _otherKeys[key.key] ?? _otherKeys[key.code];
}

/// The character a US layout has where [key] is, for the keys that are the
/// same letter, digit or space on every layout; '' for the others.
String _positionKey(DomKey key) {
  final code = key.code;
  if (code.length == 4 && code.startsWith('Key')) {
    final c = code.codeUnitAt(3);
    if (c >= 0x41 && c <= 0x5A) {
      return String.fromCharCode(c + 0x20);
    }
  } else if (code.length == 6 && code.startsWith('Digit')) {
    final c = code.codeUnitAt(5);
    if (c >= 0x30 && c <= 0x39) {
      return String.fromCharCode(c);
    }
  } else if (code == 'Space' || key.key == ' ') {
    return ' ';
  }
  return '';
}
