/// The widget's input as plain values: keys, an input method's composition
/// and paste, to the bytes the emulator sends the program. Layer 4's
/// `DomInput` copies the browser's events into these calls.
library;

import 'package:twk_core/twk_core.dart' show KeyKind;
import 'package:twk_term/emulator.dart';

import 'clipboard_keys.dart';
import 'dom_key.dart';
import 'key_table.dart';

/// What the host does with the browser event of a key after
/// [InputController.keyEvent].
enum KeyOutcome {
  /// The key is not the widget's (an input method's, Meta's, one of no
  /// meaning, or one the hook passed): the host leaves the event alone, so
  /// the browser, the textarea and VS Code get it.
  ignored,

  /// The key is the widget's, sent or, with the flags in force, not sent
  /// (a release nobody asked for): the host calls `preventDefault`.
  taken,
}

/// Sends what the user does at the keyboard to [emulator], which encodes it
/// as the program's modes ask.
///
/// The order of a key: an input method's composition has it; the
/// [beforeKey] hook sees it first (true: mine, stop, the event left alone
/// for VS Code or the page); the clipboard keys ([clipboardAction]) go to
/// [onClipboard]; the rest are the key table's ([keyEventOf]) to
/// `sendKey`.
final class InputController {
  /// A controller of [emulator]'s input.
  ///
  /// [mac] says Cmd+C and Cmd+V are the clipboard keys, [beforeKey] is the
  /// host's hook, called first with each key, and [onClipboard] the host's
  /// copy and paste.
  InputController(
    this.emulator, {
    this.mac = false,
    this.beforeKey,
    this.onClipboard,
    this.onPreedit,
  });

  /// The emulator the input goes to.
  final TerminalEmulator emulator;

  /// Whether the platform is macOS.
  final bool mac;

  /// Called first with each key; true means it is the host's and the widget
  /// does nothing with it, and the event is left alone.
  final bool Function(DomKey key)? beforeKey;

  /// Told a clipboard key: copy the selection, or read the clipboard and
  /// [paste] it. The key is taken.
  final void Function(ClipboardAction action)? onClipboard;

  /// Told the text of the composition in progress ('' when it ends), for
  /// the host to show where the cursor is.
  final void Function(String preedit)? onPreedit;

  var _composing = false;
  var _preedit = '';
  String? _committed;

  /// The codes of presses the widget did not send (a composition's, a
  /// clipboard key's): their releases are not sent either, a program with
  /// kitty's event types would see a release it never saw pressed.
  final _unsent = <String>{};

  /// The codes of presses the widget sent and has seen no release of: their
  /// releases are sent even when an input method has started since.
  final _sent = <String>{};

  /// Whether an input method is composing: its keys are not the widget's.
  bool get composing => _composing;

  /// The text of the composition in progress.
  String get preedit => _preedit;

  /// A `keydown` or `keyup` of [key] ([DomKey.type] says which).
  KeyOutcome keyEvent(DomKey key) {
    if (key.type != KeyKind.release) {
      _committed = null;
    }
    if (key.type == KeyKind.release) {
      final sent = _sent.remove(key.code);
      if (_unsent.remove(key.code) && !sent) {
        return KeyOutcome.ignored;
      }
      if (sent) {
        return _send(key);
      }
    }
    if (_composing || key.composing) {
      if (key.type != KeyKind.release) {
        _unsent.add(key.code);
      }
      return KeyOutcome.ignored;
    }
    if (beforeKey?.call(key) ?? false) {
      return KeyOutcome.ignored;
    }
    if (key.type != KeyKind.release) {
      final action = clipboardAction(
        code: key.code,
        ctrl: key.ctrl,
        alt: key.alt,
        shift: key.shift,
        meta: key.meta,
        mac: mac,
      );
      if (action != null && onClipboard != null) {
        _unsent.add(key.code);
        _sent.remove(key.code);
        onClipboard!(action);
        return KeyOutcome.taken;
      }
    }
    return _send(key);
  }

  /// The widget lost the keyboard focus: the releases of the keys held
  /// go to another window, so none is waited for.
  void blur() {
    _unsent.clear();
    _sent.clear();
  }

  KeyOutcome _send(DomKey key) {
    final event = keyEventOf(key, flags: emulator.keyboardFlags);
    if (event == null) {
      return KeyOutcome.ignored;
    }
    if (key.type != KeyKind.release) {
      // a press that is sent supersedes an unsent one of the same key whose
      // release never came (a keyup lost to another window)
      _unsent.remove(key.code);
      _sent.add(key.code);
    }
    emulator.sendKey(event);
    return KeyOutcome.taken;
  }

  /// `compositionstart`: an input method begins.
  void compositionStart() {
    _composing = true;
    _setPreedit('');
  }

  /// `compositionupdate`: the text so far is [data].
  void compositionUpdate(String data) {
    _composing = true;
    _setPreedit(data);
  }

  /// `compositionend`: the text [data] is committed, sent as typed.
  void compositionEnd(String data) {
    _composing = false;
    _setPreedit('');
    if (data.isNotEmpty) {
      emulator.sendText(data);
      _committed = data;
    }
  }

  /// An `input` event with [data] typed outside a key (a virtual keyboard,
  /// a dictation): sent as typed. Not while composing, and not the text a
  /// composition just committed, which some browsers report again.
  void input(String data) {
    if (_composing || data.isEmpty) {
      return;
    }
    if (_committed == data) {
      _committed = null;
      return;
    }
    emulator.sendText(data);
  }

  /// Text pasted: bracketed where the program asked, lines ended with CR.
  void paste(String text) {
    if (text.isNotEmpty) {
      emulator.sendPaste(text);
    }
  }

  void _setPreedit(String text) {
    if (text != _preedit) {
      _preedit = text;
      onPreedit?.call(text);
    }
  }
}
