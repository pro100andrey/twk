# Changelog

## Unreleased

- An address read from a file or `TWK_SHELL` is taken only for a unix
  path or a TCP address on the loopback interface (127.0.0.0/8, `::1`)
  with a port of 1..65535, as twk_core takes it: the host in the
  spellings twk_core's writers write (a dotted IPv4 address of 127.0.0.0/8
  with no leading zero in a part, or exactly `::1`), both sides held to one
  list of them (`loopback_hosts.golden.json`).
- A restart in the process: the new main's pause suspends the binding
  patience whichever of its two events (`IsolateStart` on the Isolate
  stream, `Pause*` on the Debug stream) comes first, and while the main is
  not known (its name not `main, restart <n>`) a pause of an isolate that
  did not exist when the restart began counts as its: the old binding and
  root pausing in their teardown, or a worker at a breakpoint, do not
  switch the patience off. A restart given up at
  `bindingCeiling` with the new main paused ends the old app through its
  session, as before (now held by a test).

- The shell holds a connection that has not said hello to a frame of
  4096 bytes (`Wire.maxHello`, as the Dart shell does), lifted once its
  hello is accepted: one that has not proved its token no longer buffers
  up to 64 MiB; a refused connection is destroyed once the refusal is
  sent. A restart in the process counts the binding patience from its new
  main's pause alone (the isolate it spawned, `main, restart <n>`): a
  worker stopped at a breakpoint no longer switches it off, so a new main
  that throws before binding is refused after 30 s; the whole wait is
  bounded by `bindingCeiling` (10 min), pauses included.

- Review of the hygiene fixes: a `package:` stack frame cannot leave its
  package's root (`//host/x` or `..`); an unterminated CSI or other ESC
  sequence is bounded like a string, a string given up is dropped and not
  dispatched as whole, and a big pending buffer is released; no tape runs
  after the extension is disposed, and a check is ended after 2 minutes
  (a run after 10); the inspector forgets the aids of a terminal when it
  closes, whenever its app ended; the pickers say where a folderless
  window's settings went (the user's).

- A hot restart in the process whose new `main` stops at a breakpoint
  (or at its start) before `runApp` waits for the person's resume, its 30
  s counted from the `main`'s start and not while paused; a restart
  refused for want of a binding ignores one that comes later; a restart
  asked again after one that ended at once is no longer swallowed, and a
  restart that failed is logged.
- Hygiene: a stack frame of an app's log opens only a `file:` place (a
  `package:` path carrying another scheme, or one that does not parse, is
  no link; a `:0` is line 1); the terminal report's webview has no local
  resource roots; the settings of the capabilities and switches pickers
  go to the user's where the window has no folder; the extension
  activates in a workspace whose pubspec is not at its root, and for a
  Dart file or launch; the sequence log's held entries while paused are
  bounded and not shown twice on resume; a string that never ends is
  given up after 64 KiB and not copied again on each read; tape runs have
  a 10 minute limit and end with the window; a closed trace viewer, and a
  closed terminal's debug aids, are forgotten; a recording of a terminal
  recorded already leaves its file as it was; the output of `twk` run by
  the extension includes what the pipes still held at its exit.
- A hot restart in the process no longer hangs: a debug session that
  ends during it (a crash, Stop) is started again at once, a new `main`
  that does not bind in 30 s is a new process's, and a restart whose VM
  went away is not reported as done.
- The terminal declares that a line feed keeps the column
  (`lineFeed: keepsColumn` in the welcome): the app's bytes reach xterm.js
  as they are, so twk moves the cursor a row down with a byte where it
  wrote three.
- The sequence log's resize says the size before (`size 34x45 → 93x50`),
  and a frame says when it is a full repaint (it erases the whole screen)
  and, the first after a resize, how long after it it began: `frame 83:
  full repaint 1 ms after resize to 93x50, …`. A log saved as a recording
  has its resizes as `r` events, and the size before the first as its own.
- The sequence log's frame rows are in the log's columns again: the app
  logs' style of a stack frame had pushed them right and dimmed them. A
  note's row there is in them too.
- The sequence log names an SGR mouse report in pixels while the app has
  SGR-Pixels on (`mouse moved at x 709, y 319 px`), and a motion with no
  button held `mouse moved`, as `twk decode` does.
- Run compiles its app through a resident frontend compiler of the
  extension's own (`dart run --resident`), kept between runs and ended with
  the window: a hot restart compiles what changed, 0.3 to 0.5 s where it
  took 3.7 s for a small app.
- Run or Debug of a file whose app has ended takes its panel again,
  instead of opening one more beside it.
- A hot restart says how long it took, `twk: restarted (N ms)`, in the
  status bar and the output, as a reload does.
- A hot restart runs the app's `main` again in a new isolate of its
  process, as Flutter's does, where its twk has the restart in the process
  (`ext.twk.teardown`): tens of milliseconds, the debug session and its
  breakpoints kept, the app's own `Platform.script`; an app paused at a
  breakpoint is resumed first, which the output says. A change the VM can't
  reload, or an older twk, restarts it as a new process as before.
- A new `launch.json` made for "Dart in a twk Terminal" has its
  configuration once, not twice.
- Closing the panel of an app ends the app before the terminal: under
  Debug it no longer stops on the app's `TerminalException` (the
  connection lost) with `app_binding.dart` opened, and F5's session ends
  with its panel.
- Create a test from a recording opens the test also where its screen
  files could not be written (no twk_test dev dependency, or the test's
  run failed), with a warning saying why, instead of an error with the
  test left unopened.

## 0.1.0

The first packaged version (a preview, `.vsix` built from this repository).

- A twk terminal of the extension's own for each app run or debugged from
  VS Code, found by the app through `TWK_SHELL`; presets and switches for what
  the terminal can do. It speaks all of kitty's keyboard protocol to an app
  that pushes it (`TerminalOptions.kittyKeyboardFlags`): event types (repeat
  and release), alternate keys, all keys as escape codes and associated text;
  `CSI ? u` tells them back.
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
- A `file:` link of the app opens only a file whose real path is in a
  workspace folder (a symbolic link out of it does not), names compared
  without case on Windows and macOS.
- The status bar shows the active twk terminal (the panel focused, else the
  newest) as `twk 44x7 · xterm.js · overlay`: its size, profile and the
  switches on; a click opens twk: Choose twk Terminal Capabilities.
- Run, Debug and F5 on a `"type": "twk"` launch configuration; hot reload on
  save, hot reload and hot restart commands. A twk run ended on SIGTERM whose
  child ignores it leaves no child: SIGKILL goes to the group after the grace
  (POSIX), only while the group still has a member.
- The twk Inspector (widget tree or render tree, switched in its title with
  the selected node's counterpart selected; twk Node, pick mode) and the
  app's log panel.
- Code lenses Run in twk Terminal and Debug in twk Terminal over the `main` of
  a twk app (`runApp` or `TwkApp` in a file importing twk), not over test
  files (by their place in their package: `test/` under the nearest
  `pubspec.yaml`), off with `twk.codeLens`.
- The sequence log, recording and replay as asciicast, copy of the screen as
  text. The log reads as `twk decode` does (held to one golden with it). It
  can be saved for a bug report: the log panel's Save… button, or twk: Save
  the Sequence Log of the twk Terminal to a File; a `.cast` gets the bytes
  with their times (the app's output, what the terminal sent, the notes as
  markers) which `twk decode`, `twk play` and the replay here read, any other
  name the rows as text.
- Replay markers: the markers of a recording (`twk record --marker-key`'s,
  this extension's, a hand-edited file's) are drawn on the replay bar's track
  with their labels as a tooltip, and `]` / `[` (or the bar's buttons, or a
  click on one) go to the next and the previous, as `twk play`. twk: Leave a
  Marker in the Recording of the twk Terminal (palette, while recording)
  leaves `marker <n>`.
- Replay Input into App: twk: Type a Recording's Keys into the App in the twk
  Terminal (palette, a `.cast` file's menu in the explorer, or the Keys button
  of the replay's bar) types the keys of a recording (made with input: the
  extension's recordings, `twk record --keys`) into the app running in the
  twk terminal, either at their recorded times or a step each time the status
  bar item is clicked, to reproduce what the recording shows. The terminal's
  answers to the app's queries are left out, told from keys as `twk record
  --replay` does.
- Create a Test from a Recording: a Test button in the replay's bar and a
  command on a `.cast` file (explorer menu, palette) run `twk test-from-cast`
  in the recording's project, one at a time, and open the test it wrote (a
  check of a line of the screen at each marker of the recording, else of the
  last screen).
- Trace viewer: twk: Open a Driver Trace (`twk.openTrace`; the explorer's menu
  on a `.trace.jsonl`, an Open Trace lens over `driverTest(`, a click on the
  trace's path in a terminal) shows twk_driver's trace step by step: the steps
  (passed, failed), the screen before, between frames and after a step with
  the target's cells outlined, and the step's facts, widget tree, app log and
  sequences.
- Golden screens: a file of twk_test's `matchesScreenFile` opens in a custom
  editor, twk Screen (twk: Open Screen File as a twk Screen, "Open With...",
  the explorer's menu in a `goldens` folder), drawn in its colours with Text
  and Styles toggles; with the `<file>.actual` a failed test leaves (twk_test
  after this version), the golden and the actual side by side with the
  differing cells marked, and Accept Actual.
- `.tape` files: the language (highlighting, a hover on each statement), and
  the lenses Run (`twk tape`), Check (`twk tape --check`; a failed Wait or a
  tape that cannot be read is an error on its line) and Preview (the stills of
  its Screenshots and its SVG Output, a click going to the statement);
  `twk.command` says what `twk` is.
- twk: New Project (`twk create`: a pick of the template with its description,
  of the folder and of the files for coding agents, then it offers to open the
  project) and twk: Install Agent Skill (`twk agents` in the project, saying
  what it wrote, removed and left). Where the workspace has no twk_dev the
  globally activated one (`dart pub global run twk_dev:twk`) is used, and
  where there is none the message offers to activate it (you press Enter).
- twk: Show the Terminal Report: what the twk terminal tells an app and
  answers (environment, declared features, the probe's queries) for the
  current profile and switches, and the project part of `twk doctor --json`:
  each twk package's version with where it came from (locked, path,
  workspace) or `not found`, and whether they agree, with or without a
  pubspec.lock, Dart, running app files, the agents skill.
- Needs twk 0.3.0 or later in the app's project for the Inspector, the log
  and the debug aids.
