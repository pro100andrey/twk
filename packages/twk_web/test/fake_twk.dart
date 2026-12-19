// A twk terminal widget as a TwkLink sees it, on the VM: twk_term's emulator
// under the answers policy the widget's page sets, its output the program's
// input.
import 'dart:convert';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show TextMode;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/link.dart';

/// A [TwkPort] over a real [TerminalEmulator], as the widget has one.
final class FakeTwk implements TwkPort {
  FakeTwk({this.columns = 80, this.rows = 24}) {
    emulator = TerminalEmulator(
      width: columns,
      height: rows,
      textMode: TextMode.graphemes,
      onOutput: _output,
    );
  }

  late final TerminalEmulator emulator;

  @override
  int columns;

  @override
  int rows;

  final _input = <void Function(String data, bool binary)>[];
  final _resize = <void Function(int columns, int rows)>[];

  /// The listeners added and not removed.
  int get listeners => _input.length + _resize.length;

  // as the facade's: UTF-8 where it reads, else a char a byte
  void _output(Uint8List bytes) {
    try {
      send(utf8.decode(bytes));
    } on FormatException {
      send(latin1.decode(bytes), binary: true);
    }
  }

  /// Sends [data] to the program, as typing does.
  void send(String data, {bool binary = false}) {
    for (final l in [..._input]) {
      l(data, binary);
    }
  }

  /// Resizes to [columns] by [rows].
  void resizeTo(int columns, int rows) {
    this.columns = columns;
    this.rows = rows;
    emulator.resize(columns, rows);
    for (final l in [..._resize]) {
      l(columns, rows);
    }
  }

  @override
  void Function() onInput(void Function(String data, bool binary) listener) {
    _input.add(listener);
    return () => _input.remove(listener);
  }

  @override
  void Function() onResize(void Function(int columns, int rows) listener) {
    _resize.add(listener);
    return () => _resize.remove(listener);
  }

  @override
  void write(Uint8List bytes, void Function() written) {
    emulator.feed(bytes);
    written();
  }
}
