/// A screen to send a capability to, and what it shows afterwards.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show Color;
import 'package:twk_term/twk_term.dart';

/// An emulator of [width] x [height] cells in `strict` mode (a sequence it
/// does not know is a [FormatException]), what it sent to the program and
/// the events it handed to the host.
final class Scene {
  /// A fresh screen, 40 x 12 unless [width] and [height] say; with [strict]
  /// false an unknown sequence is ignored, as a program meets it.
  Scene({int width = 40, int height = 12, bool strict = true})
    : t = TerminalEmulator(
        width: width,
        height: height,
        scrollbackLimit: 100,
        strict: strict,
      ) {
    t
      ..onOutput = _sent.addAll
      ..onEvent = events.add;
  }

  /// The emulator.
  final TerminalEmulator t;

  /// The events the host was told of, in order.
  final events = <TerminalEvent>[];

  final _sent = <int>[];

  /// Feeds [s] (UTF-8) to the emulator. A sequence it does not know throws.
  void feed(String s) => t.feedText(s);

  /// What the emulator sent to the program since the last call, ESC as is.
  String takeSent() {
    final s = utf8.decode(Uint8List.fromList(_sent), allowMalformed: true);
    _sent.clear();
    return s;
  }

  /// The width in cells.
  int get width => t.width;

  /// The height in rows.
  int get height => t.height;

  /// A row's text, the blanks at its end left out.
  String row(int y) => t.lineText(y);

  /// All rows' text.
  List<String> get rows => [for (var y = 0; y < height; y++) row(y)];

  /// The cursor, column and row.
  (int, int) get cursor => (t.cursorX, t.cursorY);

  /// The foreground color of the cell at [x], [y].
  Color fg(int x, int y) => t.styles.fgOf(t.styleAt(x, y));

  /// The background color of the cell at [x], [y].
  Color bg(int x, int y) => t.styles.bgOf(t.styleAt(x, y));

  /// The underline color of the cell at [x], [y].
  Color ul(int x, int y) => t.styles.underlineColorOf(t.styleAt(x, y));

  /// The attribute bits (`Attr`) of the cell at [x], [y].
  int attrs(int x, int y) => t.styles.attrsOf(t.styleAt(x, y));

  /// Row y filled with the letter `a + y` all across, the cursor home. The
  /// last row is written without a line feed, so nothing scrolls.
  void fill() {
    feed('\x1b[0m\x1b[H\x1b[2J');
    for (var y = 0; y < height; y++) {
      feed('\x1b[${y + 1};1H${String.fromCharCode(0x61 + y) * width}');
    }
    feed('\x1b[H');
  }

  /// What [fill] makes of row [y].
  String letters(int y) => String.fromCharCode(0x61 + y) * width;
}
