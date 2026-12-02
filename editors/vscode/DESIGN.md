# A VS Code extension for twk

The extension is in `editors/vscode`: a terminal of its own for each twk
app you run or debug from VS Code, with switches for what that terminal
can do, hot reload and restart, a widget inspector, a log of the
sequences between the app and its terminal, recording and replay. The
first part says what it does and how to use it; the parts after it are
how debugging a twk app was measured, how the extension is built, its
architecture and its tests. Everything below was run on this machine
(Linux, VS Code 1.143.1, Dart 3.13.7, node 26.12, npm 12.2), unless it
says it was not.

## 0. What it does, and how to use it

### What it is

- **A twk terminal per app.** Each Run and each Debug opens a panel
  beside the editor with an xterm.js terminal of the extension's own,
  titled by the file (`counter.dart · twk 80x24 · xterm.js`); a Run or a
  Debug of a file whose last panel is free (its app ended, no run or
  session of the extension's on it or on its way) takes that panel again,
  shown, with what the app before left on it (`HotApps.terminalFor`), and
  a new one opens only while the old one is busy. The app
  finds it by `TWK_SHELL` in its environment (twk's socket terminal, the
  `twk shell` protocol), so it needs no tty: the Debug Console stays free
  of its frames, the terminal survives a hot restart, and a killed app's
  terminal is put back. Closing the panel ends its app, and then stops
  serving it (`TwkTerminal.endsWith`): the run stopped (SIGTERM) or the
  debug session ended, for at most 5 s, while the app still has the
  terminal, so that it puts it back and ends as on SIGTERM. The shell
  stopped first, twk throws `TerminalException` (the connection lost),
  where Dart-Code stops on it as an uncaught exception.
- **Run, Debug, F5.** Run with `dart run` and the VM service; Debug
  through Dart-Code (its debug adapter, breakpoints and all) with the app
  on the twk terminal; F5 on a `"type": "twk"` launch configuration.
- **Hot reload and hot restart**: on save (`twk.hotReloadOnSave`, on by
  default), Ctrl+Alt+R and Ctrl+Alt+Shift+R. A reload rebuilds every
  widget with its state kept (`ext.twk.reassemble`), which Dart-Code's own
  reload does not; a compile error is shown and the app runs on.
- **What the terminal is**: a preset (`xterm.js`, `everything`,
  `256 colors`, `16 colors`, `no color`, `no synchronized output`, `bare`,
  `no answers`) and each switch of it (colors, sixel or iTerm2 images,
  the probe's answers, synchronized output, kitty's keyboard protocol, the
  cell size, notifications, progress, pointer shapes, REP, links, the
  clipboard), for the apps that connect next; the screen reader and twk's
  debug aids switched on in them.
- **The twk Inspector** (Run and Debug): the widget tree (or the render
  tree, switched in its title), followed as the app changes; the pick mode, as Flutter's Select Widget Mode: while its
  button is pressed, each click on the terminal picks the widget under it
  and opens where it was made; where a widget was made, from the tree;
  the frame overlay, the repaint rainbow, the relayout highlight.
- **The frames panel** (twk, beside Terminal and Problems in the editor's
  panel; twk: Show the Frames Panel): the last frames the app drew as bars,
  their time or their bytes (the switch), the tallest the panel's height and
  the slowest marked, with the count, the median and the slowest; a click on
  a bar shows that frame in the terminal's sequence log (opened if it is
  closed).
- **The app's log** (the debug aid `logs`): the records the app serves
  (`LogSink.serve()`, what `twk logs` tails in another terminal), in a
  panel of the editor: time, level in its colour, message, error, and by
  a click the stack, whose frames of code on the disk open in the editor;
  the levels to show, a word to filter by, which app, pause, clear.
- **The sequence log**: what the app wrote, decoded (each CSI, OSC, DCS,
  APC named, text runs, a synchronized update one frame), and what the
  terminal sent (keys, the mouse, the answers to the app's queries),
  filtered, paused, from the terminal's start.
- **Record and replay**: a session recorded as asciicast v2, the format
  of `twk record`, `twk play` and `twk tape`, its frames twk_test's
  `screenFrames`, and a recording (any of theirs too) played back in a
  terminal of its own, paused, a frame on or back.
- **Copy the screen** as text.
- **Golden screens**: the files of twk_test's `matchesScreenFile` in a
  custom editor, the golden and the `<file>.actual` a failed test leaves
  beside it (part 2g).

### Installing it

Packaged, not published: `npm run package` in `editors/vscode` writes
`twk-vscode-<version>.vsix` (vsce; the xtask task `vscode-package` builds it
in the gate's copy and holds its file list), which VS Code installs with
`code --install-extension`. It holds the compiled `out/` (no sources, tests
or maps), the Marketplace page (README, CHANGELOG, LICENSE, icon) and of
`node_modules` three files of xterm.js and its two addons, which the webview
loads. No bundler: the extension host's code has no runtime dependency, so
`tsc`'s `out/` is already self-contained, and the same files are what the
tests and `--extensionDevelopmentPath` run.

What a user outside this repository gets: the commands, the terminal with
its switches, Run, Debug, F5, reload and restart, the sequence log,
recording and replay work with any project that runs under `dart run` (the
app finds the terminal by `TWK_SHELL`, which twk_core reads, in 0.2.0 too). The Inspector, the app's log and the debug aids need what the app's
twk serves: the service extensions `ext.twk.tree`, `properties`, `layout`,
`select`, `highlight`, `flags`, `reassemble`, `log` (twk's binding), the
`logs` debug aid (`TwkApp.serveLogs`) and `TWK_EDITOR`; all of them are in
the published twk 0.3.0 (checked against the `twk_core-v0.3.0` tag), so a
project on pub.dev's twk >= 0.3.0 gets everything, and the extension needs
no checkout of this repository. An older twk lacks some of them and those
parts find nothing to ask. From the repository:

```sh
cd editors/vscode
npm install
npm run compile
code --extensionDevelopmentPath=$PWD path/to/your/twk/project
```

With Dart-Code installed for Debug and F5 (Run needs only the Dart SDK).
`--user-data-dir` and `--extensions-dir` give it a profile of its own.
After a change to the extension, `npm run compile`, then **Developer:
Reload Window** in the window that runs it (the apps it runs end with
it).

**Publishing** is the person's, with their accounts and tokens; nothing in
the repository does it. The `.vsix` is what both take: the Marketplace
(`npx vsce publish`, a publisher created at marketplace.visualstudio.com
and a personal access token with the Marketplace "Manage" scope; the
`publisher` in `package.json` is `twk` and must be that publisher's id) and
Open VSX (`npx ovsx publish twk-vscode-<version>.vsix -p <token>`, a
namespace `twk` created with `npx ovsx create-namespace twk`). The version
in `package.json` and the top of `CHANGELOG.md` move together; `preview` is
set in `package.json`, drop it when the extension is no preview.

### Using it

Open a Dart file of a twk app and run a command (Ctrl+Shift+P, "twk"):

| command | what it does |
|---|---|
| twk: Run Dart File in twk Terminal | `dart run` it in a new twk terminal, with hot reload |
| twk: Debug Dart File in twk Terminal | debug it with Dart-Code, the app on a new twk terminal |
| F5 on `{"type": "twk", "request": "launch", "program": "${file}"}` | the same, from `launch.json` (the snippet "twk: Debug in a twk Terminal") |
| twk: Hot Reload (Ctrl+Alt+R), twk: Hot Restart (Ctrl+Alt+Shift+R) | the apps the extension runs or debugs |
| twk: Open twk Terminal for Any App | a terminal that shows the `TWK_SHELL=...` an app started anywhere takes it with |
| twk: Choose twk Terminal Capabilities | a preset, or each switch; the next app gets them (a hot restart is offered) |
| twk: Choose twk Terminal Switches | the screen reader and the debug aids, for the next app |
| twk: Show the Log of the twk Apps (Levels, Filter, Pause; the Debug Aid logs) | the panel of the apps' logs (below) |
| twk: Show the Sequence Log of the twk Terminal | the log of the terminal (title bar button) |
| twk: Save the Sequence Log of the twk Terminal to a File | the log saved for a bug report: text rows, or a `.cast` (below, "The sequence log"); also the log panel's **Save…** button |
| twk: Record the twk Terminal as asciicast (Start or Stop) | record the terminal to a `.cast` file; again to stop (title bar button) |
| twk: Stop Recording the twk Terminals | stop every recording (also a click on `REC` in the status bar) |
| twk: Play a Recording (asciicast) in a twk Terminal | play a `.cast` back (also the explorer's menu on a `.cast` file) |
| twk: Leave a Marker in the Recording of the twk Terminal | while recording, an `m` event `marker <n>` at this time, a place for the replay's `]` and `[` to go to |
| twk: Type a Recording's Keys into the App in the twk Terminal | the recording's keys (its answers left out) typed into the app of the active twk terminal, at their times or a step each time the status bar item is clicked (also the explorer's menu on a `.cast` file, the replay bar's Keys button) |
| twk: New Project (twk create) | three picks (the template with its description, the folder, the files for coding agents) and `twk create <dir> --template ... --agents ...` with flags, never its prompts; offers to open the project |
| twk: Install Agent Skill (twk agents) | `twk agents` in the active file's project (else the workspace's): what it wrote, removed and left (a file the person changed) is shown, the whole in the output |
| twk: Copy the twk Terminal's Screen as Text | the screen on the clipboard (title bar button) |
| twk: Show twk Output | the extension's log: the app's own output, reloads, errors |
| twk: Show the Terminal Report (what the twk terminal tells and answers an app, and twk doctor's project part) | the panel of the report (below, "The terminal report") |
| twk: Pick Widgets in the twk Terminal (the twk Inspector's $(inspect) button) | the pick mode on: each click on the app's terminal picks the widget under it, opens where it was made; the button pressed (filled) until twk: Stop Picking Widgets, or Escape in the terminal |

The status bar shows the active twk terminal as `twk 44x7 · xterm.js · overlay`
(its size, profile and switches on); a click opens twk: Choose twk Terminal
Capabilities.

"The twk terminal" of a command is the active one: the panel focused, or
else the newest open (a replay among them, but recording takes an app's
terminal only). The three title bar buttons are on each twk terminal's
panel. The settings are under `twk.` (`twk.terminal.profile`,
`twk.terminal.capabilities`, `twk.terminal.screenReader`,
`twk.terminal.debugAids`, `twk.terminal.columns` and `lines` for a fixed
size, `twk.hotReloadOnSave`); keep Dart-Code's `dart.hotReloadOnSave` at
`never`, or both reload.

**The app's log.** Switch the debug aid `logs` on (twk: Choose twk
Terminal Switches) and the next app the extension runs or debugs serves
its log (`TWK_DEBUG=logs`, `LogSink.serve`, which writes the socket's
address and token to the project's `.dart_tool/twk/logs`). The extension
connects to it as `twk logs` does, once the app's VM service is up, and
follows the terminal's apps one after another (a hot restart, a new
run in the same terminal) until the terminal is closed. A project is followed
once: the `logs` file names the latest app's address only, so two terminals
of one project share one followed app (named for the first), shown once,
which ends with the last of them. twk: Show the Log
of the twk Apps opens one panel beside the editor for all the apps
followed. A row: the time (`09:05:07.042`), the level (debug, info,
warning, error: coloured), the app (when it is not the only one), the
message and `: error`; a click opens its stack, and a frame that names a
file (`file:` or `package:`, the latter by the project's
`package_config.json`, looked for up the directories for a workspace's)
opens that line in the editor. Notes (`connected to the log of the app`,
`the app ended`, `the terminal of the app was closed`) are rows too. The
bar: the levels to show, which app, a word (the message, the error or
the stack), Pause (what comes meanwhile is held and counted, shown on
Resume), Clear (the extension's rows too). The extension keeps the last
5000 rows of all the apps, so a panel opened later shows them; a line
that is no record of this version is a row of its own at the level info,
as `twk logs` prints the line itself. Not done: an app started by a
shell (not the extension's) is not followed, as the `logs` file is of the
project and one app at a time; the aid is read when the app starts, so
switching it on later takes a hot restart.

**Opening code from the app.** The app's console (Ctrl+G c) opens a
frame of a stack with twk's `editorCommand`, which reads `TWK_EDITOR`. The
apps the extension runs or debugs get `TWK_EDITOR` set to VS Code's own
command line (`"<bin>/code" -r -g {file}:{line}:{column}`, found from
`vscode.env.appRoot` by platform: `<install>/bin/code` on Linux and
`<install>\bin\code.cmd` on Windows, two directories above the
`resources/app` that appRoot is, `<appRoot>/bin/code` on macOS; plain `code`
for the `PATH` where the file is not there; `src/core/editor.ts`), unless the launch's `env` or the extension's environment already names one.
It is the environment of the app's process, not a message of the shell's
wire: the terminal does not name a command for the app to run
(`Terminal.settingNames` leaves `TWK_EDITOR` out on purpose), so the wire and
its golden are unchanged. An app started anywhere else (the "any app"
terminal) sets its own `TWK_EDITOR`. Also, an OSC 8 `file:` link of the app
(no host or `localhost`, `#L12` or `#L12C3` for the place) in a folder of the
workspace opens at its line when clicked; one outside the folders, on
another host, or of any other scheme than http, https and mailto stays
refused. Not run in a real VS Code: the `bin/code` started from the
extension host (`npm test` would need an app that opens a frame, and the
CLI's window).

**The sequence log.** A panel beside the terminal, a row each: the time
(seconds since the terminal opened), the direction (`→` what the app
wrote, `←` what the terminal sent, `·` a note: an app connected or went
away, a resize from the size before, `size 34x45 → 93x50`, the extension's
own lines), the name and the bytes (ESC as
`ESC`, controls as `^M`). Names are those of the sequences
(`CUP cursor to row 3, column 5`, `SGR bold, fg green`, `DECSET 1049
alternate screen, cursor saved`, `OSC 11 query: the background color`,
`DCS sixel image (…)`) and of what the terminal sent (`key Ctrl+Up`,
`key Escape (kitty)`, `mouse left press at column 10, row 5`
(`at x 709, y 319 px` while the app has SGR-Pixels, mode 1016, on),
`DECRPM answer: mode 2026 synchronized output set`, `DA1 answer: 1;2`).
What a synchronized update (DEC mode 2026) holds is one row, `frame 12:
5 CUP, 4 text, 3 SGR…, 2 ms`, a click opening it to its sequences; one
that erases the whole screen (`ED 2`) says `full repaint`, and the first
after a resize how long after it it began (`frame 83: full repaint 1 ms
after resize to 93x50, 102 text, …`); an app
that writes a small change outside one (twk writes one cell as it is)
shows its sequences as rows. The bar: what to show (what the app wrote,
what the terminal sent, the notes, the text runs), a word to look for in
the names and bytes, Pause (what comes meanwhile is held and counted,
shown on Resume), Clear. The log holds what came since the terminal
opened, even before the log was (its probe and modes; the last 4 MB of
bytes, decoded when it is opened, the last 20000 entries, a frame's
first 2000), one log per terminal, a replay's too.

**Saving the log** (the bar's **Save…**, or twk: Save the Sequence Log): asks
for a file and writes it by its extension. Any name but `.cast` gets the
rows as text, laid out as `twk decode` prints them (`    0.012  out CUP
cursor to row 3, column 5   ESC [3;5H`, a frame's own rows indented below
it), only those the bar's filter shows now (directions, text runs, the word;
a frame with the rows that match the word, all of them when its own row does).
A `.cast` gets the bytes with their times as asciicast v2, `core/cast.ts`'s
`CastWriter`, which `twk decode`, `twk play` and the replay here read: what the
app wrote as `o` events, what the terminal sent as `i` events, each resize as
an `r` event, and each note (an app came or went, the extension's own lines) as
an `m` event, which `twk decode` prints as `marker ...` and a player can go to.
The header has the terminal's size before the first resize the log kept (the
size now where it kept none), its name, the log's beginning as the timestamp, `TERM`
and `idle_time_limit` 2; the times are the log's real ones (not cut: a player
applies the limit). The direction toggles of the bar apply to the bytes too
(no `o` events when the app's rows are off, and so on); the word and the text
runs do not, as a byte stream cut by what a decoder named in it would break its
sequences. Both hold what the log holds: Clear forgets the bytes behind it too,
and the last 4 MB of bytes and 20000 entries are all there is. The command
takes the file as its argument and `{ format: 'text' | 'cast', filter }` as the
second (a test passes them in place of the dialog); without a filter it uses
the one the log's webview last told (`shown`), the whole log before it did.
Code: `core/seqlog_save.ts` (`logText`, `logCast`), `LogPanel.text` and `.cast`.

**Recording.** twk: Record asks where (`counter.cast` in the workspace
folder by default) and records from then on: what was written to the
terminal (`o`), what it sent (`i`: the keys, and the answers to the app's
queries, which `twk play` leaves out), and its sizes (`r`), every pause
longer than 2 s cut to it (`idle_time_limit` 2, `twk record`'s default),
with a header of the terminal's size, the time, its title and its
`TERM`. The title says `● recording` and the status bar `REC`; the same
command, the status bar or closing the terminal stops it. Begun while an
app runs, the recording begins on the screen the terminal is on (the
alternate one) and the app the extension runs or debugs is asked to paint
all of itself (`ext.twk.reassemble`), so its first frame is a whole
screen; an app on the "any app" terminal is not the extension's to ask,
so start that recording before the app. The file is what twk_dev reads:
`twk play counter.cast` plays it in a terminal, and
twk_test's `screenFrames` over its `Cast.writes` makes a test of it.

**Replay.** twk: Play a Recording opens a terminal of its own at the
recording's size (`counter.cast · twk replay 80x24`) and plays what was
written, each pause cut to the recording's idle limit; what the
recording typed is not replayed in it, and what the replay's terminal answers
goes nowhere (to type the keys into a live app, see "Replay input into an app"
below). Its bar, under the terminal: from the start (Home or `r`),
a frame back (Left or `,`), play or pause (Space), a frame on (Right or
`.`), Test and Keys (below), and where it is (`frame 3/42 · 1.25 s / 5.20 s`). A frame is what
`screenFrames` takes for one: an output event that leaves no synchronized
update open. A frame back starts the terminal again (RIS) and writes the
frames before it at once. Played to its end, Play starts it again.

**Replay input into an app.** twk: Type a Recording's Keys into the App in
the twk Terminal (the palette, a `.cast` file's menu in the explorer, or the
**Keys** button of a replay's bar) types the keys of a recording into the app
running in the active twk terminal (an error says so where no app is
connected), to reproduce what the recording shows: bring the app to the state
the recording began in, then replay. Asked, it offers **At their recorded
times** (the first keys as long after the start as the recording had them after
its first output, each next as long after the keys before, the pauses already
cut to the idle limit) or **Step by step** (nothing is typed until the status
bar item `$(keyboard) counter.cast 0/12` is clicked, or twk: Type the Next
Keys of the Recording is run; its tooltip shows the keys to come). The item
of a timed replay stops it when clicked (twk: Stop Typing a Recording's Keys).
One replay at a time: starting another ends the one before. It ends after the
last keys, when stopped, when its terminal is closed, and (timed) when the app
has gone away, saying why in the status bar. Keys of the person typed meanwhile
are not held back: they reach the app between the recorded ones.

What is typed is the recording's `i` events with the terminal's answers to the
app's queries (device attributes, mode reports, colours, the cursor position,
the kitty flags...) taken out: an event holds both and nothing in it tells
them apart, so they are told by their shape, as `twk record --replay` does
(`core/replay_input.ts`; the rule is in `packages/twk_dev/doc/record-play.md`,
and the unit test holds the same cases as twk_dev's `replay_test.dart`). The
cutting of the bytes into sequences is the sequence log's `SequenceReader`
(`core/sequences.ts`), not a third reader. `CSI row ; column R` is an answer
only once the app's output had a `CSI 6 n` and none was answered since (else
it is the modified F3), a paste is keys whatever it holds, a sequence cut
between two events is put together and typed at the time it ends, and what
still waits at the end (an Alt+`]`) is keys. The terminal in front of the app
answers its queries itself, as it did when recording. Not done: the
`--replay-speed=asap` of twk_dev (keys when the app has been quiet); a
recording's resizes (`r`) are not replayed, the terminal keeps its size; a
replay's own terminal takes no keys (any twk terminal with an app connected
does, one started by a run or by "any app").

**Selection, copy and paste.** xterm.js selects with a drag when the app
does not take the mouse, and with Shift held when it does (Option on macOS
only where `macOptionClickForcesSelection`, which is not set). Nothing copies
by itself. The webview's key handler (`webview/clipboard_keys.ts`, before the
kitty encodings) takes Ctrl+Shift+C or Ctrl+Insert (Cmd+C on macOS) as copy (told by the key's
place, `KeyC`, so a Russian layout copies too):
the selection goes to the extension as the `clipboard` request and onto VS
Code's clipboard (`Desktop.writeClipboard`); nothing is sent when nothing is
selected. Ctrl+Shift+V or Shift+Insert (Cmd+V) is paste: the webview sends
`paste`, the extension reads VS Code's clipboard (`Desktop.readClipboard`) and
answers `paste` with the text, which `Terminal.paste` of xterm.js types: lines
ended by CR, between `ESC [ 200 ~` and `ESC [ 201 ~` where the app set mode
2004; `ESC [ 200 ~` and `ESC [ 201 ~` in the clipboard's text are removed
(`withoutPasteMarkers`), or an end marker in it would hand the rest to the app
as keys; a clipboard that can not be read is logged and noted. The page's own clipboard (`navigator.clipboard`, the browser's paste
event) is not used: it needs a permission and a focus the iframe may lack, and
the browser's paste is stopped (`preventDefault`) so a text is not pasted
twice. Ctrl+C and Ctrl+V are the app's (^C, ^V), as in terminals; a
selection is not copied by Ctrl+C. Not run: the keys themselves (the test
sends the messages the page would), a drag.

**Keys VS Code would take.** A key typed in a webview reaches xterm.js, which
sends it to the app, and is also handed to the workbench, which runs its
command (Ctrl+P: quick open over the terminal; Ctrl+W: the editor closed, and
with it the app). The extension cannot stop the page's key from going on, but
it can put a binding of its own over VS Code's: `package.json` binds
Ctrl+W, G, N, F, R, T, O and Ctrl+Shift+C to `twk.keyToApp` (declared, hidden
from the palette), a command that does nothing, `when`
`activeWebviewPanelId == 'twk.terminal'` (an extension's binding beats a
default one for the same key); a user's own `keybindings.json` still wins.
These are the keys VS Code's own integrated terminal sends to the shell (its
`terminal.integrated.commandsToSkipShell` does not list their commands) and a
terminal app needs. The keys it keeps for VS Code there are kept here:
Ctrl+P and Ctrl+E (quick open), Ctrl+Shift+P and F1 (the palette), Ctrl+K
(the chords), Ctrl+B and Ctrl+J (sidebar, panel): taking those is a choice for
the person (a `-workbench.action.quickOpen`-style rule in `keybindings.json`,
or a binding of `twk.keyToApp` to the key with that `when`). On macOS these
Ctrl keys are not VS Code's (it uses Cmd), so there is no `mac` entry. Which
keys can not be had: those of the window's menu, which Electron takes before
any page (Ctrl+Q on Linux, Alt+F4, Ctrl+Shift+W, Ctrl+Shift+N, F11,
Ctrl+Shift+I), the OS's, and Ctrl+Tab and Ctrl+PageUp/Down. Not run in VS
Code: that a key reaches the app and not the command, which only a keyboard
shows; the test holds the bindings and the command.

**Copy the screen**: the rows the terminal shows now, without the blanks
that end them or the blank rows at the bottom, as plain text (no colors).

### New Project and Install Agent Skill

`app/create.ts` runs `twk create` and `twk agents` through `runTwk` and
`twk.command`, as every twk command here; `vscode/create.ts` is the picks and
messages. They decide nothing: the templates and their descriptions are what
`twk create --list` prints, the files for agents are `--agents` values the CLI
validates, the folder is refused by the CLI when it is not empty (the editor
asks for a subfolder name when the picked one is not), and what `twk agents`
did is its own text.

How twk_dev is run, where the workspace has none: `dart run twk_dev:twk` (the
default of `twk.command`) needs a `pubspec.yaml` in the working directory that
depends on twk_dev (it says "Could not find package `twk_dev`" or "Found no
`pubspec.yaml`" otherwise). A new project is made where there is none, so, when
`twk.command` is that default and the folder's own files say it has no twk_dev
(`core/twk_dev.ts`: no `pubspec.yaml` above it, or neither its
`.dart_tool/package_config.json`, nor the workspace's, holds twk_dev nor its
`pubspec.yaml` names it), the command runs as
`dart pub global run twk_dev:twk` (twk_dev activated on the machine) without
a failing run first; dart's English words are read only as a last hint, for a
folder whose files said nothing. The folder's name must be a package name as
`twk create` derives and refuses it (lower case, other characters as `_`; a
letter first; no reserved word, no package the app depends on), which the
input box says before the third pick. Where
that is not there either ("No active package twk_dev") the editor says so and
offers **Activate twk_dev**, which opens a terminal with
`dart pub global activate twk_dev` typed and not run: installing a package on the
person's machine is theirs to confirm with Enter. The extension never installs
anything, and never changes `twk.command` itself; a person who set it keeps what
they set (no fallback then, only the message). Checked: `dart run twk_dev:twk`
in a folder without a pubspec, and in one without twk_dev, fail with those words.

### Not done

Publishing (below); macOS and Windows (written for,
not run: TCP on the loopback interface on Windows); a person's use beyond
the tests (keys VS Code takes before the webview: Ctrl+P, Ctrl+Shift+P
while the panel is focused); kitty's graphics protocol (not in the image
addon for xterm.js 6.0), ambiguous width 2 and bidi (part 3); the render
tree in the inspector; a recording's markers (`m`) shown as places to go
to (they are read, and played over); keys of the window's own menu
(below); the keys and the drag of the selection, and the paste, in a real
person's hands (the tests drive what the page sends, not its keys).

### `.tape` files

The language `tape` (`.tape`; `syntaxes/tape.tmLanguage.json`,
`language-configuration.json`, `#` the comment) with, over it:

- hovers: the statement's documentation (`core/tape.ts`, the text of
  `packages/twk_dev/doc/tape.md`; a `Set` tells its setting);
- the lenses Run, Check and Preview over the first statement
  (`vscode/tape.ts`), commands `twk.tape.run`, `twk.tape.check`,
  `twk.tape.preview`;
- `app/tape.ts`'s `Tapes` runs `<twk.command> tape [--check] <file>`
  (default `dart run twk_dev:twk`) in the tape's project (the nearest
  `pubspec.yaml`: the tape's paths are the current directory's), everything it
  writes to the `twk` output, and reads the report with
  `core/tape.ts`'s `parseCheck`: stdout's `<tape>:<line>: ok|FAIL <statement>`
  and summary, the rest being stderr (`twk tape: <tape>:<line>: <message>` for
  a tape that is wrong, `<tape>:<line>: Wait timed out ...` and the screen for
  a failed check). The file is saved first, as what runs is the file. Both
  this and the doctor start `twk` through `app/twk_command.ts`'s `runTwk`:
  the process is a group of its own (`group`: a process group on POSIX,
  `taskkill /T` on Windows), as `dart run` starts the VM as a child, and a
  deadline (the doctor's 60 s) or a Cancel (the notification's, for Run and
  Check) ends the group by SIGTERM, SIGKILL after 3 s. Once the leader has exited,
`runTwk` polls the group (`AppProcess.groupAlive`: `kill(-pid, 0)`, every 50 ms);
the moment it is empty the SIGKILL is dropped (an emptied group's id can be a
new group's within the grace), and when the grace is over the group is
SIGKILLed only if the last poll found it alive. The residual window, between
that poll and the kill, is documented, not closed: it needs a group to empty
and its id to be taken within one poll interval. On Windows nothing is
signalled after the leader's exit (taskkill takes the pid alone, which may be
someone else's), decided in one place, `core/process.ts`; and a failed group
signal is not turned into a signal to the leader alone. A comment is told as
  twk tape tells it (`commentStart`, a `#` or a quote only at the start of a
  word);
- diagnostics: a failed statement and the line stderr names, an error on that
  line, from `twk tape` and from no parser of this extension. They come only
  of a Run or a Check, as twk tape has no mode that only reads a tape (it
  would run its program), and an edit of the file takes them away, as they
  describe the text before it (a run that ends after an edit sets none: the
  version of the text is compared); an error with no line puts its message on
  line 1 of a run that failed;
- Preview (`core/tape_preview.ts`): a webview with the stills of the
  Screenshots, in the tape's order, then the SVG Outputs (the animated end), each
  figure going to the line of its statement; a file not written yet says to Run.
  It shows what Run wrote, and runs nothing itself. Its images are read from the
  tape's project only (`localResourceRoots`).

A tape's own tests are core's (`test/unit/core/tape.test.ts`: the statements,
the report, the grammar's patterns compiled and tried) and app's (`Tapes`
over a fake and over a real process); the language registered, the lenses, the
diagnostics on a broken tape and the Check's result are in the real VS Code
suite.

### The terminal report

`twk.showTerminalReport` opens one panel (`vscode/report.ts`): the terminal's
part and the project's.

- The terminal's part, `core/report.ts`'s `terminalReportOf`, is computed from
  the functions an app is taken with (`environmentOf`, `switchEnvironment`,
  `declarationOf`, `answersOf`), so it cannot say otherwise than the terminal
  does; a unit test holds each preset's rows to `answersOf`. A row of the probe's
  queries is `answered` (by xterm.js itself or by the extension), `not
  recognised` (a DECRQM mode denied) or `no answer`. It reads the settings
  at each render, and the panel renders again when a `twk.terminal.*` setting
  changes.
- The project's part is `twk doctor --json -C <project>` (`app/report.ts`'s
  `Doctor`), run as the tape commands are, in the project of the active file
  (else the first folder with a `pubspec.yaml`), with `twk.command` as
  what `twk` is (a second setting would only repeat it); one ask at a time:
  a new one ends the one running, and only the latest answer is shown. Exit 1 (the versions
  disagree) is a report; output that is no report, a command that cannot
  start and one that outlasts 60 s are `failed` in the page, with why.
  `core/report.ts`'s `parseDoctor` checks each field and reads past a line
  `dart run` wrote before the object. The doctor's own `terminal` section (the
  probe of a tty) is null under a pipe and not used: this terminal is the
  extension's, so the first part says it.
- Refresh asks again; a setting's change does not (the project did not change).
- The real VS Code suite opens the report from a file of `twk_dev`, and changes
  the profile to see the panel follow.

## 1. Debugging a twk app

Dart-Code runs the SDK's own debug adapter, `dart debug_adapter`
(`src/extension/providers/debug_adapter_descriptor_factory.ts` in
Dart-Code). A Dart CLI launch takes `"console"`: `debugConsole` (the
default), `terminal` or `externalTerminal` (Dart-Code's `package.json`, its
`dart` debugger's launch attributes, 3.146.0-dev on master; the setting
`dart.cliConsole` is the same for every launch). Attach takes
`vmServiceUri` or `vmServiceInfoFile`.

What the adapter does with it is in `dds`'s
`lib/src/dap/adapters/dart_cli_adapter.dart` (5.4.0): for `terminal` it
asks the editor to run (`runInTerminal`, kind `integrated`)

    dart --no-serve-devtools --enable-vm-service=0 -DSILENT_VM_SERVICE=true \
      --write-service-info=<file> --pause_isolates_on_exit \
      --pause_isolates_on_start --timeline_streams=... run <program>

and connects to the VM service the file names; for `debugConsole` it runs
that itself, with stdin, stdout and stderr pipes.

The three ways were run with `editors/vscode/tool/dap_check.py`, a DAP
client that does what VS Code does (initialize with
`supportsRunInTerminalRequest`, launch or attach, breakpoints, continue,
terminate) and serves `runInTerminal` with a pseudo-terminal of its own,
as VS Code's integrated terminal does. The app was
`packages/twk/example/counter.dart`, a breakpoint on `setState` in the Up
key's closure (line 25, column 19: a line breakpoint there stops in every
`build`, the map of key bindings being built there).

**A. `"console": "terminal"`: the app owns VS Code's integrated
terminal.** Works.

- The breakpoint is hit when Up is pressed (top frame
  `_CounterState.build.<anonymous closure>`, from `_KeyBindingsState._take`).
- While paused the tty stays raw (ICANON, ECHO and ISIG off), on the
  alternate screen, nothing written: the screen is frozen as it was.
- Keys typed while paused wait in the tty: Ctrl+C typed then is a key (ISIG
  is off) and quit the app as soon as it was continued (exit 0, tty back in
  cooked mode, alternate screen left).
- The stop button (DAP `terminate`) sends SIGTERM: twk restores the
  terminal (exit 143, cooked, alternate screen left).
- Not run: a SIGKILL, or a hot restart, in this mode; nothing would put
  the tty back then, as nothing but the app knows its modes.

**B. `"console": "debugConsole"` and a twk terminal elsewhere.** Works,
and is the one to build on. The app has no tty, so `Terminal.open` takes
the terminal of the `twk shell` that `TWK_SHELL` in its environment
names, or else the one serving the project
(`openOwnOrShell` in `packages/twk_core/lib/src/terminal/terminal.dart`,
the address file `.dart_tool/twk/shell`, `socket.dart`). The shell is
`twk shell` in any terminal, or the extension's terminal (below), which
speaks the same protocol and is found by `TWK_SHELL` only.

- Run with the extension's shell over a headless xterm.js
  (`tool/headless_shell.cjs`) and `dap_check.py console`: the breakpoint
  is hit on Up from the shell, the app continues and quits on `q`
  (exit 0), the shell's screen back on the normal buffer.
- The stop button: exit 143, the shell back on the normal buffer.
- `kill -9` of the app (a compiled counter, started without a tty): the
  shell writes the bytes the app left it (`AppFrame.lost`) and the screen is
  back on the normal buffer. This is what A can't do.
- In VS Code with Dart-Code 3.144.0 (installed in a throwaway
  `--extensions-dir`): the test "twk terminal under Dart-Code" below. The
  Debug Console stays free of the app's frames: they go over the socket.

**C. Attach: the app started in a terminal with the VM service, the
debugger attached.** Works (`dap_check.py attach`: the app started in the
pseudo-terminal with `--enable-vm-service=0 --write-service-info=<file>
--pause-isolates-on-start`, attached with `vmServiceInfoFile`, breakpoint
hit, quit, tty restored). But in attach the adapter forwards the VM's
stdout stream to the Debug Console (`_subscribeToOutputStreams`, set in
`attachRequest`): every frame's escape sequences show there as text. B has
no such cost.

So: debugging works in all three ways without a change to twk or
Dart-Code. B is the one an extension adds something to: the terminal
survives the app (restart, kill), and is the extension's to instrument.

## 2. The extension: `editors/vscode`

A VS Code extension in TypeScript (packaged as a `.vsix`, not published),
whose terminals are xterm.js 6.0 in webviews, each served to its twk app
by a port of `TerminalShell` to node. No node-pty: twk's socket terminal
is the transport, so the app is started by anyone (the extension,
Dart-Code, a shell) and finds its terminal by `TWK_SHELL` in its
environment (part 4, item 1): one terminal per run or debug session,
nothing written into the project.

The code is in layers (part 2b); what each part does:

- `src/core/wire.ts`: the frames of `Wire` (`socket.dart`), protocol 1;
  it and `shell.ts` held to twk_core's golden of the wire
  (`test/unit/core/wire_golden.test.ts`, part 4, item 5).
- `src/core/shell.ts`: the shell's end: binds `shell.sock` in a new
  directory of the system's temporary one (TCP on the loopback interface
  on Windows, not run), with a token, and writes no address file: its
  address is `variable`, the value of `TWK_SHELL` for the app it serves
  (`src/core/address.ts`, the same form as twk_core's
  `LocalAddress.toVariable`); one app at a time (the newest),
  welcome with the size, the environment and what the terminal declares
  (the app's `welcome`, from the capabilities chosen), output to the
  pane as it is, flushes answered once xterm.js parsed what came before,
  input while the app is in raw mode, size changes, the lost bytes
  written when the app goes away; socket and directory removed on stop.
- `src/core/capabilities.ts`: what the terminal is (part 3): the
  presets and each switch, the settings checked, and what they make of
  the welcome's environment and `declares` and of the webview's answers;
  `src/core/emulation.ts` and `src/core/kitty_keyboard.ts`: those
  answers, an app's requests (a notification, progress, the clipboard, a
  link) and kitty's keyboard protocol as pure functions, which the
  webview's bundle takes too.
- `src/core/switches.ts`: what the terminal switches on in the app, the
  screen reader and the debug aids (part 4, item 2): the variables of
  the welcome, the settings' values checked, the pick's items.
- `src/core/vm.ts`, `hot.ts`, `runner.ts`, `process.ts`: hot reload and
  hot restart (part 2a); the run's process behind a port, node's
  `child_process` its implementation. `HotApp` is also what the
  inspector asks of an app (`AppService`): the binding's service
  extensions and the VM service's calls in its isolate, what the app
  posts, each reload done, its binding there.
- `src/core/inspect.ts`, `source_find.ts`, `locator.ts`: the inspector's
  core (part 2d): twk's answers typed and checked, where a widget was
  made looked for in the build methods above it, and the VM service
  lookups that give their sources.
- `src/app/terminal.ts`, `terminals.ts`: a twk terminal, a view served
  by a shell of its own, one per run or debug session (and one for any
  app, which shows its `TWK_SHELL`); `src/app/hot_apps.ts`: run, debug
  (a launch made for a configuration, F5), reload, restart, reload on
  save, and each app ended with its terminal; `src/app/launch.ts`: the
  debug configurations as data (a `"type": "twk"` one as Dart-Code's, what
  one asks for, a session's read back).
- `src/app/inspector.ts`: the inspector (part 2d), over the port of its
  tree view and of an opener of the code; `src/vscode/inspector_view.ts`
  is VS Code's tree view as that port.
- `src/core/sequences.ts`, `seqlog.ts`: the sequence decoder and the
  log's entries (part 2e); `src/app/log_panel.ts` the log's panel over a
  `WebviewPanelPort<ToLog>`, `src/webview/log.ts`, `log_protocol.ts` its
  webview. `src/core/cast.ts` (asciicast as twk_dev's, held to its
  golden), `cast_file.ts` (the file), `src/app/recording.ts` (a
  terminal recorded), `src/app/player.ts` (a recording played back in a
  `TerminalView`), `src/app/screens.ts` (the screen a command takes, its
  text), `src/vscode/recording.ts` (the status bar's `REC`).
- `src/core/app_log.ts`, `log_follow.ts`, `log_socket.ts`: the app's log
  (part 2e'): the address file, a record, the frames of a stack and the
  package configuration that makes them places of code, all pure;
  following the log of a project's apps behind `LogEndpoints` (the file
  and the socket), node's in `log_socket.ts`. `src/app/app_logs.ts`: the
  apps followed and the rows kept (`AppLogs`), the panel over a
  `WebviewPanelPort<ToAppLogs>` (`AppLogsPanel`, `AppLogsView`);
  `src/webview/app_logs.ts`, `app_logs_protocol.ts` its webview.
- `src/app/webview_view.ts` (the view, over a `WebviewPanelPort`),
  `src/vscode/panel.ts` (VS Code's panel as that port, and the page),
  `src/webview/main.ts`, `src/webview/protocol.ts`:
  the webview: xterm.js and its fit addon, keys (`onData`, `onBinary` for
  X10 mouse) in, frames out (each write acknowledged by xterm.js's write
  callback), resize (fitted to the panel, or fixed by the settings
  `twk.terminal.columns`/`lines`), and a snapshot of the screen's rows for
  the tests; a pick of a cell (`webview/pick.ts`, the point under a
  click as a cell); the messages typed once and checked at both ends.
- `src/vscode/extension.ts`: the commands (the debugger, F5's
  configuration providers, the status bar and the settings are
  `src/vscode/debugger.ts`, `launch.ts`, `status_bar.ts`, `settings.ts`).
  Each Run and Debug opens a terminal of its own, titled by the file
  (`counter.dart · twk 80x24 · xterm.js`), its address given to the app
  as `TWK_SHELL` (Run: the process's environment; Debug: the launch's
  `env`); closing the terminal ends its app (Run: through its process;
  Debug: the session stopped), and a hot restart starts no app whose
  terminal was closed:
  - **twk: Open twk Terminal for Any App**: a terminal that shows the
    `TWK_SHELL=...` an app started anywhere (a shell, a task) takes it
    with.
  - **twk: Run Dart File in twk Terminal**: `dart run <file>` with pipes
    and the VM service on, its output in the "twk" output channel; hot
    reloaded on save, hot restarted on command.
  - **twk: Debug Dart File in twk Terminal**: Dart-Code's launch with
    `"console": "debugConsole"` (way B); hot reloaded on save too.
  - **F5**: a configuration of type `twk` in `launch.json` (the snippet
    "twk: Debug in a twk Terminal", or the first one of a new
    `launch.json`):

    ```json
    { "type": "twk", "request": "launch", "name": "twk: current file", "program": "${file}" }
    ```

    `cwd`, `args`, `env`, `toolArgs` and the rest of Dart-Code's launch
    fields are passed on. A Dart configuration with `"twkTerminal": true`
    is the same. VS Code resolves a configuration whose provider changed
    its type again by the new type, so the `twk` one becomes Dart-Code's
    (`console` `debugConsole`, marked `twkTerminal`), goes through
    Dart-Code's providers, and once its variables are substituted the
    extension's Dart provider opens its terminal and puts `TWK_SHELL`,
    `TWK_DEBUG` (with `keys`) and its `twkSession` in it: the debug
    session is Dart-Code's, with hot reload and restart (part 2a).
  - **twk: Hot Reload** (Ctrl+Alt+R) and **twk: Hot Restart**
    (Ctrl+Alt+Shift+R; Cmd for Ctrl on macOS), while an app runs or is
    debugged so, with a Dart editor or the twk terminal focused.
  - **twk: Choose twk Terminal Capabilities (Presets, Each Switch)**:
    the switch panel (part 3), in quick picks: a preset (`xterm.js`,
    `everything`, `256 colors`, `16 colors`, `no color`, `no synchronized
    output`, `bare`, `no answers`), or each switch from the preset's:
    the colors, the images (none, sixel, iTerm2), then the toggles at
    once (answers, synchronized output, kitty keyboard, cell size,
    notifications, progress, pointer shapes, REP, links, clipboard).
    Kept in `twk.terminal.profile` and `twk.terminal.capabilities` (the
    switches changed from the preset); the next app to connect gets them,
    and with apps running a Hot Restart is offered, which takes them to
    those. The terminal's title says the preset and each switch changed
    (`counter.dart · twk 80x24 · xterm.js, sixel images, kitty keyboard`).
  - **twk: Choose twk Terminal Switches (Screen Reader, Debug Aids)**:
    a pick of several (settings `twk.terminal.screenReader` and
    `twk.terminal.debugAids`: `overlay`, `console`, `frames`, `timeline`,
    `logs`, `rainbow`, `relayout`, `overflow`), which the next app to connect gets,
    a hot restart's too, whoever started it: the welcome's environment
    sets `TWK_SCREEN_READER=1` and `TWK_DEBUG=keys,<the aids>` (`keys`
    as the app's own TWK_DEBUG is then not read), and only those on, so
    with none on the app's own environment decides. The terminal's title
    says the switches on (`counter.dart · twk 80x24 · xterm.js + screen
    reader, overlay`).
  - **twk: Show twk Output**: the output channel (a click on the status).
  - **twk: Show the Sequence Log of the twk Terminal**, **twk: Record the
    twk Terminal as asciicast (Start or Stop)**, **twk: Stop Recording the
    twk Terminals**, **twk: Play a Recording (asciicast) in a twk
    Terminal**, **twk: Copy the twk Terminal's Screen as Text** (part 0,
    part 2e); the log, record and copy as buttons in each twk terminal's
    title bar, play in the explorer's menu of a `.cast` file.
  - **twk Inspector**, a view in Run and Debug (part 2d), with **twk:
    Pick Widgets in the twk Terminal (Pick Mode On)** (pressed: **twk:
    Stop Picking Widgets (Pick Mode Off)**), **twk: Inspector Debug Aids
    (Frame Overlay, Repaint Rainbow, Relayout, Console)** and **twk:
    Refresh the Widget Tree** and **twk: Show the Render Tree** / **Show
    the Widget Tree** (the switch) in its title, **Go to Where the Widget Was
    Made** on each node (inline and in its menu) and **Go to the Build
    Method** on a node that builds.

To run it (part 0 says it too):

```sh
cd editors/vscode
npm install            # node_modules here only; gitignored
npm run compile
code --extensionDevelopmentPath=$PWD ../../packages/twk
# a profile of its own, away from yours:
code --user-data-dir /tmp/twk-vscode/user --extensions-dir /tmp/twk-vscode/ext \
  --extensionDevelopmentPath=$PWD ../../packages/twk
```

then open `example/counter.dart` and run the command "Run Dart File in twk
Terminal" (or "Debug ...", or F5 on a `twk` configuration, with Dart-Code
in that extensions directory), and open Run and Debug for the twk
Inspector. A Dart-Code launch of its own (no `twk` type, no
`twkTerminal`) finds no twk terminal and runs in the Debug Console as
plain output; `twk shell` writes the project's address file and serves
such an app.
Edit and save: the app reloads; twk: Hot Restart starts it again. After a
change to the extension: `npm run compile`, then "Developer: Reload
Window" in the window that runs it (an app it runs ends with it). The
extension's entry is `out/vscode/extension.js`; the webview's script is
`out/media/webview/main.js`, beside the modules of `core/` it takes in
`out/media/core/`.

Tests:

```sh
npm run test:unit      # core/ and app/ under node: fakes for the ports, real sockets and processes where core needs them
VSCODE_EXECUTABLE=/opt/visual-studio-code/code TWK_VSCODE_TEST_DIR=/tmp/twk-vscode-test npm test
# with Dart-Code: its VSIX from Open VSX, installed into that directory's extensions first
curl -sSL -o /tmp/dart-code.vsix "$(curl -sSL https://open-vsx.org/api/Dart-Code/dart-code/latest | jq -r .files.download)"
code --user-data-dir /tmp/twk-vscode-test/user-data --extensions-dir /tmp/twk-vscode-test/extensions \
  --install-extension /tmp/dart-code.vsix
TWK_VSCODE_DART=1 VSCODE_EXECUTABLE=... TWK_VSCODE_TEST_DIR=/tmp/twk-vscode-test npm test
```

`VSCODE_EXECUTABLE` is VS Code's binary (`/opt/visual-studio-code/code`
here), not the `code` launcher on the PATH (`/usr/bin/code`, a script):
the launcher starts VS Code apart and ends at once, so `npm test` says
exit 0 with no test run, and the VS Code it leaves on the profile has the
next run end with "Running extension tests from the command line is
currently only supported if no other instance of Code is running".

The handover runs the unit tests (`vscode-install`, `vscode-compile`,
`vscode-unit` in `xtask.yaml`; CONTRIBUTING.md) in a copy of the extension in
`.dart_tool/vscode/` at the root, with a `node_modules` of its own, so
neither `out/` nor `node_modules` here change under a running extension.
`npm test` runs VS Code (@vscode/test-electron; without
`VSCODE_EXECUTABLE` it downloads one into `.vscode-test`) on
`packages/twk` with a user-data and an extensions directory of its own.
What the tests cover:

- Unit. Hot reload: `HotApp` against a VM service written in the test:
  `reloadSources`, then `ext.twk.reassemble`, then `ext.twk.log`; a failed
  reload's errors, no reassemble; one reload at a time, those asked
  meanwhile one more after it; a reload asked before the binding
  registered its extensions held until it does; the app's
  `twk.reload`/`twk.restart` events; a failed attach closes the
  connection. `HotRun` with a real Dart VM and an app written in the test
  that answers the two extensions as twk's binding does and counts what
  its stdin says: a reload keeps the count and runs the new code, a broken
  file reports `Expected ';'` with the app counting on, a restart is a new
  process whose count starts again, the app's own
  `twk.reload`/`twk.restart` work, `stop` ends the app, a dart that can't
  be started ends the run. The node process (`process.test.ts`, 3): a
  character split across reads, a command that can't start, a write to
  a closed stdin. The run's wait for its VM service (`runner.test.ts`, 3,
  a fake process and clock: found as written, bounded, ended with the
  app). The shell (`shell.test.ts`, 9): welcome, output and input, flush,
  resize; a wrong token refused; the lost bytes written when the app goes
  away; a newer app takes over with no disconnect told; a socket of its
  own in a new directory, two shells two; a failed listen leaving
  nothing; each app's welcome asked as it is taken, `declares` left out
  where empty; the app's queries passed to the terminal as they are (what
  is answered is the webview's); socket and directory gone on stop.
  The capabilities (`capabilities.test.ts`, 8: the settings checked, the
  switches changed kept and read back, the title, the environment, the
  declaration in twk_core's order, the webview's answers, the presets, the
  toggles picked), the emulation's pure parts (`emulation.test.ts`, 6:
  DECRQM denied, XTVERSION and the cell size, color queries, an app's
  requests parsed, links only to the web and mail, the progress's text)
  and kitty's keyboard protocol (`kitty_keyboard.test.ts`, 22: the stacks,
  the keys encoded for each flag and for the flags together, those left to xterm.js); the emulation on
  @xterm/headless (`answers.test.ts`, 7: twk's probe answered in order,
  DA1 last; kitty keyboard pushed and popped per screen; off; no
  synchronized output; no answers; the requests on and off; links); and
  twk itself (`twk_probe.test.ts`, 8): twk_core's `info_app.dart` in a Dart
  VM of its own on a headless xterm.js with the emulation, served by
  core's shell and welcomed as `app/terminal.ts` welcomes, prints what it
  found for each preset and switch (colors, everything, iTerm2, no
  synchronized output, no cell size, bare, no answers), and reads Escape,
  Ctrl+C, Alt+X, Shift+Enter, a, Ctrl+Q back from kitty's encodings.
  TWK_SHELL's form (`address.test.ts`, 2, the strings of twk_core's test).
  The VM service's messages and its connect bounded (`vm.test.ts`, 4), the
  webview's messages (`protocol.test.ts`). `app/` over fakes of the view,
  the panel, the runner, the debugger, the VM service, the status and the
  clock: the terminals (`terminals.test.ts`: 6 of its 9 are these: served
  to the app its TWK_SHELL is given to, at the view's size, titled by its
  file, input and resize on; one shell each, one closed forgotten; closed
  before it was up; a takeover with no line between; a view back empty:
  size again, app told, redraw; one for any app showing its TWK_SHELL),
  the webview's view (`webview_view.test.ts`: ready, keys, sizes, writes; a
  second `ready`; closed with requests in flight), the configurations
  (`launch.test.ts`, 4: `twk` as Dart's, wanting a terminal, what one asks
  for, a launch there and back), the terminals' capabilities (the other 3
  of `terminals.test.ts`: each app welcomed with them, the view told its
  answers before the app writes, and again when it comes back empty; the
  app's requests to the desktop, a link only to the web or mail, its
  progress taken away as it goes), the hot apps (`hot_apps.test.ts`: run
  with TWK_SHELL in a terminal of its own, two runs two terminals, a run's
  terminal closed ends it, a run's terminal back empty redraws; no
  project, nothing to reload; debug launch and reload, a configuration's
  launch with its fields kept, two sessions two terminals, a session that
  did not start, a session's terminal closed ends it and no restart,
  closed during a restart, a session started after its terminal closed, a
  session's terminal back empty redraws, debug restart in the same
  terminal; reload on save debounced and off, a save elsewhere, dispose; a
  failed restart, the app's own failed restart, a session with no VM
  service, the save timer on dispose). The robustness rules of part 2c are
  each held by a test.
- VS Code, 14 passing with Dart-Code 3.145.20260930 (its VSIX from Open
  VSX in the throwaway profile; the log's, the recording's and the
  replay's in part 2e; the inspector's in part 2d; hot reload's, Run and
  Debug under Dart-Code, in part 2a; the ones below): the counter run by
  the extension drawn in a new webview's xterm.js titled by its file
  (alternate screen, Count: 0), Up counts, q ends it and the screen is
  back, no address file in the project; its panel closed while it runs,
  its process gone; F5 on a `"type": "twk"` configuration debugged by
  Dart-Code (`console` `debugConsole`, `TWK_SHELL` in its `env`) in a new
  terminal with hot reload, its panel closed ending the session; a Dart
  configuration with `"twkTerminal": true` the same; the webview's
  xterm.js answers OSC 10 and 11 (headless xterm.js does not), so twk's
  probe gets the colors; with Dart-Code 3.144: the breakpoint hit with the
  app on the twk terminal, whose screen stays (alternate, Count: 0),
  continue, Count: 1, the cell under "Count" resolved to its widget
  through Dart-Code's `callService` (`ext.twk.select`, then
  `ext.twk.properties`: a Text), and the stop button putting the screen
  back.
  The capabilities: with `everything`, twk_core's `info_app.dart`
  (`TWK_INFO_WAIT=1`) shows kitty keyboard with its flags, sixel and the
  rest declared, and a cell's size the real webview measured; its
  progress in the status bar and gone as it ends; the image addon loaded
  (it answers XTSMGRAPHICS) and the terminal drawing on after a sixel
  image; with switches changed from `xterm.js`, 16 colors, no cell size,
  no progress (its OSC 9;4 dropped), no image addon, and the title saying
  so.
- VS Code, the tooling features (without Dart-Code; `TWK_TEST_GREP=<mocha
  pattern>` runs some tests only): the node view filled by a node
  selected, the render tree switch (`twk.inspector.showRenderTree` and
  back) with the counterpart of the node selected and shown in the node
  view; `twk.showAppLogs` opening its panel and a warning logged by an
  app run with the `logs` aid arriving in `appLogs` and in the panel's
  `shown`; the `TWK_EDITOR` of an app run by the extension naming the
  command line of this very VS Code, which exists and answers `--version`
  (it is not run to open a file: the extension host has no
  `VSCODE_IPC_HOOK_CLI`, so `code -r -g` from an app reaches the instance
  of the default profile, which under a `--user-data-dir` of its own is
  not the one that started the app); a `file:` link asked of a twk
  terminal opening a workspace file at its line, one outside the
  workspace and one through a symbolic link out of it refused (the
  request is handed to the terminal as the webview hands it: the click on
  a link is the page's); the code lenses (`vscode.executeCodeLensProvider`)
  Run and Debug over a twk main, none over a plain Dart main or with
  `twk.codeLens` off; a golden opened with `twk.openScreenFile` in a
  custom editor of the `twk.screenFile` type (what the page draws, the
  cell diff and Accept Actual are the webview's and not read).
  The pick of a Box's border selects its `_DecoratedBox` (the render
  object there is that widget's, made in `box.dart`): the inspector test
  held the Box.
- The packaged extension (`npm run test:installed`): the .vsix
  (`dart run tool/xtask.dart vscode-package` writes
  `.dart_tool/vscode/twk-vscode.vsix`, or `TWK_VSIX`) installed by
  `code --install-extension` into an extensions directory of its own, VS
  Code started on `packages/twk` with only that directory
  (`src/test/runInstalled.ts`) and `suite/installed.test.ts` run against
  the installed copy: it is in that directory with `out/` and the xterm
  files and no `src/`, activates, registers every command of its
  `package.json`, and runs the counter in a twk terminal (keys in, the
  screen out), so a runtime file missing from the .vsix fails it (probed:
  a .vsix without `xterm.js`). Packaging needs a path npm does not
  redact: under a directory named like a session id, npm lists the
  dependencies' paths with `***` and vsce packs no file.
- Not done: a person using it (all of it is driven by the tests),
  publishing, macOS and Windows, keys VS Code takes before the
  webview gets them (Ctrl+P, Ctrl+Shift+P... while the panel is focused:
  not checked; nor that Ctrl+Alt+R typed in the panel reaches the key
  binding: the tests run the commands), kitty's encodings from a real
  keyboard in the webview (its key handler: the encodings are core's,
  tested against twk itself, the handler not run by a test), the switch
  panel's quick picks (their items and results are core's, tested; the
  picks themselves not driven), a notification, the clipboard, a link
  opened and the pointer's shape in a real VS Code (each through its
  handler on @xterm/headless and the app layer's fakes only).

## 2b. Architecture

```
            vscode/  (adapters: VS Code API)          webview/ (xterm.js, browser)
   extension.ts  panel.ts  debugger.ts  launch.ts main.ts  pick.ts  answers.ts
   status_bar.ts  settings.ts  inspector_view.ts  log.ts
   recording.ts  desktop.ts  capabilities_pick.ts     |
        |   implements the ports, wires it all        |  messages of protocol.ts
        v                                             v  and log_protocol.ts
            app/  (use cases over ports)    <---------+  (typed, checked both ends)
   ports.ts  terminals.ts  terminal.ts  hot_apps.ts
   launch.ts  webview_view.ts  inspector.ts  log_panel.ts
   recording.ts  player.ts  screens.ts
        |
        v
            core/  (pure TypeScript and node, no vscode)
   wire.ts  address.ts  shell.ts  capabilities.ts  emulation.ts
   kitty_keyboard.ts  switches.ts  vm.ts  hot.ts  runner.ts
   process.ts  events.ts  project.ts  inspect.ts  source_find.ts
   locator.ts  sequences.ts  seqlog.ts  cast.ts  cast_file.ts
   tape.ts  tape_preview.ts  html.ts
```

`webview/` is `main.ts` (xterm.js and its addons, the page's; a replay's
bar), `answers.ts` (the emulation: handlers on xterm.js's parser, over
the least of xterm.js it needs, so the unit tests run it on
@xterm/headless), `pick.ts` (a click's cell) and `protocol.ts`; and the
sequence log's page, `log.ts` and `log_protocol.ts`.

Dependencies point down only: `core/` imports nothing of the others,
`app/` imports `core/` (and the protocol's types), `vscode/` imports both;
`webview/` imports only itself and the modules of `core/` that import
nothing but each other (`capabilities.ts`, `emulation.ts`,
`kitty_keyboard.ts`, `sequences.ts`, `seqlog.ts`, with `.js` in their
imports, as a browser's modules need; `cast.ts` is pure too, but no page
takes it): `tsconfig.webview.json` compiles them into its bundle, with the DOM
and without node's types, so one of them that took node would not
compile. The extension side reads `protocol.ts`'s types and checks too. Nothing in `core/` or `app/`
imports `vscode`, so all of it runs under plain node in the unit tests.

The ports (`src/app/ports.ts`), what the editor gives the use cases:

- `TerminalView` (made by a `TerminalViewFactory`): a terminal on the
  screen: size, `ready`, `isActive`, `write` (settled once parsed, or at
  once when closed), `snapshot`, `fixSize`, `answer` (what to answer and
  emulate for the app taken now), `player` (a replay's bar), `setTitle`,
  `reveal`, `close`, and the events `onControl` (a button of that bar),
  `onInput`, `onRequest` (what the app asked of the editor), `onResize`,
  `onClose`, `onReload` (it came back empty: its webview loaded again,
  and is told its answers again). `app/webview_view.ts` is the
  webview's, over a `WebviewPanelPort` (`post`, `setTitle`, `reveal`,
  `dispose`, `onMessage`, `onDispose`) that `vscode/panel.ts` makes of
  VS Code's panel.
- `Debugger`: `start` a `DartLaunch`, `stop` a `DebugSession`, and the
  events `onStarted`, `onVmService`, `onTerminated`.
  `vscode/debugger.ts` is vscode.debug's, with the tracker on the
  sessions of the launches the extension made (their `twkSession`) that
  tells they started and their VM service addresses.
- `Runner` (gives a `RunHandle`): runs an app with hot reload; core's
  `HotRun` over `core/process.ts`'s `ProcessStarter`.
- `Desktop`: what the editor does for an app's requests: `notify`,
  `progress` (a status bar item per terminal, taken away as its app
  goes), `writeClipboard`, `openLink` (only http, https and mailto,
  checked in `app/terminal.ts` whatever the webview says);
  `vscode/desktop.ts` is VS Code's.
- `StatusSink`, `Log`, `Settings` (`capabilities()`: the preset and the
  switches changed), `HotContext` (the `twk.hotApp` key),
  `Clock` (`core/events.ts`: the save's debounce, the bounds of the waits
  for a VM service, the inspector's gap between askings of the tree).
- `InspectorView` (`show` a tree or a message, `showKind` the tree kind, `reveal` a node,
  `clearSelection`, `visible`, `onVisible`, `onSelect`), `SourceOpener`
  (`open` a place, the focus kept or not), `PickingIndicator` (the pick
  mode's button, `show` on or off) and `Notice` (`say` a line in the
  status bar): the inspector's (part 2d), `vscode/inspector_view.ts`'s
  and `extension.ts`'s. A `TerminalView` also takes `pick` and tells
  `onPick` (a click's cell, with the cursor's row: `PickedCell`), and its
  snapshot may tell the cells of a background of their own.
  What the inspector asks of an app is core's `AppService`, which
  `HotApp` is.
- `ShellStarter` (`app/terminal.ts`): core's `TerminalShell.start` with
  the platform's options (the temporary directory, TCP on Windows).
- `Screen`: a terminal and its traffic as the sequence log, a recording
  and a copy of the screen take it (`name`, `view`, `onDidOutput` with
  whether the app wrote it, `onDidInput`, `onDidNote`, `onDidResize`,
  `onDidDispose`): a `TwkTerminal`, or a `Player`. `CastSink` (`write`,
  `close`): where a recording's lines go, core's `fileSink`. A
  `WebviewPanelPort<To>` is a panel spoken to in the messages `To`: a
  terminal's (`ToWebview`) or a log's (`ToLog`); `vscode/panel.ts` makes
  both of VS Code's panels. The `Clock` tells `now()` too (a recording's
  and a log's times).

Rules for new code:

- Logic that needs no editor (protocols, parsing, a model of the
  terminal or the app) goes in `core/`, with its tests under
  `src/test/unit/core/`.
- What the extension does for the person (a command's behaviour, what
  follows from a session's end) goes in `app/`, against ports; a new need
  of the editor is a new small port in `ports.ts`, faked in
  `src/test/unit/fakes.ts`, tested in `src/test/unit/app/`.
- `vscode/` only adapts: it implements ports with the VS Code API and
  binds commands to use cases, in `extension.ts`, the composition root.
  Its tests are the real VS Code ones (`src/test/suite/`), kept few.
- The webview speaks only the messages of `webview/protocol.ts`; a new
  message is added there, with its check. What it decides (which query
  is answered and how, what an app's sequence asks) is a pure function
  of `core/`, tested there; `webview/answers.ts` only hangs those on
  xterm.js's parser.
- Dependencies are passed in (constructor parameters); no module-level
  mutable state but the one `deactivate` needs (`vscode/extension.ts`'s
  `shutdown`, as VS Code's entry points are module functions); no `any`,
  no cast of what came from outside (a message, a configuration, JSON)
  without a check.

## 2c. Robustness rules

What the code holds, each by a unit test.

Processes and connections:

1. A `dart` that can't be started (ENOENT) gets an `error` and no `exit`
   from node, so `core/process.ts`'s `exited` settles on a start's error:
   the run ends, its `stop` and so `deactivate` do not wait, and its
   directory is removed. Tests "a command that can't be started" and "a
   dart that can't be started".
2. Output is decoded with a `StringDecoder` per stream, so a UTF-8
   character cut by two reads is one character in the output channel.
   Test "a character whose UTF-8 bytes come in two reads".
3. A terminal asked for again while it is starting shares that start
   (`app/terminals.ts`); if the start fails, both fail. Each Run waits
   for its own terminal to serve before it starts its app. Tests "asked
   for twice while the first is starting" and "...the first fails to
   start: both fail".
4. A debug restart whose `stopDebugging` fails leaves no terminate
   listener behind and caches no rejected promise, so a restart of that
   session can be tried again; from the app's own key the rejection is
   handled and logged. Tests "a restart whose stop fails" and "the app's
   own restart key ... failing".
5. A debug session whose VM service can't be reached is taken out of the
   apps reloaded (`twk.hotApp` off). Test "a debug session whose VM
   service can't be reached".
6. A failed `HotApp.attach` (the app gone between connect and `getVM`)
   closes the VM service's WebSocket. Test "fails to attach".
7. The save's reload timer does not outlive `deactivate`. Test "a save's
   reload waits for no timer once disposed".
8. The app's stdin pipe has an `error` listener, so a write after the app
   closed its stdin (EPIPE) does not end the extension host. Test "the
   broken pipe (EPIPE) ends nothing".
9. A `listen` that fails removes the temporary directory made for the
   socket. Test "a listen that fails leaves no directory behind" (a path
   too long for a socket: EINVAL).
10. A newer app taking a terminal over is no `disconnected` in the shell
    (the earlier app's lost bytes are still written). Tests in
    `shell.test.ts` and `terminals.test.ts`.
11. The service-info file is waited for by watching the run's directory
    (`fs.watch`) and reading the file as it changes, with no timer but
    the bound `serviceInfoPatience` (120 s: `dart run` compiles first) on
    the `Clock`, said so in the output; a reload asked of an app that
    never named a VM service is answered `ended`. `VmClient.connect`
    fails after `connectPatience` (10 s), also when a server accepts and
    never answers the upgrade. Tests over a fake process and a fake
    clock.

Terminal lifetime:

12. Closing a terminal's panel ends the app it ran: a run's terminal
    ends its run (`HotRun.stop`, its process) and a debug session's stops
    the session; a session that starts once its terminal is gone is
    stopped; a debug restart checks the terminal before it stops the
    session and again before it launches it (closed while it waited for
    the end: not launched). Tests "closing the terminal of a run ends its
    app...", "...of a debug session ends the session; a restart then
    starts no app", "closed while a restart waits...", "a session of a
    launch whose terminal was closed meanwhile...".
13. A webview that loaded again (`ready` a second time) is the view's
    `onReload` (`app/webview_view.ts`; what the old webview was asked is
    settled, so no flush waits on it): the terminal fixes its size again,
    tells the app its size, and the app is asked to paint all of itself
    (`ext.twk.reassemble` without a reload: `HotRun.redraw`,
    `HotApp.redraw`). The modes the app set (alternate screen, mouse) are
    xterm.js's defaults until the app sets them again (a restart): twk
    has no "set your modes again" over the wire. No test reloads a real
    webview.

Types and structure:

14. The terminals and the apps are `Terminals` and `HotApps`, made in
    `activate`, not module-level maps.
15. The webview's messages are `webview/protocol.ts`'s unions, checked at
    both ends (`isFromWebview`, `isToWebview`; tests "the webview
    protocol"), not cast field by field.
16. The VM service's JSON is read by `parseMessage` and its answers
    through a check, not cast.
17. The debug configuration's `twkLaunch` and the adapter's messages
    (`dart.debuggerUris`, `vscode/debugger.ts`) are checked, not cast.
18. A view disposes its own event emitters when its panel closes, a
    terminal its own.
19. The extension's code is split by layer and responsibility (part 2b),
    not one file of commands, state, debug tracking, status bar and save
    handling.

## 2a. Hot reload and hot restart

**What Dart-Code does for a Dart CLI app** (Dart-Code master of
2026-10-23; the SDK's debug adapter, `pkg/dap_adapters` on the SDK's
main, and `dds` 5.4.0, the same there):

- `dart.hotReload` (Ctrl+F5 in a Dart debug session) sends the DAP
  custom request `hotReload`; the adapter's `customRequest` answers it
  with `isolateManager.reloadSources()`, `reloadSources` in each isolate,
  and the report thrown away: a compile error says nothing. The sources
  are reloaded and nothing calls twk's `ext.twk.reassemble`, so the screen
  stays as it was until something rebuilds (with the extension's reload
  replaced by that request, the counter's new text never showed).
  `dart.hotReloadOnSave` sends the same on save; its default is `never`.
- No restart: the CLI adapter has `supportsRestartRequest` false and no
  `hotRestart` custom request (`flutter.hotRestart` sends one; it is
  refused, and the restart goes no further). VS Code's own restart of
  such a session is stop and launch again.
- The adapter tells the VM service's address (`dart.debuggerUris`) and
  each service extension an isolate adds (`dart.serviceExtensionAdded`),
  and passes `callService` on, but no `Extension` events
  (`handleExtensionEvent` does nothing).

**`twk run` (twk_dev's `HotRunner`) from the extension**: `dart run
twk_dev:twk run <file>` runs from `packages/twk`, which doesn't depend on
twk_dev (in the pub workspace every member is in the package config),
and in a project `twk create` made (twk_dev a dev dependency); in another
project it doesn't. With pipes for stdio its app takes the twk terminal.
But the extension would have no way to ask it for a reload or a restart
(it watches `lib/` and the entry itself; a restart is the app's Ctrl+G H)
and no way to know how a reload ended (it says so in the app's log
only). The extension does not use it.

**What the extension does**: the same reload as `HotRunner`, over a VM
service connection of its own (`src/core/vm.ts`: JSON-RPC over node's
WebSocket):

- `HotApp` (`src/core/hot.ts`) finds the binding's isolate, the one that
  registered `ext.twk.reassemble`, then on a reload: `reloadSources` in
  it, and if the report says success `ext.twk.reassemble` (every widget
  rebuilt, each State kept) and a line in the app's log (`ext.twk.log`);
  if not, the compiler's messages in the status and the log, the app
  running on with the code it had. The failure goes to the app's log as a
  warning where `twk run` logs an error: an error opens the app's
  console, which covers the app and takes its keys. One reload at a time.
  The app's own keys (Ctrl+G h, Ctrl+G H: `TWK_DEBUG=keys` is set for the
  app) post `twk.reload` and `twk.restart`, which it takes.
- **Run** (`HotRun`, `src/core/runner.ts`): `dart run --enable-vm-service=0
  --no-serve-devtools -DSILENT_VM_SERVICE=true --write-service-info=<a
  file of its own> <file>` with pipes and `TWK_SHELL` its terminal's,
  connects when the file names the service (the directory watched, the
  wait bounded: part 2c, item 11). The app is a group of its own
  (`group`), as `dart` on Windows starts the VM as a child, which ending
  `dart` alone leaves running (elsewhere `dart` becomes the VM). Restart:
  the app it started ended through its handle (SIGTERM, which has twk put
  the terminal back, then SIGKILL after 5 s; on Windows `taskkill /T`)
  and started again; the shell takes the new app, so the terminal stays.
  The app is compiled through a resident frontend compiler (`dart run
  --resident --quiet --resident-compiler-info-file=<its own>`,
  `src/core/resident.ts`), so a restart compiles what changed: a plain
  `dart run` compiles all of it from source each time, 3.7 s for a script
  importing package:twk (Dart 3.14), against 1.6 s for the compiler's
  first and 0.3 to 0.5 s for the next. The compiler is the extension's
  own, by an info file in a directory of its own: the machine's default
  one is shared with other tools, and ending it here would end it under
  them. `dart run` starts it with the first run, and again where the file
  names one that is gone; the extension ends it when it deactivates
  (`dart compilation-server shutdown`, killed after 5 s), after the apps.
  A VS Code that dies without deactivating leaves it running.
- **A restart in the process** (`HotApp.restartInPlace`), for Run and
  Debug alike, tried first: what Flutter's hot restart is, with the VM
  service's own calls (`runtime/vm/service/service.md`). The sources are
  reloaded into the isolate group (`reloadSources` in the root isolate);
  a compile error fails it, the app running on (status `failed`), and a
  change the VM can't reload (its notice names a class or library: a
  class made an enum) makes it a new process's. The app's isolate, and
  the root, are resumed where paused (`resume`, as Flutter's restart
  does): paused at a breakpoint, the app would run its teardown only
  once the person pressed Continue. The output says so (`twk: the app
  was paused (breakpoint): resumed for the restart`), the app's code
  having run on past the pause before its end. Then `evaluate` of twk's
  `_restartBegin()` (`package:twk/src/platform/hot_restart.dart`) keeps
  the root isolate; the binding's `ext.twk.teardown` ends the app as its
  quit does (states disposed, the terminal handed back; `runApp` never
  returns, so an `exit` after it does not run); the app's isolate is
  killed (`kill`) where it is not the root; `getAllocationProfile` with
  `gc` collects the group, so that what the killed isolate left open is
  closed by its finalizer (measured: a killed isolate's `ServerSocket`
  keeps its port until a GC, the next app failing to bind it); and
  `evaluate` of `main` in the root library and of `_restartWith(entry,
  args)` (the launch's `args` for Debug, none for Run) with `main` in its
  `scope` runs it in a new isolate of the group: new statics, the
  reloaded code, the app's own `Platform.script` (the group's root
  library: a generated host file, tried first, made it the host's, and
  Flutter's is its `.dill`), named `main, restart <n>` (a debugger lists
  the root's `main` too). The new binding's `ServiceExtensionAdded` is
  the restart's end, waited for `bindingPatience` (30 s) at most, counted
  from the new main's start (`_restartWith` sent) and not while an
  isolate of the restart's own is paused (the new main's, found by its
  `IsolateStart` named `main, restart <n>`: the Debug stream's `Pause*`
  until its `Resume`, then the patience in full again: a breakpoint
  before `runApp` is the person's time, a worker isolate's is not), the
  whole wait bounded by `bindingCeiling` (10 min): a new
  `main` that never reaches `runApp` has none, a binding that comes after
  the restart was refused is ignored, and a VM that went away
  before one came (the app crashed under the restart) is no restart
  either, both `refused`, so that whoever started the app starts a new
  process. For Debug the session's end is listened to before the restart
  starts: one that ended during it (a crash, the person's Stop) is not
  waited for again, and the same launch starts at once; a session that
  does not end is waited for `sessionPatience`. The process, its VM service connection, Dart-Code's
  session and its breakpoints stay (the debug adapter sets them in each
  new isolate: the suite's Dart-Code test stops at one after a restart); tens of milliseconds where a new
  process took a second through the resident compiler and four without.
  The new app's end ends the process (twk exits from the root). A twk
  with no `ext.twk.teardown` (0.3.0) restarts as below. Not ended by it:
  what no `dispose` ends (a child process, a timer the root's first app
  left). The VM has no restart of its own (`_restartVM` is gone; Dart's
  debug adapter has `supportsRestartRequest` false for a CLI app).
- **Debug**: the launch gets `env: {TWK_DEBUG: keys, TWK_SHELL: ...}` and
  a `twkSession` field, the key of its terminal; a debug adapter tracker
  on such sessions connects to the address
  of `dart.debuggerUris` (Dart DDS takes more than one client). Reload
  as above, beside the debugger: breakpoints stay and hit after a reload.
  Restart: the session stopped (`stopDebugging`) and, once it ended,
  the same configuration launched again (its `TWK_SHELL` the same); the
  new app finds the same terminal.
- On save of a Dart file (setting `twk.hotReloadOnSave`, on by default)
  the apps of the project it is in reload, or every app when it is in
  none of theirs (a package they depend on), 100 ms after the last save.
  Leave `dart.hotReloadOnSave` at `never`, or both reload.
- The status bar: `twk: hot reload ready`, `reloading`, `reloaded (N
  libraries, T ms)`, `reload failed` (red, the errors in the tooltip and
  the output channel), `restarting`, `restarted (T ms)` (from the restart
  asked to the new app's VM service attached, a Debug's across its two
  sessions; also a line in the output, as a reload's), `the app ended`.

Tests in VS Code (run in a git worktree, on a copy of the counter in
`packages/twk/.dart_tool/twk_vscode_test/`, which git ignores):

- Run: Up, `Count: 1`; `'Count: '` edited to `'Clicks: '` and saved,
  `Clicks: 1` (the new text, the count kept), status `reloaded`; the
  semicolon of `var _n = 0;` taken out and saved, status `reload failed`
  with `Expected ';'`, Up still counts (`Clicks: 2`); put right, edited
  again, `Taps: 2`; twk: Hot Reload by command; twk: Hot Restart:
  `Taps: 0` in the same terminal, the same run, Up counts; q ends it, the
  status `the app ended`.
- Debug, with Dart-Code 3.144: a breakpoint on the Up key's `setState`
  set before; `'Count: '` to `'Clicks: '` saved, `Clicks: 0`, status
  `reloaded`; Up stops at the breakpoint, continue, `Clicks: 1`; twk: Hot
  Restart: a new debug session, `Clicks: 0` in the same terminal, a save
  reloads that one too (`Taps: 0`); the stop button, the screen back.

## 2d. The inspector

The **twk Inspector** view (Run and Debug) shows the element tree of the
app the extension runs or debugs, from the app's own element (the
binding's above it left out), over the extension's own VM service
connection to the app (`HotApp`, part 2a: Run's from its service info
file, Debug's from Dart-Code's `dart.debuggerUris`), so the same in Run
and in Debug. Its logic is `app/inspector.ts` over the ports
`InspectorView`, `SourceOpener`, `PickingIndicator` and `Notice`, and `core/`'s
`inspect.ts` (twk's answers, each checked, its `version` 1),
`source_find.ts` and `locator.ts`; `vscode/inspector_view.ts` is a
TreeView and an opener of the code. Each app is told to the inspector
as its VM service connects and goes (`HotApps.onApp`, with its
terminal); the newest is shown, or the one whose terminal a pick was
made in.

- **Following the tree.** While the view is on the screen, the app shown
  has `treeEvents` on (off again when it goes from the screen, or
  another app is shown): each `twk.treeChanged` asks for the tree again,
  at most once in 250 ms (`refreshGap`, on the `Clock`), so an app that
  builds every frame is asked four times a second. After a hot reload
  (`HotApp`'s `reloaded`), and for the new app of a restart, at once. An
  app whose binding registers its extensions after its VM service
  connected (the usual order under `dart run`) is asked once it is
  (`bound`); one that has drawn no frame is asked again.
- **A node selected** by hand is outlined on the app (`ext.twk.highlight`),
  and nothing else: the tree can be browsed without the editor jumping.
- **The pick mode** (the view's title, or the commands), a toggle as
  Flutter's Select Widget Mode: **Pick Widgets** ($(inspect)) turns it
  on in the terminal of the app shown, and the button shows pressed
  (**Stop Picking Widgets**, $(circle-large-filled), by the context key
  `twk.inspector.picking`) while it is on. Each click on the terminal
  then picks the widget under it: revealed and selected in the view,
  outlined on the app, and opened where it was made (as **Go to Where the
  Widget Was Made**, below), the focus left in the terminal for the next
  pick and for Escape; where that place is not found, the build method
  nearest above the widget (its own first) is opened, and the status bar
  says why (`twk: where _Count was made is not known (no call of _Count's
  constructor found in the build methods above it): _CountState.build
  opened`). The app picks itself (`ext.twk.flags` `select` and
  `selectMany`: the node under the mouse outlined between the presses,
  each press posted as `twk.select`, the app getting none of the mouse).
  Where the app can't (the inline mode, which gets no mouse) the
  terminal's clicks do: the webview's `pick` message, each click's cell
  (`webview/pick.ts`) told back as `picked` with the row the cursor is on
  in the screen shown (`cursorRowShown`, scrolled back or not), neither
  xterm.js nor the app getting the click; `ext.twk.select` takes it with
  `cursorY`, and twk finds its region by the cursor's row in it
  (`Presenter.cursorRow`), so a click on an inline app below a shell's
  lines picks what it is on. Off (the button, or Escape in the terminal,
  which either the app or the webview tells as a pick of none), the app
  picks no more (`select` and `selectMany` false), its outline goes
  (`ext.twk.highlight` with no id) and the view selects nothing (a
  TreeView has no unselect: its items get new ids, the nodes expanded or
  collapsed by hand kept so). The mode is the terminal's: when its app
  goes the button shows off, and the app of a hot restart, in the same
  terminal, is armed again once its binding is there and the button shows
  on; a terminal closed forgets it. One terminal picks at a time: turned
  on in another, the first's ends.
- **Go to Where the Widget Was Made**: twk keeps no creation locations
  (part 4, item 4), so the widget is looked for in the code. The builds
  above the element (`build` in the tree: a stateless widget's, a
  state's), the nearest first; in each, the calls of its type's
  constructor (`Text(`, `const Text(`, `Text.rich(`, `w.Text(`, `Foo<int>(`;
  in code, not in comments or strings); the first build with one made
  it. Among several calls, the one at the element's place among the
  elements of its type that build made, in the tree's order: those
  below another build are that build's, unless its own code makes none
  of the type, when they were passed to it (a `child`) and count; the
  builds on the way to the element are looked through (a `child` passed
  down, a builder's closure). Exact where there is one call, or as many
  as elements; else the nearest, and the status bar says it is one of
  several. The sources are the VM's: `getClassList` (the classes by
  name, the app's `file:` libraries before the packages', `dart:` ones
  never), `getObject` of the class (its `build`, or its superclasses'),
  of the function (its script and token positions) and of the script
  (its source and token table, read once each), a `package:` URI as its
  file (`lookupResolvedPackageUris`); all asked when a place is wanted,
  read again after a reload. The editor opens at the call, beside the
  terminal, focused (a pick's keeps the focus in the terminal); a guess
  among several calls says so in the status bar, for a pick too. **Go to
  the Build Method** opens the `build` of a node that has one, at its
  name (after `@override`).
- **The node view** (**twk Node**, beneath the tree in Run and Debug,
  `twk.node`): what `twk inspect`'s right pane shows of the node selected
  in the tree or picked. `ext.twk.properties` (id, key, its render
  object's id or, for a render object, its element's, the properties, the
  flags) and `ext.twk.layout` (constraints as `w 0..40, h 0..5` (one
  number for a tight axis, `inf` for no limit), size, offset in its
  parent, place on the screen), asked by `Inspector.showDetails` for the
  node selected by hand, the node a pick picked and again on each tree
  asked, so a size that moved shows; none selected (the pick mode off, a
  selection of none) or no app says so in the view. An element with no
  render object has no layout: its properties are shown alone. It is a
  TreeView of two sections (the node, named by its type; Layout), each
  line a label with its value, and a line's value is copied by **Copy
  Value** (`twk.node.copyValue`, inline and in the context menu), not a
  webview: the lines are short pairs, and a TreeView has the theme, the
  keyboard and the menu already. The tree's tooltip stays. Its port is
  `NodeDetailsView`, the lines made by `core/inspect.ts`'s
  `detailSections`.
- **The render tree** (the title's switch, `twk.inspector.showRenderTree` /
  `showWidgetTree`, the context key `twk.inspector.render`): the tree
  view shows the widgets' elements (`ext.twk.tree`) or the app's render
  objects (`tree=render`, whose nodes carry the `element` they are of,
  where the elements' carry the `render` object), as `twk inspect`'s `t`.
  The switch selects the counterpart of the node selected (`counterpartOf`:
  an element's render object, the nearest below it where it has none of
  its own; a render object's element), outlined and shown in the node view;
  where there is none (the render root) nothing is selected. Following
  (`twk.treeChanged`), selecting by hand, the outline and the node view
  work as in the other tree. A pick selects the render object of the
  widget picked (`ext.twk.properties` of the element `ext.twk.select`
  gave) and opens the widget's code all the same, from the element tree
  asked for it. A render object has no widget: **Go to** is not in its
  menu, and the commands refuse, saying so. The tree shown is kept for
  the next app (a restart); the view's description says `render tree`.
- **Debug aids** (the view's title): the frame overlay, the repaint
  rainbow, the relayout highlight, the overflow marker and the log console, a pick of several
  as the app has them; kept for the terminal, and given again to the
  next app in it (a restart).

The cost: off (the default, and whenever the view is not on the screen)
`treeEvents` is a test of a flag per frame; measured on a debug JIT of
an app that rebuilds one row of 20 and of 200 every frame (twk_test's
tester, 1000 frames each, three rounds; a scratch program, not kept):
off 27-33 µs and 159-164 µs a frame, on without a client 25-32 µs and
160-161 µs, on with the post's JSON 28-30 µs and 160-161 µs, the same
within the noise. What following costs the app is the tree asked for:
`ext.twk.tree` took 0.2 ms for the 20 rows (6.8 KB of JSON) and 1.5 ms
for the 200 (57 KB), at most four times a second. A place of the code
costs nothing while the app runs: the first "go to" read the classes and
the builds' scripts in 150 ms (the counter's tree, 18 nodes, in the
unit test on twk), the next in 6 ms. The frame benchmark (`bench`) is of
twk_core's frames, which the inspector does not change.

Tests (unit, under node):

- `core/inspect.test.ts` (6): the tree read, the render tree and the
  counterparts, a node's fields, a version
  or a shape it doesn't read refused, the select, flags and pick answers,
  what a tree item says, the toggles' items; and the node view's
  answers (properties, layout: read, refused, constraints as text, the
  lines laid out). `core/source_find.test.ts`
  (6): the builds above an element and its place among what each made
  (a child passed through a build, a build that makes none of the type,
  a component made by the build above it), comments (nested), strings
  (raw, triple) blanked, the calls in their forms and in a range, lines
  and token positions, the call picked. `webview/pick.test.ts` (the
  cell's and the cursor's arithmetic), `protocol.test.ts` (the `pick` and
  `picked` messages).
- `app/inspector.test.ts`, over a fake app, view, opener, pick button,
  notice and clock, the terminals real over fake views: the tree of an
  app connected, none once it went away; followed only while on the
  screen, three events in a gap one asking; a binding after the VM
  service; no frame yet; a reload's tree and code asked again; go to
  source and to a build through a fake VM service (a `package:` URI
  resolved, the classes read once); a node selected by hand outlined and
  nothing opened; the pick mode: on (`selectMany`), two picks each
  revealed, outlined and opened with the focus kept, on again doing
  nothing, off (the app's pick, its outline and the selection gone, the
  button shown on and off); Escape told by the app; the terminal's picks
  (inline), `cursorY` passed, picking on until Escape, off by the button;
  ended with its app, armed again for a restart's once bound, forgotten
  with its terminal closed; a widget made in no build found: the build
  above opened and why said, none found said; a pick in another app's
  terminal; the aids given again after a restart; the render tree: the
  switch selecting the counterpart each way (none for the render root),
  followed, outlined, no code for a render object, a pick selecting the
  render object and opening the widget's code; an answer it can't
  read said in the view; the node view: a node selected or picked shown
  with its layout, replaced, asked again on a tree, cleared with none
  selected, with the pick mode off and with the app; an element with no
  render object, a node gone. `core/hot.test.ts` also covers what the app posts
  and reloads passed on and the calls in the binding's isolate, and
  `app/hot_apps.test.ts` a run's, a debug session's and its restart's
  connections told.
- `app/inspector_twk.test.ts` (2): a twk app written in the test in
  `packages/twk/.dart_tool/twk_vscode_unit/` (git ignores it), run by
  `HotApps` over core's `HotRun` (`dart run`, its VM service) in a
  terminal over a fake view (about 9 s): the tree as twk gives it, an Up
  key's change seen through `twk.treeChanged` alone, where three widgets
  were made (a `Text` passed through a `StatelessWidget`'s `child`, the
  one after it, a `Padding` in that widget's build) and the state's build
  at its name, twk's own `KeyBindings` build in `packages/twk/lib`, a pick
  made by an SGR press on the app's screen, a hot reload that moves the
  lines (the new place found), and a restart whose app gets the overlay
  again and is followed; the pick mode on that app: the pick opened where
  the widget was made, a second press picking again (`selectMany`), off
  leaving the app's `select` false. And (about 3 s) an inline app below
  three lines of a shell's in a terminal over a headless xterm.js
  (`headless_view.ts`): its click, with the cursor's row as the webview
  takes it, picks the Text it is on.
- twk: `service_extensions_test.dart`: `ext.twk.select` with `cursorY` in
  the inline mode, by `Presenter.cursorRow` (and a `cursorY` that is no
  int refused); `selectMany`: two presses posted, the outline following
  the mouse between them, the mouse reported throughout, a press whose
  release was not reported picking too, Escape while held ending it, set
  off picking no more. twk_core's `inline_app_test.dart`: the cursor's row
  finds the region on the screen as it grows into the scrollback, and
  after text on the cursor line.

In VS Code (`extension.test.ts`, the view shown in Run and Debug):
Run: the counter's tree with `Counter` built by `_CounterState`; Up, and
the tree's `Count: 1` by the event; the Box selected by hand, outlined
on the screen (the webview's snapshot tells the cells of a background of
their own) and nothing opened; the pick mode on, a pick by an SGR press
on the counter's cell of the real webview (in pixels, the middle of the
cell, where the app has SGR-Pixels on, mode 1016, as twk does where the
view tells a cell's size, by default: the test asks the view the mode
and the size, DECRQM and `CSI 16 t`): the Text selected in the
TreeView, the scratch copy shown at `Text.rich(`, the Text outlined in
place of the Box; a second press on the border: its `_DecoratedBox`,
made in `layout/box.dart`; off: the outline gone from the screen, the TreeView selecting
nothing, the app's `select` false; "Go to Where the Widget Was Made" from
the tree at `Text.rich(`, "Go to the Build Method" at `build(`; the
overlay on (its `median` drawn) and off; a save's reload, the tree's
`Clicks: 1`; q, the view saying no app runs. Debug under Dart-Code: the
same tree, followed, two picks opened, off and the outline gone, over
the extension's own connection, and gone with the stop button; a test
of that block that fails stops the session it left, so the next starts
its own.

Not done: a person using it; a real click in the webview (the tests
type the SGR press the click would send, in cells or pixels as xterm.js
would; the webview's own pick, for
the inline mode, is tested in its parts: the cell's and the cursor's
arithmetic, the messages, the view's port, and against twk over a
headless xterm.js, not clicked in a real webview); the render tree
in a real VS Code (its unit tests run over fakes, not against twk's
answer); the node view in a real
VS Code (`npm test`: `extension.test.ts` does not open it).

## 2e. The sequence log, recording and replay

Part 0 says what they do for the person; here, how, and their tests.

**The decoder** (`core/sequences.ts`) cuts the bytes into text runs
(UTF-8, a character cut between reads put together), C0 controls and the
escape sequences of ECMA-48 as xterm.js parses them: ESC with
intermediates and a final byte, SS3, CSI (a private prefix `?`, `<`,
`=` or `>`, parameters, intermediates, the final byte), OSC up to BEL or
ST, DCS, APC, PM and SOS up to ST (tmux's passthrough whole, its doubled
ESCs inside). Of what the app writes a sequence cut off at the end of a
read waits for the next, as twk_test's `Vt` and xterm.js wait; of what
the terminal sends each read is whole (a lone ESC is the Escape key, `CSI
M` and three bytes an X10 mouse report). Each piece is named twice over:
as the app wrote it (`describeOutput`: the CSIs twk and the probe write,
SGR's attributes and colors, DEC modes by name, OSC by number, sixel,
kitty graphics, the queries) and as the terminal sent it (`describeInput`:
keys with their modifiers in xterm's and kitty's encodings, SGR and X10
mouse reports, focus, bracketed paste, and the answers: DA1, DA2, DECRPM,
CPR, kitty's flags, the cell size, OSC 4/10/11, XTVERSION, DECRQSS). It
is its own decoder, not a port: twk_test's `Vt` is an emulator, whose
parsing is bound up with the screen it keeps, and twk_core's trace
format (`trace.dart`) is raw bytes with times, which this reads as it
reads the wire. Where the two meet, a frame, it is held to twk_dev's
`screenFrames` (below).

**The log** (`core/seqlog.ts`) makes an entry of each piece, with its
time and direction, and of each synchronized update a frame entry holding
its own, its time its beginning (a frame is held until its update ends,
however many reads it takes). Each terminal's traffic is kept as bytes
from its start (`Traffic` in `app/log_panel.ts`, 4 MB at most, the oldest
dropped), so a log opened later begins with the probe; nothing is
decoded until a log is opened. `LogPanel` sends the webview everything
kept when it says `ready` (its first, or a webview that loaded again),
then what comes at most every 100 ms; the webview filters, pauses, opens
frames and tells back what it shows (`shown`, which the VS Code test
reads).

**Recording** (`app/recording.ts`, `core/cast.ts`): `CastWriter` is
cast.dart's, line for line: the header in `toJson`'s order with
`idle_time_limit` written as Dart writes a double (`2.0`), events as
`[1.234567, "o", "..."]` with Dart's `jsonEncode` escapes (JSON.stringify
writes the same: `\u001b`, `\b`, `\t`, `\n`, `\f`, `\r` and nothing else
escaped), output and input each a UTF-8 stream (a malformed byte U+FFFD
as Dart's decoder makes it), an empty read no event, a resize always one,
pauses cut. A recording begun on the alternate screen begins with `CSI ?
1049 h`, `CSI H`, `CSI 2 J`, written with the first output, and the
app's `redraw` (its run's or its debug session's `ext.twk.reassemble`)
paints the rest.

**Replay** (`app/player.ts`): `castSteps` cuts the output into steps as
`screenFrames` cuts frames (the synchronized updates followed through the
decoder, a sequence cut between events too), a resize carried with the
step after it; a step at its time on the `Clock`, the next once the view
parsed it; back is RIS and the steps before at once.

**Markers** (`castMarkers`, `markerLabel` in `core/cast.ts`; `twk.addMarker`):
an `m` event is a place to go to, as in `twk play` (packages/twk_dev's
play.dart, doc/record-play.md). Each step records `end`, how many events it
has taken in; a marker is *at* the number of steps that end before it, so
several can stand on one step, one at the start (at 0) and one after the
last. `]` and `[` (and the bar's buttons, the player's `nextMarker` and
`previousMarker` controls) go by marker *index*, each marker a stop: paused,
`seek(at)`, with a pin on the index so that the markers on one step are told
apart while the screen stays; any other move (a frame, play, restart) drops
the pin, and the markers reached are those at or before the screen. None
before the first or after the last leaves the screen where it is. A click on
the track's tick is the `marker` message (its index from 1), `onMarker`, and
`Player.goToMarker`. `PlayerState` carries `markers` (labels cut by
`markerLabel` as the status line of `twk play` cuts them: control characters
blanked, 40 characters) and `marker` (reached) only for a recording that has
markers. The labels come from a file: the webview sets them as text and as
a `title`, never as HTML. `twk.addMarker` (enabled while `twk.recording`)
leaves `marker <n>` in the active terminal's recording
(`Recording.mark()`, written after the preamble), as `twk record
--marker-key` labels them.

**Replay input** (`core/replay_input.ts`, `app/replay_input.ts`,
`vscode/extension.ts`'s `twk.replayInput`): `replaySteps` makes of a recording's
`i` events the keys to type, each at its time (`ReplayStep`, as twk_dev's), the
answers told from keys by `InputSplitter`'s shapes over core's
`SequenceReader`, the app's `CSI 6 n` queries counted from the `o` events. A
control inside a CSI, which the reader puts before it, is typed with its CSI
as the bytes were; the other tokens of the event are told as usual. The
replay's listener is disposed at its end, at a new replay and at deactivate
(no word to a closing window).
`InputReplay` (app) types a step into an `InputTarget` (`TwkTerminal.type`: the
sequence log and a recording of that terminal see the keys as typed ones, the
app gets them through its shell) on the `Clock`, either each at its recorded
time counted from the recording's first output and from the moment it began
(so a late timer, or a `step()` taken ahead, moves no other step), or one on
`step()`; it ends `done`, `stopped`, `the terminal was
closed` or `the app went away`. The command takes the file and the mode as
arguments (a test and the bar's button pass them), asks for them otherwise;
the status bar item and the context `twk.replayingInput` follow its state.
The bar's **Keys** is the player's `input` control, passed on as
`onDidAskInput` like Test.

**A test of a recording** (`app/cast_test.ts`, `twk.testFromCast`): the
replay bar's **Test** button (the player's `test` control, which it only
passes on as `onDidAskTest`) and the explorer's menu on a `.cast` run the
one command, which asks `twk test-from-cast <file>` of `runTwk` (the same
`twk.command`, process group, deadline of 2 minutes and Cancel as the tapes'
and the doctor), in the recording's project (the nearest `pubspec.yaml`:
the command copies the recording to that project's `test/` and writes
`test/<name>_test.dart`). There is no generator in TypeScript: the checks
are twk_dev's `castTestSource` (a line of the screen at each marker of the
recording, the last screen where there are none), so a replay stopped at a
frame does not choose the frame checked; the command has no option for one.
`CastTests` reads `wrote <test> and <cast>` from its output, anything else
it said (the notes) is shown as a warning, and the test is opened. The
command then runs the test once to write its screen files and ends with 1
where the project has no twk_test dev dependency or that run fails, the
test left: the result has the test and, as `goldens`, why its screen files
were not written, which the warning shows in place of the notes; only
where it said no `wrote` is it an error (`error`). Tests:
`cast_test.test.ts` over a fake process (the arguments, the directory, the
files, why none, the test without its screen files), the player's and the
protocol's control; in the real VS Code suite "a test made of a recording"
(the command, and the bar's control, in a project of its own without
twk_test: the test opened, its screen files' note).

**The golden** `packages/twk_dev/test/cast.golden.json` (made by running
cast.dart on its inputs): what a `CastWriter` writes for a header and
events given as microseconds and hex bytes (a session with a pause cut,
UTF-8 cut and malformed, what JSON escapes, no idle limit), what
`Cast.parse` reads of a file or the message it throws (fields of the
wrong kind left out, each refusal), and the frames `screenFrames` shows of
a file (number, time, size, rows). twk_dev's `cast_golden_test.dart`
holds cast.dart and screenFrames to it, the extension's
`cast_golden.test.ts` core/cast.ts, its reader, writer and steps, the
steps played into a headless xterm.js against `Vt`'s rows.

Tests (unit):

- `core/sequences.test.ts` (8): each kind cut; a sequence and a character
  cut between reads; tmux's passthrough; the names of what an app writes
  (cursor, erase, REP, SGR in its forms, the DEC modes, the queries, OSC
  2/8/9;4/11/22/52/777, sixel, kitty graphics) and of what the terminal
  sends (keys in xterm's, SS3 and kitty's encodings, paste, SGR and X10
  mouse, DECRPM, DA1, CPR, the cell size, OSC 11, XTVERSION); where an
  update begins and ends; the bytes shown.
- `core/seqlog.test.ts` (3): entries, a frame of an update with its own
  and its summary, one across reads, the limits.
- `core/seqlog_save.test.ts` (7): the text rows as `twk decode` lays them out,
  the filter (direction, text runs, word, a frame's matching rows), controls
  blanked; the asciicast (header, `o`/`i`/`m` at their times, read by
  `parseCast`, decoded again into the same entries, a direction left out, a
  character cut between reads); in `log_panel.test.ts` the panel's text and
  cast, the webview's filter, Clear, the Save button.
- `app/log_panel.test.ts` (6, with `screens`): nothing sent before
  `ready`, then all, then at most every 100 ms; the extension's lines and
  the sizes as notes; clear; a webview loaded again; the terminal's end;
  a screen followed from its start, its log opened later beginning with
  that; one panel per screen; the active screen; the screen's text.
- `app/recording.test.ts` (5): the header, output, input and sizes at
  their times, a pause cut; begun on the alternate screen; one at a time,
  the title; ended by the terminal's end; a sink that fails.
- `app/player.test.ts` (4 + 4 with markers: the labels, `]` and `[` through
  every stop, the bar's and the track's moves, paused from playing): at its size, each frame at its time, the idle
  limit, the bar's state; pause, on, back, from the start by the bar and
  by keys, the replay's answers going nowhere; to its end and again; a
  view that came back empty.
- `app/record_twk.test.ts` (1, about 4 s): packages/twk's
  `example/counter.dart` run by `HotApps` over core's `HotRun` in a
  terminal over a headless xterm.js, recorded from the middle of its
  session with its redraw, Up twice: twk_test's `screenFrames` (a Dart
  program run in the test) shows the file's frames, the first a whole
  screen, nothing its emulator does not know; the player shows the same
  frames at the same times, each screen row for row the same as `Vt`'s;
  the log names the frames, the keys and the alternate screen left. The
  counter writes each frame in one event, so the golden is what holds that
  the steps follow synchronized updates.
- `core/replay_input.test.ts` (9): a control inside a CSI with the answers of its event; the answers left out of an event that holds
  both (DA1/DA2, DECRPM, kitty flags, DSR, size, OSC, DCS, APC); every key kept
  (cursor, tilde, kitty, SS3, focus, the mouse, Alt); a cursor position told
  from the modified F3 (asked or not, one answer for one query, a query cut
  between writes, `CSI ? r;c R`, a key giving the queries up); a sequence cut
  between events; what waits at the end is keys; a paste whole; which keys the
  app reacted to; a recording without keys.
- `app/replay_input.test.ts` (8, on a fake clock): the keys at their times
  from the first output, no drift after a late timer or a step taken ahead, a step each time asked and none by
  itself, a step taken early in a timed replay, stopped, ended by the terminal
  closing and by the app going away, a recording without keys.
- `protocol.test.ts` and `webview_view.test.ts`: the player's and the
  log's messages, the bar's controls, `isActive`.

In VS Code (`extension.test.ts`, "the sequence log, recording and
replay, the screen copied"): the counter run; twk: Show the Sequence Log;
its webview's rows (`shown`) with `key Up` and the app's `text "1"` after
it; the log beginning with the app's start (`DECSET 1049`, a frame, the
probe's DA1 and the webview's answer); twk: Copy the Screen, the
clipboard's text the screen's (`│ Count: 1 │`); twk: Save the Sequence Log to a text file and to a `.cast` (the key and the app's output in them; not run by the author); twk: Record to a file,
the title `● recording`, Up, twk: Stop Recording, the header as cast.dart
writes it, the key in it; q; twk: Play: the replay's terminal at the
recording's size, played to its end on the alternate screen
(`Count: 2`), a frame back (`Count: 1`) and on; the screen of the replay
copied; "types the keys of that recording into a new run of the app" (not
run by the author): the counter run again, `twk.replayInput` of the file in
`steps` (nothing typed, `Count: 1` after `twk.replayInputStep`, ended `done`),
in `timed` (`Count: 2` by itself), a stop, and ended by the terminal closing.

Not done: a person using it; the Save… button clicked and the save dialog (the test passes the file); the log's filter, pause and frames opened
are the webview's, run in VS Code but not driven by a test (the test
reads what it shows); the bar's buttons clicked (the test sends their
messages); a recording with Dart-Code's debug session (its redraw is
`HotApp.redraw`, the same as a run's, run in the inspector's tests); a
replay of `twk tape`'s or `twk record`'s files in VS Code (the golden and
the counter's recording are of the same format).

### The trace viewer

twk_driver's trace (`packages/twk_driver/DESIGN.md` part 8) is read here from
the two files it writes beside each other: `<name>.cast` (asciicast v2: one
output event for each frame's bytes, a marker for each step) and
`<name>.trace.jsonl` (header, frame, step and tree lines). twk: Open a Driver
Trace (`twk.openTrace`) opens one in an editor tab beside the editor, from
the explorer's menu on a `.trace.jsonl`, from an Open Trace lens over each
`driverTest(` of a `*_test.dart` file (a pick of the traces kept under
`.dart_tool/twk_test/traces`, the newest first: the trace is named by the
program and the process, not by the test, so a lens cannot tell which is its
test's), or from a click on a path in a terminal's output (the failure report
of twk_test's `driverTest` names both files; a path in Dart-Code's test
results is not a terminal link, so there the explorer or the pick serves).

- **Layers.** `core/trace.ts` (pure) reads the lines and makes of them the
  rows of the list, the cast events each screen is replayed to
  (`eventOfFrame`: a frame ends in the cast event the frames table names;
  one the table lacks is the last before it), the facts of a step, the tree
  it ended with (a step that kept none saw the last kept) and the sequences
  it wrote (core/seqlog.ts's `SequenceLog` over the output events from its
  marker to its last frame, laid out as `twk decode`). `app/trace_viewer.ts`
  sends them over a `WebviewPanelPort` once the page is up, and the detail of
  a step when it is selected; `webview/trace.ts` is the page.
- **The page** has the steps in a list (passed, failed; the first that failed
  selected), the screen of the step drawn by xterm.js (reset, and the cast's
  output and resizes up to the event) as before it, after it or at one of the
  frames it drew, the step's target cells outlined over it (the `shown`
  rectangle of the step's `target`), and the tabs facts, tree, log and
  sequences. It does not use the replay player: that one plays a recording in
  a terminal of its own with a bar, where here a place in the cast is chosen
  by a step, and the screens of before and after are one click apart.
- **Tests** (`core/trace.test.ts`, `app/trace_viewer.test.ts`,
  `webview/trace_protocol.test.ts`, over a trace written by hand in
  `trace_fixture.ts`, the shape of `TraceRecorder`'s): the lines by type and
  a file with no header refused saying the line; the cast event of each frame;
  the screens of a step replayed in a headless xterm (`Count: 0` before,
  `Count: 1` after); the facts, tree and sequences of a failed step; the
  viewer's messages over a fake panel; the protocol's checks. Not done: the
  page in VS Code, the outline's place over the cells (it is measured from
  xterm.js's `.xterm-screen`), a terminal link clicked.

## 2e'. The app's log

What `twk logs` does (twk_dev's `lib/src/logs.dart`), in the editor.

**The protocol** is twk_core's, not the extension's (`LogSink.serve` in
`lib/src/log.dart`, `LogServer` in `lib/src/platform/log_server.dart`):
the address file `<project>/.dart_tool/twk/logs` holds the place
(`unix:<path>` or `tcp:<host>:<port>`) and the token on two lines
(`core/app_log.ts` `parseAddressFile`, as `address.ts` reads TWK_SHELL); a
client sends the token and a line feed and gets the records kept, one
line of JSON each (`LogRecord.toJson`: `time` in local time ISO 8601,
`level`, `message`, and `error` and `stack` as text where there are),
then each record as it is added. The aid `logs` is what makes an app
serve it (`TwkApp.serveLogs`), and the extension's switches already set
it in the welcome's `TWK_DEBUG` (part 4, item 2).

**Choices.**

- *Reuse.* twk_dev's `formatRecord` writes a record as ANSI text for a
  terminal; the panel needs the parts (a coloured level, a stack that
  can be clicked), so the extension reads the JSON itself
  (`parseRecord`, `formatTime` as `LogRecord.formatTime`) and reuses
  the shape of the sequence log's panel (the panel port, the 100 ms
  batching, `ready` then everything, `shown` for the tests) rather than
  its code.
- *One panel for all apps*, with a choice of the app, not one per
  terminal as the sequence log's: a log is read across a restart and
  between a server and its client, and a panel for each would
  have to be found again. Rows are kept in `AppLogs`, not the
  webview, so a closed panel loses nothing.
- *Followed per terminal, not per run.* The address file is the
  project's and one app writes it at a time, so a follower
  (`LogFollower`) per twk terminal polls it every 200 ms, as `twk logs`
  does, connects to the address it holds, and on the app's end waits for
  an address it has not used (a stale file left by an app that was killed
  is tried and refused, then tried again each time the poll finds it). A
  hot restart or a debug restart is the next app of the same terminal.
- *Started by the VM service connection* (`HotApps.onApp`, the same
  moment the inspector attaches), when the aid `logs` is on in the
  settings; the project is the app's (`Hot.project`).
- *Stack frames.* The VM's lines (`#0 f (file:///x.dart:3:4)`, `package:`
  ones too) and package:stack_trace's (`package:a/b.dart 3:4  f`) are
  parsed; a `package:` frame is resolved through the project's
  `package_config.json` (the nearest above, a workspace's included) and
  opens by `SourceOpener`, the inspector's. `dart:` frames and lines with
  no place are shown, not links. The webview asks to open `(row, frame)`
  and the extension holds the places, so a message from the page cannot
  name a file.

**Tests.** `core/app_log.test.ts` (the address file, the record and a line
that is none, frames of both formats, the package configuration relative,
absolute and unknown, the filter), `core/log_follow.test.ts` (the follower
on fakes and a fake clock: wait, connect, lines, the next app, a refused
address, dispose also while connecting; node's endpoints on a real file
and a real Unix socket: the token first, lines cut between reads, a
refused connection), `webview/app_logs_protocol.test.ts`,
`app/app_logs.test.ts` (the aid, one follow per terminal, rows with
levels, error, stack and notes, restart and close, two apps of one name,
frames opened, a workspace's package configuration, the 5000 bound, the
panel: nothing before `ready`, batching, apps, clear, a second `ready`)
and `app/app_logs_twk.test.ts`, against a real Dart app serving its log
with `LogSink.serve` in a project of its own (`dart` with the
workspace's package configuration): its kept record, the ones added with
error and stack, a `package:twk_core` frame opened at its file, the end,
and the next app of the terminal.

**In VS Code, not tested** (`npm test` is in no gate, and no test of it
was added): that the page loads under the webview's content security
policy and draws (the levels' colours, the stack's links), the filter,
pause and clear buttons, a click on a frame opening the editor at the
line, `twk.showAppLogs` from the palette, and the aid switched on in
settings reaching a real run or debug session. The unit tests send the
messages the page sends and check the extension's side; the page itself
(`webview/app_logs.ts`) is DOM code run in no test, as the sequence
log's is.

## 3. What a terminal can declare, and what the extension can emulate

twk decides what a terminal can do from three things only
(`Terminal._probe` in `terminal.dart`): the link's environment and what
the terminal declares (both in a shell's welcome), and the answers to
the queries the app writes first. The extension holds all three: the
capabilities chosen (`core/capabilities.ts`) make the environment
(`environmentOf`) and the welcome's `declares` (`declarationOf`), and
tell the webview what to answer and emulate (`answersOf`, an `answers`
message as each app is taken), which `webview/answers.ts` does with
handlers on xterm.js's parser, a query denied never reaching xterm.js's
own (answered "not recognised", DECRQM, or not at all).

**What a terminal declares** (part 4, item 3): `declares` in the
welcome, `{"notifications", "progressReports", "pointerShapes",
"repeatChar", "graphics"}`, each only where declared (twk_core's
`TerminalDeclaration`, `link.dart`; the golden of the wire has it). A
link whose terminal declares is a `DeclaringLink` (`SocketLink`; a
`TerminalShell` passes its own link's on); the probe takes each declared
one over its guess, the rest guessed by the environment, so a real
terminal, which declares nothing, is guessed by the environment alone.
Under what the app asks itself (`TerminalOptions.graphics`), and
declaring the images, the kitty and XTVERSION graphics queries are not
sent. The twk terminal declares all of them, being sure of itself.

What xterm.js 6.0 itself answers (headless, each query alone): DECRQM 2026
set; 2027, 2048, 69, 2031 and BDSM not recognised; DA1 `?1;2c` (no
sixel); CPR after U+2500: column 2 (ambiguous width 1); nothing to
`CSI ? u` (kitty keyboard), kitty's graphics query (no APC handler: the
query is dropped, which twk takes as no), XTVERSION, `CSI 16 t` (dropped
before any handler sees it unless `windowOptions.getCellSizePixels`),
OSC 10/11/4. In the webview it answers OSC 10 and 11 too (the VS Code
test). It does REP.

The switches, each held to what twk finds by a twk app in the unit tests
(`twk_probe.test.ts`, above):

| switch | how | twk finds |
|---|---|---|
| colors: 24-bit, 256, 16, none | environment (`COLORTERM`, `TERM`, `NO_COLOR`) | trueColor, ansi256, ansi16, none |
| answers off (`no answers`) | DECRQM denied "not recognised", OSC 10/11/4 queries and DA1 dropped, nothing of the webview's | answered false (after the probe's timeout) |
| synchronized output off | DECRQM 2026 "not recognised" | sync off |
| kitty keyboard | the webview answers `CSI ? u` with the flags in force, keeps the flags pushed, popped and set (`CSI > u`, `CSI < u`, `CSI = u`), one stack per screen, and encodes keys as the flags ask, all five (`core/kitty_keyboard.ts`; the flags told back are those pushed, masked to 31). 1, disambiguation (what twk pushes): Escape, Ctrl and Alt keys, modified Enter, Tab and Backspace as `CSI code ; mods u`, by the key's place for letters and digits (a layout does not change the code unless 4 is on), and F13 to F24 (57376 and on); 2, event types: `:2` a repeat and `:3` a release after the modifiers (`CSI 97 ; 5:3 u`; the legacy forms `CSI 1 ; 1:3 A`, `CSI 3 ; 1:2 ~`, a press of those left to xterm.js, which sends the same), the text keys released as `CSI u` and repeated as their text, Enter, Tab and Backspace never released without 8, and without 2 a repeat a press and a release nothing (the page's `keydown`/`repeat`/`keyup`); 4, alternate keys: `CSI code : shifted : base u`, the code the layout's lower case (`1089` for `с`), the shifted key where Shift is held, the base layout key (a US layout's, from `KeyboardEvent.code`) where it differs, as `CSI 1089::99;5u`; macOS Option's letters stay by place; 8, all keys: text, Enter, Tab and Backspace as `CSI u`, the modifier keys alone (57441 to 57453, AltGr 57453, the modifier in the press's own field), lock, Print Screen, Pause, Menu and some media keys, the keypad's own codes (57399 and on, by `location` 3; Num Lock off by what the key does), Caps Lock and Num Lock among the modifiers (64, 128); 16, associated text, with 8: the code points the key typed after the modifiers (`CSI 97 ; 2 ; 65 u`), for a press and a repeat of text without Ctrl or Alt. Meta (Cmd) and a key in an input method's composition are left to VS Code and xterm.js | kittyKeyboard, flags 1; the keys read back as Escape, Ctrl+C, Alt+X, Shift+Enter, Ctrl+Q; and with all flags pushed the text, its release, Enter, an arrow's release and a shortcut read back (`twk_probe.test.ts`) |
| images: none, sixel, iTerm2 | declared; shown by `@xterm/addon-image` 0.9.0 (sixel and IIP; the page's CSP allows its WebAssembly and blob: images) | graphics none, sixel, iterm2 |
| cell size | `CSI 16 t` answered with the screen element's size per cell | 9x18 (the test's), 0x0 off |
| notifications | declared `osc777`, else `none`; OSC 777 `notify` shown as VS Code's notification | osc777 / none |
| progress | declared; OSC 9;4 shown in a status bar item of the terminal's (`$(loading~spin) counter.dart 40%`), taken away as its app goes | progressReports |
| pointer shapes | declared; OSC 22 sets the CSS cursor over the terminal | pointerShapes |
| REP | declared (xterm.js does it) | repeatChar |
| links | OSC 8 left to xterm.js, a click opened by VS Code (http, https, mailto only); off, dropped: the text alone | (twk writes them without asking) |
| clipboard | OSC 52 put on VS Code's clipboard (never read: a query is dropped); off, dropped | (twk writes it without asking) |

XTVERSION is answered `twk-vscode(0.0.1)` wherever the terminal answers:
none of the names twk knows a terminal by. Offered, and why not:

- **kitty's graphics protocol**: `@xterm/addon-image` has it only in its
  0.10 betas (still "WIP" in its README), which need xterm.js 6.1's
  betas; 0.9.0, the release for xterm.js 6.0.0, shows sixel and iTerm2's
  inline images. The images switch has none, sixel and iTerm2.
- **Ambiguous width 2**: xterm.js's Unicode API registers a provider of
  its own (`wcwidth` and `charProperties` for every code point), but
  gives no way to wrap its own: one that made only the ambiguous ones
  wide would need all of Unicode's width tables in the webview. Not done.
- **Bidi**: xterm.js reorders nothing and doesn't know BDSM, so the only
  true answer is what twk finds anyway (the app orders right-to-left
  text); a terminal that reorders can't be emulated. Not offered.
- **Graphemes (2027), in-band resize (2048), margins (69), color scheme
  reports (2031) on**: an answer alone would draw wrong cells; xterm.js
  has none of them.

Per capability (`TerminalInfo`, `TerminalCaps`), what else there is:

- **Screen reader** (`TWK_SCREEN_READER`) and `TWK_DEBUG`: the link's
  over the process's (part 4, item 2): a switch, for any app.
- **Size**: fixed sizes and resizes (settings; the size frame).

What the repository offers for the wished features:

- **Record/replay**: the terminal writes the asciicast `twk record`
  writes, without a pseudo-terminal, held to twk_dev's golden, and plays
  one back in a webview of its own (part 2e).
- **Sequence log**: of the terminal's own traffic (part 2e).
  `TWK_TRACE_INPUT`/`TWK_TRACE_OUTPUT` work over a shell's socket too
  (`openOwnOrShell` opens it as the process's terminal, by reading the
  code; not run); `twk_test`'s `Vt` is a strict oracle that fails on
  sequences it doesn't know; `twk_term`'s emulator a permissive one.
- **Widget tree, cell inspector, overlay**: `ext.twk.tree`, `properties`,
  `layout`, `select` (cell to element path), `highlight`, `flags`
  (`overlay`, the frame overlay; `console`, `rainbow`, `relayout`, `overflow`, `keys`,
  `select`, `treeEvents`; `overflow` is read where the app reports it, a twk before it answers
  without it, and the toggle is then left out), `reassemble`, `log`; `twk inspect` shows them
  in a terminal. The inspector (part 2d) takes them over the extension's
  own VM service connection, as Dart's debug adapter doesn't pass
  Extension events on (`handleExtensionEvent` does nothing in
  `dart.dart`). Left: a cell's colors and attributes are xterm.js's
  buffer's (`getCell`), in the webview, and no view shows them.

## 4. What the extension needs of twk

1. **The shell's address by environment.**
   `TWK_SHELL=unix:<path>#<token>` (or `tcp:<host>:<port>#<token>`, the
   token after the last `#`: `LocalAddress.toVariable`, `fromVariable`,
   `LocalAddress.shellVariable`), read by `SocketLink.toShell` from the
   environment `Terminal.open` passes down (`openForProcess`,
   `openOwnOrShell`), before the address file. Set, it is the only shell
   looked for: a value of no such form, or an address nobody listens at,
   is a `TerminalException` saying so (the token never in it), and plain
   output where stdout is no terminal, as with no shell; the project's
   file is not read, so an app given a terminal never lands in another
   one. Empty is unset. Tests in twk_core's `socket_test.dart` (an app
   in a process of its own takes the named shell over the project's,
   none where nobody listens, a value of no such form, empty, and
   `openOwnOrShell` reading the environment it is given only) and
   `socket_wire_test.dart` (the form, the same strings as the extension's
   `address.test.ts`).
2. **`TWK_SCREEN_READER` and `TWK_DEBUG` from the link's environment
   too.** The rule, stated where it is read
   (`TerminalInfo.settings`, `TwkApp.new`, `AppBinding.new`, `runApp`):
   - A `Terminal` of the process's (`Terminal.open`: its own terminal,
     or the `twk shell` it found by `TWK_SHELL` or the project's file;
     `Terminal.connect`) keeps of its link's environment
     `TWK_SCREEN_READER` and `TWK_DEBUG`, where it sets them, empty
     too, as `TerminalInfo.settings` (`TerminalInfo.settingNames`). A
     terminal over a link of the program's own (`Terminal.overLink`: an
     SSH session, a browser's xterm.js) keeps none: its far end is not
     the app's to obey. The rest of the link's environment (`TWK_LOG`, a
     file to write, and `TWK_EDITOR`, a command to run, among it) is
     never read as the app's settings.
   - `TwkApp(environment:)` not given: the process's environment, in
     which the terminal's settings take the place of the process's
     values, variable by variable (the link's wins, so a terminal can
     turn the aids off too, with an empty `TWK_DEBUG`).
     `TwkApp.environment` is that map, so `AppBinding` (the screen
     reader, `DebugAids`, the editor) reads the same. Given, it is the
     whole of it: a test's `const {}`, and twk_ssh's `serveSsh`, which
     gives `const {}` so that neither the server's process nor a client
     switches the aids (its terminal is over a link too, so a client's
     would not count anyway). On the process's own terminal the link's
     environment is the process's, so the merge changes nothing there.
   - `runApp(screenReader:)` not given: the binding's to say, from that
     map. The screen is chosen before the terminal opens, by the
     process's environment, so a terminal that turns the screen reader
     on has the app read out on the alternate screen.

   Tests: twk_core's `link_test.dart` (the settings of a terminal of
   the process's, none over a link), `socket_test.dart` (a shell's
   welcome reaching `TwkApp`, a given environment the whole of it),
   `app_test.dart` (the merge); twk's `binding_test.dart` (the binding
   and `runApp`); twk_ssh's `serve_test.dart` (a client's
   `TWK_SCREEN_READER`, `TWK_DEBUG`, `TWK_EDITOR` reach nothing, the
   app's environment empty); the extension's `switches.test.ts`,
   `shell.test.ts`, `terminals.test.ts`, and in VS Code the overlay and
   the screen reader switched on and off across hot restarts.
3. **Capabilities a terminal declares instead of twk guessing them from
   known terminal names.** The welcome's `declares`
   (`ShellFrame.welcome`, the golden's welcome frame), read by `SocketLink`
   into a `TerminalDeclaration` (`link.dart`: notifications, progress
   reports, pointer shapes, REP, images; each null where not declared),
   and passed on by a `TerminalShell` whose link declares
   (`DeclaringLink`). The probe takes each declared one over the guess by
   the environment (`notificationProtocolFor`, `progressReportsFor`,
   `pointerNamesFor`, REP's known terminals, `graphicsProtocolFor`),
   which stays for real terminals, as they declare nothing; a field of
   another type or value declares nothing (`fromJson`). Not an
   environment variable: the process's own environment is the app's, and
   a `TWK_CAPS` there would be the program's word, not the terminal's.
   `TerminalDeclaration` and `DeclaringLink` are not exported: only the
   socket link declares; a program's own link (twk_web's xterm.js) would
   need them in `twk_core.dart`. Tests: twk_core's `link_test.dart`
   (declared over the guess by `TERM=xterm-kitty`, some declared and the
   rest guessed, the images declared and so not asked, the app's options
   over it, the JSON both ways and the wrong kinds), `socket_test.dart` (a
   shell's welcome declaring reaches `TerminalInfo`, a wrong or absent one
   is guessed; a `TerminalShell` welcomes with its link's declaration and
   with no `declares` for none), `shell_wire_golden_test.dart` (the
   golden's welcome declares, and its conversations run over a `FakeLink`
   that declares as the golden says); the extension's `wire_golden.test.ts`
   (the golden's `declares` is what the `everything` preset declares,
   field by field and in order) and `twk_probe.test.ts`.
4. **A tree-changed event and where a widget was made**, part 2d.
   `ext.twk.flags` `treeEvents` (`DebugAids.treeEvents`, off by default):
   after each frame in which elements built (`BuildOwner.rebuilds`, which
   every change of the element tree is), at most once a frame, the binding
   posts `twk.treeChanged` (`version`, `rebuilds`); nothing for a frame
   that only laid out or painted. And an element's `build` in
   `ext.twk.tree` and `ext.twk.properties`: the type whose `build` makes
   its child (a stateless widget's, a stateful one's state's). twk keeps
   no creation locations: its widgets' constructors are `const` and run no
   code (a `StackTrace` there can't be taken, and a const one is made by
   the compiler), and `dart run` has no kernel transformer such as
   Flutter's track-widget-creation (the SDK's frontend has one, keyed to
   Flutter's own library). So the extension finds the place in the app's
   code (part 2d), at no cost to the app's frames. Tests in twk's
   `service_extensions_test.dart` (off by default, nothing posted; on, one
   event a frame that built, two changes before a frame one, a child
   replaced one more, none for a frame of paint alone, none once off; the
   `build` of a stateful and a stateless element, none for a leaf).
5. **A test of the wire from the outside.**
   `packages/twk_core/test/terminal/shell_wire.golden.json` describes
   protocol 1: every kind with its type and direction, each frame as hex
   (`type length payload`) beside what it says (JSON, text or bytes),
   and conversations (an app's visit, input out of raw mode, each
   refusal, a frame of no kind and one too long, a takeover; the app's
   end) as the frames sent and expected, the terminal's input and size,
   what it shows. twk_core's `shell_wire_golden_test.dart` holds `Wire`
   (its declarations read from `socket.dart`), `frame`, `FrameReader`,
   `TerminalShell` and `SocketLink` to it; the extension's
   `wire_golden.test.ts` holds `wire.ts` and `shell.ts` to it (the app's
   end is Dart's alone). The golden is twk_core's, as `socket.dart` is
   the wire's first statement, and in the repository both sides read. In
   `shell.ts`, as in `socket.dart`, a hello that is a JSON list is no
   hello (not an object), a hello naming no protocol is refused as of
   protocol `null`, and a hello that is not UTF-8 is no hello. A change to
   the wire is made in `socket.dart`, the golden and the extension
   together: each test fails without the others.
6. **A hot restart in the process** (part 2a): the binding's
   `ext.twk.teardown` (the app ended as by `quit`, `runApp` never
   returning) and twk's `platform/hot_restart.dart`, whose private
   `_restartBegin` and `_restartWith(main, args)` the extension calls by
   `evaluate` in the root isolate. In twk after 0.3.0; with an older one
   (no `ext.twk.teardown` among the binding's extensions) a restart is a
   new process. Tests: twk's `hot_reload_test.dart` (the teardown), the
   extension's `inspector_twk.test.ts` (a restart of a real twk app in the
   same process, the state new, the aids given again) and `hot.test.ts`
   (the steps and the falls back, over a fake VM service).

## 5. Scope

- **The twk terminal**: one panel per debug session (`TWK_SHELL`), a
  launch configuration (`"type": "twk"`, part 2), the code lenses "Run in
  twk Terminal" and "Debug in twk Terminal" over a twk app's `main`
  (`core/main_find.ts`: a top-level `main` in a file importing a twk
  package that calls `runApp(` or names `TwkApp`, found in the text with
  comments and strings blanked, no analysis server; a `main` that hands
  over to another file is not found; `twk.codeLens` turns them off; they
  stand beside Dart-Code's Run | Debug, which cannot tell a twk app).
  Theme: the terminal's colours are VS Code's terminal colours
  (`webview/theme.ts`: `terminal.background` and `foreground`, falling
  back to the editor's, the cursor, the selection, and the 16
  `terminal.ansi*`, read from the `--vscode-terminal-*` variables of the
  page; a colour VS Code leaves unset is xterm.js's own), taken again
  when VS Code sets the variables (a MutationObserver on the root
  element's style and class), and xterm.js answers the apps' OSC 10 and 11
  with that theme, so twk's light/dark detection sees the real background;
  the extension answers nothing itself. Unit tests of the mapping
  (`theme.test.ts`); the answer changing with the colour theme is a test in
  VS Code (not run in the tests of the commit that added it).
  The status bar item of the active terminal (`twk 44x7 · xterm.js ·
  overlay`: the size, the profile with the switches changed, the switches
  on; the panel focused, else the newest; hidden with no terminal open; a
  click is twk: Choose twk Terminal Capabilities): `app/terminal_status.ts`
  over a `TerminalStatusSink` port, `vscode/terminal_status.ts` its item,
  refreshed when a terminal is made, closed, retitled (a resize, the
  settings, an app coming or going) or its panel gains or loses the focus
  (`onDidChangeActive` of the view, VS Code's `onDidChangeViewState`). Unit
  tests over a fake sink; the item itself is in the real VS Code suite.
  Left: copy and paste, focus and the keys VS Code would take, OSC 52 to
  the clipboard.
- **Capability switches** (part 3), but for ambiguous width 2 and bidi
  (part 3 says why) and kitty's graphics protocol (not in the image addon
  for xterm.js 6.0). The screen reader and the debug aids (part 2).
- **Inspector** (part 2d): a tree view of `ext.twk.tree` that follows the
  app, a pick on the terminal (the node revealed and highlighted), where
  a widget was made, the frame overlay and the other `flags` as toggles,
  `ext.twk.reassemble` (part 2a).
- **Sequence log and recording** (part 2e): a panel of the terminal's
  traffic with times, decoded; recorded as asciicast for `twk play`;
  replayed into a terminal of its own; the screen copied as text.

Left for later: the external-terminal flavour of B (`twk shell` already
is). Kitty keyboard's flags beyond disambiguation (event types, alternate
keys, all keys as escape codes, associated text) are done, part 3 of the
table below; what twk_core does not read of them: the base layout key
(`CSI 1089::99 ; 5 u` is Ctrl+с for it, not Ctrl+C), and key releases of
the keypad and modifier keys, which are no `KeyEvent`.

## 2g. Golden screens

twk_test's `matchesScreenFile` keeps a screen in a text file (a layer of
text, a layer of styles of a character a cell, a legend:
`packages/twk_test/lib/src/screen_file.dart`). The extension draws one as
the screen it is.

- **Where the actual screen is.** twk_test did not keep it: a failure
  said the differing rows in its message only. It now writes the screen it
  saw, as the file would hold it (the legend's characters kept, as
  `TWK_UPDATE_GOLDENS=1` writes it), to `<file>.actual` on a mismatch and for
  a missing file, and removes it on a match and on an update
  (`actualScreenFilePath`, twk_test's CHANGELOG). Chosen over a message to
  parse: the file is the same format, and the editor reads it by the same
  code. It leaves a file in the test tree, so a project ignores
  `*.txt.actual`.
- **Staleness.** An `.actual` older than the golden (the golden changed
  after the run) is ignored and said so (`stale`).
- `src/core/screen_file.ts` (pure): the parse with twk_test's messages, the
  cells of a row (a wide glyph in the cell it begins; the width is an
  approximation of twk's, a row that does not add up to its width falls back
  to a glyph a cell), `diffScreens` (the cells whose text or style differ, the
  cursor, the size) and `parseStyle` (a style's name as CSS fields). Held to
  `packages/twk_test/test/screen_file.golden.txt`, the file twk_test's
  `screen_file_test.dart` makes `matchesScreenFile` match and write: a change
  to the format on either side fails the other's test.
- `src/app/goldens.ts`: `screenState` (golden, actual, diff), `acceptActual`
  and `GoldenEditor`, over a `GoldenFiles` port and a
  `WebviewPanelPort<ToScreen>`; `src/webview/screen.ts` and
  `screen_protocol.ts` the page (the grids, Text and Styles, Golden / Actual
  / Diff) and its checked messages; `src/vscode/screen_editor.ts` the custom
  editor `twk.screenFile` (`priority: option`, for `**/goldens/**/*.txt`: a
  golden stays text in a diff unless chosen), watching the file and its
  `.actual`.
- **Accept Actual** writes the `.actual` over the golden and removes it. The
  brief was to rerun the test alone with `TWK_UPDATE_GOLDENS=1`; the result is
  the same text, as the update writes what `.actual` holds, and a rerun needs
  the test's id and a hook into Dart-Code's test runner (its API, not
  checked). Not done: that rerun.
- Not run: the editor in a real VS Code (the page and the custom editor are
  checked by their parts: the protocol, the state and the editor over a fake
  panel).


## 2h. The frames panel

A webview view (`twk.frames`, `viewsContainers.panel` `twk`) in the bottom
panel; part 0 says what it shows, here how.

- **Data.** The app's `twk.frame` events (`DebugAids._frameData`, posted while
  `ext.twk.flags` `frameEvents` is on): `frame`, `drawn`, `outputWritten`, and
  `stats` (`FrameStats`: `micros`, `build`, `layout`, `paint`, `present`,
  `bytes` of that frame; the app's side is the task frame-stats-event). The
  extension turns `frameEvents` on while the view is on the screen, off when
  it is hidden, when the app shown changes and at deactivate (it costs a post
  a frame), and again for an app whose binding comes after its VM service, as
  the inspector's `treeEvents`. `core/frames.ts` (pure) reads an event only of
  `version` 1 (as `isTreeChanged`: another's is no frame) and keeps the last
  100 drawn frames (`FrameHistory`); an event that drew nothing is no frame,
  but its output count is where the next frame's bytes begin.
- **An app without `stats`** (older): the bytes of a frame are the difference
  of `outputWritten` between two events, the times unknown (a bar of none, a
  note saying so); stats with a field that is no measure count as none. An app
  without the `frameEvents` flag says it posts no frame events.
- **The bars and the summary** (`barsOf`, `summarize`): a bar's height is its
  share of the tallest known value; the median is of the known values (the mean
  of the middle two where even); the slowest (the largest in bytes) is the
  latest of equal values; the count is of the frames shown, and of all drawn
  since the panel followed the app. `src/app/frames.ts` follows the newest app
  as the inspector does, sends the state at most every 100 ms to
  `src/vscode/frames_view.ts` (the page `src/webview/frames.ts`, its messages
  `frames_protocol.ts` checked at both ends).
- **A click finds the frame in the sequence log by the bytes**, not by time:
  `outputWritten` is the app's count of the bytes it had written at the frame's
  end (twk_core's `bytesWritten`, the probe's included), and the log keeps
  the app's output by the same count. `Traffic` and `LogPanel` count the app's
  output bytes in runs (`TwkTerminal.onDidAppStart`, fired as an app connects,
  begins a new run counted from 0: the app counts from its own start, the
  terminal's earlier output and the extension's own lines are not in it), each
  piece of traffic stamped with where it is, so that what the 4 MB cap let go
  leaves the count right; `SequenceLog.output` gives each entry `run`, `at`,
  `end` (a token's `raw` is its bytes, a char each) and `entryAtAppBytes` the
  first entry of the latest run whose end reaches the count. The driver's rule
  (twk_driver's `ByteLog`: received minus the LFs a pty's ONLCR added) is not
  needed here: the extension's terminal is twk's socket terminal
  (`core/shell.ts`), whose `output` frames are written to the view as the app
  wrote them, no line discipline between, so the counts agree as they are.
  Not checked against a live app: the probe's bytes are counted by the app's
  `bytesWritten` and are in the socket's output; a mismatch would show as the
  frame found a few entries off.
- **The log** opens if it is closed (`LogPanels.show`); `reveal` in the log's
  protocol has the webview show the whole log (filter reset, held entries
  shown), open the frame and scroll to its row, marked. A frame the log no
  longer has (the traffic cap) shows the first entry kept, and the status bar
  says "Frame N is no longer in the log."; one the log has no entry of at all
  says it is not in the log; an app that counts no output (`outputWritten`
  null) says it cannot be found.
- **Tests** (`src/test/unit`): `core/frames.test.ts` (events, history, bars,
  summary), `app/frames.test.ts` (flags on and off by visibility, the version
  filter, the bars, a click, the notices, restarts), `core/seqlog.test.ts` and
  `app/log_panel.test.ts` (the count, the run, the cap). Not run: the view and
  the page in a real VS Code (`npm test` needs a display; the page is checked
  by its protocol and the state).
