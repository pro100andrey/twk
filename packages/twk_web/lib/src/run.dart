/// Running a twk app in a page: [runWebApp].
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:twk/log.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show SystemClock, Terminal;
import 'package:twk_term/emulator.dart' show ImageProtocol;
import 'package:web/web.dart' as web;

import 'facade_port.dart';
import 'link.dart';
import 'terminal/facade.dart';
import 'xterm.dart';

// Examples can assume:
// import 'package:twk/twk.dart';
// import 'package:web/web.dart' as web;

/// Runs [app] in [element] until it quits, as `runApp` runs one on the
/// alternate screen ([maxFps], [logs] and [exitOnCtrlC] are its): on the
/// twk terminal widget (twk's own emulator, drawn with WebGL2 or Canvas 2D),
/// made in [element], the size of it, also as that changes (a
/// `ResizeObserver`), set in [fontFamily] at [fontSize] CSS pixels and
/// focused, through a `Terminal` over a [TwkLink] to it. It speaks kitty's
/// keyboard protocol and graphics, answers what the program asks, passes a
/// link the person clicks to the page (`http`, `https` or `mailto`) and OSC
/// 52 to the clipboard. The terminal is disposed when the app ends, which
/// takes it out of [element].
///
/// Given [options], the app runs on xterm.js instead, as it used to
/// (deprecated; the xterm.js link goes in the next change): an xterm.js
/// terminal made with them, opened in [element] and focused, through an
/// [XtermLink]. Where the page loaded @xterm/addon-fit the terminal is as
/// big as [element]; where it loaded @xterm/addon-unicode11 it measures
/// characters by Unicode 11. Throws [StateError] where the page did not load
/// xterm.js.
///
/// An app in the page's element `#terminal`:
///
/// ```dart
/// Future<void> main() => runWebApp(
///   web.document.querySelector('#terminal')! as web.HTMLElement,
///   const Text('Hello from the browser'),
/// );
/// ```
Future<void> runWebApp(
  web.HTMLElement element,
  Widget app, {
  String fontFamily = 'monospace',
  double fontSize = 14,
  XtermOptions? options,
  int maxFps = 60,
  LogSink? logs,
  bool exitOnCtrlC = true,
}) async {
  if (options != null) {
    return _runOnXterm(
      element,
      app,
      options,
      maxFps: maxFps,
      logs: logs,
      exitOnCtrlC: exitOnCtrlC,
    );
  }
  final facade = TwkTerminalFacade(
    host: element,
    clock: SystemClock(),
    fontFamily: fontFamily,
    fontSize: fontSize,
  );
  web.ResizeObserver? observer;
  try {
    facade.fit();
    if (globalContext.has('ResizeObserver')) {
      observer = web.ResizeObserver(
        ((
          JSArray<web.ResizeObserverEntry> _,
          web.ResizeObserver _,
        ) => facade.fit()).toJS,
      )..observe(element);
    }
    facade.focus();
    await runOnFacade(
      facade,
      app,
      maxFps: maxFps,
      logs: logs,
      exitOnCtrlC: exitOnCtrlC,
    );
  } finally {
    observer?.disconnect();
    facade.dispose();
  }
}

/// Runs [app] over a [TwkLink] to [facade], which stays its owner's to size,
/// focus and dispose: what `runWebApp` does once it made the terminal, and
/// what a test runs over a facade of its own.
Future<void> runOnFacade(
  TwkTerminalFacade facade,
  Widget app, {
  int maxFps = 60,
  LogSink? logs,
  bool exitOnCtrlC = true,
}) async {
  facade
    ..configureWith(
      const FacadeAnswers(
        cellSize: true,
        kittyKeyboard: true,
        clipboard: true,
        images: ImageProtocol.kitty,
      ),
    )
    ..onRequest(_onRequest.toJS)
    ..onCopy(_toClipboard.toJS);
  // the widget reports the mouse itself, and selects with Shift held
  final terminal = await Terminal.overLink(TwkLink(FacadePort(facade)));
  await runApp(
    app,
    terminal: terminal,
    maxFps: maxFps,
    logs: logs,
    exitOnCtrlC: exitOnCtrlC,
  );
}

// what the program asks of the page: a link of the screen clicked, OSC 52
void _onRequest(JSObject request) {
  String? text(String name) {
    final v = request[name];
    return v.isA<JSString>() ? (v! as JSString).toDart : null;
  }

  switch (text('type')) {
    case 'openLink':
      final uri = text('uri');
      if (uri != null && RegExp('^(https?|mailto):').hasMatch(uri)) {
        web.window.open(uri, '_blank', 'noopener');
      }
    case 'clipboard':
      final copied = text('text');
      if (copied != null) {
        _toClipboard(copied.toJS);
      }
  }
}

void _toClipboard(JSString text) {
  if (globalContext.has('navigator')) {
    web.window.navigator.clipboard.writeText(text.toDart).toDart.ignore();
  }
}

Future<void> _runOnXterm(
  web.HTMLElement element,
  Widget app,
  XtermOptions options, {
  int maxFps = 60,
  LogSink? logs,
  bool exitOnCtrlC = true,
}) async {
  if (!Xterm.loaded) {
    throw StateError(
      'xterm.js is not loaded: the page needs its script, which defines '
      'Terminal',
    );
  }
  final xterm = Xterm(options);
  final fit = FitAddon.loaded ? FitAddon() : null;
  web.ResizeObserver? observer;
  try {
    if (Unicode11Addon.loaded) {
      xterm
        ..options.allowProposedApi = true
        ..loadAddon(Unicode11Addon())
        ..unicode.activeVersion = '11';
    }
    if (fit != null) {
      xterm.loadAddon(fit);
    }
    xterm.open(element);
    if (fit != null) {
      fit.fit();
      if (globalContext.has('ResizeObserver')) {
        observer = web.ResizeObserver(
          ((
            JSArray<web.ResizeObserverEntry> _,
            web.ResizeObserver _,
          ) => fit.fit()).toJS,
        )..observe(element);
      }
    }
    xterm.focus();
    final terminal = await Terminal.overLink(
      XtermLink(xterm.port),
      const TerminalOptions(mouse: false),
    );
    await runApp(
      app,
      terminal: terminal,
      maxFps: maxFps,
      logs: logs,
      exitOnCtrlC: exitOnCtrlC,
    );
  } finally {
    observer?.disconnect();
    xterm.dispose();
  }
}
