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
  beside the editor with a terminal of the extension's own (the twk
  terminal widget), titled by the file (`counter.dart · twk 80x24 · twk`); a Run or a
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
- **What the terminal is**: a preset (`twk`, `sixel images`,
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

Packaged, not published: `dart run tool/xtask.dart vscode-release` builds the
release's `twk-vscode-<version>.vsix` (it holds the CHANGELOG's heading to
`package.json`'s version, and a clean tree); `npm run package` in
`editors/vscode` writes it too, and the xtask task `vscode-package` builds it
in the gate's copy and holds its file list. VS Code installs it with
`code --install-extension`. It holds the compiled `out/` (no sources, tests
or maps), the Marketplace page (README, CHANGELOG, LICENSE, icon) and the
twk terminal widget's two files (`out/media/terminal/terminal.wasm` and
`terminal.mjs`, compiled by dart2wasm), which the webview loads. No bundler: the extension host's code has no runtime dependency, so
`tsc`'s `out/` is already self-contained, and the same files are what the
tests and `--extensionDevelopmentPath` run.

What a user outside this repository gets: the commands, the terminal with
its switches, Run, Debug, F5, reload and restart, the sequence log,
recording and replay work with any project that runs under `dart run` (the
app finds the terminal by `TWK_SHELL`, which twk_core reads, in 0.2.0 too). The Inspector, the app's log and the debug aids need what the app's
twk serves: the service extensions `ext.twk.tree`, `properties`, `layout`,
`select`, `highlight`, `flags`, `reassemble`, `log` (twk's binding), the
`logs` debug aid (`TwkApp.serveLogs`) and `TWK_EDITOR`; all of them are in
the published twk (checked against the `twk_core-v0.3.0` tag, which already
has them), so a project on pub.dev's twk >= 0.3.0 gets everything, and the extension needs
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
`publisher` in `package.json`, `pro100dev`, must be that publisher's id, or
the upload is refused; the extension's own id is `pro100dev.twk-vscode`) and
Open VSX (`npx ovsx publish twk-vscode-<version>.vsix -p <token>`, whose
namespace is the publisher too, created once with
`npx ovsx create-namespace pro100dev`). The version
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
| a right click in a terminal of the profile `twk` | Copy, Paste, Select All, Find, **Copy Screen as Golden** (a twk_test screen file from the cells), and the switches Cell Inspector and Frame Diff (2i, "As built (S11)"); the title an app sets (OSC 0, 2) is in the panel's title, its directory (OSC 7) in the status bar's tooltip |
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

The status bar shows the active twk terminal as `twk 44x7 · twk · overlay`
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
`resources/app` that appRoot is (three on Windows since VS Code 1.151, which
keeps `resources\app` in a directory of the version's commit),
`<appRoot>/bin/code` on macOS; plain `code`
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

**Selection, copy and paste.** The twk widget selects with a drag when the app
does not take the mouse, and with Shift held when it does (Option on macOS
only where `macOptionClickForcesSelection`, which is not set). Nothing copies
by itself. The webview's key handler (`webview/clipboard_keys.ts`, before the
kitty encodings) takes Ctrl+Shift+C or Ctrl+Insert (Cmd+C on macOS) as copy (told by the key's
place, `KeyC`, so a Russian layout copies too):
the selection goes to the extension as the `clipboard` request and onto VS
Code's clipboard (`Desktop.writeClipboard`); nothing is sent when nothing is
selected. Ctrl+Shift+V or Shift+Insert (Cmd+V) is paste: the webview sends
`paste`, the extension reads VS Code's clipboard (`Desktop.readClipboard`) and
answers `paste` with the text, which the widget's `paste` types: lines
ended by CR, between `ESC [ 200 ~` and `ESC [ 201 ~` where the app set mode
2004; `ESC [ 200 ~` and `ESC [ 201 ~` in the clipboard's text are removed
(`withoutPasteMarkers`), or an end marker in it would hand the rest to the app
as keys; a clipboard that can not be read is logged and noted. The page's own clipboard (`navigator.clipboard`, the browser's paste
event) is not used: it needs a permission and a focus the iframe may lack, and
the browser's paste is stopped (`preventDefault`) so a text is not pasted
twice. Ctrl+C and Ctrl+V are the app's (^C, ^V), as in terminals; a
selection is not copied by Ctrl+C. Not run: the keys themselves (the test
sends the messages the page would), a drag.

**Keys VS Code would take.** A key typed in a webview reaches the widget, which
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
while the panel is focused); bidi (part 3); keys of
the window's own menu (below); the drag of a selection in a real
person's hands (the tests drive what the page sends, not a pointer drag).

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
  queries is `answered` (by the widget's emulator or by the extension), `not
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

- Run with the extension's shell over twk's emulator without a page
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
whose terminals are the twk terminal widget (twk's emulator and a WebGL2
renderer, compiled by dart2wasm) in webviews, each served to its twk app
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
  pane as it is, flushes answered once the widget's emulator parsed what came before,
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
  the webview: the twk widget (`TwkSurface` over the `TerminalSurface` port), keys
  and mouse reports in, frames out (each write acknowledged by the widget once
  it fed them to the emulator), resize (fitted to the panel, or fixed by the settings
  `twk.terminal.columns`/`lines`), and a snapshot of the screen's rows for
  the tests; a pick of a cell (`webview/pick.ts`, the point under a
  click as a cell); the messages typed once and checked at both ends.
- `src/vscode/extension.ts`: the commands (the debugger, F5's
  configuration providers, the status bar and the settings are
  `src/vscode/debugger.ts`, `launch.ts`, `status_bar.ts`, `settings.ts`).
  Each Run and Debug opens a terminal of its own, titled by the file
  (`counter.dart · twk 80x24 · twk`), its address given to the app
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
    the switch panel (part 3), in quick picks: a preset (`twk`,
    `sixel images`, `256 colors`, `16 colors`, `no color`, `no synchronized
    output`, `bare`, `no answers`), or each switch from the preset's:
    the colors, the images (none, sixel, iTerm2), then the toggles at
    once (answers, synchronized output, kitty keyboard, cell size,
    notifications, progress, pointer shapes, REP, links, clipboard).
    Kept in `twk.terminal.profile` and `twk.terminal.capabilities` (the
    switches changed from the preset); the next app to connect gets them,
    and with apps running a Hot Restart is offered, which takes them to
    those. The terminal's title says the preset and each switch changed
    (`counter.dart · twk 80x24 · twk, sixel images, kitty keyboard`).
  - **twk: Choose twk Terminal Switches (Screen Reader, Debug Aids)**:
    a pick of several (settings `twk.terminal.screenReader` and
    `twk.terminal.debugAids`: `overlay`, `console`, `frames`, `timeline`,
    `logs`, `rainbow`, `relayout`, `overflow`), which the next app to connect gets,
    a hot restart's too, whoever started it: the welcome's environment
    sets `TWK_SCREEN_READER=1` and `TWK_DEBUG=keys,<the aids>` (`keys`
    as the app's own TWK_DEBUG is then not read), and only those on, so
    with none on the app's own environment decides. The terminal's title
    says the switches on (`counter.dart · twk 80x24 · twk + screen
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
  is answered is the widget's emulator's); socket and directory gone on stop.
  The capabilities (`capabilities.test.ts`, 8: the settings checked, the
  switches changed kept and read back, the title, the environment, the
  declaration in twk_core's order, the webview's answers, the presets, the
  toggles picked), the emulation's pure parts (`emulation.test.ts`, 6:
  DECRQM denied, XTVERSION and the cell size, color queries, an app's
  requests parsed, links only to the web and mail, the progress's text);
  and twk itself (`twk_probe.test.ts`, 8): twk_core's `info_app.dart` in a Dart
  VM of its own on twk's emulator without a page (`headless.ts`, the
  widget's emulator compiled for node) with the capabilities chosen, served by
  core's shell and welcomed as `app/terminal.ts` welcomes, prints what it
  found for each preset and switch (colors, sixel images, iTerm2, no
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
  the extension drawn in a new webview's twk widget titled by its file
  (alternate screen, Count: 0), Up counts, q ends it and the screen is
  back, no address file in the project; its panel closed while it runs,
  its process gone; F5 on a `"type": "twk"` configuration debugged by
  Dart-Code (`console` `debugConsole`, `TWK_SHELL` in its `env`) in a new
  terminal with hot reload, its panel closed ending the session; a Dart
  configuration with `"twkTerminal": true` the same; the webview's
  widget answers OSC 10 and 11 from VS Code's theme (the emulator without a
  page does not), so twk's probe gets the colors; with Dart-Code 3.144: the breakpoint hit with the
  app on the twk terminal, whose screen stays (alternate, Count: 0),
  continue, Count: 1, the cell under "Count" resolved to its widget
  through Dart-Code's `callService` (`ext.twk.select`, then
  `ext.twk.properties`: a Text), and the stop button putting the screen
  back.
  The capabilities: with `sixel images`, twk_core's `info_app.dart`
  (`TWK_INFO_WAIT=1`) shows kitty keyboard with its flags, sixel and the
  rest declared, and a cell's size the real webview measured; its
  progress in the status bar and gone as it ends; the terminal
  drawing on after a sixel image; with switches changed from `twk`, 16
  colors, no cell size, no progress (its OSC 9;4 dropped), no images, and
  the title saying so. (The two runs above are from the time xterm.js was
  the terminal, and the image addon of the second is gone with it; they are
  history, not a measurement of the widget.)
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
  the installed copy: it is in that directory with `out/` and the widget's
  files and no `src/`, activates, registers every command of its
  `package.json`, and runs the counter in a twk terminal (keys in, the
  screen out), so a runtime file missing from the .vsix fails it (probed:
  a .vsix without the widget's `terminal.wasm`). Packaging needs a path npm does not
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
  handler on twk's emulator without a page and the app layer's fakes only).

## 2b. Architecture

```
            vscode/  (adapters: VS Code API)          webview/ (the widget, browser)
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

`webview/` is `main.ts` (the page's: it makes the widget's `TwkSurface`; a
replay's bar), `twk_surface.ts` (the `TerminalSurface` port's one adapter,
over the widget), `pick.ts` (a click's cell) and `protocol.ts`; and the
sequence log's page, `log.ts` and `log_protocol.ts`. The terminal in the
webview is the twk widget alone; part 2i is its design, written while
xterm.js was still the other adapter, and its "As built" notes say where
the code differs.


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
  screen: size, `ready` (rejected when the page says `failed`: the twk
  terminal widget did not load, so the terminal is closed and the run ends
  with that error, rather than waiting on a page that will never be
  ready), `isActive`, `write` (settled once parsed, or at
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
  of `core/`, tested there; the widget's emulator
  does the answering, configured by what `core/` says the terminal declares.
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
    `HotApp.redraw`). The modes the app set (alternate screen, mouse, bracketed paste, cursor
    keys, kitty keyboard flags) are kept by the extension and told to the new
    page before the app redraws, so the frame does not land on the normal
    screen; the text that was on the screen is not kept. No test reloads a
    real webview.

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
  the widget's emulator nor the app getting the click; `ext.twk.select` takes it with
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
  three lines of a shell's in a terminal over twk's emulator without a
  page (`headless_view.ts`): its click, with the cursor's row as the webview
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
type the SGR press the click would send, in cells or pixels as the widget
would; the webview's own pick, for
the inline mode, is tested in its parts: the cell's and the cursor's
arithmetic, the messages, the view's port, and against twk over
twk's emulator without a page, not clicked in a real webview).

## 2e. The sequence log, recording and replay

Part 0 says what they do for the person; here, how, and their tests.

**The decoder** (`core/sequences.ts`) cuts the bytes into text runs
(UTF-8, a character cut between reads put together), C0 controls and the
escape sequences of ECMA-48 as twk's emulator parses them: ESC with
intermediates and a final byte, SS3, CSI (a private prefix `?`, `<`,
`=` or `>`, parameters, intermediates, the final byte), OSC up to BEL or
ST, DCS, APC, PM and SOS up to ST (tmux's passthrough whole, its doubled
ESCs inside). Of what the app writes a sequence cut off at the end of a
read waits for the next, as twk_test's `Vt` and the widget's emulator wait; of what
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
steps played into twk's emulator without a page against `Vt`'s rows.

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
  terminal over twk's emulator without a page, recorded from the middle of its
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
  selected), the screen of the step drawn by the twk widget (reset, and the cast's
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
  the screens of a step replayed in twk's emulator without a page (`Count: 0` before,
  `Count: 1` after); the facts, tree and sequences of a failed step; the
  viewer's messages over a fake panel; the protocol's checks. Not done: the
  page in VS Code, the outline's place over the cells (it is measured from
  the widget's `cellGeometry()`), a terminal link clicked.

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
message as each app is taken), which the widget's emulator does, a query
denied being answered "not recognised" (DECRQM) or not at all.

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

The widget's emulator answers every query of twk's probe itself: DECRQM
2026, 2027, 2048, 69 and 2031 set, DA1, kitty's keyboard flags and graphics query, XTVERSION, `CSI 16 t`
and OSC 4, 10 and 11 (from VS Code's theme), and it does REP. What the
switches below do is deny some of those (`answersOf`). History: this part was
first written for xterm.js 6.0, which answered much less (no 2027, 2048,
69, 2031, kitty keyboard or graphics queries, DA1 without sixel, `CSI 16 t`
dropped), so the extension emulated those in handlers on its parser
(`webview/answers.ts`, gone with it in S13).

The switches, each held to what twk finds by a twk app in the unit tests
(`twk_probe.test.ts`, above):

| switch | how | twk finds |
|---|---|---|
| colors: 24-bit, 256, 16, none | environment (`COLORTERM`, `TERM`, `NO_COLOR`) | trueColor, ansi256, ansi16, none |
| answers off (`no answers`) | DECRQM denied "not recognised", OSC 10/11/4 queries and DA1 dropped, nothing of the emulator's | answered false (after the probe's timeout) |
| synchronized output off | DECRQM 2026 "not recognised" | sync off |
| kitty keyboard | the widget's emulator answers `CSI ? u` with the flags in force, keeps the flags pushed, popped and set (`CSI > u`, `CSI < u`, `CSI = u`), one stack per screen, and encodes keys as the flags ask, all five (`packages/twk_term`'s `emulator/input.dart`; the flags told back are those pushed, masked to 31). 1, disambiguation (what twk pushes): Escape, Ctrl and Alt keys, modified Enter, Tab and Backspace as `CSI code ; mods u`, by the key's place for letters and digits (a layout does not change the code unless 4 is on), and F13 to F24 (57376 and on); 2, event types: `:2` a repeat and `:3` a release after the modifiers (`CSI 97 ; 5:3 u`; the legacy forms `CSI 1 ; 1:3 A`, `CSI 3 ; 1:2 ~`), the text keys released as `CSI u` and repeated as their text, Enter, Tab and Backspace never released without 8, and without 2 a repeat a press and a release nothing (the page's `keydown`/`repeat`/`keyup`); 4, alternate keys: `CSI code : shifted : base u`, the code the layout's lower case (`1089` for `с`), the shifted key where Shift is held, the base layout key (a US layout's, from `KeyboardEvent.code`) where it differs, as `CSI 1089::99;5u`; macOS Option's letters stay by place; 8, all keys: text, Enter, Tab and Backspace as `CSI u`, the modifier keys alone (57441 to 57453, AltGr 57453, the modifier in the press's own field), lock, Print Screen, Pause, Menu and some media keys, the keypad's own codes (57399 and on, by `location` 3; Num Lock off by what the key does), Caps Lock and Num Lock among the modifiers (64, 128); 16, associated text, with 8: the code points the key typed after the modifiers (`CSI 97 ; 2 ; 65 u`), for a press and a repeat of text without Ctrl or Alt. Meta (Cmd) and a key in an input method's composition are left to VS Code and the input method | kittyKeyboard, flags 1; the keys read back as Escape, Ctrl+C, Alt+X, Shift+Enter, Ctrl+Q; and with all flags pushed the text, its release, Enter, an arrow's release and a shortcut read back (`twk_probe.test.ts`) |
| images: none, sixel, iTerm2 | declared; drawn by the widget (sixel, iTerm2's inline images and kitty's graphics protocol; the page's CSP allows `wasm-unsafe-eval` for the module and `blob:` and `data:` images) | graphics none, sixel, iterm2, kitty |
| cell size | `CSI 16 t` answered with the widget's cell size in pixels | 9x18 (the test's), 0x0 off |
| notifications | declared `osc777`, else `none`; OSC 777 `notify` shown as VS Code's notification | osc777 / none |
| progress | declared; OSC 9;4 shown in a status bar item of the terminal's (`$(loading~spin) counter.dart 40%`), taken away as its app goes | progressReports |
| pointer shapes | declared; OSC 22 sets the CSS cursor over the terminal | pointerShapes |
| REP | declared (the emulator does it) | repeatChar |
| links | OSC 8 kept by the emulator, a click opened by VS Code (http, https, mailto only); off, dropped: the text alone | (twk writes them without asking) |
| clipboard | OSC 52 put on VS Code's clipboard (never read: a query is dropped); off, dropped | (twk writes it without asking) |

XTVERSION is answered `twk-vscode(0.2.0)` wherever the terminal answers:
none of the names twk knows a terminal by. Offered, and why not:

- **kitty's graphics protocol**: the widget draws it; the images switch has
  none, sixel, iTerm2 and kitty.
- **Ambiguous width 2**: the setting `twk.terminal.ambiguousWidth` (1 or 2),
  which the emulator takes for the apps that connect afterwards; it is a
  setting of the terminal, not a preset's switch.
- **Bidi**: the emulator reorders nothing, so the only true answer is what twk finds anyway (the app orders
  right-to-left text); a terminal that reorders can't be emulated. Not
  offered.
- **Graphemes (2027), in-band resize (2048), margins (69), color scheme
  reports (2031)**: the emulator has them all and answers them; only `no
  answers` denies them.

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
  `dart.dart`). Left: a cell's colors and attributes are in the widget's
  buffer, in the webview; the cell inspector (part 2i) shows them.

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
     SSH session, a browser's terminal widget) keeps none: its far end is not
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
   socket link declares; a program's own link (twk_web's `TwkLink`) would
   need them in `twk_core.dart`. Tests: twk_core's `link_test.dart`
   (declared over the guess by `TERM=xterm-kitty`, some declared and the
   rest guessed, the images declared and so not asked, the app's options
   over it, the JSON both ways and the wrong kinds), `socket_test.dart` (a
   shell's welcome declaring reaches `TerminalInfo`, a wrong or absent one
   is guessed; a `TerminalShell` welcomes with its link's declaration and
   with no `declares` for none), `shell_wire_golden_test.dart` (the
   golden's welcome declares, and its conversations run over a `FakeLink`
   that declares as the golden says); the extension's `wire_golden.test.ts`
   (the golden's `declares` is what the `sixel images` preset declares,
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
  page; a colour VS Code leaves unset is the widget's own), taken again
  when VS Code sets the variables (a MutationObserver on the root
  element's style and class), and the widget answers the apps' OSC 10 and 11
  with that theme, so twk's light/dark detection sees the real background;
  the extension answers nothing itself. Unit tests of the mapping
  (`theme.test.ts`); the answer changing with the colour theme is a test in
  VS Code (not run in the tests of the commit that added it).
  The status bar item of the active terminal (`twk 44x7 · twk ·
  overlay`: the size, the profile with the switches changed, the switches
  on; the panel focused, else the newest; hidden with no terminal open; a
  click is twk: Choose twk Terminal Capabilities): `app/terminal_status.ts`
  over a `TerminalStatusSink` port, `vscode/terminal_status.ts` its item,
  refreshed when a terminal is made, closed, retitled (a resize, the
  settings, an app coming or going) or its panel gains or loses the focus
  (`onDidChangeActive` of the view, VS Code's `onDidChangeViewState`). Unit
  tests over a fake sink; the item itself is in the real VS Code suite.
- **Capability switches** (part 3), but for bidi
  (part 3 says why). The screen reader and the debug aids (part 2).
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


## 2i. The twk terminal widget

Status: built. This part is the design as it was written (task
`vsx-own-design`), while the webview's terminal was xterm.js 6.0.0, and the
sections below read as that design: where one says "today" or "now" of xterm.js,
of the xterm adapter, or that nothing is built, it was so then. S13 removed
xterm.js; the `TerminalSurface` port has one adapter, `TwkSurface`; parts 0
to 5 describe what the extension is now, and the "As built" notes in this part
say where the code differs from the design. The part designed the replacement
of xterm.js by twk's own emulator, `twk_term`'s
`TerminalEmulator`, drawn by a renderer of our own, so that the extension
and `twk_web` (its own part: `packages/twk_web/DESIGN.md`) show a twk app on
the terminal twk is written against. Why it is worth doing is the feature
list in 2i.8 (what xterm.js cannot give and the emulator has: grapheme
clusters, ambiguous width, kitty keys without 343 lines of TypeScript on a
parser's hooks, cells that tools read directly), and the spike of
`vsx-own-emulator-spike` says it is feasible: the emulator compiled by
dart2wasm parses as fast as xterm.js, and a canvas renderer draws a twk frame
1.2 to 5.5 times faster than xterm.js's DOM renderer (its numbers are quoted in 2i.3 and 2i.5; the prototypes of this design are in
`~/Projects/dart/my/twk-emu-spike/draw/`, outside the repository).

What is decided here, and what is the user's:

| # | decision | state |
|---|---|---|
| D1 | layers, ports, adapters (2i.1) | decided |
| D2 | the widget's code lives in `twk_web`, which depends on `twk_term` through an emulator-only library (2i.2) | **open: the user's** (a new dependency edge) |
| D3 | WebGL2 glyph-atlas renderer, Canvas 2D as the fallback adapter of one port (2i.3) | decided, on the measurements there |
| D4 | the extension keeps xterm.js as the other adapter until the parity run passes; the capability preset chooses; a feature probe falls back (2i.1, 2i.5) | decided, built in S7 to S10; superseded by S13: xterm.js and the fallback are gone, a webview that cannot load the widget says so |
| D5 | the VSIX ships the widget's `.wasm` and `.mjs`, and `engines.vscode` rises to the first VS Code whose Chromium runs dart2wasm's output (2i.5) | decided by the user: `^1.103.0`, verified (2i.5); built in S8 |
| D6 | images: after the switch, one decoder design for sixel, iTerm2 and kitty graphics; the twk widget draws them from S12e (2i.6); xterm.js kept its addon's sixel and iTerm2 until S13 removed it | decided, built |
| D7 | the feature list (2i.8) | **open: the user chooses**, recommendations marked |
| D8 | what changes in `twk_term` for it: an answers policy, DEC 2048, the parser keeping image strings, an emulator-only library, and nothing on the hot path (2i.2) | recommended; touches product code, so a slice each (2i.9) |

### 2i.1 Layers, ports, adapters

The rule is that of 2b: logic that needs no host goes in the inner layers,
what touches the browser or VS Code is an adapter of a port, dependencies
point inward.

```
 extension host (node)               webview page (browser)
 ───────────────────────             ───────────────────────────────────────────────
 app/ + vscode/  (unchanged)   <──>  main.ts  (shell: protocol, player bar, pick, theme)
   TerminalView port                   │ talks only to
   messages of protocol.ts             ▼
                                     TerminalSurface  (TS port, webview/surface.ts)
                                       ├── XtermSurface  adapter: xterm.js + answers.ts + kitty_keyboard.ts
                                       │                 + the image addon + the fit addon (the design's; removed in S13)
                                       └── TwkSurface    adapter: loads the widget's wasm, calls its facade
                                                          │ dart:js_interop (@JSExport, JSON-free values)
                                          ┌───────────────┴────────────────────────────────────────────┐
                                          │ the widget, Dart, one wasm module                          │
                                          │ 5 facade       TwkTerminalWidget / the JS-exported object  │
                                          │ 4 adapters     GlRenderer, Canvas2dRenderer, GlyphAtlas,   │
                                          │                host element, IME textarea, pointer, wheel, │
                                          │                ResizeObserver, a11y mirror                 │
                                          │ 3 ports        CellRenderer, TextShaper, Clipboard, Clock  │
                                          │ 2 input        DomKey/DomPointer -> KeyEvent/MouseEvent,   │
                                          │                selection, IME state machine, clipboard keys│
                                          │ 1 view model   viewport, changed rows, cursor, selection,  │
                                          │                link hit, metrics, theme                    │
                                          │ 0 emulator     twk_term TerminalEmulator (+ twk_core)      │
                                          └────────────────────────────────────────────────────────────┘
```

**The TypeScript port, `TerminalSurface`** (`src/webview/surface.ts`, new;
types only). It is what `main.ts` needs of a
terminal today, found by walking `main.ts` and `trace.ts`, nothing more:

| member | used in main.ts today as |
|---|---|
| `open(host)`, `dispose()` | `term.open(host)` (`main.ts:60`) |
| `write(bytes, parsed)` | `term.write(m.data, ...)` (`main.ts:315`) |
| `onInput(listener(data, binary))`, `onResize(listener)` | `term.onData`, `onBinary`, `onResize` (`main.ts:304-306`) |
| `fit()`, `resize(columns, lines)`, `columns`, `lines` | the fit addon and `term.resize` in `layout()` (`main.ts:64-75`); `cols`/`rows` in `pick`, `cellSize` |
| `focus()` | `main.ts:339` |
| `paste(text)` | `term.paste` (`main.ts:347`): bracketed where the app asked |
| `selection(): string` | `term.getSelection()` (`main.ts:127`) |
| `setTheme(theme)`, `setFont(family, size)` | `term.options.theme` (`main.ts:49`), the constructor's font options (`main.ts:35-37`) |
| `cellGeometry()` -> `{ left, top, width, height, columns, lines }` of the screen | `.xterm-screen` queried for pick (`main.ts:78,176,192`), `cellSize` for `CSI 16 t` (`main.ts:90-95`) and the trace viewer's outline (`trace.ts:80-93`) |
| `pointerShape(css \| null)` | `main.ts:83-89` |
| `beforeKey(handler)` | `attachCustomKeyEventHandler` (`main.ts:118`): the clipboard keys, Hot Reload's keys, the kitty encodings |
| `snapshot()` -> `{ buffer, rows[], backgrounds[], cursorRow }` | the `snapshot` message (`main.ts:321-338`), `pick`'s `cursorRowShown` (`pick.ts:34`) |
| `configure(answers)` | `emulation.configure` and `showImages` (`main.ts:341-343`) |
| `requests(listener)` | the `TerminalRequest`s of `answers.ts` sinks: notification, progress, clipboard, link (`answers.ts:50-61`) |
| `linkActivated(listener)` | the OSC 8 `linkHandler` (`main.ts:35`) |
| `replayTerminal` (`reset`, `resize`, `write`) | `trace_replay.ts:10`'s `ReplayTerminal`, already this interface |

**As built (S7a, task `vsx-own-s7a-port`).** The port and `XtermSurface` exist
(`src/webview/surface.ts`, `xterm_surface.ts`); `main.ts` and `trace.ts`
talk only to `TerminalSurface`, and no webview module but `xterm_surface.ts`
imports `@xterm/*` or knows `.xterm-screen`. Where the code differs from the
table above:

- Font and theme are given at construction (`SurfaceOptions`, with `readOnly`
  for the trace viewer's terminal: no keys, no blinking, no scrollback);
  there is no `setFont` yet, `setTheme` takes the neutral `TerminalTheme` of
  `theme.ts` (xterm.js's `ITheme` keys, which the adapter hands on as they are).
- One `onInput(listener(data, binary))` carries everything the app is to
  receive: the person's typing, xterm.js's own answers, the emulation's replies
  and the kitty-encoded keys. `requests(listener)` carries the
  `TerminalRequest`s, an OSC 8 `openLink` among them: `linkActivated` is not
  on the port, the adapter's emulation applies the policy (`links`, `isSafeLink`).
- `beforeKey(handler)`: the handler returns true for a key the page took
  (the clipboard keys, the Hot Reload chords): the surface leaves it. It is the
  page's pre-handler only, and a second call replaces the first. The kitty
  encoding is the adapter's own, installed in its constructor and run after the
  page's handler, so a page that never calls `beforeKey` still gets kitty keys.
- The addons are the adapter's, read from the page when first used (`fit()`,
  an image protocol shown), not at construction: `XtermLibrary`'s addons are
  getters in `pageXterm()`. The trace page loads xterm.js alone and its
  read-only surface needs neither; a page that fits or shows images loads
  `addon-fit` and `addon-image` too. The real VS Code suite opens a trace
  (`the trace viewer`) and waits for the page's `ready`, which a page whose
  module threw at load never sends.
- `write(data: string | Uint8Array, parsed?)`, and `reset()`: the port extends
  `ReplayTerminal`, so `Replayer` takes a surface.
- `cellGeometry()` is the screen's bounding box and the cells' count; one
  rule for a cell's size: the trace viewer's outline, the pick and the
  `CSI 16 t` answer all take it from that box (visual pixels, as the pointer
  is measured). `snapshot()` carries `cursorRow` (`pick.ts`'s
  `cursorRowShown`), and `cursorRow()` is that row alone, which the pick asks
  for instead of a whole snapshot.
- `configure(answers)` also loads and drops the image addon; `fit()` takes the
  fit addon's failure before the first layout.
- The adapter takes the xterm.js scripts as an `XtermLibrary` (the page's
  globals by default), which is how the unit tests run it on `@xterm/headless`
  (`src/test/unit/webview/headless_library.ts`): the port's contract
  (`surface_contract.test.ts`) runs over the adapter and over `FakeSurface`.

**As built (S7b, task `vsx-own-s7b-twk-surface`).** The widget's side of the
port and `TwkSurface` exist; nothing loads them yet (the preset, `panel.ts`
and the build are S8).

- `packages/twk_web/lib/src/terminal/facade.dart` is `TwkTerminalFacade`: the
  widget, the DOM input and the page's policy in one object whose members take
  and give JavaScript values (`@JSExport`, no JSON); `web/vscode_terminal.dart`
  is `main`, which puts `globalThis.twkTerminal = { create(host, options) }`
  on the page. `src/webview/twk_surface.ts` is `TwkSurface` over a `TwkModule`
  (that object's type) and `loadTwkModule({loader, wasm})`, which imports
  dart2wasm's loader, compiles the wasm as it streams, runs `main` and rejects
  where the browser cannot (the caller falls back to xterm.js). A surface is
  made first and opened later: what is asked before `open` (theme, font,
  answers, handlers, listeners) is kept and given to the terminal when it is made.
- `write(bytes, parsed)`: the widget feeds at the next frame within a budget;
  `parsed` is called when the queue is drained, in the order of the writes. A
  hidden page gets no animation frames, so a frame asked for and not given in
  100 ms is run by a timer: the extension's flow control is not held up by a
  hidden panel. Strings are encoded by `TwkSurface`.
- Output: the emulator's bytes are given to `onInput` as text where they are
  UTF-8, else as `binary` with a char a byte (the mouse's X10 encoding).
- `configure(answers)`: the `Answers` object goes over as it is.
  `deny` maps to the emulator's `AnswersPolicy` (`synchronizedOutput` 2026,
  `graphemes` 2027, `margins` 69, `colorSchemeReports` 2031 not recognised;
  `inBandResize`, `deviceAttributes`; `colors` denies OSC 4/10/11/12 queries,
  else they are answered from the theme the widget was given), `version`,
  `cellSize`. `notifications`, `progress`, `clipboard` and `pointerShapes` gate
  the requests the facade turns the emulator's events into (OSC 777, 9;4, 52,
  22); an OSC 9 notification has no title and is not passed on; progress
  with state 0 or 3 has no percent. `configure` also pops the kitty keyboard
  flags of the screen shown (`CSI < 99 u`: an app is taken) and resets the
  pointer shape. Not done: `kittyKeyboard: false` cannot turn the emulator's
  kitty keyboard off (its policy has no member for it; `CSI ? u` is still
  answered and keys are still encoded by the flags an app pushes).
- Links: the facade's `openLink(uri)` is what the widget's link layer (S5)
  calls, and says it as an `openLink` request; the page's policy
  (`links`, `isSafeLink`, `fileLinkOf`) is in `TwkSurface`, as the xterm
  adapter's is in its emulation. Nothing in the widget calls it yet.
- `selection()` is what the widget's `selectionText` hook returns (S4 sets
  it); `''` until then. The clipboard keys are the page's, through `beforeKey`
  (the facade has no `onClipboard`), as in the xterm adapter.
- `beforeKey(handler)`: the handler is given the browser's `KeyboardEvent`
  (the host's capture listener keeps it for the controller's hook, which has
  a `DomKey`); true leaves the key and the event to the page.
- `snapshot()`, `cursorRow()` read the live emulator, not the frame shown (a
  held DEC 2026 frame does not stale them); `cursorRow` counts the scrollback
  offset. `cellGeometry()` is the canvas's bounding box (CSS pixels) and the
  cells' count, null where it has no size; the emulator is told the cell's
  size in CSS pixels before each frame (`CSI 16 t`, in-band resize).
- `setFont(family, size)` is on the port now (xterm: its options; the fake
  records it); `setTheme` converts the page's CSS colours to numbers
  (`rgbOf`: hex in every length, `rgb()`, `rgba()`, alpha dropped).
- Tests: `surface_contract.test.ts` runs over `TwkSurface` on a fake of the
  module (`fake_twk_module.ts`: a terminal on the `FakeSurface` grid), and
  `twk_surface.test.ts` holds what is `TwkSurface`'s own; the widget itself is
  held in Chrome by `packages/twk_web/test/terminal/facade/facade_test.dart`,
  which calls the exported object as the page does (`dart test -p chrome
  --compiler dart2wasm test/terminal/facade`: in no gate until `xtask.yaml`'s
  `browser-test` takes the directory). `keys_golden.test.ts` is the
  extension's half of `packages/twk_web/test/terminal/keys.golden.json`. The
  compiled module was also run once by hand in headless Chrome through
  `loadTwkModule` and `TwkSurface` (a write, an answer, the snapshot, the
  geometry); a gate that does it is S8's `vscode-webview`.

**As built (S8, task `vsx-own-s8-build`).** The extension loads the widget on
the profile `twk` and xterm.js on every other; the default stays xterm.js
(switching it is S10, the user's).

- *The choice.* `Capabilities.terminal: 'xterm' | 'twk'` (`core/capabilities.ts`),
  a member of the preset like `colors`: the preset `twk` (xterm.js's switches
  with `terminal: 'twk'` and the kitty keyboard on), and the switch `terminal`
  of `twk.terminal.capabilities` over any preset (kept as a change, named in the
  title: `everything, twk terminal`). It applies to the terminals opened from
  then on: the panel is made with its page. `Terminals.create` reads the
  settings once and gives the factory the kind (`TerminalViewFactory(title,
  terminal)`); the replay of a recording (`twk.replay`) stays on xterm.js.
- *The page* (`vscode/terminal_page.ts`, pure, read by `terminal_page.test.ts`):
  for `twk` it loads `main.js` alone and tells it, in `data-*` attributes of the
  body, the webview URIs of `out/media/terminal/terminal.mjs` and `.wasm` and
  the three xterm.js scripts; the CSP is the xterm page's plus `connect-src
  ${cspSource}` (the `fetch` of the wasm that `compileStreaming` does;
  `'wasm-unsafe-eval'` was there). Bytes posted as a message were the
  alternative, not needed: the real VS Code 1.148.0 (below) fetches and
  compiles the wasm as it is. A terminal already open keeps its page (a run of
  the same file takes its terminal again, `HotApps`), so a changed profile
  shows in the next terminal made, though the title of an old one says the
  profile of now.
- *The probe and fallback* (`webview/make_surface.ts`): `main.ts` makes
  `new TwkSurface(options, await loadTwkModule(...))`; where that rejects (no
  WasmGC, a missing file, a refused fetch) it loads the three xterm.js scripts
  itself (a script element with the page's nonce), makes `XtermSurface`, and
  posts a `notify` request, "The twk terminal could not start (reason); this
  terminal is xterm.js", which the extension shows like an app's notification,
  and writes the same line dimmed into the terminal, where a dismissed
  notification is not to be found again.
  No new message: the extension keeps the profile's answers, which the xterm
  adapter can serve (it emulates the kitty keyboard, and answers or denies the
  modes by the same `Answers`).
- *The `answers` message* gains `ambiguousWidth: 1 | 2` (the setting
  `twk.terminal.ambiguousWidth`, F2; `answersOf(capabilities, ambiguousWidth)`,
  checked by `isAnswers`). The widget takes the width at its construction (a
  create option `ambiguousWidth`, task `vsx-review4-dart` for the Dart side), and
  the terminal is made before any app is taken, so the value that counts is the
  page's: `terminal_page.ts` writes the setting into `data-ambiguous-width` as the
  panel is opened, `main.ts` gives it to `TwkSurface`, which passes the app's
  answers' value instead where they came first. A changed setting applies to the
  next terminal made, like the profile. **The Dart side does not read it
  yet.** The color scheme kind for DEC
  2031 (F4, task `vsx-own-f4-scheme`): the port has `setColorScheme(kind)` and
  the option `colorScheme`; main.ts reads the kind from the body's class
  (`colorSchemeOf`: `vscode-light` and `vscode-high-contrast-light` are light,
  the rest dark) and sends it on a change of the class. `TwkSurface` hands it to
  the facade, which sets the emulator's `colorSchemeDark` (the answer to
  `CSI ? 996 n`, the `CSI ? 997 ; 1|2 n` report while 2031 is set); without it
  the emulator reads the kind from the background. `XtermSurface` takes the kind
  and does nothing: xterm.js has no 2031 and the page answers no 996, so an app
  there finds the kind from OSC 11, as before.
- *Images* on the widget: `shownGraphics` makes `answers.graphics` and the
  declaration `none` for `terminal: 'twk'` whatever the `graphics` switch says,
  and the report row says so (2i.6 is S12): an app is not told the terminal
  draws what it does not. *Since S12e* the widget draws images, and
  `shownGraphics` is the switch on it (kitty shown as none on xterm.js).
- *The report* (`core/report.ts`) says whose emulator answers each query (the
  widget's, or xterm.js), has the rows `terminal` and `ambiguous width`, and
  the status bar item is `twk 44x7 · twk` (the profile's name).
- *The font message*: `{type: 'font', family, size, lineHeight, letterSpacing,
  weight, boldWeight}` (`ToWebview`, `TerminalFont` of `core/font.ts`), sent to
  a twk terminal when its page is ready, again after a reload and when any of
  `terminal.integrated.fontFamily`, `fontSize`, `lineHeight`, `letterSpacing`,
  `fontWeight`, `fontWeightBold` or `editor.fontFamily`, `fontSize` change;
  `main.ts` calls `setFont`, which gives the widget the whole font (the
  facade's `setFont` takes `{family, size, lineHeight, letterSpacing, weight,
  boldWeight}`), then lays the grid out again, so a new line height or letter
  spacing is new lines or columns told to the app, the cell size in pixels
  with them (`CSI 14 t`, `16 t`, DEC 2048, where the capabilities say so).
  `core/font.ts` reads the settings: the family and size fall back to the
  editor's; the line height and letter spacing are numbers (anything else is
  1 and 0); a weight is `normal` (400), `bold` (700) or 1 to 1000, as a number
  or in text. **Ligatures** (`terminal.integrated.fontLigatures`) are not
  supported: the widget draws a cell at a time, so a font's ligatures never
  form.
- *Run in a real VS Code* (1.148.0, `/opt/visual-studio-code/code`, on this
  machine's display, `TWK_TEST_GREP="the terminal's capabilities" npm test`
  after `npm run compile` and `npm run copy:terminal`): the new case sets the
  profile `twk` (after closing the open terminals, which keep their page), runs
  `info_app.dart` and `counter.dart` in it and holds that twk found
  `kittyKeyboard` and `synchronizedOutput` true, `graphics` none and a cell of
  8x19, that the DECRQM 2027 query is answered as a known mode (`2027;1`, the
  emulator's; xterm.js says `2027;0`, which is how the case told the widget from
  a fallback: a first version of it passed on xterm.js, having taken an old
  terminal), and that the counter is drawn, takes a key and ends. It is in the
  suite as `twk: the widget's wasm loaded by the real webview...`.
- *Selection, find and the context menu of the widget* (S4's facade members:
  `selectAll`, `clearSelection`, `findText`/`findNext`/`findPrevious`/`clearFind`,
  `onCopy`, `onContextMenu`, `onFind`, the create option `copyOnSelect`) are on
  the `TwkTerminal` type and the fake (`twk_surface.ts`, `fake_twk_module.ts`),
  and **not on `TerminalSurface`**: the xterm adapter has no find (no search
  addon is loaded; a webview has no find widget of VS Code's), no copy event
  (the copy keys are the page's, through `beforeKey`) and no menu, so a port
  member would have one implementation and nothing calling it. The page that
  wants them (the find bar, F11, and the menu, F16: S9/S11) adds the port
  member with its UI.
- *A right click* is left to VS Code's own menu on the xterm.js page (nothing
  there handles `contextmenu`), and `TwkSurface` registers no `onContextMenu`:
  the facade is to let the browser's menu show while no listener is set. The
  padding of `#terminal` (4px, as the xterm page has it) is kept; the widget's
  overlay offset and fit from the content box are the Dart side's.
- A font change refits (`fontChanged`): a new size is new columns and lines, and
  no resize event says so.
- *Build*: `vscode-terminal`, `vscode-webview`, the copy and the package list,
  as 2i.5 says. `terminal.wasm` is 390 kB, `terminal.mjs` 32 kB in the first build
  (S7b's entry, release options of `dart compile wasm`); the `.vsix` lists both.
  `browser-test` (`ci`) now runs `test/terminal/facade` too.

**As built (S11, task `vsx-own-s11-cell-tools`).** F13 to F17 exist; F18 (bell)
is not done. The tools are the widget's: `TwkSurface` has the members, the
port has `screenCells` alone (S11b), and `main.ts` makes the tools
only where `term instanceof TwkSurface`.

- *Cells out of the facade.* `cellAt(x, y)` and `screenCells()` give
  `CellInfo` (`core/screen_file.ts`): the text of the cell (`''` for the
  second half of a wide glyph, whose width is 0), its width, fg, bg and
  underline colour as twk's `Color` values (0 default, `0x1000000 | rgb`,
  `0x2000000 | index`), `Attr`'s bits and the link; `ScreenCells` adds the
  size and the cursor (null while hidden or scrolled off). They read the
  screen shown (scrolled back, the history's rows), as `snapshot` does.
- *F14, copy screen as golden.* `screenFileOf` and `writeScreenFile`
  (`core/screen_file.ts`) are twk_test's `ScreenFile.of` and `write` in
  TypeScript: the same style names (`colorName`, `attrNames`, `styleName`
  with the blank rule: a space shows its background alone), the same
  characters for the legend. The unit test writes the screen of
  `packages/twk_test/test/screen_file.golden.txt` from cells and holds the
  result equal to that file. The menu puts the text on the editor's
  clipboard through the existing `clipboard` request.
- *F13, the inspector.* `describeCell` is the tip's text. It is a switch of
  the menu (off at first); the pointer's cell comes from `cellGeometry()` and
  `cellAt` of `pick.ts`. A pick (`main.ts`'s mousedown in the pick mode) shows
  the same tip pinned, with the inspector off too, until the pick ends.
- *F15, the frame diff.* The facade keeps the words of the rows of the
  last frame (`frameDiff(on)`, off at first) and tells `onFrameDiff` the
  cells that changed, `[x0, y0, x1, y1, ...]`, comparing the `ScreenView`'s
  changed rows cell by cell (a glyph or a style id; a frame that redraws
  everything, as the first, a resize or a new theme, is not told).
  `dom_tools.ts` draws them as outlines (runs of one row in one rectangle)
  that fade in 0.7 s.
- *F16, the menu.* The facade's `onContextMenu` is registered, which makes the
  widget keep the browser's own menu from showing; `CellTools` gives it the
  entries of `menuEntries` and `dom_tools.ts` draws them (VS Code's theme
  variables; Escape, a click elsewhere or the page losing focus close it).
  Ctrl+F is not bound: a twk app may use it. Not in the menu: clear. The
  xterm.js terminal keeps VS Code's own menu.
- *F17, title and directory.* `TerminalRequest` has `title` and `cwd`;
  both adapters send them, for OSC 0 and 2 (`titleOf`: control characters
  dropped, 200 characters) and for OSC 7 (`cwdOf`: a `file://` URI only): the
  facade from the emulator's `TitleChanged` and `WorkingDirectoryChanged`,
  the xterm adapter from parser hooks that go on to xterm.js's own handling.
  No switch: it is what the app says of itself. The panel's title becomes
  `counter.dart: <title> · twk 100x30 · …`; the directory, kept where its URI is
  this machine's (`localPathOf`), is in the status bar's tooltip. Both go
  when the app connects or goes away.
- *Tests.* Unit: `cell_tools.test.ts` (the tools over the fake widget and a
  fake of what draws), `screen_file.test.ts`, `emulation.test.ts`,
  `protocol.test.ts`, `answers.test.ts`, `surface_contract.test.ts` (both
  adapters), `terminals.test.ts`, `terminal_status.test.ts`. Chrome:
  `facade_test.dart` (title and cwd requests, `cellAt`, `screenCells`,
  `frameDiff`), and `tool/webview_check.cjs` runs the menu, the tip, the
  outlines and the find bar of `dom_tools.ts` on the compiled widget.
- *Left.* F18 (bell), which the user did not choose.

**As built (S11b, task `vsx-own-s11b-followups`).** What S11 left, but F18.

- *Palette commands.* `twk.copyScreenAsGolden`, `twk.toggleCellInspector`,
  `twk.toggleFrameDiff` act on the active twk terminal of an app (`theTerminal()`;
  not a recording's player, whose requests nobody serves). `TwkTerminal.tool`
  gives its view `tool(name)`, the webview gets `{type: 'tool', tool}`
  (`CellToolName`, `protocol.ts`) and `main.ts` runs `CellTools.run`: the menu's
  entries and the commands are one code. The inspector and the diff draw over
  the widget's cells, so on an xterm.js terminal `TwkTerminal.tool` throws and
  the command says to choose the profile `twk`.
- *Cells for xterm.js.* `screenCells()` is a member of the port
  (`TerminalSurface`), and `XtermSurface` makes it from the buffer shown
  (`viewportY`, as `snapshot`): colours as twk's `Color` values (default,
  palette, RGB), the attribute bits, a wide glyph's second half as width 0. What
  xterm.js's API does not give is left out: the underline's colour and style (a
  plain underline), the link of a cell, and whether the cursor is hidden, which
  the surface keeps from parser hooks on DECTCEM, DECSTR and RIS (they go on to
  xterm.js's own handling). A unit test draws the screen of
  `packages/twk_test/test/screen_file.golden.txt` with escape sequences into
  headless xterm.js and holds the written file equal to it. Without the widget
  the page has no `CellTools`: `main.ts` copies the golden with
  `copyScreenAsGolden`. The menu stays the widget's.
- *A right click in the real suite.* `suite/cdp.ts` is a small client of the
  window's DevTools protocol: `runTest.ts` starts VS Code with
  `--remote-debugging-port=0` (random, loopback only, the port in
  `DevToolsActivePort` of the user-data directory the suite owns, given to the
  tests as `TWK_VSCODE_USER_DATA`) and the case sends the browser's own
  `Input.dispatchMouseEvent`: a right click on the terminal's `#terminal` (found
  in the webview's frame through `contentDocument`), the menu's golden entry
  clicked at its place, the clipboard (a sentinel first) read for the file, parsed
  and held to the screen's size; then the palette's command copies the same
  text. A second case runs the command on an xterm.js terminal.

**What becomes emulator-independent, and what is xterm-only.**

- Emulator-independent, moved or kept behind the port: `main.ts` (the page's
  shell: the messages, the player bar, the pick mode, the theme observers; its
  xterm lines move into `XtermSurface`), `protocol.ts`, `clipboard_keys.ts`
  (keys told by place), `pick.ts` (it takes numbers, not a term),
  `trace_replay.ts` (already over `ReplayTerminal`), `core/capabilities.ts`
  (it says what to declare and answer; the adapter does it), `core/emulation.ts`
  (the pure parsers of requests and replies: the xterm adapter calls them from
  parser hooks, the twk adapter's widget emits the same `TerminalRequest`
  values from the emulator's events, `NotificationRequested`,
  `ProgressChanged`, `ClipboardWrite`, `PointerShapeChanged`:
  `packages/twk_term/lib/src/emulator/events.dart:124,141,50,217`).
- `theme.ts` is half and half: `terminalTheme` reads the `--vscode-terminal-*`
  variables into xterm.js's `ITheme` (imports its type, `theme.ts:7`); it
  becomes a neutral `TerminalTheme` (the same keys) with `XtermSurface` mapping
  to `ITheme`; the 16 colors and the rest go to the widget as `0xRRGGBB`.
- xterm-only, and gone from the twk adapter, kept for the xterm one:
  `answers.ts` (173 lines of handlers on xterm.js's parser, `answers.ts:80-135`:
  DECRQM, DA1, OSC 10/11/4 drops, XTVERSION, `CSI 16 t`, the kitty keyboard
  stack, OSC 777/9/52/22/8) and `core/kitty_keyboard.ts` (343 lines, the
  encoder xterm.js lacks): the emulator answers these and encodes the keys
  itself (`emulator.dart:973` `sendKey`, `input.dart` `kittyKeySequence`, the
  keyboard flags stack per screen, `emulator.dart:56`). What stays on both sides
  is the policy: the presets of `core/capabilities.ts` say which queries to
  deny, what XTVERSION says, whether the cell size is answered. On xterm.js the
  policy is installed as hooks; on the widget it is the emulator's
  *answers policy* (2i.2, D8): the widget gets `configure(answers)` with the
  same `Answers` value (`capabilities.ts:291`).
- The extension's unit tests that use `@xterm/headless` as the oracle
  (`answers.test.ts`, `twk_probe.test.ts`, `trace_replay.test.ts`,
  `cast_golden.test.ts`, `core/trace.test.ts`, `headless_view.ts`) stay on it
  while the xterm adapter lives: they test the xterm adapter and the pure core.
  Tests of the twk adapter's policy are Dart tests over the same
  `twk_probe` cases (2i.9), and the extension host never holds an emulator
  (`snapshot` goes through the webview: `app/webview_view.ts:166`), so nothing
  in `app/` or `vscode/` changes for the swap but the page's HTML and the
  `answers` message.

**Selection by capability preset, during the transition.** A preset is a value
of `core/capabilities.ts` (`presets`, `capabilities.ts:122-131`); it gains the
member `terminal: 'xterm' | 'twk'`. The profile named `xterm.js` stays the
default; new profiles `twk` (the widget, everything it has built in: kitty
keys, graphemes, ambiguous width as it is configured, all on) and the existing
switches apply to either (a switch the widget cannot do says so in the report:
`core/report.ts`'s rows are computed from `answersOf`, so they follow). The
page loads the adapter the `answers` message names (`panel.ts` already writes
the page's scripts per terminal: `panel.ts:232-252`; the twk page differs by
its module and a `connect-src`, 2i.5). A webview whose Chromium lacks what
dart2wasm needs reports it in `ready` and the extension answers with the xterm
profile and a notice (a probe of `WebAssembly` features in `TwkSurface.open`,
2i.5), so an old VS Code is never broken by a profile.

### 2i.2 Where the Dart widget lives

What compiles where: `package:twk_term/twk_term.dart` is a web-ready library
already (`pubspec.yaml` says `platforms: web`; `pty_web.dart` and
`raw_tty_web.dart` stand in for the pty and the raw tty), but it exports the
widget `TerminalView` and, through it, `twk`; the spike compiled
`src/emulator/emulator.dart` alone and got a 175 kB module including a canvas
renderer (`render.wasm`, 62.7 kB gzip). The spike's dart2js attempt failed
at start (`Int64List` in `style.dart` and `render/grid.dart`), so everything
here is dart2wasm, as `twk_web` already is (`packages/twk_web/README.md`,
"Building").

Options weighed:

1. **The widget in `twk_web`; `twk_web -> twk_term`** through a new library
   `package:twk_term/emulator.dart` exporting only `TerminalEmulator`,
   `TerminalLine`, the events, the modes, the input encoders (what
   `lib/twk_term.dart` already exports minus the pty and the view). One new
   edge. No cycle: twk_term depends on `twk`, `twk_core`, `meta`
   (`packages/twk_term/pubspec.yaml`). The gallery already depends on both
   (`packages/gallery/pubspec.yaml:19,32`). `twk_web` stays the package whose
   subject is a twk app in a browser, and the widget is what `runWebApp`
   shows it on.
2. The widget in `twk_term` behind a web-only library
   (`package:twk_term/web.dart`). No new edge, but twk_term gains the `web`
   dependency and a second job (a browser UI toolkit) in a package that is an
   emulator and a pty; `twk_web` would still need it to mount the widget.
3. A new package: not allowed (no new packages under `packages/`).
4. The widget in the extension (`editors/vscode/` with its own Dart
   entry, compiled in the extension's build, no `twk_web`): the extension then
   owns a Dart renderer and `twk_web` cannot share it, which was the report's
   main argument for doing it once in Dart.

**Recommendation: option 1, marked as the user's decision (D2).** The VS Code
entry point is a program of `twk_web` (`packages/twk_web/web/vscode_terminal.dart`
next to `web/main.dart`), so no workspace member is added; the extension's
build calls `dart compile wasm` on it (2i.5).

What the widget asks of `twk_term` (D8), each a slice of its own because it is
product code, none on the emulator's hot path (`bench` and `wasm-alloc` are
the checks of each):

- `package:twk_term/emulator.dart`, the emulator-only library.
- **An answers policy** on `TerminalEmulator` (a small value: queries denied,
  XTVERSION's name or none, whether `CSI 16 t` answers, the colors it reports),
  because the extension's whole point is a terminal that does less on demand
  (`capabilities.ts:309` `answersOf`: deny DECRQM modes, drop OSC 10/11/4,
  drop DA1). Today the answers are inline in `dispatch.dart` and
  `emulator.dart` with no switch.
- **DEC 2048, in-band resize** (not among the modes of `modes.dart:9-90`, 2027
  and 2031 are): the emulator reports its size on a resize when the program set
  it; feature F3 of 2i.8.
- **The parser keeping image strings** (the sixel DCS is `dcsIgnore`,
  `parser.dart:801`, told by `onIgnoredString` at `parser.dart:169`; APC for
  kitty graphics likewise): 2i.6.
- **Nothing for dirty rows**: the emulator keeps none and needs none, see the
  measurement in 2i.3.

### 2i.3 The renderer

**What the renderer reads** (all public today): `line(y)` and
`scrollbackLine(i)` (`emulator.dart:491,502`) give a `TerminalLine` whose
`words` is a `Uint64List`, per column the low 32 bits the glyph word (a code
point or an interned cluster id from `GlyphTable`, with `kWide` on the leading
half and `kCont` on the trailing half, `surface.dart:35-43`) and the high 32
bits the style id (`buffer.dart`, `TerminalLine`; `cell_words.dart:19-30`); `styles`
answers `fgOf`, `bgOf`, `underlineColorOf`, `attrsOf` (bold, dim, italic, the
five underline styles, blink, reverse, strike, overline: `style.dart:140-`),
`rgbOf` and `linkIdOf`/`linkUri`; `glyphs.stringOf(id)`; `cursorX`, `cursorY`,
`cursorVisible`, `cursorShape`, `wrapPending`, `mode(...)`,
`defaultForeground/Background`, `palette`.

One trap for any atlas keyed by glyph id: `GlyphTable` and `StyleTable` free
and reuse ids in a sweep (`surface.dart:101-104`, `emulator.dart:236-245`); an
id kept across a sweep names another cluster. The renderer keys its atlas by
the cluster's text and its style bits, not by id, and drops its per-id caches
when `glyphs.sweeps` or `styles.sweeps` changes (the prototypes do).

**Dirty rows: the emulator tracks none; a compare is cheaper than a mark.**
The emulator has no damage tracking (`TerminalLine.used` and `stale` are
write-extent bookkeeping, `buffer.dart:150`, not damage; `onScrolled` tells
scrolls, `emulator.dart:211`). The view model keeps the last words of each
visible row and finds the changed rows by comparing them. Measured, dart2wasm
under node 26.15 on s1, pinned to CPU 15, median of 7, per frame of 120x50
(`draw/model_bench.dart`, which feeds the frame, then compares):

| workload | feed us | compare us | build instance data us | copy to a JS array us | rows changed |
|---|---:|---:|---:|---:|---:|
| frames-spinner | 4.3 | 12.3 | 3.4 | 1.2 | 1.2 |
| frames-log-bar | 4.2 | 2.5 | 58.1 | 18.7 | 48.0 |
| frames-list-scroll | 2.1 | 3.0 | 59.7 | 19.9 | 50.0 |
| frames-dash | 4.5 | 5.2 | 48.6 | 18.8 | 41.0 |
| frames-tree-all | 14.1 | 2.4 | 59.8 | 20.8 | 50.0 |
| frames-shift | 6.9 | 2.2 | 58.6 | 20.4 | 50.0 |
| color (5 MB, per read) | 264.8 | 2.5 | 57.5 | 20.2 | 49.0 |
| cat (1.6 MB, per read) | 68.4 | 3.0 | 54.5 | 19.8 | 47.4 |

"Build instance data" is the view model's part of a renderer-independent frame: per changed
cell the glyph, foreground, background and attributes as four 32-bit words, style lookups cached by
style id; "copy" is `Uint32List.toJS` of the changed span (dart2wasm copies; 96 kB for all 50 rows),
what a WebGL upload takes. Together under 0.1 ms a frame for all 50 rows changed.

The compare is 2 to 5 microseconds a frame (12 where nearly all rows are
equal and all 50 must be compared: 6000 words at about 2 ns a word), the
same order as the parse of a twk frame (2 to 14 microseconds) and under 0.1 %
of 16 ms; a dirty bit in the print path would cost the hot path instead,
which `bench` guards to 2 %.
Decision: the view model compares, the emulator stays as it is. A scrolled
region is found by the same compare (a scrolled row differs in all its words),
and `onScrolled` is left for a later copy-the-pixels optimisation that this
does not need.

**Canvas 2D or WebGL2.** What was measured, in Chrome 159 headless, local
(a noisy machine, 23 threads shared with other work; there is no GPU in
headless Chrome here: `webgl2` is unavailable without flags and with
`--enable-unsafe-swiftshader` it is a software rasteriser, so WebGL2's
**GPU time was not measured, and its CPU-side numbers are for submission only**; it was measured later, in a headed VS Code on the GPU: 2i.10).
All from dart2wasm, every DOM call an interop call, as the widget's will be
(`draw/draw_bench.dart`). `runs` is the spike's renderer: a `fillRect` and a
`fillText` per run of cells of one style. `cells` is a 2D canvas with a glyph
atlas on a second canvas and one `drawImage` per cell, the correct placement.
`gl` is WebGL2: an alpha-mask atlas, one instanced draw of cols x rows quads,
the changed rows' instance data uploaded with `bufferSubData`. The numbers:

| workload (rows changed) | DPR 1 runs chg | DPR 1 cells chg | DPR 1 gl chg | DPR 1 runs all | DPR 1 cells all | DPR 1 gl all | DPR 2 runs chg | DPR 2 gl chg |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| frames-log-bar (48.0) | 0.660 | 8.426 | 0.868 | 0.666 | 8.425 | 0.980 | 1.206 | 3.944 |
| frames-dash (41.0) | 0.828 | 4.446 | 0.408 | 0.967 | 8.632 | 0.433 | 1.087 | 1.288 |
| frames-shift (50.0) | 3.787 | 19.690 | 0.546 | 4.017 | 18.185 | 0.391 | 6.705 | 0.820 |
| color (49.0) | 1.666 | 71.363 | 0.326 | 1.721 | 74.698 | 0.406 | 6.300 | 0.555 |

Milliseconds a frame, the frame's draw call(s) only (the feed excluded), median of 3 rounds of 300 frames (100 for `gl`, 150 for DPR 2). `chg` draws the rows the compare found changed, `all` every row; the column heads of `runs` and `cells` are before the flush, and a `getImageData` flush after each frame changed none of them by more than the noise (`all.out` has both). `gl` was drawn into a 16x16-pixel canvas, so that SwiftShader's rasterising of a 1000x850 target is not in the number, and not flushed: it is the CPU side of submitting a frame. At DPR 2 (a canvas four times the pixels, a font twice the size) `runs` costs 1.3 to 3.8 times what it did at DPR 1, as a 2D renderer's raster work grows with the pixels; `gl`'s submission stays 0.5 to 1.3 ms (3.9 ms on `log-bar`, the frames that fill a four times bigger atlas, whose whole canvas this prototype re-uploads).


What the numbers say, and what they do not:

- The cost is the number of calls into the canvas, not the wasm-to-JS
  boundary. A call from dart2wasm into a JavaScript function costs 7 to 18 ns
  (`draw/interop_bench.dart`, node 26.15 on s1, pinned, 2 million calls a
  round, three rounds agreeing: 11 ns for four numbers, 7 ns for a string and two
  numbers, 16 to 18 ns for an object and eight numbers), so 6000 of them are
  0.1 ms; what the 2D canvas charges for each `drawImage` or `fillText`
  in headless Chrome without a GPU (so, I take it, with a software
  rasteriser) is of the order of a microsecond (derived, not measured
  apart: `cells`'s 4.4 ms on `dash` over some five thousand calls), which is
  where `cells`'s milliseconds come from. A per-cell 2D
  renderer makes thousands of canvas calls a frame, a run-based one hundreds,
  WebGL2 a fixed handful (one `bufferSubData` for the changed span, one
  instanced draw, plus the atlas's `texSubImage2D` for glyphs not seen before),
  whatever the number of cells.
- WebGL2's submission is 0.3 to 1.0 ms a frame at DPR 1 in all four workloads, flat across the changed rows and all of them and across `shift` and `color`, the two heaviest for the others; that figure includes rasterising the glyphs new to the atlas (log-bar's higher figure is its first frames filling it) and a re-upload of the whole atlas canvas each time it changes, which a real renderer does not do (it uploads the new slots): an upper bound on the CPU side of a frame. This says the CPU side of
  WebGL2 is small and does not grow with the cells; it does not say how long the
  GPU takes, and a software rasteriser's would be no guide
- `cells` on `color` (71 ms) is, probably (not checked), an artefact worth
  keeping: this 2D atlas keys a glyph by its color too (the glyph is drawn in
  its color), and a 24-bit-color workload overflows it and rebuilds it; the alpha-mask atlas of WebGL2 keys by
  glyph and style bits only and tints in the shader. That is a reason against
  the 2D-atlas design, not a measure of Canvas 2D's best.
- `runs` is fast but wrong in the ways the task lists: a run's `fillText`
  drifts where a glyph's advance is not the cell's (emoji, wide glyphs, a
  fallback font), and it cannot draw box and block characters exactly. Its
  correct use is ASCII only, with the cell width taken from the font's
  unrounded advance; everything else is placed per cell.
- Not measured, and why: the GPU's time (no GPU is available to headless
  Chrome here: `webgl2` is null without flags, and with
  `--enable-unsafe-swiftshader` the context is Vulkan on SwiftShader, a CPU
  rasteriser, `GL: ANGLE (Google, Vulkan 1.3.0 (SwiftShader Device (Subzero))`;
  the machine has an RTX 4080 SUPER that headless Chrome did not use, and a
  headed Chrome would have opened a window on the user's desktop, so none was
  tried); the compositor; a person's perception; Firefox and Safari. The
  argument for WebGL2 beyond the call count is that it is what VS Code's own
  terminal uses (`@xterm/addon-webgl`), the bar for polish, and that its cost
  in a frame does not grow with the number of styled cells, which a 2D
  canvas's does.

**Decision (D3).** WebGL2 with a glyph atlas is the renderer; Canvas 2D is the
second adapter of `CellRenderer`, chosen where WebGL2 is unavailable or the
context is lost (a webview may be denied a GPU), drawing ASCII in runs and the
rest cell by cell. Both read the same view model, so correctness is tested once
(the browser tests compare each adapter's pixels with the model's
expectation). A renderer slice (2i.9) re-measures with a real GPU on the
user's machine before the default switches: the number to hold is a frame of
the `shift` and `color` workloads under 4 ms of CPU in the page on a 120x50
screen at DPR 2.

**Against xterm.js and other terminals** (the project's rule for its own
terminal: time, allocations, GC). Known: parsing is on par with xterm.js's
headless parser, with the heavy-SGR case 1.8 times slower
(the spike `vsx-own-emulator-spike`, s1), and the spike's canvas draws a twk frame 1.2 to 5.5
times faster than xterm.js's DOM renderer, which redraws every row for any
twk frame but a spinner's (the same report; xterm.js's own WebGL renderer, the
fair rival, was not measured against). Not known, and owed by the slices that
build them: the widget's allocation per frame and the wasm GC's pauses over a
minute of the `color` workload against xterm.js's JS heap and GC (S2 adds the
renderer-independent frame path as a `tool/wasm_alloc` load, held to a budget as the
emulator's are, `AGENTS.md`'s `wasm-alloc`; the view model reuses its
`Uint32List`s and builds no string per cell on the WebGL path); xterm.js with
`@xterm/addon-webgl` and Ghostty/Alacritty/kitty for the frame, key-to-pixel
latency and memory of a held scrollback (S2's handover reports them against the
xterm adapter in the same page; the native terminals are the reference for
latency only, not a target). Explicit couplings only: the widget takes its
ports (clock, clipboard, text shaper, host events) through its constructor; no
globals, no values shared between packages by zone.

**The renderer's contract, each item with where its truth comes from:**

- *DPR and size.* Device pixels are the unit: the canvas is
  `cols * cellW * dpr` by `rows * cellH * dpr`; the cell size in device pixels is
  the font's unrounded advance and the line height times DPR, rounded once to
  whole device pixels, and the rounding is what `CSI 16 t` and the pick's
  cell geometry report (the CSS size is the device size over DPR). A change of
  DPR (`matchMedia('(resolution: ...)')`, zoom) rebuilds the atlas and redraws.
- *Font.* Today the page reads `--vscode-editor-font-family` and `-font-size`
  (`main.ts:35-37`): the editor's, not the terminal's. The widget takes a
  `font` value, and the extension, which can read VS Code's configuration
  (the page cannot), sends `terminal.integrated.fontFamily`, `fontSize`,
  `lineHeight`, `letterSpacing`, `fontWeight`, `fontWeightBold` (falling back to
  the editor's family and size) in a new `font` message, again when the
  configuration changes. Fonts
  load asynchronously: the atlas is rebuilt on `document.fonts.ready` and the
  `loadingdone` event.
- *Wide glyphs and emoji.* One instance per leading cell; a wide glyph's quad
  is two cells wide and the trailing `kCont` cell draws only its background;
  color emoji go to an RGBA atlas page (the alpha-mask page is white-on-alpha,
  tinted by the foreground), chosen by the cluster's emoji presentation. A
  cluster (DEC 2027 on) is one atlas entry, not a run.
- *Box drawing and blocks (U+2500-259F, braille, the Powerline range
  E0B0-E0B3) are drawn, not taken from the font*: rectangles and lines to the
  cell's exact pixel box, so adjacent cells join without a seam at any DPR or
  font; the atlas holds them as generated glyphs (the cell is the unit).
- *Attributes.* Bold and italic are font variants (`bold`, `italic`,
  `bold italic` atlas keys); dim blends the foreground with the background at
  the shader; reverse swaps at the view model; underline styles
  (single, double, curly, dotted, dashed, with `underlineColorOf`),
  strike and overline are drawn as shader-side line segments in the cell, not
  glyphs; blink is a phase bit of the instance data (a timer toggles it, no
  per-cell work); hidden draws the background only.
- *Cursor.* Block, underline and bar and their blinking forms
  (`cursorShape`, `CursorShape`), the hollow block when the terminal is not
  focused, the cursor color from `cursorColor` (OSC 12) or the theme's, the
  cell's own foreground under a block cursor (the kg decision
  `default theme is the terminal's own colors`: Konsole's block paints the cell
  under it in its fg, and twk writes blanks fg-agnostic: the widget does the
  same on purpose). The cursor is an overlay instance, so moving it changes
  two cells' data, not a row.
- *Bidi.* The widget does no bidi and says so to the app: a cell is drawn
  alone with `direction = 'ltr'` and no reordering across cells, as the kg
  decision `bidi: the app reorders by uax #9...` asks of a terminal that cannot
  be stopped from reordering; DECRQM 8 is not recognised, so the app reorders.
- *Theme.* The 16 ANSI colors, foreground, background, cursor, selection,
  inactive selection from `webview/theme.ts` as `0xRRGGBB` to `palette`,
  `defaultForeground`, `defaultBackground` (`emulator.dart:384-395`), so the
  app's OSC 10/11/4 queries are answered from the emulator with the theme
  (what `main.ts:44-52` relies on xterm.js for). A theme change redraws all rows.
- *Selection and links* are overlay instances, below.
- *Scrollback viewport.* The viewport is `scrollOffset` lines back
  (`emulator.dart:555` `paint` takes the same notion); wheel and keys move it;
  a write while scrolled back keeps the viewport where it is unless it was at
  the bottom (the same rule as xterm.js and VS Code).
- *Synchronized output (2026).* The view model draws no frame between a
  `CSI ? 2026 h` and its `l`, so a half-drawn twk frame is never shown; the
  presenter of twk_core writes it (`doc/internals/terminal`).

### 2i.4 Input

All of it is layer 2, pure over plain values, so the VM tests drive it; layer
4 copies the browser's events into those values.

- **Keys.** `DomKey` (the fields `main.ts:141-153` already copies: `key`,
  `code`, modifiers, `location`, `repeat`, lock states, `isComposing`, the
  event type) to a twk `KeyEvent` (`events.dart:352`: code, char, modifiers,
  kind press/repeat/release, `baseChar` for the kitty base-layout key,
  `keypad`), then `emulator.sendKey`, which encodes as the program's modes
  want: legacy, application cursor keys, keypad, kitty flags 1 to 31
  (`emulator.dart:973`, `input.dart:156` documents the encodings). The table
  is `kitty_keyboard.ts`'s facts re-derived from `KeyboardEvent.code`/`key`,
  and the same cases test both (the TypeScript tests' vectors become a shared
  JSON golden, as `shell_wire.golden.json` is for the wire). Release events and
  the modifier keys alone need `keyup` handling and the lock states; macOS
  Option and Cmd rules are `kitty_keyboard.ts`'s, which the port carries
  over unchanged. A key in an IME composition is not sent.
- **Keys VS Code takes first.** Inside a webview a key not handled by the page
  goes to VS Code; the page decides by `beforeKey` (`clipboard_keys.ts`:
  copy, paste by place; the Hot Reload and Hot Restart chords,
  `main.ts:138-140`) and leaves them unhandled so VS Code gets them
  (`return false` is the page not preventing them). The widget gives the same
  hook, called first with the `DomKey`; true means "mine, stop".
- **IME.** A hidden `<textarea>` at the cursor's cell (moved by the cursor,
  the font's size, transparent) takes focus; `compositionstart/update/end`
  and `input` events feed the state machine; the preedit text is drawn in the
  textarea at the cursor (the browser positions its candidate window from the
  textarea's rect, which is why it follows the cursor), the committed text is
  sent as text. Dead keys and AltGr arrive as `keydown` with `isComposing`
  or `key` = the composed char and are not encoded as key events. This is
  what xterm.js's `CompositionHelper` does, and the same textarea carries the
  screen reader's focus (below).
- **Paste.** The extension's flow stays (`main.ts:118-136`: the page asks, the
  extension reads VS Code's clipboard, answers `paste`): `emulator.sendPaste`
  brackets it where mode 2004 is set and ends lines with CR
  (`emulator.dart:998`); the markers in the text are removed first
  (`withoutPasteMarkers`, extension side, unchanged). The textarea's own
  `paste` event is `preventDefault`ed as today, so nothing pastes twice.
- **Mouse reports.** `DomPointer` (client x, y, button, buttons, modifiers,
  wheel deltas) to a cell and the pixel offset in it
  (`MouseEvent(x, y, offsetX:, offsetY:)`, `events.dart:501`), then
  `sendMouse`, which encodes by the program's protocol (1000, 1002, 1003) and
  encoding (SGR 1006, pixels 1016, URXVT, X10: `modes.dart:44-70`,
  `emulator.dart:469-480`). The X10 form is binary: the widget's input goes to
  the page as bytes and `protocol.ts`'s `input` message gains the
  `Uint8Array` form (it carries a `binary` flag today, `protocol.ts:54`);
  both ends are ours.
- **Wheel.** With mouse reporting on, the wheel is reported (buttons 64-67);
  with `alternateScroll` (1007) on the alternate screen it sends arrows;
  otherwise it scrolls the viewport. Shift forces the viewport. A trackpad's
  small deltas accumulate to whole lines (a remainder kept), and
  `deltaMode` lines/pages are honoured.
- **Selection.** Over cells, not pixels, so it is exact on wide glyphs and
  survives a resize: anchor and head as (absolute row, column) where the row
  counts scrollback and screen together; drag, double click (word: the
  emulator's `TextSegmenter` class of the cell, with the set of word
  characters from VS Code's `terminal.integrated.wordSeparators`),
  triple click (the line, following soft wraps: the line's `wrapped` flag,
  `buffer.dart:143`, which reflow keeps), Alt-drag rectangle, Shift+click
  extends, and **Shift forces selection while the app has the mouse**
  (the rule of `DESIGN.md` part 0, `macOptionClickForcesSelection` not set).
  The selection survives scrolling and is drawn as an overlay (the selection
  color; the inactive color when the terminal is unfocused). The copied text
  is the cells' text with trailing blanks of a line trimmed and soft-wrapped
  lines joined; it goes to the extension as the `clipboard` request as today.
  Copy on select is a setting, off. A selection is cleared by output that
  changes the selected cells, as xterm.js does (the view model compares the
  selected rows' words, which it already keeps).
- **OSC 8 links.** The cell's `linkIdOf`; hover draws the underline across
  the link's whole run of cells (the same link id and the same uri, adjacent
  cells, also across a soft wrap) and sets the pointer to `pointer`; a click
  (Ctrl/Cmd click when the app has the mouse; plain click otherwise, the
  rule xterm.js applies) raises `linkActivated(uri)`, which the extension
  checks (`isSafeLink` http/https/mailto and the file links,
  `answers.ts:164-168`, `app/terminal.ts`) exactly as now. The URL detection
  of plain text (web links, file paths with `:line`) is a feature (2i.8, F8),
  not parity: xterm.js's extension does not do it either.
- **Accessibility.** A screen reader needs the text in the DOM. The widget
  keeps a visually hidden `<div role="log" aria-live="off">` mirror of the
  rows (`role="listitem"` per row, text only, rebuilt for the viewport at most
  every 100 ms after a change, and the newly written lines announced through a
  polite live region like VS Code's own terminal: `accessibility.verbosity`
  is VS Code's, the widget takes a `screenReaderMode` option from
  `editor.accessibilitySupport`, so the mirror costs nothing when no reader
  is on); the textarea carries `aria-label="Terminal"` and
  `aria-multiline`; the cursor row is `aria-current`. This is what
  `DESIGN.md` part 0 says xterm.js leaves off in the extension today (screen
  reader mode is not turned on), so it is parity-plus; tested with the DOM's
  accessibility tree in the browser test, not with a real reader (not run).

### 2i.5 Build, gates, what ships

**The build.** The entry point is `packages/twk_web/web/vscode_terminal.dart`
(a program that exports the widget to JavaScript and does nothing else), and
`dart compile wasm` writes `terminal.wasm`, `terminal.mjs` (its loader) and
`terminal.support.js` beside it (the spike's `render.mjs` imports its
support file, `draw/out/draw.mjs`). The extension's `npm run compile` is tsc
only (`package.json:766`), and it stays so; the module is a step of the
repository's build, which has the Dart SDK:

- a new xtask task `vscode-terminal` (gates `handover`, `ci`, `ci-os`) compiles
  the entry point into `.dart_tool/vscode-terminal/` (`terminal.wasm`,
  `terminal.mjs`); `vscode-compile` `needs` it and, after tsc, runs
  `npm run copy:terminal` (`editors/vscode/tool/copy_terminal.js`) in the
  gate's copy, which puts the two files into `out/media/terminal/`; a
  developer's `npm run build:terminal` in `editors/vscode` compiles to the
  same directory and copies (the extension is run from `editors/vscode/out`,
  `tool/xtask/vscode.dart:11-14`);
- `.vscodeignore` (`!out/media/terminal/terminal.wasm` and `.mjs`; the source
  map and `terminal.support.js`, which no page loads, stay out) and the package
  step's exact file list (`tool/xtask/vscode.dart`'s `vsixRequired`: the entry,
  `twk_surface.js`, the two terminal files and the three xterm files) hold the
  `.vsix` to them; `vscode:prepublish` (`clean`, `compile`, `copy:terminal`)
  puts the files back after the clean, which is why the copy is a script of the
  package and not a step of xtask only. xterm.js's three files stay in the
  `.vsix` while the xterm adapter does; they leave in the slice that removes it.

**What goes into the VSIX, and how big.** The spike's module with the emulator
and one canvas renderer was 175 kB (62.7 kB gzip); the bench build of this
design, with three renderers and the bench's code, is 264 kB (92.9 kB gzip -9, 76.2 kB brotli), and 238 kB (84.4 kB gzip, 68.7 kB brotli) for the emulator alone, the build the model bench used; both from `dart compile wasm` of Dart 3.14.3, default options, and the loader beside it 8 kB (2.6 kB gzip). The widget of this design adds the input, selection, links and accessibility layers and the atlas, so I estimate 330 to 400 kB raw and 110 to 130 kB gzip. A `.vsix` is a zip, so
the gzip figure is the one that counts: the widget adds about 90 to 130 kB
compressed beside xterm.js's 148.7 kB compressed (xterm.js 6.0.0 with fit and
image addons, measured by the spike), and replaces it once the xterm adapter
goes, as a net saving of 20 to 60 kB with the image addon's 25 kB included in it
until images are done. An estimate; the number to hold is "no more than xterm.js
and its addons" and the slice that builds the entry point reports the real one.

**Load time.** Chrome 159 headless on this machine, one run of the bench page: importing the loader 4.9 ms, `compileStreaming` of the 264 kB module 3.8 ms, `instantiate` 3.9 ms, 12.6 ms in all, before the first frame. Under node 26.15 on s1, pinned to CPU 15, five cold processes of the emulator's 238 kB: compile 2.4 to 2.5 ms, instantiate 2.8 to 2.9 ms. V8 compiles functions lazily, so the first frames pay for the code they touch; that was not measured apart. The cost is paid once per webview, and every twk terminal is a webview of its own (and the trace viewer another), so ten open terminals are ten modules; Chrome can cache compiled code for a module it streams from a URL, which bytes posted as a message cannot (not checked in a webview, whose resources go through VS Code's own protocol)

**CSP** (`src/vscode/panel.ts:239`): the page already allows
`'wasm-unsafe-eval'` (for the image addon's sixel decoder) and
`img-src ... blob: data:`. What the widget adds is `connect-src ${w.cspSource}`,
because `default-src 'none'` forbids the `fetch` that `compileStreaming` does of
the module (the `.mjs` loads through `script-src`'s `cspSource`, the
`<script type="module">` of the page, as `main.js` does). The alternative is
to have the extension read the `.wasm` and post it as bytes with `WebAssembly.compile`
of them: no `connect-src`, no streaming compile, one more message; the
`fetch` is preferred (the browser can cache the compiled code), the bytes are
the fallback if a VS Code refuses the `fetch`. `localResourceRoots` (`panel.ts:23`)
gains `out/media/terminal` (already under `out/media`).

**Who can run it (D5, decided by the user).** `packages/twk_web/README.md`
says a dart2wasm build runs where WasmGC, JS string builtins and exception
handling are: Chrome and Edge 137, Firefox 134, Safari 26.2. A webview is
Electron's Chromium: this machine's VS Code 1.148.0 is Electron 43.8.10 with
Chrome 150.0.7871.250 (read from the binary), so it runs. The extension's
`engines.vscode` was `^1.95.0`, Electron 32 with Chrome 128, which does not.
The user decided (the knowledge entry "own terminal widget: in twk_web over
package:twk_term/emulator.dart") to raise it at once to the first VS Code
whose Electron's Chromium is 137 or later, and to keep the xterm.js adapter
as the fallback of the probe (2i.1) for a webview that cannot load the module
all the same (a missing file, a Chromium built without a feature).

*The version of `engines.vscode`: `^1.103.0`.* Verified on 2026-12-18 against
primary sources, not from memory:

- Electron's releases (https://releases.electronjs.org/release/v36.0.0 and
  `.../v37.0.0`): Electron 36.0.0 ships Chromium 136.0.7103.48, Electron 37.0.0
  Chromium 138.0.7204.35. No Electron release carries Chromium 137, so
  Electron 37 is the first with Chromium 137 or later.
- VS Code's source, the Electron `target` of each release branch's `.npmrc`
  (https://raw.githubusercontent.com/microsoft/vscode/release/1.102/.npmrc and
  `.../release/1.103/.npmrc`): 1.102 has `target="35.6.0"` (Electron 35, Chromium
  134; the 1.101 notes say "Chromium 134.0.6998.205 and Node.js 22.15.1"), 1.103
  has `target="37.2.3"`.
- VS Code's release notes of 1.103 (https://code.visualstudio.com/updates/v1_103,
  Engineering, "Electron 37 update"): "This update comes with Chromium
  138.0.7204.100 and Node.js 22.17.0".

So 1.103 (July 2025) is the first stable VS Code with Chromium 137 or later; its
Chromium is 138, one above what dart2wasm's output needs. `@types/vscode` is
`~1.103.0` with it (vsce refuses a typing newer than the engine), and the
manifest test holds the two to each other. Raising the engine is also what
makes the fallback rare: it stays for the failures a version number does not
tell.

**Gates.** Each with what it holds:

| gate | holds | where |
|---|---|---|
| `vscode-compile` | tsc over `surface.ts`, both adapters, the page's shell: a type error in the port fails | exists; takes `vscode-terminal` |
| `vscode-unit` | the pure TypeScript: the theme mapping to both adapters' shapes, the `Answers` of the new preset and the report rows, `surface_contract.test.ts` (one test body run over a fake surface and, for the xterm adapter, `@xterm/headless`), `wire_golden.test.ts` unchanged | exists |
| `vscode-terminal` (new) | `dart compile wasm` of the entry point succeeds and the two files are written | `handover`, `ci`, `ci-os` |
| twk_web `pkg-test` | the VM tests of layers 1 and 2 (`packages/twk_web/DESIGN.md`), the layers test | exists |
| twk_web `browser-test` | the widget in Chrome: pixels, keys, composition, selection, wheel, resize, and (since S8) `test/terminal/facade`, the exported object the page calls | `ci`; skipped without Chrome; needs no network once xterm.js is not loaded |
| `vscode-webview` (new, `browser-test`'s kind) | the built module in headless Chrome through the extension's own `loadTwkModule` and `TwkSurface` (`tool/webview_check.cjs`): a write is acknowledged, the snapshot reads the cells, a DA1 query is answered on the input, the geometry, a resize. Not the page's `main.ts` and its messages, and no pixels: the page's own cases are the real VS Code suite's | `handover`, `ci`; skipped without Chrome or node |
| `vscode-package` | the file list including `out/media/terminal/*` | exists, list extended |
| the real VS Code suite (`npm test`) | a case per adapter: the counter app on the `twk` profile, keys, a paste, the snapshot, the report | no gate (needs a display); run by hand before a release, and the real-VS-Code cases are the parity run (2i.7) |

`wasm-alloc` and `alloc-follow` are not touched (the emulator's hot path is
not); a slice that changes the emulator (the answers policy, DEC 2048) runs
`bench` and `wasm-alloc` as `AGENTS.md` says.

### 2i.6 Images

Today the extension shows sixel and iTerm2 images through
`@xterm/addon-image` 0.9.0 (`main.ts:97-110`, the `images` profile switch);
kitty graphics is not offered (`capabilities.ts:15-17`, DESIGN.md part 3). The
emulator drops them: a sixel DCS goes to `dcsIgnore` (`parser.dart:801`), APC
strings are skipped whole, and both are only *told* to
`onIgnoredString(introducer, first)` (`parser.dart:169`); iTerm2's OSC 1337
is "not spoken" (`dispatch.dart:792`). twk itself writes sixel, kitty and
iTerm2 images (`packages/twk_core/lib/src/graphics.dart`,
`packages/twk_rich/lib/src/image/sixel.dart`), so a twk developer who tries
`Image` in the extension's own terminal sees what their users with kitty or
WezTerm see only when the terminal can.

Designed once, in the layers of 2i.1:

1. **Parser (layer 0).** The three introducers, DCS `q`, APC `G` and OSC
   1337 `File=`, are kept, bounded (a cap in bytes, 32 MB by default, the
   rest dropped and the image refused), and handed to the emulator as one
   `ImageCommand` event with the raw payload and the cursor cell. The cap
   and the keeping are the emulator's, nothing on the print path.
2. **Image store (layer 0/1).** `ImagePlacement`s anchored to absolute rows (so
   they scroll with text and fall off with the scrollback), a cell rectangle, a
   z-order, and an id (kitty's `i`, `p`); the erase rules (ED, EL, the line
   scrolled away, kitty's delete command `a=d`); kitty's virtual placements
   (Unicode placeholders U+10EEEE with the id in the cell's color) are cells
   like any, so they work through the renderer unchanged. Cursor movement after
   an image (sixel scrolls, iTerm2 and kitty `C=` rules) is the emulator's.
3. **Decode (a port, `ImageDecoder`, layer 3).** Sixel, a pure Dart decoder
   (the VM tests run it; the sixel decoder of twk_rich is an encoder only:
   `twk_rich/lib/src/image/sixel.dart`); PNG, JPEG, GIF and WebP through
   `createImageBitmap` in the browser adapter (no code, hardware decoders),
   and twk_rich's own decoders for the VM tests; kitty's raw RGB/RGBA and
   zlib (`o=z`) through `DecompressionStream`; chunking (`m=1`) and shared
   memory (`t=s`) refused. Each is async: the placement exists at once,
   drawn when the bitmap is ready.
4. **Draw (the renderer port).** An image is a textured quad per placement
   (WebGL2) or `drawImage` (Canvas 2D), below or above the text by kitty's z;
   textures live in an LRU bounded by bytes (default 256 MB, configurable),
   freed when the last placement goes.
5. **Capability.** The preset's `graphics` switch (`none | sixel | iterm2`,
   `capabilities.ts:15-17`) gains `kitty`, and twk's own probe then finds
   what the widget declares.

Order: after the switch. Cost 2 to 3 weeks (the
report said 1 to 2 for sixel and iTerm2 alone; kitty's placement rules and
the texture cache are the rest). Dependencies: the emulator slice for
the parser and the store, the renderer slice for the quads; no new package.

**Status (S12a to S12e).** Built: the parser keeps the three introducers
(`ImageCommand`, S12a); the `ImageStore` with the erase and scroll rules, and
`imageSize` (S12b); the decoders, sixel and kitty raw in Dart, files and
zlib by the browser (S12c); both renderers draw `ScreenView.images` with a
byte-bounded cache, `ImageSettings` (S12d); and the switch (S12e): `Graphics`
is `none | sixel | iterm2 | kitty`, `shownGraphics` is the switch on the twk
widget (all three protocols are drawn there) and, on xterm.js, the switch
with kitty shown as `none` (its image addon has no kitty graphics, so an app
is not told it does; the report's `images` row says so). The profile `twk`
declares `kitty`. The facade's `configure(answers)` reads `graphics`: not
`none`, the widget keeps the images (`emulator.keepImages`), gives its
renderer `browserImageDecoder()` and a frame request as `onReady` (again to
the replacement after a lost WebGL context), and the emulator's
`cellPixelWidth`/`cellPixelHeight` are the renderer's cells, set at every
measuring (a font change, a ratio change, a loaded webfont). `none`: images
are dropped as before. `everything` still names the xterm adapter with sixel:
a person can pick `terminal: twk` over it. Tested: the facade in Chrome (a
sixel written through `write` draws pixels, `none` keeps nothing, the cell
size follows a font change), `vscode-webview` (a sixel produces green pixels
in the real module's canvas), and the switch and the report in `vscode-unit`.

Not built: DECSDM (mode 80, the sixel display mode), the sixel aspect
parameter `P1`, kitty's `a=q` query (no answer), kitty files and shared
memory (`t=f`, `t=s`: refused), kitty `f=100` (PNG) with `o=z`, and
**virtual placements** (Unicode placeholders U+10EEEE): the store keeps them
(`ImagePlacement.virtual`) but nothing draws them, so a program using
placeholders (which tmux needs) shows blank cells.

### 2i.7 Parity checklist

Everything the extension does with xterm.js today, found by walking
`src/webview` and DESIGN.md parts 0 to 3, 2d, 2e, 2g and 2h, and how the twk
adapter meets it. "Same" means the code is shared and not touched; the slice is
the one of 2i.9 that makes it true.

| # | what xterm.js does for the extension today | on the twk adapter | slice |
|---|---|---|---|
| 1 | draws cells: 24-bit, 256, 16 colors, bold, dim, italic, underline (styles), strike, reverse, hidden, blink; wide glyphs | renderer (2i.3) | S2 |
| 2 | fit to the panel by `ResizeObserver` and the fit addon; a size fixed by the extension (`main.ts:64-75`) | the widget measures cells and sets columns and lines; `resize` message as today | S2 |
| 3 | theme from `--vscode-terminal-*`, followed live; answers OSC 10/11/4 with it (`theme.ts`, `main.ts:44-52`) | `setTheme` -> `palette`, `defaultForeground/Background`; the emulator answers | S2 |
| 4 | font family and size of the editor | the `font` message with the terminal's settings (2i.3) | S2 |
| 5 | kitty keyboard protocol, five flags, `core/kitty_keyboard.ts` (343 lines) | built into `sendKey`; the key table (2i.4) | S3 |
| 6 | legacy keys, application cursor/keypad keys, Alt as ESC, Ctrl letters | `sendKey` | S3 |
| 7 | copy and paste keys by key place; paste through the extension; bracketed paste | `beforeKey` + `sendPaste` (2i.4); `clipboard_keys.ts` unchanged | S3 |
| 8 | Hot Reload / Hot Restart chords and the keys VS Code takes first pass to VS Code (`main.ts:138-140`) | `beforeKey` returns "not mine" | S3 |
| 9 | IME and dead keys (xterm.js's composition helper) | the textarea state machine (2i.4) | S3 |
| 10 | selection by drag, Shift over mouse reporting, copy to VS Code's clipboard | selection over cells (2i.4) | S4 |
| 11 | mouse reports (1000/1002/1003; SGR, X10 binary) and the wheel | `sendMouse` + wheel rules (2i.4); X10 as bytes | S4 |
| 12 | OSC 8 links: shown, clicked, opened by the extension after `isSafeLink` (`answers.ts:164`); off switch drops them | hover, click, same check; the policy's `links` | S5 |
| 13 | OSC 52 clipboard write to VS Code (never read), off switch; OSC 777 notification; OSC 9;4 progress; OSC 22 pointer shape | `ClipboardWrite`, `NotificationRequested`, `ProgressChanged`, `PointerShapeChanged` events -> the same `TerminalRequest`s; policy switches | S6 |
| 14 | answers: DECRQM (2026 yes; 2027/2048/69/2031/8 no), DA1 `?1;2c`, XTVERSION `twk-vscode(...)`, `CSI 16 t`, CPR; deny lists of the presets | the emulator answers *more* (2027, 2031, ambiguous width, kitty); the policy denies what the preset says; a unit table per preset holds the replies | S6 |
| 15 | synchronized output 2026 (xterm.js has it; the switch denies it) | the view model holds the frame; policy denies | S2, S6 |
| 16 | the capability switches of part 3: colors by environment; `no answers`; images; cell size; notifications; progress; pointer shapes; REP (declared); links; clipboard | one `Answers` value (`capabilities.ts:291`); `configure(answers)`; the report (`core/report.ts`) follows `answersOf`; the images switch is the widget's from S12e | S6 |
| 17 | sixel and iTerm2 images by the image addon | the widget draws sixel, iTerm2 and kitty images (2i.6); the addon stays on the xterm adapter | S12 |
| 18 | the pick mode (2d): a click's cell, the cursor's row, a crosshair, mouse and wheel swallowed until Escape | `cellGeometry()`, `snapshot().cursorRow`, `setPointer`; the widget gets `inputEnabled(false)` for the swallowing (it owns its listeners) | S7 |
| 19 | `snapshot` of the screen: rows as text and the `#` mask of non-default backgrounds (`main.ts:321-338`), used by the inspector and tests | read from the cells directly; no `getNullCell` | S7 |
| 20 | the player's bar (record/replay, 2e) and the player writing into the view | `main.ts`'s bar, unchanged; a replay's own terminal takes no keys as today | S7 |
| 21 | the trace viewer (2e): a read-only terminal replayed with `Replayer`, a target outlined by `.xterm-screen` geometry (`trace.ts:77-93`) | a second page with the same widget, `Replayer` over `ReplayTerminal` unchanged, outline from `cellGeometry()` | S7 |
| 22 | golden screens (2g) | the custom editor draws from the file (`screen.ts`), independent; "Copy screen as golden" (F15) uses cells | none (S11 adds) |
| 23 | the sequence log (2e), recording, the frames panel (2h), the inspector tree (2d), hot reload (2a), the debug aids | independent of the terminal's emulator | none |
| 24 | status bar item `twk 44x7 · xterm.js · overlay` (`app/terminal_status.ts`) | the profile name is `twk`; the rest unchanged | S8 |
| 25 | `written` acknowledgement as xterm.js's write callback; backpressure | the widget feeds in slices of at most 8 ms and acks each chunk once parsed; draws once per animation frame | S2 |
| 26 | the webview reloading (`onReload`): told its answers again | the module loads again; `ready` and `answers` as today | S8 |
| 27 | screen reader (the `TWK_SCREEN_READER` switch is the app's; xterm.js's own mode is off in the extension) | DOM mirror (2i.4), parity-plus | S5 |
| 28 | unit tests on `@xterm/headless`; the real VS Code suite | stay for the xterm adapter; the twk adapter's tests are Dart (VM, Chrome) plus the real-suite cases of 2i.5 | S9 |

**The parity run (S9).** Every row above is a test on both adapters, run on
this machine's VS Code 1.148.0. The rows of the widget that a person would
check by hand are cases of the real VS Code suite on the profile `twk`
(`src/test/suite/widget.test.ts`), driven as a person drives it: the
browser's own input events over the DevTools protocol (`suite/cdp.ts`:
`Input.dispatchKeyEvent`, `insertText` for Cyrillic and a layout's committed
letter, `imeSetComposition` for a Japanese composition and a cancelled one,
`dispatchMouseEvent` for a drag, Shift+drag, Alt+drag, double and triple
clicks, clicks and the wheel), sent to the webview of a terminal in the
running VS Code; what the app receives (the bytes the terminal sends), what
the page shows (its DOM and the screenshot's pixels, as composited) and what
VS Code does (clipboard, editors, status bar, the quick open) are read back.
The theme is switched through `workbench.colorTheme`, the panel resized by
hiding the side bar, the font by `terminal.integrated.fontSize`, the webviews
reloaded by Developer: Reload Webviews, the counter edited and saved and Hot
Reload pressed as Ctrl+Alt+R in the widget. The frame gate of 2i.3 was measured in this
VS Code on this machine's GPU (an RTX 4080 SUPER, not SwiftShader), the widget
against the extension's xterm.js (its DOM renderer: the extension loads no
WebGL addon), nine workloads, five runs each: it holds on all nine (the
widget's main thread 1.0 to 3.5 ms a frame against xterm.js's 2.7 to 16.8, its
WebGL2 draw 0.08 ms by timer query, no dropped frames at the display's 75 Hz
where xterm.js drops 180 of 300 on `frames-shift`, a 10 MB stream in 283 ms
against 469); `doc/internals/perf/vscode-frames.md` has the method and the
numbers, and what was not measured (xterm.js's WebGL addon, memory). What is
left to a person is what no event of the
protocol can make: a dead key composed by an operating system's layout (the
widget is given the dead key and the letter after it, which is what the
browser gives it), and an input method's candidate window, drawn by the
desktop. The default switch (S10) only when every row passes and the frame
gate holds (it does, as measured above). Run: `npm run build:terminal`, `npm run compile`, then
`VSCODE_EXECUTABLE=/opt/visual-studio-code/code TWK_VSCODE_TEST_DIR=...
TWK_TEST_GREP='twk widget' node out/test/runTest.js` for these cases alone;
`TWK_TEST_PROFILE=twk` runs the whole suite on the widget (the cases that
name another profile set it within), `TWK_TEST_INVERT=1` with
`TWK_TEST_GREP` runs everything but the cases that match.

**The run's result** (VS Code 1.148.0, Linux/Wayland, the widget compiled by
dart2wasm; `widget.test.ts` 24 cases, and the whole suite with
`TWK_TEST_PROFILE=twk`: all green). Row by row, the case that holds it
(titles abbreviated; "existing" are cases of `extension.test.ts`):

| rows | held by | gap |
|---|---|---|
| 1 cells | "draws cells" (24-bit, 256, 16, reverse by the compositor's pixels; wide glyphs) | blink, strike, underline styles: the Dart browser tests' pixels only |
| 2 fit | "a resize of the panel ..." (DEC 2048 report, the counter drawn again wider and narrower) | |
| 3 theme | "the light and dark theme" (OSC 11, drawn pixels, DEC 2031 report) | |
| 4 font | "the editor's font" (size 12 to 24: fewer columns, told to the app) | |
| 5, 6 keys | "keys", "more keys", "kitty's keyboard protocol", "Cyrillic" (Ctrl+ф is Ctrl+A, base-layout key) | |
| 7 paste, copy | "the paste key" (Ctrl+Shift+V, bracketed, CR), the copy by Ctrl+Shift+C of a drag; existing: the paste and copy messages | |
| 8 VS Code's keys | "the keys VS Code would take" (Ctrl+W, F, R reach the app, Ctrl+P too and opens quick open), "twk: a save reloads ..." (Ctrl+Alt+R and Ctrl+Alt+Shift+R pressed in the widget run the commands) | F1, F5, F6 and the like are VS Code's, as in its own terminal |
| 9 IME, dead keys | "an input method" (composition, commit, cancel), "Cyrillic" (dead key then the letter), "the input method's candidate window" (the textarea at the cursor cell) | the OS's dead-key composition and the candidate window: the desktop's, not reachable by events |
| 10 selection | "the paste key" and "mouse" (drag, Shift+drag over a reporting app), "the wheel without a mouse mode" (word, line), "the wheel rules" (Alt+drag rectangle, Shift+click), selection drawn | |
| 11 mouse, wheel | "mouse" (SGR click, wheel, drag reports), "the wheel rules" (1007 arrows, Shift+wheel) | X10 binary, URXVT, pixels 1016: the Dart tests |
| 12 links | "an OSC 8 link is clicked" (pointer, tooltip, click opens at the line, outside the workspace refused); existing: the link requests | the off switch: existing preset cases |
| 13 OSC requests | "the app's requests" (OSC 52 write and never read, 9;4, 22) | OSC 777: the extension's notification, existing |
| 14, 15, 16 answers | "the app's requests" (DECRQM 2026, 2027, XTVERSION); existing: "twk: the widget's wasm ...", the capability cases | |
| 17 images | "sixel images" (drawn pixels); existing: no images by default | iTerm2, kitty: the Dart tests |
| 18 pick | "the pick mode" (a real click picks its cell, nothing else gets it, Escape); existing: the inspector's pick | |
| 19-23 | existing: the inspector, player, trace viewer, golden screens, sequence log, recordings; the whole suite on the widget | |
| 24 status bar | "Developer: Reload Webviews on the ..." (the profile in the status text) | |
| 25 acks | every case that writes and reads back | |
| 26 reload | "Developer: Reload Webviews" on both adapters | a reloaded page begins with an empty screen, but is told the modes the app had set (`core/screen_modes.ts`: the alternate screen, mouse, bracketed paste, cursor keys, kitty keyboard flags) before the app, told the size again, redraws (a soft reset, DECSTR, clears the cursor keys, auto-wrap, cursor and keypad modes it kept, as twk_term's `_softReset` does): the frame lands on the alternate screen and the app's exit leaves it. What was on the screen, the scrollback and the cursor style are not kept |
| 27 reader | "the screen-reader mirror" (role=log carries the rows, with `editor.accessibilitySupport`) | |

### 2i.8 What the switch unlocks, and what a twk developer would miss

For the user to choose from. Value for a twk developer, cost in days of one
person, what it depends on. **Recommended** are marked; the first group is what
xterm.js cannot do and the emulator can.

| # | feature | value | cost | depends on | |
|---|---|---|---|---|---|
| F1 | **Graphemes, DEC 2027** (clusters, ZWJ emoji, flags, combining marks as one cell, as twk's presenter writes them) | twk lays text out by clusters; xterm.js draws wrong cells, so the extension answers no today (`DESIGN.md` part 3) | in the renderer (cluster atlas keys) and the policy; 1 | S2, S6 | **yes** |
| F2 | **Ambiguous width 2** (CJK locales: `emulator.dart:172` `ambiguousWidth`) | twk apps for CJK users are testable; xterm.js has no way (part 3) | a setting `twk.terminal.ambiguousWidth`, the CPR answer, the renderer centring; 1 | S6 | **yes** |
| F3 | **In-band resize, DEC 2048** (the app is told the size, in cells and pixels, on each resize) | core supports it (`terminal.dart:153,2001,2261`); a resize without SIGWINCH, which the extension's socket shell has no signal for; the app's layout follows a panel drag exactly | the emulator reports on resize when set; 1 | D8 emulator slice | **yes** |
| F4 | **Color scheme reports, DEC 2031** (`emulator.dart:416` `colorSchemeDark`) | an app follows VS Code's light/dark switch live, the thing `ThemeData.terminalOf` is for | the widget sets it from the theme kind; 0.5 | S2 | **yes** |
| F5 | **Kitty base-layout key** (flag 4: `KeyEvent.baseChar`) | shortcuts work on a Russian or Greek layout, which part 3 lists as tested only by place | the code-to-US-key table; 1 | S3 | **yes** |
| F6 | **OSC 8 click and hover** | parity (xterm.js clicks); better: the whole link underlined on hover, a tooltip with the uri | in S5 | S5 | parity |
| F7 | **Kitty graphics** (and sixel, iTerm2, one design: 2i.6) | twk's images show in the editor's terminal; one design for three protocols | 10 to 15 | S12 | **yes**, after the switch |
| F8 | **Paths and URLs in plain output made links** (`file:line:col`, stack traces, `http://`), opening the editor at the line | what VS Code's terminal does and a developer misses first; the extension has `fileLinkOf` for OSC 8 file links already (`core/emulation.ts`) | 3 to 4 | S5, a link-provider port over cell text | **yes** |
| F9 | **Accessibility mirror** | xterm.js's reader mode is off in the extension today | in S5; tests 1 | S5 | **yes** |
| F10 | **Bidi** | the decision stands (`bidi: the app reorders...`): the widget does none, answers DECRQM 8 "not recognised", draws a cell alone | 0 | none | nothing to build |
| F11 | **Find in scrollback** (Ctrl+F, a find bar, highlights, case/regex/whole word) | VS Code's terminal has it; over cells, so exact and no DOM | 3 to 4 | S4's selection model, a bar in `main.ts` | **yes** |
| F12 | **A visible scrollbar and scroll position** | VS Code's has one; xterm.js here has the viewport's | 1 | S2 | **yes** |
| F13 | **Cell inspector**: hover shows the cell's code points, width, fg/bg, attributes, link; the pick shows them too (part 3 says "no view shows them") | cells give it directly; useful when a style is wrong | 1 to 2 | S7 | **yes** |
| F14 | **Copy screen as golden / as text with styles** (`matchesScreenFile`'s format, 2g) from the live terminal | writes a golden test from what is on the screen, no headless xterm | 1 to 2 | S7, `core/screen_file.ts` | **yes** |
| F15 | **Frame diff overlay**: cells that changed in the last frame outlined (the view model already compares rows) | shows what a repaint touched; pairs with the frames panel (2h) | 1 | S2 | **yes** |
| F16 | **Right-click menu**: copy, paste, select all, clear, find | VS Code's terminal has one | 1 (`webview/context` menu contributions) | S4 | **yes** |
| F17 | **Title and working directory** (OSC 0/2, OSC 7) to the panel title | the tab says what the app says | 0.5 | S8 | yes, built (S11) |
| F18 | **Bell**: a visual flash, `BellRang` | the app's bell is seen | 0.5 | S6 | optional |
| F19 | **Mouse pixel reporting 1016** with the real cell size | apps with pixel precision (`pixel-mouse` work) can be tried | in S4 | S4 | in S4 |
| F20 | Minimum contrast ratio (VS Code's `minimumContrastRatio`) and `drawBoldTextInBrightColors` | parity with VS Code's terminal's look; but a terminal that alters colors hides a twk app's own contrast faults, so default off | 1 | S2 | optional, off |
| F21 | Ligatures (`fontLigatures`) | needs shaping runs over cells; cluster atlas does not | 8+ | renderer redesign | no |
| F22 | Shell integration marks (OSC 133, `PromptMarked`: jump to previous command) | for a shell, not for a TUI | 3 | S5 | no |
| F23 | File drag-and-drop into the terminal | VS Code does; a webview gets little | 2 | S4 | no |
| F24 | A JavaScript build (dart2js) | needs `Uint64List` views replaced; out of scope here | large | core | no |

### 2i.9 The slice plan

Each slice is a task under the root task of this work, with an area (repo
paths), what `task_done` hands over, how it is tested, and its links
(`needs` before it). Renderer first, then input, selection and mouse, links,
the rewiring behind the preset, the parity run, the default switch, then images
and the features. A slice that touches `twk_core/lib/src/` or twk_term's
emulator runs `bench`/`wasm-alloc` and the e2e as `AGENTS.md` says.

| slice | what | area | hands over | tested by | needs |
|---|---|---|---|---|---|
| **S0** | the emulator-only library and the edge | `packages/twk_term/lib/emulator.dart`, `packages/twk_term/lib/twk_term.dart`, `packages/twk_web/pubspec.yaml` | `package:twk_term/emulator.dart`; `twk_web -> twk_term`; api names regenerated | `pkg-analyze`, `api-names`, a twk_web VM test that imports it; compile of `web/main.dart` | **D2 (the user)** |
| **S1** | the view model and the layers test | `packages/twk_web/lib/src/terminal/model/`, `.../ports.dart`, `packages/twk_web/test/terminal/` | `ScreenView` (rows, changed rows by compare, cursor, viewport, the sweeps rule), `Metrics`, `TerminalTheme` colors, the `layers_test` | VM tests against a real emulator: the changed rows of the workloads' frames equal a full compare, a sweep does not stale the cache, scrollback viewport rules, 2026 | S0 |
| **S2** | the renderer: WebGL2 + Canvas 2D, the atlas, DPR, fonts, box drawing, attributes, cursor, a demo page, `font`/`theme`/`resize`, the write queue | `packages/twk_web/lib/src/terminal/render/`, `.../web/`, `packages/twk_web/web/terminal_demo.dart` and `.html`, `packages/twk_web/test/browser/` | `GlRenderer`, `Canvas2dRenderer`, `GlyphAtlas`, `TwkTerminalWidget` drawing a fed stream; the measured gate (2i.3) on a machine with a GPU | browser tests: pixels of a dozen frames per renderer against the model's expectation, DPR 1 and 2, wide/emoji/box/underline cases, context loss falls back; the benchmark numbers in the handover | S1 |
| **S3** | input, IME, paste: key table, textarea, `beforeKey`, bracketed paste, kitty flags | `.../terminal/input/`, `.../web/ime.dart`, `.../test/terminal/` | `DomKey -> KeyEvent`; the shared golden of the key table (`packages/twk_web/test/terminal/keys.golden.json` and the extension's `wire`-style test over it) | VM: every vector of `kitty_keyboard.test.ts` and legacy keys against `sendKey`; browser: keydown, keyup, composition, dead key, a paste | S1 (parallel to S2 on the VM side) |
| **S4** | selection, mouse reports, wheel, scrollbar, find | `.../terminal/input/selection.dart`, `.../web/pointer.dart`, `.../test/` | selection (drag/word/line/rect/Shift), `sendMouse` wiring, wheel rules, scrollbar overlay, find over cells, the context-menu hook | VM: selection over wide/combining cells and soft wraps, copy text; browser: drag, double click, Shift with 1000 on, wheel in the three modes | S2, S3 |
| **S5** | links and accessibility | `.../terminal/input/links.dart`, `.../web/a11y.dart` | OSC 8 hover/click, plain-text link providers (URL, `file:line`), the DOM mirror | VM: link runs across wraps, providers on sample output; browser: the accessibility tree has the rows | S2, S4 |
| **S6** | the emulator's answers policy, DEC 2048, the OSC requests as events | `packages/twk_term/lib/src/emulator/` (answers, `dispatch.dart`, `modes.dart`, `emulator.dart`), `packages/twk_term/test/`, `packages/twk_term/doc/emulation.md` | an `AnswersPolicy` on `TerminalEmulator`; mode 2048; the table `emulation.md` and its tests updated | twk_term VM tests per preset row (each reply a table row), `term_conformance`, **`bench` and `wasm-alloc`** (nothing on the print path), the `twk_probe` cases ported as Dart tests (what twk finds per switch) | none (can run in parallel with S1) |
| **S7** | the facade, the TypeScript port and both adapters, the pick/snapshot/replay/trace through the port | `packages/twk_web/web/vscode_terminal.dart`, `packages/twk_web/lib/src/terminal/facade.dart`, `editors/vscode/src/webview/` (`surface.ts`, `xterm_surface.ts`, `twk_surface.ts`, `main.ts`, `trace.ts`, `theme.ts`, `pick.ts`), `editors/vscode/src/test/unit/webview/` | `TerminalSurface`, `XtermSurface` (today's behaviour moved, tests unchanged), `TwkSurface`; `main.ts` and `trace.ts` talk only to the port | `vscode-unit`: the surface contract test over a fake and the xterm adapter; `vscode-compile`; the existing webview unit tests green | S2 for TwkSurface; the port and XtermSurface can start at once |
| **S8** | build, packaging, CSP, the preset: `vscode-terminal` task, `.vscodeignore`, the file list, `connect-src`, `terminal: 'xterm' \| 'twk'` in `Capabilities`, the profile `twk`, the status bar, the `font` message, the probe and fallback | `xtask.yaml`, `tool/xtask/vscode.dart`, `editors/vscode/.vscodeignore`, `editors/vscode/package.json`, `editors/vscode/src/vscode/panel.ts`, `editors/vscode/src/core/capabilities.ts`, `editors/vscode/src/core/report.ts`, `editors/vscode/src/app/` | the extension loads the widget on the profile `twk` and xterm.js on the others; `.vsix` lists | `vscode-terminal`, `vscode-package`, `vscode-unit` (preset and report rows), the `vscode-webview` page test | D5 (the user), S7 |
| **S9** | the parity run | `editors/vscode/src/test/suite/`, `editors/vscode/DESIGN.md` (2i, a "run" paragraph) | every row of 2i.7 true on both adapters, with the real VS Code run's output; the gaps listed | `npm test` in a real VS Code on this machine, driven over the DevTools protocol (`widget.test.ts`, 2i.7): Cyrillic, Japanese IME, drag, resize, theme switch, hot reload; the browser tests; the frame gate on this machine's GPU (2i.10, `doc/internals/perf/vscode-frames.md`) | S3, S4, S5, S6, S8 |
| **S10** | the default switch | `editors/vscode/src/core/capabilities.ts`, `editors/vscode/package.json`, `packages/twk_web/lib/src/run.dart`, `packages/twk_web/README.md`, `editors/vscode/CHANGELOG.md` | `twk` is the default profile; `runWebApp` defaults to the widget; the xterm adapter stays behind a setting only until S13, which follows at once (the user's decision: no release with xterm.js behind a setting) | the whole `handover` and `ci`; the real suite once more | S9 and the user's go |
| **S11** | the tooling of cells: cell inspector, copy as golden, frame diff overlay, title/cwd/bell | `editors/vscode/src/webview/`, `editors/vscode/src/core/screen_file.ts`, `packages/twk_web/lib/src/terminal/` | F13 to F18 as chosen | unit and browser tests per feature | S10 |
| **S12** | images, one design | `packages/twk_term/lib/src/emulator/parser.dart` and a new `images/` there, `packages/twk_web/lib/src/terminal/render/`, `.../web/image_decoder.dart`, `editors/vscode/src/core/capabilities.ts` | the parser keeping the strings, the store, the decoders, the quads; the `graphics` switch with kitty | VM: sixel decoder against twk_rich's encoder; store rules; `term_conformance`; browser: a PNG and a sixel drawn; **`bench` and `wasm-alloc`** | S10 |
| **S13** | remove xterm.js | `editors/vscode/package.json`, `editors/vscode/.vscodeignore`, `editors/vscode/src/webview/`, `tool/xtask/vscode.dart`, `packages/twk_web/lib/src/xterm.dart` and `link.dart`, tests | the three npm dependencies and the adapter gone; `engines.vscode` raised (D5); twk_web has `TwkLink` only | all gates | S12, the user |

**As built (S10).** `twk` is the default of `twk.terminal.profile` and the base
of every other profile (`core/capabilities.ts`; the profile `xterm.js` stays
selectable until S13); `runWebApp` runs on the widget through a new `TwkLink`
over a `TwkPort` (`packages/twk_web/lib/src/link.dart`, `facade_port.dart`),
and on xterm.js only where given `options`. The frame gate (S9) is
`doc/internals/perf/vscode-frames.md`.

**As built (S13).** xterm.js is gone: `XtermSurface`, `make_surface.ts`,
`webview/answers.ts`, `core/kitty_keyboard.ts` and their tests, the three npm
dependencies and `@xterm/headless`, the `xterm.js` profile and the `terminal`
switch (a setting that still says either is read as the default, `twk`), and
in `twk_web` `XtermLink`, `XtermPort`, `Xterm` and its options, with
`runWebApp`'s `options`. The extension's unit tests that played a recording or
ran a real app over a headless xterm.js run over twk's own emulator without a
page instead (`packages/twk_web/web/headless_terminal.dart`, compiled by
xtask's `vscode-terminal` beside the widget, loaded by
`src/test/unit/headless.ts`). The node check of `twk_web` and the gallery runs
a `Terminal` over a `TwkLink` to a port on that emulator
(`packages/twk_web/test/fake_twk.dart`). The frame harness
(`src/test/perf`) measures the widget alone: the gate against xterm.js was
held for S9 and its numbers stay in `doc/internals/perf/`.

The order of work in time: S0 (needs D2) and S6 start together; S1 follows S0;
S2 and S3 run in parallel on the VM and the browser sides; S4 and S5 after
them; S7's port and `XtermSurface` need nothing and can go first of all, so
the extension is ready for the widget when it comes; S8 needs D5; S9 and S10
are the user's. About 6 to 8 weeks of one person, the report's estimate; the
features beyond parity (S11, S12) 3 to 4 weeks more.

### 2i.10 What was measured, where, and what was not

Ran, with where:

| what | where | how | result |
|---|---|---|---|
| the cost of finding changed rows and building a frame's instance data (2i.3) | s1, node 26.15, dart2wasm, pinned to CPU 15 | `draw/model_bench.dart`, 7 rounds, median, 120x50, the report's workloads | table of 2i.3: the compare 2 to 12 us a frame; build + copy under 0.1 ms |
| the price of a wasm-to-JS call (2i.3) | s1, same | `draw/interop_bench.dart`, 2 million calls, 3 rounds | 7 to 18 ns |
| cold load of the emulator's module (2i.5) | s1, same, 5 processes | `draw/load_time.mjs` | compile 2.4 to 2.5 ms, instantiate 2.8 to 2.9 ms |
| the frame gate in a real VS Code on a GPU (2i.7) | local, VS Code 1.151.0 headed, RTX 4080 SUPER (ANGLE/NVIDIA, `SystemInfo.getInfo` and the widget's WebGL2 renderer string), 2560 x 1332, display 74.9 Hz, `taskset -c 0-10,12-22`, load average 4 to 26 (other agents' `nice`-19 builds), the adapters' runs interleaved | `editors/vscode/src/test/perf/` (rAF probe, Chrome trace of the page, `getProcessInfo` CPU, `EXT_disjoint_timer_query_webgl2`), the twk widget against the extension's xterm.js (DOM renderer, no WebGL addon), 7 frame loads written at 60 Hz and a 10 MB `cat` and a 5 MB `color` as streams, 5 runs each (3 for the timer) | holds on all 9: main thread 1.0 to 3.5 ms a frame against 2.7 to 16.8, GPU draw 0.08 ms, `frames-shift` xterm.js drops 180 of 300 frames and the widget 0, `cat` 283 ms against 469, `color` 219 against 694; `doc/internals/perf/vscode-frames.md` |
| the three renderers' draw time (2i.3) | local, Chrome 159.0.8154.58 headless, no GPU (WebGL2 only as SwiftShader), the machine busy with other work, `taskset -c 0-10,12-22`, 3 rounds, median | `draw/draw_bench.dart` through `draw/run.sh`; 300 frames a workload (100 for `gl`, 150 for DPR 2), changed rows and all rows | the table of 2i.3; **a noisy machine and a software rasteriser: read them as ratios, not as milliseconds to hold a design to** |
| load of the bench module in the page (2i.5) | local, same Chrome | `draw/page.html`'s own timers | 4.9 + 3.8 + 3.9 ms |
| the module sizes (2i.5) | local, `dart compile wasm`, Dart 3.14.3 | `gzip -9`, `brotli` | 264 kB / 92.9 kB gzip with three renderers; 238 kB / 84.4 kB gzip emulator alone |

Not measured, so not claimed: the GPU time of the 2D canvas (WebGL2's was
measured in a headed VS Code, the row above), xterm.js with its WebGL addon, memory of
the widget against xterm.js's (the webview shares the workbench's renderer process); a frame's time to the screen and
the compositor's; input latency; the widget's allocation per frame and GC over
a long run (2i.3 says who owes them); memory of the atlas and of a full
scrollback against xterm.js's; Firefox and Safari; the first-frame cost of
lazy compilation; the `fetch` of the module inside a real webview; the
minimum VS Code (the Chromium of 1.95 is 128; the table of Electron releases
was not consulted: the number of 2i.5 is from memory); IME and screen readers
(no real ones here). The prototypes are in `~/Projects/dart/my/twk-emu-spike/draw/`
(not in the repository); nothing of the repository was changed but the two
design files.
