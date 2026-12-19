// The terminal widget for the VS Code extension's webview: a program that
// exports it to the page's JavaScript and does nothing else. Built with
// dart2wasm:
//
//   dart compile wasm web/vscode_terminal.dart -o terminal.wasm
//
// The page loads `terminal.mjs` (`compileStreaming(fetch('terminal.wasm'))`,
// `instantiate`, `invokeMain`), which runs `main` below: it sets
// `globalThis.twkTerminal`, an object with `create(host, options)`, which
// makes a terminal in the element `host` and returns the object of
// `TwkTerminalFacade` (`lib/src/terminal/facade.dart`) that
// `editors/vscode/src/webview/twk_surface.ts` calls.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:twk_core/twk_core.dart' show SystemClock;
import 'package:twk_web/src/terminal/facade.dart';
import 'package:web/web.dart' as web;

void main() {
  final clock = SystemClock();
  final module = JSObject()
    ..['create'] = ((web.HTMLElement host, JSObject options) => createFacade(
      host,
      options,
      clock,
    ).handle).toJS;
  globalContext['twkTerminal'] = module;
}
