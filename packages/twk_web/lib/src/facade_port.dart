/// A [TwkPort] over the terminal facade, for `runWebApp`.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'link.dart';
import 'terminal/facade.dart';

/// The [TwkPort] of [facade]: the widget in a page.
///
/// The facade has no way to remove a listener, so a removed one is switched
/// off and ignored.
final class FacadePort implements TwkPort {
  /// A port to [facade].
  FacadePort(this.facade);

  /// The terminal the port is to.
  final TwkTerminalFacade facade;

  @override
  int get columns => facade.columns.toDartInt;

  @override
  int get rows => facade.lines.toDartInt;

  @override
  void Function() onInput(void Function(String data, bool binary) listener) {
    var on = true;
    facade.onInput(
      ((JSString data, JSBoolean binary) {
        if (on) {
          listener(data.toDart, binary.toDart);
        }
      }).toJS,
    );
    return () => on = false;
  }

  @override
  void Function() onResize(void Function(int columns, int rows) listener) {
    var on = true;
    facade.onResize(
      ((JSNumber columns, JSNumber rows) {
        if (on) {
          listener(columns.toDartInt, rows.toDartInt);
        }
      }).toJS,
    );
    return () => on = false;
  }

  @override
  void write(Uint8List bytes, void Function() written) =>
      facade.write(bytes.toJS, written.toJS);
}
