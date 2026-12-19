# A Windows pseudo-terminal for twk_term (ConPTY), and the Windows test machine

Task `rex-r-windows`, research only: nothing is built here. Written 2026-12-19 for the Rex-like server (a core that keeps
sessions, windows and panes with PTYs and emulators alive; see `mux-protocol.md` beside this file). Rex itself runs a
server on Windows (Windows 10 1809 or later, x86-64 with SSE4.2 or ARM64, "every server is a personal server", and its
package holds `rex.exe` and `OpenConsole.exe`:
https://www.superlogical.com/rex/docs/windows/installation.md), so a Rex-like core without a Windows `Pty` is a core
that cannot host a Windows server.

Marks: **[src]** read in the source or documentation named; **[derived]** my inference from sources, not stated by them;
**[verify]** to be checked on the Windows VM before it is relied on. Pages were read through a fetch tool that summarises
them, so a number quoted from one is worth one look at the page before it goes into code.

## 1. ConPTY in practice

### 1.1 What it is

ConPTY is conhost (the console host) acting as a VT translator between the Win32 console API a legacy program calls and a
UTF-8 stream of text and VT sequences a terminal reads and writes (blog:
https://devblogs.microsoft.com/commandline/windows-command-line-introducing-the-windows-pseudo-console-conpty/).
The terminal makes two pipes, gives conhost the input read end and the output write end through
`CreatePseudoConsole(COORD size, HANDLE hInput, HANDLE hOutput, DWORD flags, HPCON*)`, and starts the program with the
`PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE` attribute of a `STARTUPINFOEX` (MS docs:
https://learn.microsoft.com/en-us/windows/console/createpseudoconsole and
https://learn.microsoft.com/en-us/windows/console/creating-a-pseudoconsole-session). Minimum client Windows 10 1809
(build 17763) **[src]**.

What a terminal gets back is not the program's bytes. The output is **rendered**: the program's writes go into
conhost's own screen buffer and the VT renderer emits cursor movement and text only for the regions that changed since
the last frame **[src: blog]**. Consequences, all **[derived]** from that sentence unless a source is named:

- A program that writes VT directly (a Linux-style TUI, `vim` for Windows, our own TUI apps) is parsed by conhost and
  re-emitted: a sequence conhost does not know is dropped or mangled. Known drops: the kitty graphics APC and, before
  conpty 1.22, other APC/DCS (senpi issue, a WezTerm 20240203 bundled ConPTY, ConPTY 1.19 and the Windows inbox one all
  drop the kitty APC, ConPTY 1.22.250204002 passes it: https://github.com/code-yeongyu/senpi/issues/3596 **[src]**). A
  later Terminal release note says ConPTY "re-syncs the cursor position after passing through an unknown VT sequence"
  and reports OSC 7 in some circumstances (release v1.25.923.0, via
  https://newreleases.io/project/github/microsoft/terminal/release/v1.25.923.0, not read in full **[verify]**). What
  OSC 133, OSC 9;4, OSC 8, DECSCUSR and sixel do on each ConPTY build must be probed on the VM (section 5.5).
- Throughput is bounded by conhost, not by our emulator. Windows Terminal's passthrough PR measured about 7.2 MB/s
  (renderer path) against 7.9 MB/s (passthrough) and about 21 MB/s for an in-process OpenConsole
  (https://github.com/microsoft/terminal/pull/11264 **[src]**; a 2022 number on unknown hardware). twk_term's emulator
  parses in the hundreds of MB/s (doc/internals/perf/terminal-cores.md), so on Windows `cat bigfile` measures ConPTY.
- The screen conhost holds is only the viewport. Scrollback is the terminal's. On a resize conhost repaints its
  buffer, which an emulator with its own rewrapping scrollback sees as the visible rows being rewritten, not as the
  history reflowing.

### 1.2 The flags

`CreatePseudoConsole` documents one flag: `PSEUDOCONSOLE_INHERIT_CURSOR` (0x1) **[src: MS docs]**. It makes conhost
send a cursor position request (`ESC [ 6 n`) on the output pipe and hold the input back until a reply arrives on the
input pipe; a host that does not reply hangs, and `ClosePseudoConsole` can hang too (the MS page above;
https://github.com/microsoft/terminal/issues/17688 as quoted in conpty-oxide's notes, section 1.5). twk has no use for
inheriting a cursor: **leave it off.** wezterm's portable-pty passes it and answers the query; it is also the cause of the
hang reports in other projects that copied the flag (https://github.com/vybestack/llxprt-jefe/issues/777 **[src]**,
read as a title only).

Undocumented flags, set by the callers below, values as wezterm's `psuedocon.rs` has them
(https://docs.rs/crate/portable-pty/latest/source/src/win/psuedocon.rs **[src]**):

| flag | value | what it does | who sets it |
| --- | --- | --- | --- |
| `PSEUDOCONSOLE_RESIZE_QUIRK` | 0x2 | "fixes resize artifacts" in a fork's README; no comment in wezterm's source; a third-party issue says it stops conhost redrawing the whole buffer on a resize **[verify]** | wezterm (always) |
| `PSEUDOCONSOLE_WIN32_INPUT_MODE` | 0x4 | conhost asks the terminal for win32-input-mode at startup (PR https://github.com/microsoft/terminal/pull/6309 **[src]**, via search snippet) | wezterm (always) |
| `PSEUDOCONSOLE_PASSTHROUGH_MODE` | 0x8 | relay a client's VT output as it is; present in wezterm's source but `#[allow(dead_code)]`, unused; a patched fork uses it only on build 22621 and later for cursor shape and DECSCUSR | no one stable; psmux's fork |

Two caveats about that table:

1. Microsoft's own current header (`src/inc/conpty-static.h`, https://github.com/microsoft/terminal/blob/main/src/inc/conpty-static.h
   and `src/winconpty/winconpty.h` **[src]**) defines `INHERIT_CURSOR` 0x1 and then **different** values in the same bit
   space: `GLYPH_WIDTH_GRAPHEMES` 0x08, `GLYPH_WIDTH_WCSWIDTH` 0x10, `GLYPH_WIDTH_CONSOLE` 0x18 (a 2-bit mask 0x18) and
   `AMBIGUOUS_IS_WIDE` 0x20. 0x8 is therefore two different things in two sources. I could not reconcile this from
   the pages I could read. **[verify]**: a flag word is not to be built from 0x2/0x4/0x8 until a probe on the VM shows
   what the inbox ConPTY and the bundled one each do with them. Safe baseline: flags 0.
2. The glyph-width flags are the ones of interest to twk: the emulator segments graphemes (mode 2027) and a ConPTY
   that agrees with it about widths keeps cursor columns in step. Which of the two sides is right for emoji and CJK
   is a conformance question for the VM probes, not a flag to guess.

### 1.3 Pipes, threads, handle lifetime

All from the MS session page and `ClosePseudoConsole` page unless marked:

- The channels are **synchronous** I/O (no `OVERLAPPED`) as far as conhost is concerned; the page says each channel
  should be serviced on a thread of its own, since one thread doing both can deadlock when one buffer fills while it blocks
  on the other.
- After `CreateProcess` the terminal closes its copies of the handles it gave conhost (`inputReadSide`,
  `outputWriteSide`). ConPTY does not take ownership of them, so they must be closed, and a leaked write end of the output
  pipe means the read side never reports EOF (https://github.com/microsoft/terminal/issues/19112 thread; conpty-oxide
  pitfall 9: "all handles non-inheritable").
- Closing the input pipe is not "end of stdin": conhost reads it as the console window closing, sends the close event,
  and the child dies (exit code 0xC000013A `STATUS_CONTROL_C_EXIT`) with its buffered output lost (conpty-oxide pitfall 3).
  End of input is `^Z` (0x1A) written as data, if at all.
- `ClosePseudoConsole` sends `CTRL_CLOSE_EVENT` to every client still attached, which end with it (the whole tree attached
  to the console). The close may emit a **final frame** to the output pipe. Before Windows 11 24H2 (build 26100) it
  **waits for the clients to disconnect** and so deadlocks if nobody reads the output pipe, or if it is called on the
  thread that reads it. From 24H2 it returns at once ("if you need to know when all clients have disconnected, simply
  continue reading from the output pipe until it has been closed on you") **[src: closepseudoconsole page]**.
- `ReleasePseudoConsole` (newer builds; issue #19112 **[src]**): lets conhost exit when its last client disconnects, so the
  output pipe breaks (`ERROR_BROKEN_PIPE`) and a reader gets EOF. Without it, **before 24H2 the host lives as long as
  the HPCON is open, and the output pipe does not break when the child exits** (conpty-oxide pitfall 2 **[src]**). The
  maintainer's advice: look it up with `GetProcAddress`, never by build number.
- A client that starts while `ClosePseudoConsole` runs, or is given a bad handle, shows a dialog `0xc0000142`
  (MS session page).
- `GetExitCodeProcess` before the process is signalled gives `STILL_ACTIVE` (259); read it only after a wait returned
  (pitfall 7).

### 1.4 Resize, input, size limits

- `ResizePseudoConsole(HPCON, COORD)`: `X` columns, `Y` rows, signed 16-bit each. No pixel size reaches the program:
  wezterm keeps the pixel size only in its own struct (`conpty.rs` **[src]**). The emulator's own answers to `CSI 14 t`
  and `CSI 16 t` are the only source of cell pixels there.
- A resize makes conhost repaint, which arrives as a burst on the output pipe (pitfall 11). A termiHub issue measures a
  lost first byte after a resize with Git Bash/MSYS2 under portable-pty's flags and finds no cause in the code
  (https://github.com/armaxri/termiHub/pull/6241 **[src]**, unresolved there). **[verify]**: a resize-then-type stress test
  belongs to the first test set.
- Input is VT too: conhost's input parser turns UTF-8 and CSI into `INPUT_RECORD`s, so keys VT cannot name (Ctrl+Space,
  Shift+Enter, Ctrl+Break, a lone modifier) are lost. **win32-input-mode** repairs that: `CSI ? 9001 h` turns it on,
  and each key event is then written as `CSI Vk ; Sc ; Uc ; Kd ; Cs ; Rc _` (virtual key, scan code, Unicode value,
  down 1 or up 0, control-key state, repeat count; omitted fields 0, repeat 1; one sequence for each down and each up)
  **[src: spec]**
  (https://github.com/microsoft/terminal/blob/main/doc/specs/%234999%20-%20Improved%20keyboard%20handling%20in%20Conpty.md).
  The spec says ConPTY "always sends it at startup" and a terminal that does not know 9001 ignores it. twk_term's emulator
  has no mode 9001 (`grep 9001 packages/twk_term/lib packages/twk_core/lib` is empty) and no win32 key encoder
  (`emulator/input.dart` has xterm, kitty, mouse and paste). Without both, a Windows `Pty` types like a 1990s xterm. This is a
  required piece of the Windows work (section 3.6).
- Kitty keyboard protocol and SGR mouse written by the **host** into ConPTY's input are translated or dropped by conhost
  according to build **[verify]**; mouse reports a child asks for do reach the terminal as output (conhost forwards
  the child's `?1000h`/`?1006h`) **[derived, verify]**.

### 1.5 Versions and the bundled pair

Three ConPTYs exist on one machine **[derived from sources below]**:

1. **Inbox** (`kernel32.dll` exports `CreatePseudoConsole`, `ResizePseudoConsole`, `ClosePseudoConsole`; conhost.exe from
   System32). Behaviour depends on the Windows build: 1809 is the oldest and the buggiest; `ClosePseudoConsole` changes
   at 26100.
2. **Sideloaded pair**: `conpty.dll` plus `OpenConsole.exe` of Windows Terminal, which ships the same code as the Terminal
   (newer than the OS's). The DLL exports `ConptyCreatePseudoConsole`, `ConptyResizePseudoConsole`,
   `ConptyClosePseudoConsole` (`conpty-static.h` **[src]**, node-pty's `conpty.cc` prefixes names with `Conpty`) and
   launches `OpenConsole.exe` over a private versioned protocol. Source of the binaries: the NuGet package
   `Microsoft.Windows.Console.ConPTY` (a zip; https://packages.nuget.org/packages/Microsoft.Windows.Console.ConPTY/ was at
   1.25.261109001 in my search). MIT.
3. **Windows Terminal's own** (not for us).

Rules from the field:

- **The DLL and the exe must be a matched pair**; nothing checks at load, and a mismatch kills clients later and far
  from the cause. A matched but old pair crashes PowerShell too (wezterm issue 7774, via conpty-oxide's notes). The
  build field of these packages is a nine-digit date serial (`1.24.260710001`) that overflows `VS_FIXEDFILEINFO`'s 16-bit
  fields, so versions are to be parsed as a string/64-bit, not through `GetFileVersionInfo` **[src: conpty-oxide
  pitfall 4]**.
- The DLL looks for `OpenConsole.exe` next to itself, then in the one subdirectory for the native architecture, then falls
  back to the inbox `conhost.exe` **[src: pitfall 5]**: a bundle with the exe in the wrong place runs silently on the
  inbox host. A Cygwin thread adds that `BUILTIN\Users` must be able to execute `OpenConsole.exe` (permissions of an
  installed copy) **[src, via search snippet]**.
- wezterm tries a sideloaded `conpty.dll` and falls back to kernel32 (`psuedocon.rs` **[src]**). Alacritty does
  `LoadLibraryW("conpty.dll")` by bare name (PATH and its own directory) and falls back to the Windows API
  (`alacritty_terminal/src/tty/windows/conpty.rs` **[src]**). node-pty has a `useConptyDll` flag that loads
  `conpty\conpty.dll` next to its addon (`conpty.cc` **[src]**), and VS Code defaults
  `terminal.integrated.windowsUseConptyDll` to true, with winpty removed in 1.109
  (https://code.visualstudio.com/docs/supporting/troubleshoot-terminal-launch **[src]**). Rex's Windows package
  carries `OpenConsole.exe` beside `rex.exe` (installation page above **[src]**; that it is paired with a `conpty.dll`
  inside `rex.exe` is **[derived]**).
- A ConPTY that predates 1.22 drops the kitty graphics APC (above). twk_term's emulator has image events (kitty, sixel,
  iTerm2 per the survey); on Windows they work only through a recent bundled ConPTY. That alone is a reason to bundle.

### 1.6 Pitfalls in one list

1. Deadlock on close (section 1.3): drain while closing, never close on the reader's thread (pre-24H2).
2. EOF never arrives after the child exits unless the pseudoconsole is released or closed (pre-24H2).
3. Closing the input pipe kills the child.
4. A leaked handle (the child, a second process, the pipes inherited) keeps the pipe from breaking: `bInheritHandles = FALSE`
   and pipes made non-inheritable.
5. `STARTF_USESTDHANDLES` with all three handles `INVALID_HANDLE_VALUE`: wezterm sets this because a daemonised mux server
   whose own stdout is a log file otherwise has its child inherit that file instead of the pty (`psuedocon.rs` comment **[src]**).
   A Rex-like server on Windows is exactly that process.
6. `CREATE_NEW_PROCESS_GROUP` must not be set: it disables Ctrl+C for the child **[derived from the documented flag; verify]**.
7. Output is UTF-8 whatever the code page: decode across read boundaries.
8. A child that ends in a Windows crash gives an NTSTATUS exit code (0xC0000005): report it as the signed 32-bit int
   `dart:io` gives **[verify against Process.exitCode on the VM]**.
9. Command lines are one string; quoting is the caller's (section 3.4). `.cmd` and `.bat` files run through cmd.exe and
   argument quoting there is exploitable (CVE-2024-24576, "BatBadBut") **[derived, from memory; verify before relying]**.
10. The environment block must be Unicode, double-null terminated and **sorted** case-insensitively by name (MS
    `CreateProcess` documentation, from memory **[verify]**); duplicates that differ in case are one variable.
11. ConPTY wraps long lines itself and its screen is not ours: after a resize our emulator and conhost disagree on
    wrapping until the next repaint **[derived]**.

## 2. How the others wrap it

| project | loads | flags | pipes | I/O | exit | kill / close |
| --- | --- | --- | --- | --- | --- | --- |
| wezterm portable-pty (`pty/src/win/conpty.rs`, `psuedocon.rs`) | sideloaded `conpty.dll` first, else kernel32; panic if neither | INHERIT_CURSOR, RESIZE_QUIRK, WIN32_INPUT_MODE (answers the cursor query); PASSTHROUGH defined but unused | `filedescriptor::Pipe` pairs (anonymous) | blocking handles read/written from threads | `WinChild` holds the process handle behind a mutex | the HPCON dropped; `STARTF_USESTDHANDLES` + invalid handles; no job object seen |
| Alacritty (`alacritty_terminal/src/tty/windows/conpty.rs`) | `LoadLibraryW("conpty.dll")` by name, else Windows API | 0 | `miow::pipe::anonymous(0)` (system default size), wrapped in `UnblockedReader/Writer` | polling over overlapped-style wrappers | `ChildExitWatcher` on the process handle | `Drop` calls `ClosePseudoConsole`; a comment warns it blocks until conout is drained and cites PR #3084; asserts on every failure |
| node-pty (`src/windowsPtyAgent.ts`, `src/win/conpty.cc`) | kernel32, or `conpty\conpty.dll` with `useConptyDll` | INHERIT_CURSOR only, optional | named pipes `\\.\pipe\<name>-in/-out`, one instance, first-instance flag | conout read in a **worker thread** ("must be ready on another thread to avoid deadlocks"; 5 s connect timeout) | a thread blocks on `WaitForSingleObject(hShell)` and posts `GetExitCodeProcess` | `ClosePseudoConsole`; on the DLL path `TerminateProcess`; on the inbox path walks the console's process list and kills each pid; 1 s flush timer re-armed on data, then both sockets destroyed |
| VS Code terminal | node-pty with `windowsUseConptyDll` default true | those of node-pty | | | | winpty gone since 1.109 |
| Rex (server on Windows) | `OpenConsole.exe` shipped beside `rex.exe` | not published | | | | not published |
| conpty-oxide (a Rust crate whose notes are the best list of pitfalls) | validated bundle, else inbox | INHERIT_CURSOR off in public API | anonymous (blocking front end) or single-instance named pipes (async: overlapped server end, synchronous client end to conhost) | | root watcher registered after `ReleasePseudoConsole` | child in a **job object** by `PROC_THREAD_ATTRIBUTE_JOB_LIST` at creation, `kill` = `TerminateJobObject`; legacy close after a grace period |

What to take: wezterm's `STARTF_USESTDHANDLES`; node-pty's worker thread and named pipes (overlapped on our side,
synchronous on conhost's); conpty-oxide's job object at creation, `ReleasePseudoConsole` first, bundle validation and
the "drain while closing" rule; Alacritty's bare-name DLL search is the thing not to copy (search order is an attack
surface; use an absolute path).

## 3. Design of `Pty` on Windows with Dart FFI

Constraints from the repository (AGENTS.md, memory): no new package under `packages/`, no new dependency (so no
`package:ffi`, no `package:win32`), FFI only after the user's approval, clean layers stated up front, explicit
couplings, state a platform difference where it is, no silent swap.

### 3.1 What exists

- `packages/twk_term/lib/src/pty/pty.dart` (1180 lines): `Pty` final class, `PtyOutput`, `ptyEnvironment` (the shared
  environment rule), `Pty.start` that throws `UnsupportedError` off Linux and macOS (line 231), the POSIX body (posix_openpt,
  posix_spawn/pidfd_spawn, an I/O isolate polling the master and a wake pipe), `signalProcess`, `_ioLoop`, `macosSpawnArgv`.
- `packages/twk_term/lib/src/pty/libc.dart` (560 lines): constants and bindings, re-exports `package:twk_core/libc.dart`,
  lazy symbol lookup (a symbol a platform lacks is never touched), `NativeScope` (arena of `calloc`).
- `packages/twk_term/lib/src/pty/pty_web.dart`, `raw_tty.dart`, `raw_tty_web.dart`; `twk_term.dart` exports `pty.dart` or
  `pty_web.dart` by `dart.library.js_interop`. On Windows the VM build already takes `pty.dart`, so it compiles there
  (the file imports `dart:ffi` and a libc whose lookups are lazy).
- `packages/twk_core/lib/src/platform/kernel32.dart` (184 lines): `Kernel32` for the **console** only (`GetStdHandle`,
  `Get/SetConsoleMode`, code pages, `CreateEventW`, `SetEvent`, `CloseHandle`, `WaitForMultipleObjects`,
  `WaitForSingleObject`, `GetNumberOfConsoleInputEvents`, `ReadConsoleInputW`, `LocalAlloc/LocalFree`); opened per isolate;
  null where it cannot be opened. Useful as is: `createEvent`, `setEvent`, `closeHandle`, the two waits.
- `TerminalSession` (`view/terminal_session.dart`) calls `Pty.start(...)` with width, height, cell size, cwd, environment.
- CI: the `ci-os` matrix already has `windows-latest` running "the portable packages" (`.github/workflows/ci.yml`
  lines 78-110), so a Windows lane exists to which the Pty tests can be added.
- The Windows build is untested by me: the host is Linux and no VM exists yet.

### 3.2 The port and its adapters

The `Pty` class is public API and keeps its signature; its body moves behind an internal port:

```
Pty (public facade, one file)           pty/pty.dart            ~350 lines (from 1180)
  PtyBackend (internal interface)       pty/backend.dart        ~80
    PosixPty  (today's code, moved)     pty/pty_posix.dart      ~850
    ConPty    (new)                     pty/pty_windows.dart    ~600
      Win32 bindings for the pty        pty/win32.dart          ~350   (kernel32, + conpty.dll lookups)
      environment block, command line   pty/windows_spawn.dart ~200   (pure Dart, testable on Linux)
      conpty bundle discovery           pty/conpty_bundle.dart  ~150
```

Sizes are estimates **[derived]** from the POSIX file (the I/O loop and the lifecycle are about the same size; the bindings
are larger because `CreateProcessW`, `STARTUPINFOEXW`, `OVERLAPPED` and the job-object structs are layouts to be written
by hand with `Struct` or raw offsets as `libc.dart` does for `termios`).

`Pty.start` chooses the backend: `Platform.isWindows` → `ConPty`, Linux/macOS → `PosixPty`, else `UnsupportedError`. The
facade keeps what is common: argument checks (`_checkSize`, with the Windows limit 32767 instead of 65535), `ptyEnvironment`,
the `output` stream contract (single subscription, back-pressure), `exitCode`, `close` grace semantics. Members that are
POSIX concepts stay on `Pty` and say so in their docs: `ttyName` is `''` on Windows (what `tty` prints has no equivalent),
`modesAtEnd` null, `nlToCrNl` null (ConPTY's output has its own newline form; `PtyOutput.terminal` is a no-op, documented),
`foregroundProcessGroup` null (**[derived]**: could be answered from the console process list,
`GetConsoleProcessList`, but not through ConPTY from outside the console). `Pty.tellsExitCode` is **true** on Windows: the VM
does not reap Windows processes, the exit code stays with an open process handle.

`kill(signal)` mapping **[derived design]**: `sigkill`, `sigterm` → terminate the job (the tree); `sigint` → write `0x03` to the
input (conhost makes it CTRL_C_EVENT while the child has processed input on; this is what ConPTY terminals do); `sighup` →
`close()`; the rest → false. A killed process reports exit code -9, as the POSIX Pty does for SIGKILL, so a test that is
written once holds on both (`TerminateJobObject` is given a marker code and the backend maps it **[design choice]**).

### 3.3 I/O model: one isolate, events instead of poll

The POSIX side is one I/O isolate looping on `poll` over the master, a wake pipe and a pidfd, with in-flight
back-pressure (`_chunk` 64 KiB, `_inFlight` 4, acks by wake bytes, `_want` for writability, `TransferableTypedData` to the
main isolate). The Windows equivalent is the same state machine over `WaitForMultipleObjects`, because a Win32 wait set
takes events and process handles, and an overlapped I/O is an event.

Pipes (our ends overlapped, conhost's synchronous):

- Two **named pipes** `\\.\pipe\twk-pty-<pid>-<128 random bits>` made with `CreateNamedPipeW`, server end
  `FILE_FLAG_OVERLAPPED | FILE_FLAG_FIRST_PIPE_INSTANCE`, `PIPE_REJECT_REMOTE_CLIENTS`, one instance, byte mode;
  the client end opened with `CreateFileW` **without** the overlapped flag and handed to `CreatePseudoConsole`; then the
  parent closes the client ends after `CreateProcessW` (section 1.3). This is node-pty's and conpty-oxide's shape. It
  needs overlapped on our side only, which `CreatePipe` anonymous pipes cannot do; the alternative, a blocking `ReadFile`
  in one isolate per direction, is simpler but cannot be cancelled except by `CancelIoEx` from another thread and
  makes the exit wait a third isolate. Default pipe ACLs let other local users connect while the pipe waits for its
  client, so the name is unguessable and the client end is opened before anything else runs **[derived]**.
- Handles are all non-inheritable.

The I/O isolate (`ConPty._ioLoop`, mirrors `_ioLoop`):

- Wait set (at most 5): `readDone` (event of the read `OVERLAPPED`), `writeDone` (event of the write one), `wake`
  (auto-reset event the main isolate sets with `SetEvent`; it carries the same `_ack`, `_want`, `_quit` bytes through a
  small native byte queue, because an isolate blocked in a native call cannot receive a port message), `process` (the
  child's handle), and nothing for the job.
- Reading: `ReadFile(out, buf, 64 KiB, null, &overlapped)` while `inFlight < 4`; completion by `GetOverlappedResult(…,
  bWait: false)`; the bytes go to the main isolate as `TransferableTypedData`; `ERROR_BROKEN_PIPE` is EOF (the pipe
  broke because conhost went away). A completed-synchronously read (`ReadFile` returns TRUE) is treated as completed, with
  `FILE_SKIP_COMPLETION_PORT_ON_SUCCESS` not needed since no IOCP.
- Writing: the main isolate's `write` keeps a queue like `_pending`. The main isolate issues one overlapped `WriteFile` at
  a time on the input pipe with the `writeDone` event; it never blocks. The I/O isolate waits on `writeDone` and posts
  `_writable`; the main isolate then calls `GetOverlappedResult` (no wait) and issues the next piece. Same
  `_want`/`_writable` pair as POSIX. (An `OVERLAPPED` is issued from one thread and completed on another with no IOCP: legal,
  since completion is by event.) **[design; verify the cross-thread claim in a prototype]**
- Timeout 1000 ms on the wait, as POSIX, so that the VM can stop an isolate that is idle when the process exits.
- Exit: `process` signalled → `GetExitCodeProcess` → `_Exited(code)`; then the close sequence below, so that the output
  ends after the child's last frame.

Dart specifics **[derived]**: blocking FFI calls in a spawned isolate do not stall the main isolate; `Isolate.spawn` of the I/O
isolate with raw pointer values (ints) as arguments works as in `Pty.start` today; `NativeCallable` is not needed (no
callbacks); the per-isolate `kernel32` lookup (`Kernel32._open`) is re-done in the I/O isolate as POSIX does `c.*`.

### 3.4 Spawning

`CreateProcessW` needs what POSIX gets from `posix_spawn` argv/envp:

- **Executable resolution**: a name without a path separator is looked up in the child's `PATH` (from the merged
  environment) with each `PATHEXT` extension; an `.exe`/`.com` is run directly; `.cmd`/`.bat` go through `cmd.exe /d /c`
  with the quoting rules of the BatBadBut advisory, or are refused. The result of resolution is `lpApplicationName`, so the
  command line's first token cannot redirect it.
- **Command line**: one UTF-16 string from argv by the MSVCRT/`CommandLineToArgvW` inverse (backslashes before a quote
  doubled, quotes escaped, space/tab/empty arguments quoted). Pure function in `windows_spawn.dart`, tested on Linux.
- **Environment block**: `ptyEnvironment(parent, given)` with case-insensitive keys on Windows (`TERM` equals `Term`), then
  UTF-16 `KEY=VALUE\0…\0\0`, sorted. `TERM=xterm-256color` and `COLORTERM=truecolor` are set as on POSIX (harmless to cmd and
  PowerShell, read by git-bash/MSYS and by ssh/WSL children). `_hostTerminal` already holds `WT_SESSION`; `WT_PROFILE_ID` is to be added **[derived]**.
- **Startup**: `STARTUPINFOEXW` with `STARTF_USESTDHANDLES` and three `INVALID_HANDLE_VALUE`s (pitfall 5), the attribute list
  with `PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE` (0x00020016) and `PROC_THREAD_ATTRIBUTE_JOB_LIST` (0x0002000D; Windows 10 and
  later per the `UpdateProcThreadAttribute` page **[src]**), `bInheritHandles = FALSE`, creation flags
  `EXTENDED_STARTUPINFO_PRESENT | CREATE_UNICODE_ENVIRONMENT`, the working directory as UTF-16.
  Attribute-list memory outlives the call (`DeleteProcThreadAttributeList` after). The attribute values must stay allocated until then.
- **Job object**: `CreateJobObjectW`, `SetInformationJobObject(JobObjectExtendedLimitInformation)` with
  `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`, assigned **at creation** by the job-list attribute, so there is no suspended window;
  a fallback for a system where the attribute is refused: `CREATE_SUSPENDED`, `AssignProcessToJobObject`, `ResumeThread`.
  Jobs nest on Windows 8 and later, so a server already in a job (a service, CI) still works **[derived]**. Parity with POSIX:
  the master closing sends SIGHUP to the session; the job closing kills the tree. Whether a Rex-like server wants children to
  *outlive* the server is a decision for the protocol (it does not, on POSIX either).
- Errors: `CreatePseudoConsole` returns an `HRESULT` (not `GetLastError`); `CreateProcessW` failures are `ProcessException`
  with the `GetLastError` text through `FormatMessageW` (as `c.describe` does on POSIX).

### 3.5 Resize, close, kill, exit

- `resize(w, h)`: `ResizePseudoConsole(hpc, COORD)`; store the pixel sizes only (no reach). `_checkSize` limits to 1..32767.
- `close()`: the POSIX contract is "hang up, output ends, SIGKILL after 1 s". Windows: main isolate sets `_quit`; the I/O
  isolate **keeps draining** and calls `ReleasePseudoConsole` where `GetProcAddress` finds it, then `ClosePseudoConsole`; where
  `ReleasePseudoConsole` is missing (pre-24H2 inbox, older bundle) `ClosePseudoConsole` runs on a **short-lived second isolate**
  (never on the reader's), the reader continuing to drain and discard until `ERROR_BROKEN_PIPE`; then both pipe handles are
  closed. After the grace (1 s, real time as `_hangUpGrace`) `TerminateJobObject`.
- Child exit with no `close()`: the same sequence starts when the process handle signals, so the output stream ends after
  conhost's final frame, deterministically, instead of node-pty's re-armed 1 s timer. Cost: on the pre-24H2 inbox the close
  waits for the drain (conpty-oxide measured "EOF about a second after the child exits" for its legacy grace; whether
  this sequence is faster is **[verify]**).
- The event ordering the POSIX Pty documents ("output ends before the exit code is final; the terminal is hung up once the
  program ended") holds: output first, exit code from `GetExitCodeProcess` is already known when the stream ends.
- No `waitpid` poll timers (`_end`'s periodic timer) are needed: the process handle is the wait.

### 3.6 Changes outside the Pty files

1. **Emulator**: mode 9001 (set/reset/DECRQM, `modes.dart`, `dispatch.dart`) and the win32 key encoder (`input.dart`: a
   `win32KeySequence(KeyEvent)` mapping twk_core `KeyEvent` to `Vk;Sc;Uc;Kd;Cs;Rc`), selected in `sendKey` when the mode is on;
   key *up* events exist only if the host front end supplies them (a Flutter `KeyUpEvent` does; a TUI on stdin does not). About
   120 lines plus tests. Non-Windows hosts are unaffected: the mode only turns on when a child (or ConPTY) asks.
2. `pubspec.yaml` of twk_term: `platforms:` gains `windows:`; the comment ("the pseudo-terminal is POSIX's") changes.
3. `pty_web.dart`'s message ("Linux and macOS only") and `Pty.start`'s `UnsupportedError`.
4. `xtask.yaml`: the `portable` set for `ci-os` on Windows gains twk_term's Pty tests; tests are tagged `@Tags(['process'])`.
   `AGENTS.md`'s "FFI needs approval" and "twk_term is POSIX" notes change with it.
5. Tests on Windows (all tagged `process`): spawn `cmd /c echo`, exit codes (including 259 and a crash), resize with `mode con`,
   a 10 MB output with a slow consumer (back-pressure, no loss), close with an unread pipe on 24H2 and on 23H2 or older
   (the deadlock cases), kill of a grandchild (`ping -t`) through the job, unicode and split UTF-8 at the 64 KiB border, input
   with win32-input-mode (`Ctrl+Space`), the environment case-insensitivity. Pure parts (command line, environment block,
   executable resolution) run on Linux in the ordinary suite.

### 3.7 Decisions for the user

- FFI to Windows: the same approval the POSIX Pty has, now for kernel32. Dart's `dart:ffi` only; hand-written structs.
- Bundling `conpty.dll` + `OpenConsole.exe`: a binary asset (2 files, per architecture, MIT) to be fetched from the NuGet package
  at build time of the **app** (the Flutter/server app), not committed to the repository, with the validation of 1.5 (matched
  pair, absolute path, `LOAD_LIBRARY_SEARCH_*` flags). The Pty's API: `Pty.start(..., ConPtyBackend backend = auto)`
  would be a new public parameter; the alternative is an environment variable, `TWK_CONPTY=system|bundled|auto`, with no API
  growth (preferred: no speculative options). Default: bundled when present and valid, else inbox.
- Which Windows builds are supported: 1809 is Microsoft's floor and Rex's. I would claim 22H2/23H2 and 24H2+ and call
  1809-1903 best effort.

## 4. Order of work

1. Move the POSIX body behind the port with no behaviour change (the existing `Pty` suite is the proof); `quick` + `handover`.
2. `windows_spawn.dart` pure functions with tests on Linux.
3. Prototype on the VM outside the repo: a 150-line Dart script that creates the pipes, `CreatePseudoConsole`, spawns `cmd`,
   prints the bytes, resizes, closes. Answers 1.2's flag questions, 1.4's first-byte loss, and the cross-thread overlapped
   write. Output: a list of build-specific behaviours for this document.
4. `ConPty` and `win32.dart`; Windows tests in the CI lane.
5. Mode 9001 and the encoder.
6. Bundle discovery and the version pair check; the probe set of section 5.5 on both ConPTYs.

## 5. The Windows test machine

### 5.1 This host (read only, 2026-12-19)

| item | value |
| --- | --- |
| CPU | AMD Ryzen 9 3900X, 12 cores / 24 threads, `svm` present (`grep -c` of `vmx\|svm` = 24) |
| KVM | `/dev/kvm` crw-rw-rw- (mode 666), `kvm` and `kvm_amd` loaded |
| IOMMU | `/sys/kernel/iommu_groups` has 33 groups; kernel command line has no `amd_iommu` option (on by default for AMD, the groups exist) |
| GPU | one GPU, NVIDIA RTX 4080 SUPER (AD103, `0b:00.0`, audio `0b:00.1`), proprietary `nvidia-open-dkms` 620.85.02, **connected to the monitor** (`card1-DP-1` connected), KDE Wayland session; the Ryzen 3900X has no integrated graphics. GPU and its audio function are alone in IOMMU group 27 (clean) |
| RAM / disk | 125 GiB; `/home` 344 GB free on `nvme1n1p3` |
| Network | `wlan0` 192.168.1.101, plus docker/br interfaces (down) |
| Installed | `qemu-system-x86` 11.1.4, `qemu-common`, `edk2-ovmf` 202611 (`/usr/share/edk2/x64/OVMF_CODE.4m.fd`, `OVMF_CODE.secboot.4m.fd`, `OVMF_VARS.4m.fd`), `virtiofsd`, no `swtpm`, no `qemu-ui-gtk`/`qemu-ui-sdl`/spice/`qemu-hw-display-*` packages, no libvirt, no virt-manager, no quickemu, no VirtualBox, no VMware, no `xorriso`/`cdrtools` |
| Note | `qemu-system-x86_64 -display help` lists only `none`: this QEMU has no GTK/SDL window. A VNC display (`-vnc`) is built in, or install the UI module. The VGA devices other than `std` are in packages not installed |
| Other load | AGENTS.md says a local LLM server generates on this machine and the bench pins CPU 23 and sibling 11: a VM must keep off them |

### 5.2 Hypervisors compared

| | QEMU/KVM (direct, or quickemu / virt-manager on top) | VirtualBox | VMware Workstation Pro |
| --- | --- | --- | --- |
| Installed here | qemu 11.1.4, KVM works | no | no |
| Cost / licence | free, GPL | free (PUEL for the extension pack) | free for all users since Nov 2024 (docs.vmware.com / community snippet) **[src, search]** |
| Windows 11 guest | needs TPM 2.0 + Secure Boot (swtpm + OVMF secboot) or bypass | has its own TPM bypass | emulated TPM |
| Disk/net speed | virtio (drivers from virtio-win) near native | decent | decent |
| Guest GPU | virtio-gpu: Windows 2D only (viogpudo), 3D is an experimental, unmerged driver `viogpu3d` needing a patched virglrenderer, "rendering glitches, might crash" (https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943, https://github.com/virtio-win/kvm-guest-drivers-windows/issues/841 **[src]**); QXL 2D; **passthrough** of a real GPU is the only accelerated path | VBoxSVGA / VMSVGA: Direct3D 9-level 3D at best **[derived, from memory]** | SVGA3D with Direct3D 11 in Windows guests, hardware version 18 or later; a Linux host needs accelerated OpenGL 4.5 (docs.vmware.com GUID-EA588485 page **[src, via search]**). Kernel modules (`vmmon`/`vmnet`) are built against the running kernel: on Arch with kernel 7.3 expect patches (wiki.archlinux.org/title/VMware) **[derived]** |
| Automation / SSH | `-nic user,hostfwd=tcp:127.0.0.1:2222-:22`, QMP, `savevm` snapshots | `VBoxManage` | `vmrun` |
| Rating for this purpose | **primary** | not worth installing a second kernel module set | the one thing it adds is accelerated D3D11 in the guest without passthrough: a fallback to try if Flutter's GPU path must be measured |

quickemu (not installed; AUR) automates the TPM, the virtio ISO and `quickget windows 11`; I would not depend on it for
a machine the host drives by SSH: a ten-line `qemu-system-x86_64` script is the same thing and reproducible. libvirt /
virt-manager add a daemon and a policy layer for nothing needed here.

### 5.3 GPU for the renderer tests

The tests that need a GPU are the Flutter renderer's, not the Pty's. Flutter on Windows draws through ANGLE (Direct3D 11) or
Impeller (D3D11/Vulkan); Chrome through ANGLE/D3D11 **[derived, from memory]**. Options:

1. **No GPU (Microsoft Basic Display Adapter + WARP, the software rasteriser).** `flutter run -d windows` and `flutter test`
   work; Impeller/Skia fall back to WARP; frame times are software times. Enough for: building, ConPTY, input, correctness,
   golden images (with a tolerance), layout, and as a worst-case floor. Not enough for GPU timing. **This is phase 1.**
2. **virtio-gpu / VirGL.** Windows has no supported 3D driver (above); not an option.
3. **Passthrough of the RTX 4080 SUPER.** Technically clean here (own IOMMU group), but the host has no other display GPU
   and the 3900X has no iGPU. Taking the card means the KDE session and every GPU consumer (the local LLM
   server) stop for as long as the VM runs, or the host runs headless over SSH with the VM's guest output on the
   monitor. GeForce passthrough works with current drivers (the "Code 43" blocker ended with driver 465, from memory
   **[derived]**) but it needs `vfio-pci` binding at boot or a stop of the display manager before each start, and
   an OVMF with the GPU's ROM handling. **Not recommended now**: it trades the working machine's display for one test
   that can be done elsewhere. Reconsider if a cheap second GPU is added (host on it or guest on it).
4. **SR-IOV / vGPU on GeForce:** not available (GeForce has no SR-IOV; unlock hacks exist and are out of scope).
5. **Real GPU elsewhere, on demand**: a cloud Windows GPU VM for the frame-time gate (hours, not a standing cost), or any
   Windows PC with a GPU the user has, driven by the same SSH recipe. The VM prompt's step 3 (`dxdiag`) makes a machine
   self-describing.
6. VMware (above) as the experiment if a middle path is wanted.

### 5.4 GitHub Actions

The workflow already has `windows-latest` in `ci-os`. Runner labels in the GitHub docs
(https://docs.github.com/en/actions/reference/runners/github-hosted-runners): `windows-latest`, `windows-2025`,
`windows-2025-vs2026`, `windows-2022`, `windows-11-arm`, `windows-11-vs2026-arm`; 4 vCPU / 16 GB for public repositories,
2 vCPU / 8 GB private; 14 GB SSD; no GPU Windows runners in the standard set (GPU is a larger-runner feature of paid
plans, Windows details not given). Windows runners have a console and run ConPTY (node-pty's and others' CI do) **[derived]**; a
GPU is absent, so WARP. Value of CI over the VM: a clean image per run, the runner's OS build (Server 2022 = build 20348
for `windows-2022`: pre-24H2 `ClosePseudoConsole` semantics; Server 2025 = 26100: post), an arm64 runner, no state. The
VM's value: interactive debugging, snapshots of several builds, a logged-in desktop for VS Code and Flutter windows.
Both. A CI job that must be added: twk_term's Windows Pty tests on `windows-2022` and `windows-2025`.

### 5.5 Recommended setup

**One QEMU/KVM Windows 11 guest, driven over SSH on a forwarded port, WARP graphics, snapshots; GPU tests later on a real
GPU.** Resources: 8 vCPUs (`-smp 8`) on host threads 0-10, 12-22 only (`taskset -c 0-10,12-22 qemu…`, off the benchmark's
CPU 23 and sibling 11), 16 GiB RAM, 100 GB qcow2 on `/home` (the prompt wants 60 GB free).

Steps (the user, once; each is a command or a download, none done by me):

1. Install, as the user chooses: `pacman -S swtpm qemu-ui-gtk qemu-hw-display-virtio-vga` (or the `qemu-desktop` group, which
   adds the display and audio modules; names as in Arch's split QEMU, **[verify]** with `pacman -Ss qemu-`), and `virtio-win`
   (AUR) or the ISO from the Fedora virtio-win page. `xorriso` only if an unattended ISO is made.
2. Get a Windows 11 x64 ISO from Microsoft (the evaluation edition is a 90-day Enterprise image **[derived, from memory]**; a retail ISO needs a licence).
3. `mkdir -p ~/vm/win11 && cd ~/vm/win11`; `qemu-img create -f qcow2 win11.qcow2 100G`;
   `cp /usr/share/edk2/x64/OVMF_VARS.4m.fd .` (the secboot variant's matching VARS if Secure Boot is wanted).
4. Start swtpm: `swtpm socket --tpm2 --tpmstate dir=$PWD/tpm --ctrl type=unixio,path=$PWD/tpm.sock --daemon --pid file=$PWD/swtpm.pid` (kill
   it later by that pid file, never by name).
5. `taskset -c 0-10,12-22 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host,hv_relaxed,hv_vapic,hv_spinlocks=0x1fff,hv_time,hv_vpindex,hv_synic,hv_stimer,hv_runtime -smp 8 -m 16G -drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.secboot.4m.fd -drive if=pflash,format=raw,file=OVMF_VARS.4m.fd -chardev socket,id=tpm0,path=tpm.sock -tpmdev emulator,id=tpm,chardev=tpm0 -device tpm-crb,tpmdev=tpm -drive file=win11.qcow2,if=virtio -device virtio-net-pci,netdev=n0 -netdev user,id=n0,hostfwd=tcp:127.0.0.1:2222-:22 -drive file=Win11.iso,media=cdrom -drive file=virtio-win.iso,media=cdrom -device qemu-xhci -device usb-tablet -vga std -display gtk` — with the virtio disk the installer needs "Load driver" from the virtio-win CD (`viostor`, `NetKVM`) or use `-device ich9-ahci` plus `e1000e` for the first boot and install the virtio drivers afterwards. Secure Boot needs the OVMF VARS with Microsoft keys enrolled, which the plain `OVMF_VARS.4m.fd` has not; the secboot CODE with the plain VARS boots Windows 11 with Secure Boot off, which the installer accepts when TPM is present, but check **[verify]**; if blocked, `Shift+F10`, `regedit`, `HKLM\SYSTEM\Setup\LabConfig` `BypassTPMCheck`/`BypassSecureBootCheck` = 1 are the documented workaround.
6. Install Windows 11, a local account without a Microsoft account (`Shift+F10`, `oobe\bypassnro` where the offline account option is hidden).
   Install the virtio guest tools (`virtio-win-guest-tools.exe`: NetKVM, viostor/vioscsi, balloon, guest agent, display).
7. Paste the prompt of `~/Desktop/twk-windows-vm-prompt.md` (with the additions of 5.6).
8. From the host: `~/.ssh/config`: `Host winvm / HostName 127.0.0.1 / Port 2222 / User <name> / IdentityFile ~/.ssh/id_ed25519`; `ssh winvm`.
9. Shut down, `qemu-img snapshot -c base win11.qcow2` (offline; or `qemu-img create -b win11.qcow2 -F qcow2 -f qcow2 work.qcow2`
   as an overlay for a throwaway run); snapshot again after the toolchain install and after each Windows build change.
10. Windows builds: keep two disks, **24H2/25H2 (26100+)** and **23H2 (22631)** or Windows 10 22H2 (19045), so both
    `ClosePseudoConsole` behaviours and both inbox ConPTYs are covered (section 1.3). `winget`, VS Build Tools and Flutter are per disk.

Probe set to run first on the VM (it feeds section 1): flags 0/2/4/8 and their pairs on the inbox and the bundled ConPTY, by a
Dart or PowerShell script that prints what a child writes (`\e[?25l`, DECSCUSR, OSC 7, OSC 8, OSC 133, `\e[9;4`, kitty APC,
sixel DCS, `\e[?2026h`, `\e[?2027h`, wide emoji), the bytes read back, and the same after a resize.

### 5.6 What the VM prompt needs (the prompt is not edited here)

`/home/koma/Desktop/twk-windows-vm-prompt.md` is sound on SSH and the toolchain. Things to add or correct:

1. **Wrong winget id**: `Dart.Dart-SDK` is not a winget package I could find; dart.dev says
   `winget install --id=Google.DartSDK -e` (https://dart.dev/get-dart, via search), whose version lagged (a mirror showed 3.12.2)
   behind the workspace's `sdk: ^3.13.5` (CI pins 3.13.7; the host has 3.14.3). Use the zip from dart.dev into `C:\tools\dart-sdk` (the prompt's
   own alternative) and put **one** `dart` first on `PATH`: Flutter carries its own Dart, which may be older than `^3.13.5`;
   `flutter --version` prints it, and the standalone one must come first in `PATH` for the workspace's `dart run tool/xtask.dart`.
2. **Interactive session**: an SSH login runs in a non-interactive session (services have no desktop): `flutter run`, VS Code
   tests, headed Chrome and `dxdiag` do not show or draw there. Add: auto-logon of the local user (`netplwiz` or Sysinternals
   Autologon; **this stores the password and contradicts "do not store credentials": the user decides**) and a way to start
   GUI commands in that session, `schtasks /create /tn twk-gui /sr … /it /ru <user>` then `schtasks /run`. Headless Chrome and
   the node/Dart suites work over SSH as they are. For the GPU check use `Get-CimInstance Win32_VideoController | select Name,DriverVersion`
   instead of or beside `dxdiag` (which needs a desktop).
3. **PowerShell as the default SSH shell mangles binary stdin**, the way the host copies the repo (`git archive … | ssh winvm tar -xf -`):
   pwsh parses the stream as text in a pipeline. Keep the OpenSSH default (`cmd.exe`) and call `pwsh -NoProfile -Command` where
   PowerShell is wanted, or copy a tar file with `scp` and extract on the VM. `tar.exe` (bsdtar) is in `C:\Windows\System32` already. **[derived]**:
   verify with the first transfer (`sha256sum` both sides).
4. **QEMU guest tools**: install `virtio-win-guest-tools.exe` from the virtio-win ISO (network, disk, balloon, guest agent, display),
   before the prompt, or the VM has no usable NIC and a slow disk. If the VM is VirtualBox/VMware, the guest additions/VMware Tools instead.
5. **Windows 11 install**: TPM (`swtpm`), Secure Boot or the `LabConfig` bypass, and a local account (`oobe\bypassnro`) are
   host-side preconditions, since the prompt starts after Windows runs and forbids signing in to an account.
6. **Network**: with QEMU user networking the "IP address" the prompt asks for is `10.0.2.15` and the host reaches the VM at
   `127.0.0.1:2222`; the prompt's firewall step (port 22) stays. Say so in the report line so nobody tries the 10.0.2.x address from the host.
7. **PATH in the SSH session**: sshd is a service and keeps the environment it started with; after the installs, `Restart-Service sshd`
   (or reboot) so a new SSH login sees `dart`, `flutter`, `node` and `git`.
8. **Power**: "do not change the power plan" and a VM that sleeps or locks and drops SSH conflict; at least
   `powercfg /change standby-timeout-ac 0` and `monitor-timeout-ac 0`, or leave it and accept a wake-up by hand. The user decides.
9. **Defender**: real-time scanning slows `dart pub get`, `dart test` and `npm ci` by a large factor on Windows. The prompt
   forbids "antivirus add-ons"; a Defender **exclusion** for `C:\work`, `C:\tools`, the pub cache (`%LOCALAPPDATA%\Pub\Cache`)
   and `%LOCALAPPDATA%\npm-cache` is a setting, not an add-on: say which the user allows. Timing runs in a VM are not benchmarks either way.
10. **Git**: add `git config --global core.longpaths true` (the prompt enables OS long paths but not git's) and, for symlinks in
    an archive, Developer Mode (already in) plus `core.symlinks true`.
11. **Builds**: ask the report for the exact build (`cmd /c ver` is there; add `(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').DisplayVersion`)
    and whether `ReleasePseudoConsole` is exported (`Get-Command` cannot say; a one-line Dart FFI or PowerShell `Add-Type` probe on `kernel32.dll`).
12. **Optional for the ConPTY work**: Sysinternals (`Microsoft.Sysinternals.ProcessExplorer`, handle viewer for leaked pipe handles),
    and the ConPTY NuGet package downloaded **on the host** and copied over (the VM needs no `nuget`).
13. VS Build Tools: if `flutter doctor` says Visual Studio 2026 is required for the Flutter in use, install the matching Build Tools
    id; the prompt pins 2022. Flutter's doctor line decides.
14. Do not install anything for WSL or Docker (kept); note Hyper-V role must stay off: it is a nested VM on KVM and slows everything.

## 6. Sources

- MS docs: https://learn.microsoft.com/en-us/windows/console/createpseudoconsole ;
  https://learn.microsoft.com/en-us/windows/console/creating-a-pseudoconsole-session ;
  https://learn.microsoft.com/en-us/windows/console/closepseudoconsole ;
  https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-updateprocthreadattribute
- microsoft/terminal: PR 11264 (passthrough), issue 1985 (passthrough proposal), issue 19112 (`ReleasePseudoConsole`), PR 6309 and
  spec #4999 (win32-input-mode), `src/inc/conpty-static.h`, `src/winconpty/winconpty.h`
- wezterm `pty/src/win/psuedocon.rs` (read via https://docs.rs/crate/portable-pty/latest/source/src/win/psuedocon.rs) and `conpty.rs`
- Alacritty `alacritty_terminal/src/tty/windows/conpty.rs`
- node-pty `src/windowsPtyAgent.ts`, `src/win/conpty.cc`
- conpty-oxide pitfalls: https://docs.rs/crate/conpty-oxide/0.1.2/source/docs/conpty-pitfalls.md
- VS Code: https://code.visualstudio.com/docs/supporting/troubleshoot-terminal-launch
- Rex: https://www.superlogical.com/rex/docs/what-is-rex , https://www.superlogical.com/rex/docs/windows/installation.md
- virtio-win 3D: https://github.com/virtio-win/kvm-guest-drivers-windows/pull/943 and issue 841
- GitHub runners: https://docs.github.com/en/actions/reference/runners/github-hosted-runners
- Not read in full, search snippets only: the Windows Terminal 1.25 release notes, the Cygwin thread on `OpenConsole.exe`
  permissions, the termiHub and llxprt-jefe issues, the VMware 3D pages.
