# twk_web: the terminal widget of the browser

Status: built; `runWebApp` runs on the widget by default (`TwkLink`, `TwkPort`), xterm.js is behind its `options` until it is removed. Parts of this file below still read as the design they were written as. The design of the whole widget, its reasons
and the measurements it rests on, is part 2i of
[editors/vscode/DESIGN.md](../../editors/vscode/DESIGN.md); this file is what
is twk_web's: where the widget lives, what the package gains, how a twk app
runs on it, and how it is tested.

## What is there today

- `XtermLink` (`lib/src/link.dart`): a `TerminalLink` over an
  `XtermPort`, the least of an xterm.js terminal a link needs: `columns`,
  `rows`, `onData`, `onBinary`, `onResize`, `write(bytes, written)`. Nothing
  in the file is the browser's, so its tests run on the VM
  (`test/link_test.dart`, over `test/fake_xterm.dart`).
- `Xterm`, `XtermOptions`, `XtermTheme`, `FitAddon`, `Unicode11Addon`
  (`lib/src/xterm.dart`): xterm.js through `dart:js_interop`; the page loads
  xterm.js with script tags, which define it globally.
- `runWebApp` (`lib/src/run.dart`): makes an `Xterm`, loads the fit and
  Unicode 11 addons where the page has them, opens it in an element and runs
  the app over `Terminal.overLink(XtermLink(xterm.port))`, mouse reporting
  left to xterm.js (`TerminalOptions(mouse: false)`).
- Dependencies (`pubspec.yaml`): `twk`, `twk_core`, `web`.
- It builds with dart2wasm only (README: dart2js throws on the 64-bit views
  of the cells), and runs where WasmGC, JS string builtins and exception
  handling are: Chrome and Edge 137, Firefox 134, Safari 26.2 (README,
  "Building").

## What is added

The terminal widget: twk_term's emulator (`TerminalEmulator`,
`packages/twk_term/lib/src/emulator/emulator.dart:158`) drawn by a renderer of
our own, with the input, the selection, the links and the accessibility a
terminal needs, in Dart, compiled with the app by dart2wasm. Two users:

1. **`runWebApp` and any page with a twk app in it.** The app and the emulator
   are in one wasm module: the app's presenter bytes go to
   `TerminalEmulator.feed` through a link, the emulator's `onOutput` is the
   link's input. No JS in between, no xterm.js script on the page, no
   third-party CDN. xterm.js stays as the other adapter of the same
   `runWebApp` (an option), until the widget has what xterm.js gives.
2. **The VS Code extension's webview**, where the app is a process elsewhere
   and the bytes arrive as messages: an entry point of its own
   (`web/vscode_terminal.dart`, a program, not library API) exports the widget
   to the page's TypeScript through `dart:js_interop`. The extension's side of
   it is part 2i.

### Layers

Each imports only its own and those below; a test holds it (a
`layers_test.dart` in the package, as twk_core's
`test/layers_test.dart`), and the first three import neither `dart:js_interop`
nor `package:web`, so they run on the VM.

| layer | directory | what it is | imports |
|---|---|---|---|
| 0 emulator | twk_term | the model: cells, styles, modes, scrollback, links, events, the encoders of keys, mouse and paste | twk_core |
| 1 view model | `lib/src/terminal/model/` | what is drawn and how it is asked: the viewport (the scrollback offset), the rows read from the emulator, the changed rows, the cursor, the selection, the link under the pointer, the metrics (cell size in device pixels, DPR), the theme as colors, the font as a value | 0 |
| 2 input | `lib/src/terminal/input/` | `DomKey` and `DomPointer` (plain values copied out of the browser's events) to `KeyEvent` and `MouseEvent`; the selection's rules (drag, word, line, rectangle, Shift over mouse reporting); the clipboard's keys; the IME's state machine | 0, 1 |
| 3 ports | `lib/src/terminal/ports.dart` | `CellRenderer` (draw these rows), `TextShaper` (rasterise a glyph into the atlas), `Clipboard`, `Clock`, `HostEvents` | 1 |
| 4 adapters | `lib/src/terminal/web/` | the browser's: `GlRenderer`, `Canvas2dRenderer`, `GlyphAtlas`, the host element and its textarea, `ResizeObserver`, `devicePixelRatio`, pointer and wheel events, the accessibility mirror | 1, 2, 3, `package:web` |
| 5 facade | `lib/src/terminal/facade.dart`, `web/vscode_terminal.dart` | `TwkTerminalWidget` for Dart; the `@JSExport` object for TypeScript | all |

Why these: the emulator already is layer 0 (it is read through `line(y)`,
`scrollbackLine`, `styles`, `glyphs`, `cursorX/Y`, `mode`, and events), so the
widget needs no new model; everything that decides what a key, a click or a
frame means is pure and testable on the VM against a real emulator, the way
twk_term's own tests are; only the last two layers touch the browser, and a
second renderer (Canvas 2D beside WebGL2) is an adapter of one port, not a
branch.

### Where the code lives (open decision 1 of part 2i)

Recommended: in twk_web, with one new dependency edge, `twk_web -> twk_term`
(the emulator only, through a new library `package:twk_term/emulator.dart`
that exports `TerminalEmulator`, `TerminalLine`, the events and modes, the
input encoders, not the pty or the view). twk_term already says it runs in the
browser (`platforms: web`, `pty_web.dart`, `raw_tty_web.dart`), the gallery
already depends on both packages (`packages/gallery/pubspec.yaml:19` and `:32`), and no
cycle appears (twk_term depends on `twk`, `twk_core`, `meta`). The other
option, the widget in twk_term behind a web-only library, gives twk_term a
`web` dependency and a second job, a browser UI toolkit, in a package whose
subject is a terminal emulator and a pty; and twk_web would need it anyway to
mount the widget. Not taken: it is the user's call (a new edge between
workspace packages, and what `twk_web` ships).

## Running a twk app on the widget

`TwkLink implements LineFeedLink` beside `XtermLink`: `add(bytes)` feeds the
emulator, `input` is what the emulator sent (`onOutput`), `columns` and `lines`
are the emulator's, `resizes` the widget's, `environment` says what the
terminal is (`TERM_PROGRAM=twk-web`, `TERM=xterm-256color`,
`COLORTERM=truecolor`), `lineFeed` is `LineFeed.keepsColumn` (the emulator
keeps the column at an LF, as xterm.js's `convertEol` off does). `flush`
completes when the emulator has parsed what was added, which in-process is at
once. The widget answers the probe itself (DA, DECRQM, XTVERSION, colors, the
cell size, the kitty keyboard flags): where xterm.js answered a part and left
the rest, the widget answers all of it, which changes what the core's probe
finds: graphemes (2027), ambiguous width, kitty keys, synchronized output,
and the mouse, now `TerminalOptions(mouse: true)` because the widget reports
it itself and Shift-selects over it.

`runWebApp(element, app, {terminal: WebTerminal.twk | WebTerminal.xterm})`:
the default stays `xterm` until the parity run of part 2i passes, then
changes in one commit; `XtermOptions` stays what it is for the xterm adapter,
`TwkTerminalOptions` (font family and size, line height, letter spacing,
theme, cursor, scrollback) is the other's. Breaking the signature is fine at
this stage (the package is not published; its one consumer is the gallery).

## Tests

- **VM** (`dart test`, in `pkg-test` of `handover`): layers 1 and 2 against a
  real emulator: the changed rows of a frame, a selection over wide and
  combining cells, word and line selection, the key table (every row of the
  extension's `kitty_keyboard.ts` cases, which are the same facts), mouse and
  Shift, paste with the markers removed, IME composition states, the link
  under a cell, the layers test.
- **Browser** (`dart test -p chrome --compiler dart2wasm test/browser/`,
  `browser-test` of `ci`, skipped without Chrome): the adapters of layer 4 in
  Chrome: a page with the widget draws a twk frame and the pixels are read
  back (`getImageData` for Canvas 2D; the WebGL2 renderer through
  `readPixels`, where the machine has WebGL2 and a skip with a reason where
  not), a key event dispatched on the textarea reaches the app's input, a
  composition event, a drag selects, the wheel scrolls back, a resize
  observer resizes. The tests that load xterm.js from jsDelivr stay, for the
  xterm adapter, until it is removed.
- **Golden screens of the widget** (no pixels): the same frames drawn into
  `getImageData` are compared with the renderer-independent cell model, so a
  renderer difference is a failing row and column, not a picture.

## Not decided here

The package's API names list (`doc/internals/api/*.txt`, the `api-names` task)
will change with the widget: the slice that adds the public classes
regenerates it. Images, and the features beyond parity, are in part 2i.
