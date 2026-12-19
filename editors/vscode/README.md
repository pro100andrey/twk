# twk for VS Code

Run and debug [twk](https://github.com/pro100andrey/twk) terminal apps (Dart)
in a terminal of the extension's own, beside the editor.

- **A twk terminal per app.** Run or Debug a Dart file and its app draws in an
  twk terminal of its own, titled by the file; running it again once it
  ended takes the same panel. The app finds it through
  `TWK_SHELL` in its environment, so it needs no tty: the Debug Console stays
  free of its frames and the terminal survives a hot restart.
- **Run, Debug, F5.** Run with `dart run`; Debug through the Dart extension;
  F5 on a `"type": "twk"` launch configuration.
- **Hot reload on save**, and hot restart (Ctrl+Alt+R, Ctrl+Alt+Shift+R): every
  widget is rebuilt with its state kept. Run compiles through a resident
  compiler, so a restart compiles only what changed.
- **What the terminal is**: presets and switches (colors, sixel, iTerm2 and
  kitty images, kitty's keyboard protocol, synchronized output, notifications,
  links, the clipboard), a screen reader, and twk's debug aids.
- **The twk Inspector** in Run and Debug: the widget tree (or the render tree, switched in its title), a twk Node view of
  the selected widget's properties and layout, a pick mode that opens where a
  clicked widget was made, the frame overlay, the repaint rainbow.
- **The app's log** (levels, filter, pause; stack frames open the code), as
  `twk logs` shows it.
- **The sequence log** of what the app and its terminal send each other,
  **recording and replay** as asciicast (the format of `twk record` and
  `twk play`), **create a test** from a recording (`twk test-from-cast`), and
  **copy the screen** as text. **twk: New Project** (`twk create`: template,
  folder, files for coding agents) and **twk: Install Agent Skill** (`twk
  agents`) need twk_dev: the project's own, else `dart pub global activate twk_dev`
  (offered, never run for you).
- **Golden screens**: a file of twk_test's `matchesScreenFile` opened with
  twk: Open Screen File as a twk Screen (or "Open With..." twk Screen) is drawn
  cell by cell in its colors, with Text and Styles toggles. When a test
  failed on it, twk_test leaves the screen it saw beside the file as
  `<file>.actual`; the editor then shows both with the cells that differ marked,
  and **Accept Actual** makes that screen the golden (the file
  `TWK_UPDATE_GOLDENS=1` would write). Add `*.txt.actual` to `.gitignore`.
- **`.tape` files** (`twk tape`, VHS's language): highlighting, a hover on each
  statement from its documentation, and the lenses **Run** (`twk tape`: the
  `.cast` and SVGs it names, with Preview and Play offered after), **Check**
  (`twk tape --check`: the tape as a test; a Wait that timed out, or a tape twk
  cannot read, is an error on its line, taken away by the next edit) and
  **Preview** (the stills of its Screenshots and its SVG Output in a strip; a
  click goes to the statement). The problems are twk tape's own: there is no
  second parser here.
- **The terminal report** (twk: Show the Terminal Report): what an app is told
  by the twk terminal as the settings have it (`TERM`, `COLORTERM`, `NO_COLOR`,
  the switches' variables, what the welcome declares), which of the probe's
  queries are answered, denied or left silent, and what the terminal does
  for notifications, progress, links and the clipboard; and, from `twk doctor
  --json` of the project of the active file, the versions of twk's packages in
  its `pubspec.lock` and whether they agree, the Dart SDK, the files of
  `.dart_tool/twk` (listening or left behind) and the skill for agents. It
  follows a changed setting; Refresh asks `twk doctor` again.

Open a Dart file of a twk app, press Ctrl+Shift+P and type "twk".

## Requirements

- The Dart SDK on the `PATH` (`dart run`).
- The [Dart extension](https://marketplace.visualstudio.com/items?itemName=Dart-Code.dart-code)
  (Dart-Code) for Debug and F5; Run needs only the SDK.
- For the Inspector, the app's log and the debug aids, the app's project uses
  twk 0.3.0 or later (`package:twk`): they ask the running app for its
  service extensions (`ext.twk.*`), `TWK_DEBUG=logs` and `TWK_EDITOR`. A
  project with an older twk still runs, reloads and restarts in the terminal.
  `dart run twk_dev:twk create` makes a project that has all of it.
- VS Code 1.103 or later (Electron 37, Chromium 138): the twk terminal widget
  (the profile `twk`) is WebAssembly compiled by dart2wasm, which needs
  Chromium 137.
- Tried on Linux only; macOS and Windows are written for and not run.

## The twk terminal's tools

In a terminal of the profile `twk`, a right click shows a menu: Copy, Paste,
Select All, Find (a find bar over the scrollback and the screen, with match
case, whole word and regular expression), **Copy Screen as Golden** (the
screen as a twk_test screen file, text, styles and cursor, ready for
`matchesScreenFile`), and two switches that draw over the cells: **Cell
Inspector** (a tip with the code points, width, colours, attributes and link
of the cell under the pointer; the pick mode shows it for the picked cell
too) and **Frame Diff** (the cells each frame changed are outlined for a
moment). The same three are commands of the palette for the active twk
terminal of an app: `twk: Copy the twk Terminal's Screen as a Golden`, `twk: Toggle the Cell Inspector` and `twk: Toggle
the Frame Diff`. The title an app sets (OSC 0 and 2) is in the
panel's title and the directory it tells (OSC 7) in the status bar item's
tooltip.

## Settings

`twk.terminal.profile` and `twk.terminal.capabilities` (what the terminal is:
the profile `twk` by default, the twk terminal widget, twk's own emulator;
a value no longer offered, the former `xterm.js`, is read as `twk`; applied to the
terminals opened from then on), `twk.terminal.ambiguousWidth`
(1 or 2 cells for an East Asian ambiguous-width character),
`twk.terminal.screenReader`, `twk.terminal.debugAids`, `twk.terminal.columns`
and `twk.terminal.lines` (a fixed size), `twk.codeLens` (the lenses over a twk app's `main`), `twk.command` (what `twk` is, for the tapes and the terminal report: `dart run twk_dev:twk` in the project, or `["twk"]` when activated globally), and `twk.hotReloadOnSave`. Keep the
Dart extension's `dart.hotReloadOnSave` at `never`, or both reload.

## From source

This is a preview. To run it from the repository, or to build the `.vsix`:

```sh
cd editors/vscode
npm install
npm run compile
npm run build:terminal # the twk terminal widget (dart2wasm, needs the Dart SDK) into out/media/terminal/
code --extensionDevelopmentPath=$PWD path/to/your/twk/project

npm run package        # twk-vscode-<version>.vsix (run build:terminal first)
code --install-extension twk-vscode-*.vsix
```

The release build is an xtask at the repository's root:
`dart run tool/xtask.dart vscode-release` builds and checks the `.vsix` and
writes it to `build/vscode/twk-vscode-<version>.vsix`, with its size and
SHA-256. It refuses while `CHANGELOG.md`'s first section is not
`package.json`'s version (an `## Unreleased` left open) or while git has
uncommitted changes under `editors/vscode` or `packages/`. Nothing is
published: the `.vsix` is uploaded to the Marketplace and Open VSX by hand.

[DESIGN.md](https://github.com/pro100andrey/twk/blob/main/editors/vscode/DESIGN.md)
says how it works, how it was tested and what is not done yet.
