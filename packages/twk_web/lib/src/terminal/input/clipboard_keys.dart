/// The keys of the terminal's selection and clipboard, as terminals have
/// them: copy the selection, paste. Told by where a key is
/// (`KeyboardEvent.code`, `KeyC`), not by the character it types, which a
/// Russian or Greek layout makes another one.
library;

/// What a key asks of the clipboard.
enum ClipboardAction {
  /// Copy the selection.
  copy,

  /// Paste the clipboard.
  paste,
}

/// What the key [code] with the modifiers asks of the clipboard, or null:
/// it is the app's.
///
/// Ctrl+C and Ctrl+V stay the app's (`^C`, `^V`) as in every terminal; the
/// keys that are not are Ctrl+Shift+C and Ctrl+Shift+V (Ctrl+Insert and
/// Shift+Insert too), and Cmd+C and Cmd+V on macOS ([mac]).
ClipboardAction? clipboardAction({
  required String code,
  required bool ctrl,
  required bool alt,
  required bool shift,
  required bool meta,
  required bool mac,
}) {
  if (alt) {
    return null;
  }
  ClipboardAction? byPlace() => code == 'KeyC'
      ? ClipboardAction.copy
      : code == 'KeyV'
      ? ClipboardAction.paste
      : null;
  if (mac && meta && !ctrl && !shift) {
    return byPlace();
  }
  if (meta) {
    return null;
  }
  if (ctrl && shift && !mac) {
    return byPlace();
  }
  if (ctrl && !shift && code == 'Insert') {
    return ClipboardAction.copy;
  }
  if (shift && !ctrl && code == 'Insert') {
    return ClipboardAction.paste;
  }
  return null;
}
