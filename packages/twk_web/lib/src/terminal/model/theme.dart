/// The terminal's colors as values: what the widget is given by its host
/// (the extension reads them from VS Code's `--vscode-terminal-*`
/// variables) and what the emulator answers the program's color queries with.
library;

import 'dart:typed_data';

/// The xterm palette's 16 ANSI colors, the emulator's own default.
const _xterm16 = [
  0x000000, 0xcd0000, 0x00cd00, 0xcdcd00, 0x0000ee, 0xcd00cd, 0x00cdcd, //
  0xe5e5e5, 0x7f7f7f, 0xff0000, 0x00ff00, 0xffff00, 0x5c5cff, 0xff00ff, //
  0x00ffff, 0xffffff, //
];

/// The colors of a terminal, each `0xRRGGBB`.
///
/// Handed to a `ScreenView`, whose emulator then answers OSC 10, 11 and 4
/// with them; a change redraws every row.
final class TerminalTheme {
  /// A theme of the xterm palette and white on black, with [ansi] (16
  /// colors) and the rest as given.
  TerminalTheme({
    this.foreground = 0xe5e5e5,
    this.background = 0x000000,
    this.cursor,
    this.selectionBackground = 0x3a5a8c,
    this.selectionInactiveBackground = 0x3a3d41,
    List<int> ansi = _xterm16,
  }) : ansi = Int32List.fromList(ansi) {
    if (ansi.length != 16) {
      throw ArgumentError.value(ansi.length, 'ansi', 'must have 16 colors');
    }
  }

  /// The default text color.
  final int foreground;

  /// The default background.
  final int background;

  /// The cursor's color, null for the text color.
  final int? cursor;

  /// The background of selected cells while the terminal has focus.
  final int selectionBackground;

  /// The background of selected cells while it has not.
  final int selectionInactiveBackground;

  /// The 16 ANSI colors, palette entries 0 to 15.
  final Int32List ansi;

  @override
  bool operator ==(Object other) =>
      other is TerminalTheme &&
      other.foreground == foreground &&
      other.background == background &&
      other.cursor == cursor &&
      other.selectionBackground == selectionBackground &&
      other.selectionInactiveBackground == selectionInactiveBackground &&
      _same(other.ansi, ansi);

  @override
  int get hashCode => Object.hash(
    foreground,
    background,
    cursor,
    selectionBackground,
    selectionInactiveBackground,
    Object.hashAll(ansi),
  );

  static bool _same(Int32List a, Int32List b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}
