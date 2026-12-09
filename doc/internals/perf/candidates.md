# Performance candidates: considered, not done

Optimizations looked at and set aside, or not done yet, with what they
would give, what they would cost and the figures they were judged by.
They are kept here so that the work is not repeated, and so that several
small ones can be taken up together once they add up. What the frame path
costs today, and how it is measured, is in [survey.md](survey.md).

Each entry gives its state (set aside, or not done), what it would give,
what stands in the way, and the measurements, with their conditions.

## Line feeds that keep the column on a POSIX tty (OPOST off)

**Set aside**, 2026-11-27.

### What it would give

The presenter moves the cursor a few rows down with line feeds where they
cost fewer bytes than CUD, counted as they reach the terminal
(`TerminalCaps.lineFeed`, `cdb6dcdf`). How much a line feed costs depends
on what is between the app and the terminal:

- `crLf`: a tty with OPOST and ONLCR on, as raw mode leaves them, where
  each LF reaches the terminal as CR LF. 2 bytes a row, and the cursor in
  the first column: a move to the start of a row is cheap, but a move
  down to another column needs CUF or CHA after it.
- `keepsColumn`: nothing translates (xterm.js, the VS Code panel). 1 byte
  a row, in any column.
- `unknown`: neither is known. Each LF is counted as CR LF, and the column
  is set absolutely after it.

`StdioLink` reads ONLCR from the tty, so a local terminal is `crLf`.
Turning OPOST off in `enterRaw`, as `cfmakeraw` does, would make it
`keepsColumn`. That is what crossterm and termion do, and what Go's
`x/term.MakeRaw` does (hence Bubble Tea's `\r\n`), and so does Python's
`tty.setraw`. ncurses' `raw()` and `cbreak()` leave OPOST alone.

A move one row down to the same column costs 3 bytes today (`CSI B`). A
CR LF would land in the first column, and CHA after it makes it 7. With
OPOST off it costs 1 byte. That matters where rows are rewritten from a
column other than the first: a list in a side panel, a dashboard. It does
not matter where rows are rewritten from the first column, as in a full
frame or re-wrapped text, which ONLCR already makes cheap. On the wire of
a tty (see [the measurements](#bytes-on-the-wire-by-line-feed-mode)):

- the bench's dashboard scenarios: `dash` −18.3 %, `dash-rows` −25.6 %;
- `shift` −4.6 %, `tree` −2.6 %, `tree-all` −2.2 %;
- in total over the bench's scenarios −0.57 %, and −0.45 % over the
  differential test's random scenes. Images and `rewrap` dominate these
  totals, and they move down little.

### Why it is set aside

With OPOST off, everything the process writes to the terminal outside the
presenter goes without the CR, so its lines step to the right ("staircase").
`print` is safe, as twk turns it into a log record (`printToLog`). Direct
`stdout` and `stderr` writes of libraries are not, and neither is what the
VM prints when it crashes.

The real cost comes after a `kill -9`, an OOM kill or a VM crash, when
twk cannot restore the tty:

- bash puts back its own tty state when a job dies by a signal, so the
  terminal is cooked again.
- zsh 5.9, the default shell on macOS, keeps the state the dead job left:
  `-opost -isig` (its line editor turns ICANON and ECHO back on). With
  OPOST off, every command's output would then go as a staircase until
  `reset`. ISIG is already left off today, so Ctrl+C does not work after
  such a death either.

That cannot be repaired from outside the shell (next section). The gain is
real for one class of app (dashboards: −18 to −26 %) but small over all
the scenarios. It was not judged worth a tty that stays broken on zsh
after a crash. Take it up again if twk gets a way to keep the tty's output
flags right whatever kills it.

### A guard after kill -9: measured, dropped

A guard is a child process that holds a pipe from twk. When the pipe
closes without a goodbye (EOF), the guard puts the terminal back:
the escape bytes that undo the modes, and the termios. termpaint's
`ttyrescue` works this way; `TerminalLink.restoreWith` is the hook where
twk already tells a link these bytes, and `StdioLink` ignores them. A POSIX
`sh` prototype of it was measured in a pseudo-terminal (below).

- **The undo bytes worked.** Leaving the alternate screen, mouse off, the
  kitty keyboard flags popped: written after every kill, 30 of 30 under
  bash and under zsh. They came before the shell's prompt in 20 of 20
  under bash and in 17 of 20 under zsh. In the other 3 the prompt is drawn
  on the alternate screen and is out of sight until Enter.
- **termios cannot be won back.** The shell learns of the death at the
  same time as the guard. The kernel closes the dying process's files
  before it tells the parent, but the shell wakes faster than the guard
  can run `stty`. bash restores the tty itself in any case. zsh takes the
  broken state within microseconds: a restore from outside at 0, 2, 10,
  50 and 200 ms after the kill lost every time. A wrapper between the
  shell and the app (`sh -c 'app; …'`) lost too, because it exits a
  millisecond after the app. Under such a wrapper the guard won the
  termios back in 6 of 10 runs under zsh and 0 of 10 under bash, which
  takes the wrapper's state as its own.
- termpaint restores termios only while the terminal is still its process
  group's (`tcgetpgrp == getpgrp`). A late restore must not overwrite the
  shell's line editor, and the prototype did the same. With that check,
  the guard almost never got to restore termios: the shell had already
  taken the terminal.

A guard of the undo bytes only would still be worth having for its own
sake: after a crash the terminal would not be left typing escape codes
(kitty keyboard flags, mouse reports), which `stty sane` does not cure.
It was dropped for now as not worth a process of its own: a child `sh`,
launched with `Process.start`, for every app on a terminal. It would also
not save OPOST, since the termios part is what zsh needs.

## Windows: line feeds that keep the column are already there

**Not done; needs a check on Windows.**

`WindowsConsole.enable` sets `DISABLE_NEWLINE_AUTO_RETURN`
(`windows_console.dart`), Windows' counterpart of ONLCR off. With it, an
LF moves the cursor down and keeps the column, which is what OPOST off
would do on POSIX. But `StdioLink.lineFeed` says `unknown` on Windows,
because there is no `PosixTty`. Reporting `LineFeed.keepsColumn` there
would give Windows terminals the `keepsColumn` figures above at no cost in
behaviour: the console already behaves this way.

A Windows run should confirm, on conhost and in Windows Terminal (ConPTY),
that a bare LF keeps the column with that flag set. The task
`vsx-macos-windows` is where a Windows machine comes in.

Separately: console modes belong to the console, not to the process. After
`taskkill /f` they stay as twk set them, `DISABLE_NEWLINE_AUTO_RETURN`
among them. Whether PowerShell and cmd put the input modes back when they
read the next command has not been checked.

## Instruction counts in the frame benchmark

**Done** (`tool/bench_perf.dart`, `tool/bench.dart`; the gate in
`tool/xtask/bench.dart`). What is below is why, as it was written.

`tool/bench.dart` judges a change by time. Between two AOT builds, time
moves by 2 to 5 % with where the code is placed, also in code a change
does not touch. On a quiet s1 (sibling CPU busy at most 0.3 %) the
benchmark flagged `img-kitty-anim` ×1.05 and showed `keys` ×1.05 and
×0.97 between runs. `keys` runs no presenter code at all. Instructions
counted over a fixed number of frames (`perf stat -e instructions:u`)
were the same to 0.003 % for both (below). By time alone, a 1 to 2 %
change of work is lost in that noise, and a placement artefact fails the
gate.

Counting instructions per frame with `perf_event_open` (available on s1,
`perf_event_paranoid` 2 lets a process count its own user-space events)
next to the times would make the gate judge work, not placement: fail on
more instructions per frame, and report times as now. It needs a fixed
frame count per scenario, where `--measure` now runs batches for a time.

As built: after its timing, each scenario runs again in the measuring
executable on a new rig, 64 frames uncounted and then 256 counted, by a
`perf_event_open` counter (`PERF_COUNT_HW_INSTRUCTIONS`, `exclude_kernel`,
`exclude_hv`) opened through `dart:ffi` on the isolate's thread. The report
has `instr:u/frame` beside the times (median over the rounds), and the gate
fails on a scenario with more than 2 % more of them than the baseline, as
on more bytes. It counts whatever the sibling does: on s1 with the sibling
at 92 to 96 % busy, so that every time was ±40 % and one run flagged
`tree-all` ×1.22 for identical code, the counts of the two builds
agreed to 0.01 %. Where the counter is refused (`EACCES`, `EPERM`,
`ENOENT`: `perf_event_paranoid` above 2, a container, a virtual machine; or
macOS, Windows) the report says `instructions:u not counted: <why>` and
the times judge alone. A counter the kernel shared with other events (it
ran less than it was enabled) gives no count for that scenario rather than a
partial one.

## Measurements

Conditions unless said otherwise: Linux, 200 x 60 cells. Bytes are exact
and the same on every machine. Times and instruction counts are from s1:
AMD Ryzen 7 8745HS, Dart 3.13.7, pinned to CPU 15 with its sibling (CPU
7) busy at most 0.3 %.

### Bytes on the wire by line-feed mode

The bench's scenarios, 64 frames each, in bytes per frame as they reach
the terminal. `unknown` and `crLf` are on a tty with ONLCR, each LF a CR
LF. `keepsColumn` is a tty with OPOST off (or xterm.js). The scenarios
not listed write the same in all three.

| scenario     | unknown | crLf (today on a tty) | keepsColumn (OPOST off) |
| ------------ | ------: | --------------------: | ----------------------: |
| log-line     |   202.6 |                 202.6 |                   201.6 |
| log-bar      |   257.6 |                 257.6 |                   255.6 |
| full-frame   |  5990.8 |                5931.8 |                  5931.8 |
| tree         |    50.4 |                  50.1 |                    48.8 |
| tree-all     |  2670.1 |                2669.1 |                  2611.1 |
| wrap         |   310.6 |                 309.5 |                   309.5 |
| shift        |  1280.0 |                1280.0 |                  1221.0 |
| ellipsis     |   308.7 |                 307.6 |                   307.6 |
| wrap-ambig   |   576.0 |                 574.0 |                   574.0 |
| wrap-bidi    |   564.8 |                 563.4 |                   563.0 |
| pens         |   336.5 |                 335.6 |                   335.6 |
| rewrap       |  8578.0 |                8519.0 |                  8519.0 |
| type-40k     |   135.4 |                 134.5 |                   134.4 |
| dash, dash-bd|   419.9 |                 419.9 |                   342.9 |
| dash-rows    |   304.4 |                 304.4 |                   226.4 |
| img-sixel    | 32440.1 |               32440.1 |                 32418.1 |
| img-blocks   | 17538.7 |               17538.7 |                 17527.7 |
| **all, B**   | 4977347 |               4969020 |                 4940495 |

The differential test's random scenes (`presenter_diff_test.dart`'s
`_scenes`, 300 seeds, the whole screen):

| mode                     | presenter, B | LFs    | on a tty with ONLCR, B |
| ------------------------ | -----------: | -----: | ---------------------: |
| before line feeds (CUD)  |    4 643 656 |      0 |              4 643 656 |
| unknown                  |    4 590 630 | 26 513 |              4 617 143 |
| crLf                     |    4 570 131 | 28 794 |              4 598 925 |
| keepsColumn              |    4 578 199 | 37 140 |  4 578 199 (OPOST off) |

### The line feed's plan: time and instructions

The benchmark against the commit before line feeds (`623e4b8f`) once
showed `full-frame` ×1.03 and `shift` ×1.02. Instructions and cycles over
a fixed number of frames (a scratch runner of the scenario's frames,
`perf stat -e instructions:u,cycles:u`, `taskset -c 15`) show that this
was code placement, not work:

| scenario, frames      | before line feeds | line feeds (`cdb6dcdf`) | + `_moveTo` split (`231c905a`) |
| --------------------- | ----------------: | ----------------------: | -----------------------------: |
| shift, 3 000          | 29.688 G / 8.078 G |      29.677 G / 8.040 G |             29.679 G / 8.104 G |
| full-frame, 20 000    | 25.064 G / 6.165 G |      24.991 G / 6.063 G |             24.947 G / 5.940 G |
| tree-all, 3 000       | 11.841 G / 2.946 G |      11.846 G / 2.852 G |             11.847 G / 2.881 G |
| dash-rows, 20 000     | 26.739 G / 6.790 G |      26.771 G / 6.553 G |             26.778 G / 6.515 G |
| img-kitty-anim, 200 000 |               - |                8.4372 G |                       8.4370 G |
| keys, 2 000           |                 - |                3.3981 G |                       3.3981 G |

(instructions / cycles; the cycles move by up to 4 % between builds with
the same instructions.)

### A kill -9 and the shells

In a pseudo-terminal (Python's `pty`), an interactive bash 5.3 or zsh 5.9
(`-f`) ran a program that took the tty raw (`tty.setraw`: OPOST off too),
which was then killed with SIGKILL. After that, `stty -a` was run in the
shell.

| case                                            | bash                | zsh                     |
| ----------------------------------------------- | ------------------- | ----------------------- |
| no guard, the app run by the shell              | all restored        | `-opost -isig` left     |
| no guard, under `sh -c 'app; echo'`             | 0 / 5 restored      | 0 / 5 restored          |
| guard: undo bytes written                       | 30 / 30             | 30 / 30                 |
| guard: undo bytes before the prompt             | 20 / 20             | 17 / 20                 |
| guard: termios                                  | 30 / 30 (by bash)   | 0 / 30                  |
| guard under `sh -c 'app; echo'`: termios        | 0 / 10              | 6 / 10                  |
| restore from outside 0, 2, 10, 50, 200 ms after | -                   | lost at every delay     |
