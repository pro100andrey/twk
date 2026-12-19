# Changelog

## Unreleased

**Breaking:** the facade's `setFont` takes one object, `{family, size,
lineHeight, letterSpacing, weight, boldWeight}`, in place of `(family, size)`;
a key left out, or one that is not a usable number, is the default of a
`TerminalFont` (line height 1, letter spacing 0, weights 400 and 700).

**Breaking:** xterm.js is gone. Removed: `XtermLink`, `XtermPort`, `Xterm`,
`XtermOptions`, `XtermTheme`, `FitAddon`, `Unicode11Addon`, `XtermUnicode`
and `runWebApp`'s `options`: `runWebApp` runs on the twk terminal widget
only, with `fontFamily` and `fontSize`. A page loads no xterm.js scripts or
styles, and the browser tests load nothing from jsDelivr.

Added:

- `TwkLink` and `TwkPort`: a `TerminalLink` over the twk terminal widget, for
  `Terminal.overLink` (`TERM_PROGRAM=twk-web`,
  kitty's keyboard protocol and graphics, the mouse reported by the widget).
  `runWebApp` has `fontFamily` and `fontSize`.
- Images in the widget: where the page's `graphics` is not `none`
  (`configure`), the emulator keeps the images (`keepImages`, the cell size
  in pixels the renderer's, kept in step on font changes and resizes) and
  both renderers draw them (WebGL2 quads in kitty's z order around two passes
  of the cells, Canvas 2D `drawImage`), decoded by the browser
  (`createImageBitmap`, `DecompressionStream`) with a texture cache bounded
  by bytes. Only the protocol `graphics` names (`sixel`, `kitty` or `iterm2`) is kept
  and drawn; `TwkTerminalWidget.setImages(ImageProtocol?)` is the switch
  (`showsImages` reads it); a replacement
  renderer after a lost context gets the settings again. Internal: the
  browser image decoders. Not drawn: kitty's virtual placements.
- The terminal widget of the VS Code extension, twk_term's emulator drawn in
  the browser, compiled with dart2wasm (`web/vscode_terminal.dart`; no public
  Dart API yet, `twk_web` depends on `package:twk_term/emulator.dart`). A
  view model (`ScreenView`, `StyleColors`, `Metrics`, `TerminalTheme`) of
  changed rows, viewport, cursor and theme colors.
- `TwkTerminalWidget` with a WebGL2 and a Canvas 2D renderer (glyph atlas,
  instanced draw, cursor, box drawing, DPR and font changes, a write queue,
  the DEC 2026 hold, a blink clock, a fallback where the GL context is
  lost).
- Input: DOM keys to `KeyEvent` (the kitty keyboard flags and the legacy
  keys, held to the golden the extension's `kitty_keyboard.ts` shares), an
  input-method textarea, bracketed paste. `InputController.blur()`; a
  key release of a press the widget did not send (clipboard keys, keys taken
  by an input method) is not sent, and lost keyups and compositions no longer
  drop or swallow releases.
- Selection over cells (drag, word, line, rectangle, Shift over mouse
  reports), mouse reports including pixel mode 1016, the wheel rules, a
  scrollbar overlay, find in the scrollback, a context menu hook
  (`TerminalPointer`).
- OSC 8 and plain-text (URL, `file:line:col`) links with a hover underline and
  click, and a screen-reader DOM mirror.
- The page facade (`TwkTerminalFacade`, create options `columns`, `rows`,
  `copyOnSelect`, `ambiguousWidth` (1 or 2) and `screenReader`): selection,
  find, copy and context-menu members; link clicks passed to the page
  (`openLink`, or `openFile {path, line, column}` for a relative or `package:`
  file); OSC 9 notifications and progress; the theme's color scheme
  (`setColorScheme`, DEC 2031 and `CSI ? 996 n`).
- `ScreenView.keptChanged`: whether the kept images changed, set until a
  renderer takes it (`takeKeptChange()`), so a held or repeated `update`
  does not lose a change and a renderer releases its textures then.
- WebGL2 draws the cursor over the images above the text, as Canvas 2D does
  (it was under them); an image program that does not build is deleted and
  not tried again on every frame.

Changed:

- `runWebApp` runs the app on the twk terminal widget (made in the element,
  fitted to it, focused), a page needs no xterm.js scripts. The mouse is reported to the app from the start, as on any terminal
  of the core.
- The overlay and the scrollbar honour the host's padding, and are placed
  when the widget's layout changes, not twice a frame.
- OSC 104 and RIS return to the widget's theme (`TerminalEmulator.defaultPalette`).
