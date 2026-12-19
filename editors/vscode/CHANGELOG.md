# Changelog

## 0.2.0

- Windows: an app runs, and the `twk` commands work, where the only `dart` on
  the `PATH` is a Flutter install's `dart.bat` (it failed with ENOENT), from a
  path with spaces too. The app's console opens a file in VS Code 1.151 and
  later, whose `bin\code.cmd` is beside the version's own directory.

- The profile `bare` declares nothing it does again: no images and no kitty
  keyboard as well as none of the toggles (`no answers` is it too). The
  profile `everything`, which was the twk terminal with sixel instead of
  kitty images (it declared less than `twk`), is renamed `sixel images`; a
  setting that still says `everything` is read as the default, `twk`.

- A twk terminal whose widget cannot be loaded (no WebAssembly GC, a missing
  file) now ends the run with that error instead of leaving Run or Debug
  "starting" for ever; the trace viewer says so in its page too. A soft
  reset (`CSI ! p`) is kept in the modes a reloaded terminal is told.

- A new icon, twk's mark: a widget layout on a character grid with the
  cursor in amber (`icon.svg` is its source).

- The twk terminal follows all of VS Code's terminal font settings, live:
  `terminal.integrated.lineHeight`, `letterSpacing`, `fontWeight` and
  `fontWeightBold` as well as the family and size. A change gives the app the
  new lines and columns, and the new cell size where it asks. Font ligatures
  (`terminal.integrated.fontLigatures`) are not supported.

- After Developer: Reload Webviews the twk terminal comes back on the screen
  the app was on: the extension keeps the modes the app set (alternate
  screen, mouse, bracketed paste, cursor keys, kitty keyboard flags) and
  tells the new page before the app redraws, so the frame no longer lands on
  the normal screen. The text that was on the screen is still not kept.

- The capability `cellSize: false` now keeps the cell's size from a program
  altogether: `CSI 14 t` and the pixel fields of DEC 2048 are held back with
  `CSI 16 t`, so a probe cannot derive the cell from them.

- **Breaking:** xterm.js is removed. The twk terminal widget is the only
  terminal of the webview: the profile `xterm.js` and the switch `terminal`
  of `twk.terminal.capabilities` are gone from the settings. A setting that
  still says `xterm.js` (or `terminal`) is read as the default, `twk`, with
  no error. A webview that cannot load the widget (no WebAssembly GC, a
  missing file) says so in the panel and in a notification instead of
  falling back. The three npm dependencies (`@xterm/xterm`,
  `@xterm/addon-fit`, `@xterm/addon-image`) and the four xterm.js files of
  the .vsix are gone with it: the extension has no runtime dependency.

- The twk terminal: a right-click menu (copy, paste, select all, find, copy
  screen as golden), a cell inspector and a frame diff overlay; the title and
  directory an app sets (OSC 0, 2, 7) show in the panel title and status bar.
  The tools run from the palette too (`twk: Copy the twk Terminal's Screen as a
  Golden`, `Toggle the Cell Inspector`, `Toggle the Frame Diff`).
- The twk terminal widget, twk's own emulator and renderer compiled to
  WebAssembly, is the terminal of the webview: the profile `twk`, the default
  of `twk.terminal.profile` now (it was `xterm.js`, removed), and the base of every other
  profile (`256 colors`, `16 colors`, `no color`, `no synchronized output`,
  `sixel images`, `bare`, `no answers` are the twk terminal with those changes;
  they were xterm.js with them). `twk.terminal.ambiguousWidth` (1 or 2 cells) is its
  setting for East Asian ambiguous-width characters, and its font is VS Code's
  terminal font (`terminal.integrated.fontFamily`, `fontSize`).
- In the twk terminal a click on a link opens it: a URL in the browser, and a
  `file:line:col` or `package:` path in a workspace folder, as in any terminal. A terminal made for any app (not one run from a project) has no
  working directory, so a relative or `package:` path there is logged, not
  opened. With `editor.accessibilitySupport` set to `on` the twk terminal
  builds the mirror of its rows a screen reader reads (`auto` is not exposed
  to extensions, so it does not turn it on).
- The twk terminal tells an app the theme's kind: DEC mode 2031 reports a
  switch between a dark and a light theme, and `CSI ? 996 n` answers with it.
- The twk terminal draws images: sixel, kitty's graphics protocol and iTerm2's
  inline images (PNG, JPEG, GIF, WebP), placed in cells, scrolling with the
  text and cleared by erasing. The switch `graphics` of
  `twk.terminal.capabilities` gains `kitty`, which the profile `twk` declares;
  Not drawn: kitty's Unicode-placeholder (virtual)
  placements, DEC mode 80, sixel's aspect ratio, kitty's `a=q` queries,
  files and shared memory as image sources, `f=100` with `o=z`.
- Requires VS Code 1.103 or later (was 1.95): the widget needs Chromium 137,
  which Electron 37 of VS Code 1.103 is the first to ship (Chromium 138).
- `twk: Copy the twk Terminal's Screen as a Golden` says the screen was copied
  only where its request reached a webview; with the view closed or not
  loaded it says it was not, and so do the cell inspector's and the frame
  diff's toggles.

## 0.1.0

The first packaged version (a preview, `.vsix` built from this repository).

- A twk terminal of the extension's own for each app run or debugged from
  VS Code, found by the app through `TWK_SHELL`; presets and switches for what
  the terminal can do. It speaks all of kitty's keyboard protocol to an app
  that pushes it (`TerminalOptions.kittyKeyboardFlags`), and declares
  `lineFeed: keepsColumn` in its welcome so cursor movement uses single-byte
  line feeds directly into xterm.js.
- The terminal's colours (background, foreground, cursor, selection, the 16
  ANSI colours) are VS Code's terminal colours and follow a change of the
  colour theme; an app asking for the background (OSC 11) gets the theme's,
  so its light or dark detection is right.
- Selection and clipboard: drag selects (with Shift held while the app takes
  the mouse), Ctrl+Shift+C (Cmd+C on macOS, Ctrl+Insert) copies the
  selection, Ctrl+Shift+V (Cmd+V, Shift+Insert) pastes, bracketed when the app
  asked for it. Ctrl+C and Ctrl+V stay the app's.
- With a twk terminal focused, Ctrl+W, G, N, F, R, T, O and Ctrl+Shift+C reach
  the app and no longer VS Code (Ctrl+W would close the editor and with it the
  app). What VS Code's own terminal leaves to VS Code (Ctrl+P, Ctrl+Shift+P,
  Ctrl+E, Ctrl+K chords, Ctrl+B, Ctrl+J, F1) is still VS Code's here.
- `file:` and stack-frame links open only local files inside workspace
  folders (symbolic links escaping workspace roots, non-`file:` schemes and
  escaping `package:` paths are ignored, comparisons case-insensitive on
  Windows and macOS). Shell addresses read from `.dart_tool/twk/*` or
  `TWK_SHELL` accept only Unix paths or loopback TCP endpoints (`127.0.0.0/8`
  without leading zeros, `::1`), and unauthenticated connections are capped at
  `Wire.maxHello` (4 KiB).
- The status bar shows the active twk terminal (the panel focused, else the
  newest) as `twk 44x7 · twk · overlay`: its size, profile and the
  switches on; a click opens twk: Choose twk Terminal Capabilities (storing
  user settings when no workspace folder is open).
- Run, Debug and F5 on a `"type": "twk"` launch configuration (`--enable-asserts`
  on by default, `--resident` frontend compilation reused across restarts,
  re-using an exited file's panel cleanly, closing panel ends the app before
  closing the socket, SIGTERM/SIGKILL process-group cleanup).
- Hot reload on save and hot restart commands: hot restart runs `main` again in
  a new isolate inside the existing process (`ext.twk.teardown`, preserving
  breakpoints and `Platform.script`), reporting elapsed time (`twk: restarted
  (N ms)`), pausing timers while stopped at breakpoints (`bindingCeiling`
  fallback to process restart on unreloadable changes or timeouts).
- **twk Inspector**, **twk Logs** and **twk Frames**: widget/render tree with
  coupled selection and pick mode, app log panel with clickable stack locations,
  and live frame timing/stats (`ext.twk.flags` `frameEvents`).
- Code lenses Run in twk Terminal and Debug in twk Terminal over the `main` of
  a twk app (`runApp` or `TwkApp` in a file importing twk), not over test
  files (by their place in their package: `test/` under the nearest
  `pubspec.yaml`), off with `twk.codeLens`.
- The sequence log, recording and replay as asciicast, copy of the screen as
  text. The log reads as `twk decode` does (held to one golden with it),
  including resize deltas (`size 34x45 → 93x50`), `full repaint` and post-resize
  ms, SGR-Pixels coordinates (`px`), and `mouse moved`. It can be saved as
  `.cast` (with resize `r` events and notes as markers) or plain text.
- Replay markers: the markers of a recording (`twk record --marker-key`'s,
  this extension's, a hand-edited file's) are drawn on the replay bar's track
  with their labels as a tooltip, and `]` / `[` (or the bar's buttons, or a
  click on one) go to the next and the previous, as `twk play`. twk: Leave a
  Marker in the Recording of the twk Terminal leaves `marker <n>`.
- Replay Input into App: twk: Type a Recording's Keys into the App in the twk
  Terminal types recorded keys into the running app (excluding terminal query
  replies), either at recorded timestamps or step by step.
- Create a Test from a Recording: runs `twk test-from-cast` in the recording's
  project and opens the generated test (even if golden generation warns or
  fails).
- Trace viewer: twk: Open a Driver Trace (`twk.openTrace`; explorer menu, Open
  Trace lens over `driverTest(`, terminal path click) steps through
  `twk_driver` traces with target outlines, widget tree, app log and sequences.
- Golden screens: `.txt` screen files open in twk Screen with Text/Styles
  toggles and side-by-side `.txt.actual` diffing with Accept Actual.
- `.tape` files: syntax highlighting, statement hover, and lenses for Run
  (`twk tape`), Check (`twk tape --check`) and Preview.
- twk: New Project (`twk create`), twk: Install Agent Skill (`twk agents`), and
  twk: Show the Terminal Report (`twk doctor --json` and probe summary).
- Needs twk 0.3.0 or later in the app's project for the Inspector, the log,
  frame events and the debug aids.
