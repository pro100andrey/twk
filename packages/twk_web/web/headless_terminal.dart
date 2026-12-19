// twk's emulator without a page, for the extension's unit tests under node: a
// program that exports it to JavaScript and does nothing else. Built with
// dart2wasm:
//
//   dart compile wasm web/headless_terminal.dart -o headless.wasm
//
// Its `main` sets `globalThis.twkHeadless`, an object with `create(options)`,
// which returns the object of `HeadlessTerminal`
// (`lib/src/terminal/headless.dart`).
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:twk_web/src/terminal/headless.dart';

void main() {
  final module = JSObject()
    ..['create'] = ((JSObject options) => createHeadless(options).handle).toJS;
  globalContext['twkHeadless'] = module;
}
