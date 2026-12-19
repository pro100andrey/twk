/// The terminal without a page: twk_term's emulator under the answers the
/// extension's webview gives it, its screen read as text. What the
/// extension's unit tests run a real twk app over and play a recording
/// into, in node (`web/headless_terminal.dart`, compiled with dart2wasm),
/// where the widget, which draws, cannot be. Nothing of the browser is used.
library;

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart'
    show KeyCode, KeyEvent, KeyKind, StyleId, TextMode;
import 'package:twk_term/emulator.dart';

import 'answers.dart';
import 'web/answers_js.dart';

/// A terminal of [columns] by [rows] cells, as one object for JavaScript:
/// the members of `TwkTerminalFacade` that need no page, and the screen read
/// as text.
@JSExport()
final class HeadlessTerminal {
  /// A terminal of [columns] by [rows], whose cells are [cellWidth] by
  /// [cellHeight] CSS pixels as `CSI 16 t` tells.
  HeadlessTerminal({
    int columns = 80,
    int rows = 24,
    int ambiguousWidth = 1,
    int cellWidth = 9,
    int cellHeight = 18,
  }) {
    emulator =
        TerminalEmulator(
            width: columns,
            height: rows,
            textMode: TextMode.graphemes,
            ambiguousWidth: ambiguousWidth,
            onOutput: _output,
            onEvent: _event,
            answers: _answers.policy,
          )
          ..cellPixelWidth = cellWidth
          ..cellPixelHeight = cellHeight;
  }

  /// The emulator everything written reaches.
  late final TerminalEmulator emulator;

  FacadeAnswers _answers = FacadeAnswers.nothing;
  final _inputs = <JSFunction>[];
  final _requests = <JSFunction>[];

  void _output(Uint8List bytes) {
    String text;
    var binary = false;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      text = latin1.decode(bytes);
      binary = true;
    }
    for (final listener in List<JSFunction>.of(_inputs)) {
      listener.callAsFunction(null, text.toJS, binary.toJS);
    }
  }

  void _event(TerminalEvent event) {
    final request = requestOf(event, _answers);
    if (request != null) {
      final value = request.jsify();
      for (final listener in List<JSFunction>.of(_requests)) {
        listener.callAsFunction(null, value);
      }
    }
  }

  /// Parses [data], the program's output (UTF-8 bytes), now.
  void write(JSUint8Array data) =>
      emulator.feed(Uint8List.fromList(data.toDart));

  /// [listener] gets what the program is to receive, `(data, binary)`, as
  /// the facade's.
  void onInput(JSFunction listener) => _inputs.add(listener);

  /// [listener] gets what the program asks of the editor, as the facade's
  /// `onRequest`.
  void onRequest(JSFunction listener) => _requests.add(listener);

  /// What the terminal answers and passes on from now on: the page's
  /// `Answers` as the facade's `configure`. The keyboard flags an earlier
  /// app set are dropped.
  void configure(JSObject answers) {
    _answers = answersOf(answers);
    emulator
      ..feed(Uint8List.fromList(utf8.encode('\x1b[<99u')))
      ..answers = _answers.policy;
  }

  /// A kind of theme for DEC 2031 and `CSI ? 996 n`: `'dark'` or `'light'`.
  void setColorScheme(JSString kind) =>
      emulator.colorSchemeDark = kind.toDart == 'dark';

  /// Types [text] as a paste: bracketed where the program asked for it.
  void paste(JSString text) => emulator.sendPaste(text.toDart);

  /// Types a key as the widget's input does, encoded as the program asked
  /// (kitty's keyboard protocol where it pushed flags): [code] is a
  /// `KeyCode`'s name, [char] the text of a `char` key, [modifiers] the `Mod`
  /// bits, [kind] a `KeyKind`'s name, [kittyCode] the code of a modifier key
  /// (57441 for the left Shift) or 0. Whether it was sent.
  JSBoolean sendKey(
    JSString code,
    JSString char,
    JSNumber modifiers,
    JSString kind,
    JSNumber kittyCode,
  ) => emulator
      .sendKey(
        KeyEvent(
          KeyCode.values.byName(code.toDart),
          char: char.toDart,
          modifiers: modifiers.toDartInt,
          kind: KeyKind.values.byName(kind.toDart),
          kittyCode: kittyCode.toDartInt,
        ),
      )
      .toJS;

  /// The kitty keyboard flags the program has pushed now (0 for none).
  JSNumber keyboardFlags() => emulator.keyboardFlags.toJS;

  /// Resizes the screen.
  void resize(JSNumber columns, JSNumber rows) =>
      emulator.resize(columns.toDartInt, rows.toDartInt);

  /// Back to a new terminal, the scrollback gone.
  void reset() => emulator.reset();

  /// The columns of the screen.
  JSNumber get columns => emulator.width.toJS;

  /// The rows of the screen.
  JSNumber get lines => emulator.height.toJS;

  /// The screen as text, a string a row, each without its trailing spaces.
  JSArray<JSString> rows() => [
    for (var y = 0; y < emulator.height; y++)
      emulator.lineText(y).trimRight().toJS,
  ].toJS;

  /// The screen the program has now, `'normal'` or `'alternate'`.
  JSString bufferType() =>
      (emulator.alternateScreen ? 'alternate' : 'normal').toJS;

  /// The row of the screen the cursor is on.
  JSNumber cursorRow() => emulator.cursorY.toJS;

  /// The screen as the extension's `ScreenSnapshot`: `{buffer, rows,
  /// backgrounds, cursorRow}`.
  JSObject snapshot() {
    final rows = <String>[];
    final backgrounds = <String>[];
    for (var y = 0; y < emulator.height; y++) {
      final line = emulator.line(y);
      rows.add(line.text(emulator.glyphs));
      final bg = StringBuffer();
      for (var x = 0; x < line.width; x++) {
        bg.write(
          emulator.styles.bgOf(StyleId(line.styleAt(x))).isDefault ? ' ' : '#',
        );
      }
      backgrounds.add(bg.toString().trimRight());
    }
    return {
          'buffer': emulator.alternateScreen ? 'alternate' : 'normal',
          'rows': rows,
          'backgrounds': backgrounds,
          'cursorRow': emulator.cursorY,
        }.jsify()!
        as JSObject;
  }

  /// This object as a JavaScript one, with the members above.
  JSObject get handle => createJSInteropWrapper(this);
}

/// What a page's JavaScript calls to make a terminal (`create(options)`):
/// `options` is `{columns, rows, ambiguousWidth}`, every key optional.
HeadlessTerminal createHeadless(JSObject options) {
  int? number(String name) {
    final v = options.getProperty<JSAny?>(name.toJS);
    return v.isA<JSNumber>() ? (v! as JSNumber).toDartInt : null;
  }

  return HeadlessTerminal(
    columns: number('columns') ?? 80,
    rows: number('rows') ?? 24,
    ambiguousWidth: number('ambiguousWidth') == 2 ? 2 : 1,
  );
}
