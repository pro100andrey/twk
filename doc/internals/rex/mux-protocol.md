# Multiplexer server and client protocol for a Rex-like app on twk's core

Research for task `rex-r-mux` (2026-12-19). Scope: the server that keeps sessions,
windows and panes alive with no client; how clients attach, stay in sync, are
slowed down, resize; the wire; events, hooks, automation; program and agent
status OSCs; and what twk's core needs to be the base. The current core is
summarised in section 1.1 (verified in code on 2026-12-19).

Conventions. "Cited" means the claim comes from the URL or path beside it,
read for this document. "Derived" means computed here from cited numbers or
from twk's code. "From memory" means not re-checked against a source in this
pass; treat it as a lead. Where a page did not say something, the text says
"not documented" instead of guessing.

## 0. Summary

1. Every mature multiplexer keeps the authoritative terminal state in the
   server: an emulator per pane (tmux, WezTerm, zellij, mosh, shpool, Rex).
   Only dtach and abduco keep none and redraw by asking the program
   (abduco README: https://github.com/martanne/abduco).
2. Four attach strategies exist: replay of raw bytes (Eternal Terminal),
   server redraw of the visible screen (tmux, zellij, shpool), snapshot then
   bytes (tmux control mode with `capture-pane`, libghostty's snapshot), and
   cell or row diffs against a numbered state (mosh SSP, WezTerm).
3. The steady-state stream is raw PTY bytes in tmux control mode
   (`%output`, https://github.com/tmux/tmux/wiki/Control-Mode), and rendered
   ANSI per client in zellij (`Render { content: String }`,
   zellij-utils/src/ipc.rs). WezTerm sends changed rows (`GetPaneRenderChanges`,
   codec/src/lib.rs). mosh sends diffs to a numbered state.
4. twk's emulator runs 185 to 444 MB/s on typical loads (cited,
   `doc/internals/perf/terminal-cores.md`), faster than the link in every
   remote case, so a client-side replica fed raw bytes is affordable and is
   the cheapest steady state for a native client.
5. Slow clients are the design's hard part. tmux pauses a pane after a set age
   (`pause-after`, cited), kills a non-pausing client at 300000 (`CONTROL_MAXIMUM_AGE`), and
   disables reading from the PTY when no client can consume (server-client.c).
   mosh avoids the problem by never queuing: it sends the current state, not
   the history. The recommended design takes the second route for slow clients:
   drop the queued bytes and send a snapshot.
6. Multi-client sizing: tmux has `window-size latest` (3.1, cited, CHANGES),
   after the smallest-wins default. Resizes rewrap, so they are debounced
   (tmux: 250 ms timer, server-client.c).
7. Framing: WezTerm uses LEB128 length, serial, type, zstd above 32 bytes,
   and a single integer `CODEC_VERSION` (46) bumped on any breaking change.
   zellij uses a 4-byte little-endian length and protobuf. twk's socket.dart
   uses type byte + u32 big-endian length, and ignores unknown types, which
   is the better evolution rule.
8. Transports: Unix socket, SSH (as proxy command to the remote server,
   WezTerm `proxy_command`, or as the login that starts the daemon, shpool,
   mosh, ET), TLS bootstrapped over SSH (WezTerm), Tailscale (Rex). Nobody
   in this set uses QUIC.
9. Events: tmux (hooks plus control notifications plus format subscriptions,
   at most one change per second), WezTerm (`MuxNotification` enum, in-process
   callbacks), zellij (plugin `subscribe`, permission-grouped), Rex (Lua
   `rex.on`, scope = own session or `--all`), iTerm2 and kitty (scripts as
   clients). Only tmux and Rex let a remote script receive them.
10. Automation API: Rex's server API is dotted method names with JSON Schema
    in and out, self-documenting (`rex api list|describe|call`,
    https://www.superlogical.com/rex/docs/automate/server-api.md). That is
    the shape to copy.
11. Status OSCs: OSC 7501 (Rex) is a records table keyed by a path id, with
    five states, `blocked` kinds, a message, and defined lifetimes. OSC 9;4
    cannot say "waiting for you". OSC 133 and 3008 describe commands, not
    programs' intent. Programs that are to resume use OSC 7577, a separate
    protocol with a MAC (section 9).
12. twk needs, in `twk_term`: OSC 7501 and 7577 parsing and a records table,
    a snapshot/restore, a reusable row differ (already in twk_web), and
    nothing on the byte-feed hot path. Server, registry, wire and CLI are new
    code that does not exist yet; where it lives is a user decision (section 11).

## 1. Starting point

### 1.1 What twk already has (verified in code, cited by the survey)

- `packages/twk_term/lib/src/emulator/emulator.dart`: `feed` (line 741),
  `resize` (845, rewraps), `onOutput`, `onEvent` with the sealed
  `TerminalEvent` (`events.dart`: title, icon, bell, clipboard, modes, color
  queries, cursor shape, cwd OSC 7, notifications OSC 9/777, progress OSC 9;4,
  prompt marks OSC 133, colors, resize request, pointer shape, images).
  `onScrolled(top, bottom, n)` is the only damage hint.
- A cell is one 64-bit word: 32 bits glyph, 32 bits style id (`buffer.dart`
  26-). A 120-column line is 960 bytes (derived: 120 x 8). Style ids and
  glyph cluster ids are indices into interned tables
  (`StyleTable`, `GlyphTable`, swept, ids unstable), which is what makes a
  snapshot non-trivial.
- No snapshot, no damage tracking, no OSC 7501 (`dispatch.dart:740` switch has
  0, 1, 2, 4, 7, 8, 9, 10-12, 22, 52, 104, 110-112, 133, 777).
- `Pty` (POSIX only): 64 KB chunks to the main isolate through a `Stream`,
  back-pressure, exit through pidfd/kqueue (`pty/pty.dart`). No ConPTY.
- Wire: `packages/twk_core/lib/src/terminal/socket.dart`: `[type u8][len u32 BE][payload]`,
  `Wire.maxPayload` 64 MiB, `FrameReader` (copies each payload), unknown type
  bytes ignored and logged once, JSON hello with protocol number and token.
  `LocalAddress` (`address.dart`): Unix socket, or loopback TCP on Windows,
  token in a file. `twk_ssh` is an SSH server.
- Throughput (cited, `doc/internals/perf/terminal-cores.md`, AOT, MB/s):
  `cat` 444 (xterm.js 43, Alacritty 67, kitty 98, Ghostty 296), `color` 225,
  `frames-wrap` 337, `vte-dense-cells` 227, `uni-cjk` 797.

### 1.2 What a Rex-like server needs from it

A headless process owning N panes: each a PTY, a child, an emulator, a byte
ring, a title, a cwd, status records; clients attach and detach; state
persists to disk for restart; everything is scriptable. None of this exists in
the repository. The emulator being pure Dart and fast is what makes the
"emulator per pane in the server" model cheap.

## 2. The model: session, window, pane, ids, registry

| System | Levels | Ids | Source |
|---|---|---|---|
| tmux | session, window, pane (a window is a layout of panes; windows can be linked into several sessions) | `$n`, `@n`, `%n` (control mode: "the pane ID is not the pane number") | Control-Mode wiki |
| WezTerm | window, tab, pane, grouped in *domains* and *workspaces* | integer `WindowId`, `TabId`, `PaneId`, `DomainId`; `Mux` holds `tabs`, `panes`, `windows`, `domains`, `domains_by_name`, `clients` maps behind locks | wezterm `mux/src/lib.rs` |
| zellij | session, tab, pane; plugins are panes | numeric ids; sessions named | zellij docs, `ipc.rs` |
| Rex | session, window (a tab holding a layout), block (a pane, "currently always a terminal") | permanent ids with optional labels: `session:<uuid>`, `block:<uuid>`; a block id identifies its session | https://www.superlogical.com/rex/docs/what-is-rex, server-api.md |
| shpool | named shell sessions only, one client per session | name | https://github.com/shell-pool/shpool |

Observations.

- Rex's "block" instead of "pane" is deliberate: a pane may later hold
  something that is not a terminal. `block.method` and creator-qualified
  method names (`com.superlogical.terminal.title`) are in the API (cited,
  server-api.md). twk should keep the abstract noun and make the first kind
  "terminal".
- Rex ids are UUID-shaped and permanent; tmux and WezTerm ids are small
  integers valid for one server run. Persistent ids matter once sessions are
  restored after a restart and scripts hold on to them. Rex's CLI resolves a
  target by full id, then case-insensitive label, then 1-based position, then
  an id suffix of at least four characters; ambiguity changes nothing and exits
  3 (cited, cli.md). That is a good rule to copy, with a stable exit-code table
  (0, 1, 2, 3 not found/ambiguous, 4 unreachable, 130).
- The registry is a single-writer structure in every system: WezTerm runs
  every request on the main thread (`spawn_into_main_thread`,
  sessionhandler.rs); tmux is single-threaded libevent. For Dart the
  equivalent is one isolate that owns the registry and serialises mutations.

Recommendation: ids are server-generated, 128-bit, printable
(`session:`/`window:`/`block:` prefixes like Rex, derived from a monotonic
counter plus a server nonce so they sort), never reused; a per-run small
integer alias (`#12`) exists for humans. Labels are mutable metadata.
Windows hold a layout tree (split ratios, not cell sizes, so panes survive
resizes). Rex's `revision` field in mutation results (`{"revision": 42}`,
server-api.md) is the per-session version that makes optimistic updates and
"wait until revision >= n" possible; adopt it.

## 3. Attach and sync strategies compared

### 3.1 Replay raw bytes (Eternal Terminal)

ET puts a `BackedWriter` (an encrypted buffer of recently sent bytes, with a
count) and a `BackedReader` (bytes read) on each side; on reconnect the
reader reports its count and the writer resends what is missing
(https://eternalterminal.dev/howitworks/). It is TCP made resumable, so the
terminal inside is unchanged; ET says it supports tmux `-CC` because it only
relays a PTY. Cost: constant per byte, zero emulator work, but history
beyond the buffer is lost and the client must render everything it missed
(a flood replays as a flood). Not a multiplexer: it holds no screen.

### 3.2 Server redraw of the visible screen (tmux, zellij, shpool)

tmux's server keeps the grid and on attach redraws the client from it:
`server_client_set_session` calls `recalculate_sizes()` then
`server_redraw_client(c)` (server-client.c). Redraw is deferred while the
client's output buffer has any pending byte (`EVBUFFER_LENGTH(tty->out) != 0`
or `TTY_BLOCK`), retried on a 1000 us timer (cited). zellij sends
`Render { content }` or binary `RenderFrame` per client with
`RenderFrameAck { seq }` back (ipc.rs). shpool keeps a `shpool_vt100` model
and redraws on reattach (its README). The client is a dumb terminal; the
server computes, per client, the byte stream that paints that client's
screen. Scales with client count (one redraw encoder per client, like twk's
`Presenter`, which diffs surfaces into minimal ANSI,
`twk_core/lib/src/presenter.dart:351`).

### 3.3 Snapshot then bytes (control mode, libghostty)

tmux control mode gives each pane's raw bytes (`%output %<id> <data>`, bytes
below 32 and backslash as `\ooo` octal, Control-Mode wiki and `control_append_data`
in control.c) and leaves the screen to the client: iTerm2 attaches with
`tmux -CC attach` and rebuilds windows and panes natively
(https://iterm2.com/documentation-tmux-integration.html); the client "is
responsible for refreshing pane content, for example with `capture-pane`"
(wiki). The screen capture and the byte stream have no common sequence
number in the protocol, so a client can lose or duplicate bytes at the seam
(derived from the wiki: the wiki specifies no join point). libghostty-vt
exposes "Terminal Snapshot: encode and incrementally restore terminal state"
with scrollback kept compressed, and a separate formatter that writes plain
text, VT sequences or HTML (https://libghostty.tip.ghostty.org/ and
include/ghostty/vt.h, cited via search results; the page does not state the
snapshot format). This is the model the user's stack suggests: the native
client embeds libghostty, the server snapshots, then bytes.

### 3.4 Row or cell diffs against a numbered state (mosh, WezTerm)

mosh's SSP sends "an Instruction: a self-contained message listing the source
and target states and the binary diff between them"; the sender can diff
against any earlier acknowledged state, so it need not send every byte; the
minimum frame interval is half the smoothed RTT, capped at 50 Hz; a collection
interval of 8 ms; delayed acks of 100 ms; heartbeat 3 s; retransmission
timeout floor 50 ms; AES-128-OCB; "as a result, when a process goes haywire
and floods the terminal, network buffers do not fill up" so Control-C
still works (https://www.usenix.org/system/files/conference/atc12/atc12-final32.pdf,
all numbers cited from the paper). Measured: median keystroke response on an
EV-DO network under 5 ms with prediction against 503 ms for SSH (same paper,
abstract). The price, in the authors' words, is scrollback: state sync "causes
trouble" for cat-ing a large file where the user relies on history.

WezTerm's remote panes pull: the client sends `GetPaneRenderChanges`; the
server keeps a per-pane record of the last sent cursor, title, dimensions and
`seqno` and computes `pane.get_changed_since(range, old_seqno)`; changed
visible rows go as full `bonus_lines` (zstd above 32 bytes), changed rows
outside the viewport as row indices to fetch later with `GetLines` (22)
(sessionhandler.rs, codec/src/lib.rs). Pushes piggyback on writes and input;
there is no timer-based throttle in that file (cited). Coalescing is
implicit in the seqno diff.

### 3.5 Comparison for twk

| | Server cost | Client cost | Bytes on a flood | Scrollback | Resume after short drop | Foreign clients (xterm.js, plain tty) |
|---|---|---|---|---|---|---|
| Replay (ET) | none | emulator | unbounded | client's | resend gap | yes |
| Server redraw per client (tmux, zellij) | encoder per client | none | bounded by redraw rate | server's | full redraw | yes |
| Snapshot + bytes | snapshot at attach | emulator | unbounded unless dropped | snapshot carries it | gap or snapshot | with VT formatter |
| Diff (mosh, WezTerm) | diff per client per frame | cell store | bounded | needs a side channel (`GetLines`) | cheap | no (custom renderer) |

Derived sizes for twk: a visible screen is width x height x 8 bytes: 80x24
15 KB, 120x50 48 KB, 200x60 96 KB, before dictionaries; default scrollback
(1000 lines at 120 columns) 960 KB. Mostly blank screens compress heavily
(the figure is not measured; measure with zlib on real screens before
choosing a threshold).

## 4. Steady-state stream and cost

| System | Stream | Notes |
|---|---|---|
| tmux control | raw bytes, octal-escaped, up to `limit = space / pending / 3` per pass (min `CONTROL_WRITE_MINIMUM` 32; `CONTROL_BUFFER_HIGH` 8192) | the divisor 3 is room for escapes (control.c) |
| zellij | ANSI strings per client; optionally per-pane `PaneRenderUpdate { viewport: Vec<String>, scrollback }` for subscribers | ipc.rs |
| WezTerm | changed rows, whole, compressed | sessionhandler.rs |
| mosh | diff to acked state | paper |
| Rex | not documented (no wire description in the docs: "does not describe how the server and clients communicate on the wire", what-is-rex) | |

Where the cost goes in twk (derived): an emulator feed runs hundreds of MB/s;
a diff of 120x50 through twk_web's `ScreenView` costs 2 to 12 us (survey,
`screen_view.dart`); at 50 Hz that is 0.1 to 0.6 ms of CPU per second per
diffing client. So a diff encoder per remote client is cheap and needs no
damage tracking in the emulator; a row compare against the client's last
acknowledged copy is enough. A raw-byte client costs the server nothing
beyond the copy of a chunk it already holds. Both are cheap; the choice is
about bandwidth and about who must run an emulator, not about server CPU.

Recommended: two stream kinds per pane subscription, chosen by the client at
attach and changeable.

- **bytes**: the PTY chunks, in order, each tagged with the absolute byte
  position of its first byte in the pane's stream. The client feeds its own
  `TerminalEmulator` (a replica). Lowest latency, no server work.
  Use for local, LAN and any client with a full-speed link.
- **rows**: sequence-numbered row diffs against the state the client
  acknowledged, mosh style, for thin or high-latency clients, and
  for the CLI (`capture`, `wait`) and phones on a bad network. The server runs
  the compare at most every `max(8 ms, srtt/2)` per mosh's own constants
  (cited) and only for clients that have acknowledged the last frame.

Rules that make a replica converge (derived; the emulator is deterministic
but has side channels):

1. Replicas run with `onOutput = null`: answers to DA, CPR, color queries go
   to the PTY from the server's emulator only, once.
2. Replicas get events (title, bell, clipboard, notifications) from the server
   as typed events, not by re-parsing them: a clipboard write must not run
   once per attached client.
3. A resize is a frame in the byte order, carrying its stream position,
   because `resize` rewraps primary and scrollback and so depends on the
   state at that point (emulator.dart:845).
4. A frame boundary never falls inside synchronized output (DECSET 2026):
   WezTerm holds parsed actions while a synchronized-output frame is open and
   flushes at its end (mux/src/lib.rs, cited). The twk emulator recognises
   the mode (`modes.dart:81`); the server should check it before snapshotting
   or diffing.
5. Periodic integrity: the server sends `(pos, hash of visible rows)` every
   few seconds or on request; a mismatching replica asks for a snapshot. The
   hash is a debugging and safety net for emulator-version skew between
   server and client builds (derived: the client and server run different
   releases in the Rex deployment model, so the same bytes may yield
   different state).

PTY read batching: WezTerm reads into a 1 MB buffer and waits up to
`mux_output_parser_coalesce_delay_ms` for more only when the read was shorter
than the buffer (mux/src/lib.rs, cited). The equivalent here: forward a chunk
immediately when the client's queue is empty (no added latency for echo), and
coalesce while the previous send is in flight, up to 64 KB (the existing
chunk size). Never wait to fill a buffer.

## 5. Flow control and slow clients

What others do.

- tmux control mode: per client, per pane `offset` (written) and `queued`
  (put into blocks). `control_check_age` pauses the pane (when
  `pause-after=<seconds>` is on; 3.2) or ends the client with "too far
  behind" past `CONTROL_MAXIMUM_AGE` 300000. A paused pane emits `%pause`;
  the client resumes with `refresh-client -A '%0:continue'` and must
  `capture-pane` to catch up. Reply buffer cap `CONTROL_MAXIMUM_REPLY_BUFFER`
  64 MiB, then the client is dropped. And in the server: reading from a pane's
  PTY is disabled if no attached client can consume it
  (`bufferevent_disable(wp->event, EV_READ)`, server-client.c). So in tmux a
  slow terminal client slows the program; a slow control client is paused or
  killed.
- mosh: no queue; the sender computes the current state diff whenever it may
  send. Slow link means fewer, bigger diffs.
- zellij: frames carry `seq` and the client answers `RenderFrameAck`
  (ipc.rs), the basis for sending only when the previous frame is acked.
- WezTerm: pull model; a client that does not ask gets nothing.
- Windows ConPTY: the host must service input and output on separate threads
  or deadlock on a full pipe (Microsoft Learn, creating a pseudoconsole
  session).

Recommended for twk:

1. The server never stalls the program for a slow client. The server's own
   emulator consumes at full speed, using the PTY back-pressure `Pty`
   already has for the server's own feed. A phone on a bad network must
   not freeze a build.
2. Per client per pane, a bounded send queue of chunks. `dart:io`'s
   `Socket.add` queues without bound, so pace by `flush()`: at most one
   outstanding flush of up to 64 to 256 KB, and queue in the server's own list
   in between.
3. Over a high-water mark (start at 1 MiB per client, derived from "a few
   seconds of 400 MB/s is useless, a few frames of screen is not"), the queue
   is dropped and the client is marked `lagging`. When the socket drains, the
   server sends a snapshot at the current `pos` and bytes resume. This is
   mosh goal 3 ("at any time, take the action best calculated to fast-forward
   the remote host to the sender's current state", paper) applied to a
   byte-stream design. History that scrolled by while lagging is in the
   server's scrollback and reachable by `GetLines`-style fetch (section 6).
4. Resume ring: the server keeps the last 1 to 4 MiB of each pane's stream (the
   chunks it already read; derived: costs memory, not copies). A client that
   reconnects with its last `pos` inside the ring gets the tail (ET's rule);
   otherwise a snapshot. Short Wi-Fi blips then cost almost nothing.
5. Report lag as an event so UIs can show it (`client.lagging`), and let a
   subscriber choose `rows` mode when it keeps lagging (adaptive, as mosh's
   rate follows RTT).
6. Heartbeat: a ping frame every few seconds both ways (mosh 3 s, paper;
   WezTerm `Ping`/`Pong` 1, 2) so dead peers are noticed and NAT mappings
   survive.

## 6. Multiple clients: sizes and input

- tmux: the window takes the smallest client by default; `latest` (3.1) takes
  the most recently active; control clients do not affect size until they send
  `refresh-client -C` (2.6). iTerm2 shows gray area where its window is larger
  than tmux's window (iTerm2 doc). Resizes: a single is applied; many ending at
  another size keep the latest; many ending at the same size apply the
  penultimate; timers 10 ms and 250 ms (server-client.c,
  `server_client_check_pane_resize`).
- abduco: resizes processed only from the most recently connected non-read-only
  client (README). shpool: one client per session.
- zellij: clients send `TerminalResize`; how sizes combine is not shown in
  ipc.rs (cited: "the file doesn't show how sizes from multiple clients are
  reconciled").
- Rex: not documented.

Recommended: the pane has one size, owned by the *size owner*, by default the
client that last sent input (tmux `latest`). Others are viewers that crop or
letterbox, or switch to a scaled view; they never trigger a resize unless
they take ownership. Debounce resizes server-side (250 ms like tmux; during
a drag only the last matters; derived: each resize rewraps the primary
screen and scrollback, so intermediate sizes are wasted work). Read-only
attach is a flag on the attach. Input from several clients is serialized
at the server in arrival order and tagged with the client id in events, so a
shared session shows who typed.

Input path: key events travel as encoded bytes (the client's emulator
already has `sendKey` encoding including kitty keyboard, `emulator.dart`
input.dart), or as structured events and the server encodes against the
server emulator's modes (the state that matters, because the program talks to
the server's emulator). Recommendation: structured `key`/`mouse`/`paste` frames
encoded by the server, so a client never needs the pane's current modes in
sync (derived: a replica in `lagging` state would encode against stale
modes; WezTerm's `SendKeyDown` PDU 11 is structured for the same reason).

## 7. Framing, versioning, transports, auth

### 7.1 Framing

| System | Frame | Compression | Versioning |
|---|---|---|---|
| WezTerm | LEB128 tagged length (MSB set = compressed), serial, ident, payload | zstd above `COMPRESS_THRESH` 32 B, used only if smaller | `CODEC_VERSION` 46, "bumped when backwards incompatible changes are made" |
| zellij | u32 LE length + protobuf (`prost`), flushed per message | none seen | not shown |
| tmux | imsg; `MSG_HELLO`, `MSG_IDENTIFY_*`, `MSG_COMMAND` | none | protocol version in imsg header (from memory) |
| kitty | `ESC P @kitty-cmd <JSON> ESC \` | none | `version: [major, minor, patch]`; server rejects a client newer in major.minor; patch ignored |
| twk socket.dart | u8 type + u32 BE length | none | `Wire.protocol = 1` in hello; unknown frame types ignored |
| mosh | datagram: sequence number + OCB ciphertext; payload = Instruction (old state, new state, diff) | not stated | not stated |

Evaluation: a single integer bumped on every breaking change (WezTerm) forces
lock-step upgrades of server and every client, a poor fit when one server
serves a Mac app, an iOS app and a CLI released separately (Rex ships four
clients, what-is-rex). Rex's approach is capability by method: a client calls
`server.version`, and a method the server lacks answers `method_not_found`
(server-api.md). kitty's rule (reject a newer minor) is simple but blocks old
servers from newer CLIs.

Recommended: the existing twk rule, generalised. Frame = `[type u8][len u32
BE][payload]`, same as `socket.dart`, so `FrameReader`, `frame()`,
`jsonFrame()` (socket.dart:136-) are reused. Hot frames (bytes, rows, input,
resize) are binary with a varint pane id; control frames are JSON. Hello
carries `{protocol: major, features: [...], client: {name, version}}`; the
server answers with its own and the intersection; a feature absent on either
side is simply not used. Unknown frame types and unknown JSON keys are
ignored (already the rule). Break the major only when the framing itself
changes. Compression: per-frame flag only for snapshot and row frames
(`dart:io` has zlib; zstd is not in the SDK, and no FFI is allowed; zlib in
the VM, so the web/wasm clients need either their own inflate or the
uncompressed variant: open question).

Two changes to `FrameReader` for a mux (derived, `socket.dart:151-`): it
copies each payload (`_buffer.sublist`), fine for control frames but one
allocation per byte-chunk frame on the hot path; give it a variant that hands
out a view valid until the callback returns. And `Wire.maxPayload` is 64 MiB
globally; keep it, but raise nothing: snapshots are chunked (section 8).

### 7.2 Transports

- Unix socket: tmux, kitty `--listen-on unix:`, zellij (named pipe on
  Windows, `IpcStream` trait), WezTerm unix domains (also on Windows via
  AF_UNIX), Rex. twk: `LocalAddress` (socket path, or loopback TCP + token on
  Windows) exists.
- SSH as a transport: WezTerm SSH domains start the remote mux daemon and talk
  to it over a Unix socket through the SSH session; the optional
  `proxy_command` relays stdio (wezterm.org/multiplexing.html, cited).
  shpool is used as SSH `RemoteCommand` with `RequestTTY yes` (README). In
  both the SSH layer is the authentication and encryption, and the server needs
  no network listener. twk: `twk_ssh` is a server; a client (dartssh2 is used
  in its tests) exists as a dependency of that package only.
- TLS: WezTerm `tls_servers`/`tls_clients`; the client bootstraps through SSH
  (`bootstrap_via_ssh`) to start the server and obtain a certificate, then
  switches to TLS; it reconnects with that certificate (cited).
- Tailscale: Rex lists it as a third method (what-is-rex). A tailnet gives a
  private network and device identity; the server just listens on the
  tailnet address; the doc does not describe auth beyond that.
- UDP with roaming: mosh only, (UDP, AES-OCB, key delivered over SSH,
  "does not authenticate users", paper). ET stays on TCP with resend.
- No system here uses QUIC. Dart's SDK has none either (derived).

Recommended order: (1) local Unix socket, Windows loopback TCP + token (exists);
(2) stdio relay mode, `server --stdio` that speaks the same frames, so
`ssh host rex-server --stdio` works with any ssh client and needs no
network port, as `proxy_command` does; (3) TLS with a pinned server
certificate or key exchanged during an SSH bootstrap, for phones and
tailnets; (4) Tailscale is just (3) on a tailnet address. Reconnect is
position-based (section 5.4), not transport-based, so any of these can
drop and resume.

### 7.3 Authentication and authorisation

- Local: file permissions. Rex state files `0600`, directories `0700`, only
  the server's account reads them (session-restore.md). twk's `LocalAddress`
  token in an address file is the same idea.
- tmux: socket permissions (from memory).
- kitty: `allow_remote_control` with `password`; named passwords carry action
  globs (`*-colors`), an optional Python `is_cmd_allowed`; over a socket the
  request is encrypted with X25519 ECDH, SHA-256 of the secret as an
  AES-256-GCM key, with a nanosecond timestamp rejected beyond five minutes
  (kitty remote-control and rc_protocol pages, cited).
- Rex program-resume (OSC 7577): the terminal generates a random token exposed
  only as `OSC7577_TOKEN` in the first process's environment; reports carry a
  SHA-256 MAC over the body and token and a time within about 60 s (cited,
  program-resume.md).
- zellij plugins: permission set per plugin (ReadApplicationState,
  ReadPaneContents, InterceptInput, RunCommands, ...), events withheld without
  it (plugin-api-events, cited).

Recommended: the transport authenticates the *peer* (socket permission, SSH
key, TLS pinned key); the server then assigns a *role* per connection
(`view`, `input`, `admin`) from the credential. Scripts get scoped tokens with
action globs, kitty-style, because an agent in a pane (its own child) should
be able to open a tab but not read other sessions' screens. Pass the
pane's own token in the environment (`TWK_BLOCK`, `TWK_SERVER`, as Rex sets
`REX_BLOCK`, `REX_SERVER`, cli.md) and scope it to that session by default
(Rex: "a script hears only its own session unless `--all`", lua-events.md).

## 8. Snapshot design on twk's core

Needed by attach, restart restore, lag recovery, `capture`. None exists
(survey). Two formats, one source of truth.

- **Binary state** (twk to twk): per screen (primary, alternate): size, cursor,
  saved cursor, wrap-pending, scroll region, tab stops, charsets, pen
  (fg/bg/ul/link/style), modes bitset, kitty keyboard stack, title, icon,
  cwd, palette and dynamic colors, mouse mode, the status records table
  (section 9), plus the lines. Lines are `Uint64List` cells; style ids and
  glyph ids are remapped through a dictionary written in the snapshot, since ids
  are unstable and swept (`StyleTable`, `GlyphTable`). Link URIs ride in the
  style dictionary (OSC 8 is stored in `StyleTable`). Scrollback is chunked,
  newest first, so the visible screen and recent lines arrive before the
  rest: libghostty's "restore ... page by page" is the same idea
  (vt.h, cited). Cost, derived: a 120x50 screen is 48 KB of cells + a
  dictionary of a few KB; 1000 lines of scrollback 960 KB uncompressed;
  an 8-byte-per-cell runs-of-blank encoding (use `used` per line,
  `TerminalLine.used`) would shrink typical text screens by a large factor
  (measure).
- **VT stream** (for foreign clients and `capture --ansi`): a formatter that
  re-emits the visible screen and cursor as escape sequences, as shpool and
  libghostty's formatter do. The twk side already has this: `Presenter`
  (presenter.dart:351) diffs surfaces into ANSI and `emulator.paint(Canvas)`
  feeds it, so a full-screen paint of a fresh Presenter is the VT snapshot of
  the visible screen. It loses what a screen cannot hold (modes beyond a few,
  scrollback unless written as lines, images unless re-sent).

Images: the emulator emits `ImageCommand` events and keeps an image store
(`image_store.dart`, 1245 lines). A snapshot may carry images by reference
and fetch them on demand; first version: images are not in snapshots
(open question 6).

## 9. Program and agent status protocols compared

| | What it says | Shape | Lifetime | Source |
|---|---|---|---|---|
| OSC 7501 (Rex, draft 0.4, 2026-10-10) | state of a program: idle, working, done, blocked, error, clear; kind of block; progress; message; title; app | records keyed by path id, `key=value` pairs joined by `:`; msg/title base64 | `working`/`blocked` drop on process exit or OSC 133 `A`; `done`/`error` persist until replaced or cleared | program-status.md |
| OSC 9;4 (ConEmu/Windows Terminal) | `st` 0 remove, 1 value 0-100, 2 error, 3 indeterminate, 4 paused | `OSC 9;4;st;pr ST` | until reset | https://conemu.github.io/en/AnsiEscapeCodes.html; twk `ProgressChanged` |
| OSC 133 (FinalTerm shell integration) | prompt A, command B, output C, end D with exit code | marks on rows | per prompt | twk `PromptMarked` |
| OSC 3008 (UAPI.15) | hierarchical contexts: service, session, shell, command, vm, container, elevate, remote, boot, app; start/end with 64-char id; `exit`, `status`, `signal` on end | `OSC 3008;start=ID;field=...;` | stack with depth limits, reset sequences do not clear | https://uapi-group.org/specifications/specs/osc_context/ |
| OSC 99 (kitty) | desktop notification; id, urgency, `o=unfocused`, buttons, `a=report` activation reports back | `OSC 99 ; meta ; payload ST`, chunked, 2048 B payload | until closed | https://sw.kovidgoyal.net/kitty/desktop-notifications/ |
| OSC 9 / 777 | one-shot notification | | | twk `NotificationRequested` |
| OSC 1337 (iTerm2) | many subcommands: SetUserVar (base64), RemoteHost, CurrentDir, Notification, RequestAttention (yes/once/no/fireworks), Custom | `OSC 1337 ; Name=value ST` | | https://iterm2.com/documentation-escape-codes.html |
| OSC 21337 (iTerm2) | session status indicator and text | `indicator=;status=;status-color=;detail=` | | same page (7501 doc rejects it as presentation-focused) |
| zellij host status | `HostProgramStatus` message server to client; `PaneAttentionChanged`, `CommandStarted/Finished`, `PromptShown` events | internal | | ipc.rs, plugin-api-events |
| OSC 7577 (Rex program-resume) | resume command of a program | `pid`, `time`, `argv` (comma-separated base64), `cwd`, `clear`, `need`, `mac` last | removed ~2 s after exit | program-resume.md, session-restore.md |

### 9.1 OSC 7501 grammar (cited, program-status.md)

```
OSC 7501 ; pairs ST        report
OSC 7501 ; ? ST            feature detection
pairs := pair (":" pair)*   pair := key "=" value   key := [a-z]+
value := [A-Za-z0-9_.,+/=-]*
id := segment ("/" segment)*   segment := [A-Za-z0-9_.+-]{1,32}
```

Keys: `state` (required: idle, working, done, blocked, error, clear), `id`
(absent = root record), `kind` (permission, question, auth; only with
`blocked`), `progress` (0-100; only with working or blocked), `app` (1-32
chars, inherited from the nearest ancestor), `title` (base64, 256 B encoded,
192 decoded), `msg` (base64, 2732 B encoded, 2048 decoded). Rules: a malformed
pair is skipped, unknown keys ignored, last of a repeated key wins; a report
that breaks a limit, has bad base64 or control characters is discarded whole;
each report fully replaces its record; an invalid `id` is ignored (not the
root); `/` makes parent and child (clear removes children, `app` inherits);
records belong to the terminal, not the screen (alternate screen does not
touch them; RIS clears all, DECSTR does not); 256 records max (support at least
64), least recently updated evicted; whole sequence at most 4096 B. Detection
reply: `OSC 7501 ; ? : states=... : kinds=... ST`, and a program may send `CSI c`
after the query to learn the terminal does not answer. Security: text is never
markup, records cannot be read back, rate-limit external effects (sounds,
notifications). Mapping: a terminal may map 9;4 to the root record until the
first 7501 report arrives, then stops until RIS.

The protocol is a *status table*, not an event: the same `working` is
idempotent, which is what a multiplexer wants (re-attach shows current state
without having seen the transitions). There is no heartbeat: process exit and
the next prompt (`133;A`) are the garbage collectors, so the server must feed
those two signals into the table (the emulator already emits `PromptMarked`;
process exit is in `Pty`).

Gaps worth noting (derived): no timestamp (a client cannot tell how long a
program has been blocked; the server should stamp it); 7501 has no
agent/session identity field beyond `app` and `id`, so the Rex skill/hook must
use `id` for "which agent in this pane"; `msg` is one line, so rich
approvals (a diff to confirm) need the pane's screen, not the record.

### 9.2 Recommendation for twk

Implement 7501 as specified (compatibility is the point: agents and the Rex
skill will already emit it), 9;4 mapped per the 7501 rule, and 7577
(resume) with the MAC scheme if session restore of agents is in scope.
Everything else (133, 99, 777, 9, 1337, 3008) feeds the same typed event
stream; 3008 is worth parsing for its remote/container nesting (a
breadcrumb for "this pane is in an ssh to host X"), but it is optional.

## 10. Events, hooks, subscriptions, automation

### 10.1 Compared

| | Event source | Subscription | Filter | Delivery |
|---|---|---|---|---|
| tmux | server notifications; hooks (`set-hook`, array options since 3.0; pane/window hooks 3.2; `window-resized`, `client-active` 3.3; OSC 133 hooks and an internal event system 3.8, CHANGES) | control mode: `%window-add @w`, `%session-changed`, ...; `refresh-client -B name:type:format` where type is `%n`, `%*`, `@n`, `@*` and a `%subscription-changed` is sent when the expanded value changes, at most once a second | format string; scope | text lines in the stream; `%begin/%end/%error` framing with time and command number per reply |
| WezTerm | `MuxNotification`: PaneOutput, PaneAdded, PaneRemoved, PaneFocused, Alert, WindowCreated, WindowRemoved, WindowInvalidated, TabAddedToWindow, TabResized, TabTitleChanged, ActiveWorkspaceChanged, WorkspaceRenamed, AssignClipboard, ... | in-process `subscribe(Fn(MuxNotification) -> bool)`, unsubscribe by returning false (mux/src/lib.rs); Lua `wezterm.on` for `mux-startup`, `mux-is-process-stateful`, window events (`window-resized`, `bell`, `update-status`, `user-var-changed`) | by event name only | Lua handlers in the GUI process; not available to a remote script |
| zellij | `Event` enum, grouped by permission | plugin `subscribe(&[EventType])`; events arrive in `update(&mut self, Event)`; events withheld without permission | event type | in-process wasm; `SessionEvent { json }` in IPC for CLI |
| Rex | Lua events by type: `block_created`, `block_closed`, `window_created`, `window_closed`, `session_created`, `session_destroyed`, `session_view_changed`; block events `terminal.bell`, `terminal.title_changed`, `terminal.pwd_changed`, `terminal.child_exited`, `terminal.program_status_changed`; `block_event` matches all | `rex.on(event, fn(ctx, ev))` in a script run with `rex do`, registered during the first run only | own session by default, `--all` for every session including future ones | one handler at a time; `rex.wait/sleep` block others; errors printed, `--fail-fast`; ctx has session_id, block_id, client_id, origin (lua-events.md) |
| kitty | `watchers` (Python callbacks) and `kitten @ ls` polling | none streaming; async requests with `async` id and `cancel_async` | `--match` expressions | |
| iTerm2 | Python API (websocket); monitors; triggers | not retrieved in this pass: tutorial page lacked architecture | | |

(The iTerm2 Python API's transport and monitor classes could not be
confirmed from the pages fetched; the index lists classes Alert, Focus,
Keyboard, Prompt, Screen, Session, Tmux, Variables and others. Treat
its design as unresearched.)

What to take from them.

- Typed enum of events with ids, as WezTerm's `MuxNotification` and Rex's names.
  Event names two-part (`block.title_changed`), Rex-style, with a short alias for
  the built-in terminal kind.
- tmux's format subscription is "poll by diff": cheap for a server to
  implement, rate-limited to 1/s; useful for derived values, not as the base
  mechanism.
- A subscriber is a *client*, not an in-process callback, because the
  scripts that matter (agents, status bars, the CLI's `wait`) run outside the
  server and across the network. Rex's `rex do` is exactly this: a client
  process that holds a connection and gets events.
- Bursts: Rex says handlers should debounce with timers
  (`session_view_changed` example); better to coalesce at the source:
  title/cwd/progress/status events collapse to the latest per (pane, kind) in the
  subscriber queue.

### 10.2 Recommended event model

- Every server has a monotonic `eventSeq`. Each event: `{seq, time, kind,
  session, window, block, client?, data}`.
- Subscribe frame: `{kinds: ["block.*", "session.created"], scope:
  {session|window|block|all}, since: seq?, coalesce: ["block.title_changed",
  ...]}`. Default scope is the caller's own session (Rex rule, safe default
  for agents).
- The server keeps a bounded journal (say 10 000 events or 10 minutes). `since`
  replays from it, so a reconnecting client and `rex wait` lose nothing; if
  `since` is older, the server answers `events.lost{from,to}` and the client
  re-reads state (tmux's rule: "refresh the pane yourself").
- Per-subscriber queue bounded; overflow drops oldest, coalescing kinds first,
  then emits `events.lost`. Never block the server on a subscriber.
- Hooks: server-side hooks are external commands configured per event kind,
  run with the event as JSON on stdin and ids in the environment, with
  timeouts and a concurrency cap. Embedded scripting (Rex uses Lua) needs
  an interpreter; Dart has none in the SDK and FFI is excluded, so scripts
  are clients in any language over the API, plus Dart for the app's own
  config (open question 7).
- Program status events: `block.program_status_changed {id, state, kind, app,
  title, msg, progress}` fired on a table change, never on an identical
  re-report (derived: agents re-send status often).

### 10.3 Automation API

Rex: dotted names `session.create|list|view|new_split|set_label`,
`block.close|event|method`, `client.set_label`, `server.version`; arguments one
JSON object with JSON Schema in/out, `additionalProperties: false` so typos
fail, `validation_notes`, examples, error `status`/`code` such as `bad_request`
and `method_not_found`; discoverable with `api list|describe|call`; the Lua
binding is built from the same methods (server-api.md, cited).
kitty: JSON commands over DCS or a socket, `--match` selectors, `kitten @ ls`
for state (cited). tmux: the whole CLI over the control channel, text
(wiki). WezTerm: `wezterm cli` with PDUs (`SpawnV2` 36, `SendKeyDown` 11,
`WriteToPane` 9, `AdjustPaneSize` 62; codec).

Recommended: one method registry in the server, each entry with name,
description, input and output JSON Schema, and a handler; the CLI, the wire,
the agent skill documentation and any scripting binding are generated from it
(Rex's "docs generated from the connected server so they match the server's
version"). Two surfaces on the wire: `request{id, method, params}` /
`response{id, result|error}` frames (JSON, control channel), and
`subscribe`. Methods the first version needs: `server.version`,
`session.list|create|rename|close|restore`, `window.*`, `block.spawn|close|
resize|send_text|send_key|capture|wait|set_label|inspect`,
`client.list|set_label`, `events.subscribe`, `status.get`.

Hot data stays out of JSON: `send_text`, `capture` of large screens and
`block.output` streams have binary frame variants.

### 10.4 Persistence and restore (what the server writes)

Rex: `servers/<id>/snapshot` in the server's state directory; sessions, tabs,
panes and labels persist; program resume records are JSON objects (`owner`,
`program`, `program_path`, `cwd`, `reported_at`, `chosen`, `trusted`, `rule`,
`command`); programs restart under a trust rule, a `detect` rule, or fall back
to the shell in the last known cwd; a record is deleted about 2 s after its
program exits; when the snapshot is written is not documented
(session-restore.md). Derived for twk: the server writes the registry and
per-pane snapshots (section 8) plus the resume records on change with a
debounce, atomically (write temp, rename), mode 0600; after a crash it
restarts programs as Rex does and replays nothing (a dead PTY has no
process to stream from). The snapshot is also the "scrollback survives
restart" feature.

## 11. Recommended architecture on twk's core

### 11.1 Process and layers

```
 client (Flutter, CLI, web, VS Code)            server (headless, one per user)
 +----------------------------+                 +------------------------------------+
 | replica TerminalEmulator   |  frames over    | Registry: sessions/windows/blocks  |
 | (bytes mode) or row store  |  socket / stdio | EventBus (seq, journal)            |
 | renderer (GPU)             |<--------------->| Method registry (API)              |
 +----------------------------+  unix / ssh /   | Per block: Pty, TerminalEmulator,  |
                                  TLS            |   byte ring, status table          |
                                                 | Snapshotter, Persister             |
                                                 +------------------------------------+
```

Layers (per the user's clean-architecture rule): *model* (ids, registry,
layout, status table: pure Dart, no I/O), *protocol* (frames, messages, method
schemas: pure Dart, runs on VM and wasm), *server runtime* (PTY, sockets,
timers, persistence: dart:io), *client runtime* (connect, replica, reconnect).
Ports: `Transport` (a duplex byte pipe: unix, stdio, tls), `Clock` (twk has a
fake clock; tests must not use wall time), `Store` (state directory). The
protocol layer must not import `dart:io` (as the emulator library already
does not, `emulator_library_test.dart`).

Concurrency: one isolate owns the registry and event bus and does socket I/O.
Emulators feed on that isolate with a time budget per pane per turn (the
pattern of twk_web `write_queue.dart`) so one flooding pane cannot starve the
others. Given the measured 185-444 MB/s per core (cited), moving emulators
to worker isolates is a later step if the budget shows contention; payloads
cross by `TransferableTypedData`. This is a measurement question, not a
design choice to make now.

### 11.2 Data path (performance)

1. `Pty` yields a `Uint8List` chunk (up to 64 KB). The server emulator
   feeds it; the same chunk is appended (by reference) to the pane's ring and
   queued (by reference) for each `bytes` subscriber. No copy.
2. Per subscriber a frame header (type, length, pane id, position) is written
   first, then the chunk, in one `add` of two buffers only if `dart:io` does not
   copy; otherwise reserve header room in front of the PTY read buffer
   (`pty.dart` change, measure first; this is the one hot-path change and
   falls under the bench rule in AGENTS.md).
3. The `flush()`-paced send queue of section 5.2 with drop-to-snapshot.
4. `rows` subscribers: at most every `max(8 ms, srtt/2)`, only if the last
   frame is acked, a compare against that client's retained copy (cost
   2-12 us, cited), encoded as run-length rows; snapshot reuse for a first
   frame.
5. Status, title, cwd, progress, prompt marks leave the emulator as events
   already (`onEvent`); the server turns them into bus events, coalescing
   per (block, kind).

### 11.3 Changes per file

`packages/twk_term` (the emulator library; it must stay free of
`dart:io`):

- `lib/src/emulator/events.dart`: add `final class ProgramStatusChanged extends
  TerminalEvent` (record id, state, kind, app, title, msg, progress) and
  `ProgramResumeReported` (OSC 7577) plus their `toString`. The sealed class
  makes every exhaustive `switch` over `TerminalEvent` in the repo a compile
  error until handled (find them with analyze): this is a breaking API change
  for hosts; the user's rule (API stabilization priority) allows it. API
  names file `doc/internals/api/*.txt` regenerated by `api-names`.
- `lib/src/emulator/dispatch.dart` (`oscDispatch`, switch at about line 740):
  add `case 7501` and `case 7577`. The OSC is already assembled in `data`;
  parse the bytes in place (the grammar is ASCII; only `msg`/`title` need
  base64 and UTF-8, and only when present) instead of the `utf8.decode` of the
  whole argument at the top of the function (it runs for every OSC; 7501 is
  rare but agents may re-send per token, so avoid the String). Enforce the
  limits before changing any record (cited rule). Answer `?` through `onOutput`.
- New `lib/src/emulator/program_status.dart`: the records table (path id,
  parent/child, 256 cap with LRU by update, inheritance of `app`); state
  owned by the emulator (not per screen, survives alternate screen); `RIS`
  clears all, `DECSTR` does not; `OSC 133;A` drops `working`/`blocked`;
  a new method `processExited()` (called by the host that owns the PTY) drops
  them too. Expose `statusRecords` as an immutable snapshot for the server.
- `lib/src/emulator/emulator.dart`: `snapshot()` and `restore()` per
  section 8, in a new `snapshot.dart`; an `Uint32 get fedBytes`/sequence for
  `pos` bookkeeping is better kept by the server, not the emulator (the
  server sees chunk boundaries). A `bool get synchronizedOutput` already
  derivable from `mode(TerminalMode.synchronizedOutput)`; nothing on `feed`.
- `lib/src/emulator/tcap_table.dart`, features table (`features-check`):
  mark 7501 and 7577 supported; add tests (`test/`) with the four wire
  examples of the 7501 doc and the limits (4096 B, 256 records), the
  discard-whole rule, and `?` reply. The `esctest`/`census` documents
  mention supported OSCs: update.
- Move `ScreenView`'s row differ out of `twk_web`
  (`packages/twk_web/lib/src/terminal/model/screen_view.dart`) into
  `twk_term` as renderer-agnostic `ScreenDiff` (twk_web already depends on
  twk_term; the reverse is not allowed); twk_web then uses it. Also candidates
  to move for a Flutter client: `selection.dart`, `find.dart`, `links.dart`,
  `style_colors.dart`, `theme.dart` (survey lists them as
  renderer-agnostic).
- `lib/src/pty/pty.dart`: optional read-with-headroom (11.2 item 2). A
  Windows ConPTY backend is a precondition for a Windows server or client
  (`pty.dart:231` throws on Windows). ConPTY gives a VT byte stream through
  two pipes and `ResizePseudoConsole`; its hosting rules (separate threads per
  pipe) are in the Microsoft Learn page above. This is large and is a separate
  research item (`kernel32.dart` exists only for the TUI console).

`packages/twk_core`:

- `lib/src/terminal/socket.dart`: reuse `frame`, `frameHeader`, `jsonFrame`
  and `FrameReader` as they are; the `Wire`, `AppFrame`, `ShellFrame` enums
  and the hello belong to `twk shell` and stay. The mux gets its own `MuxFrame`
  type table in a new file beside it (`mux_wire.dart`), with its own golden
  file in the style of `shell_wire.golden.json`, because the VS Code
  extension and any other client port must be held to the same bytes. Add to
  `FrameReader` a zero-copy callback variant (view valid during the call) for
  hot frames. Type bytes 1-5 and 16-20 are `twk shell`'s; the mux should be
  a separate connection kind announced in the hello (`kind: "mux"`) so the two
  tables never meet (derived: avoids reusing the byte values).
- `lib/src/terminal/address.dart`: `LocalAddress` already gives the
  server's address file and token; reuse it for the mux socket
  (`.dart_tool/twk/<service>` is per project; a user-level server needs a
  user-level path: open question 3).

New code, location undecided (no new packages; open question 3): the model,
the protocol messages and schemas, the server runtime, the client runtime,
the CLI. Natural homes by dependency: `twk_term` already has `Pty` and the
emulator and would hold model + server runtime (note it has `dart:io` in `pty/`
only, and the emulator library is held free of it by a test); `twk_ssh` holds
the SSH transport; `twk_dev` holds the `twk` command and recording
(`record.dart`).

### 11.4 Sizes

- Server memory per block (derived): 960 KB scrollback at 120 columns and
  default 1000 lines, + screens 48 KB x 2 + ring 1 MiB + dictionaries: about
  2 to 3 MB per block, so 100 blocks about 250 MB. Larger scrollback is linear
  (10 000 lines about 9.6 MB per block).
- Snapshot frame: visible screen 48 KB + dictionaries before compression;
  scrollback chunked at 64 KB frames.
- Bytes frame overhead: 5 B + 4-8 B pane/pos header per up to 64 KB chunk (under
  0.02 %).
- Row diff frame: header + changed rows only; a typing keystroke changes one
  row: about 1 KB at 120 columns uncompressed (derived: 960 B + header), much
  less compressed; mosh's own numbers are not published as bytes.
- Event journal 10 000 events at about 200 B: 2 MB.

## 12. Verification still to do (measurements, none run here)

Research only; nothing was benchmarked. Before committing the design,
measure: zlib ratio and time on real snapshots; `Socket.add` copy behaviour
with `Uint8List` views; bytes-mode CPU of a client replica against the
server's own feed under `vte-dense-cells`; the compare cost for
200x60; wasm inflate availability.

## 13. Open questions for the user

1. **Steady state default**: raw bytes into a client-side twk emulator
   (recommended, lowest server cost, lets the Flutter client reuse the core's
   emulator) versus embedding libghostty on the client as Rex does. The doc
   assumes the twk emulator on all clients; Rex's native apps use libghostty
   (what-is-rex). If the Flutter client must render through its own cell grid,
   the replica is the render source and the emulator choice is free; if
   libghostty is required for parity, bytes mode still works (libghostty also
   consumes bytes) but the snapshot must then be the VT-stream kind.
2. **Foreign clients**: must xterm.js (VS Code extension, web) and plain
   terminals attach? That decides whether the VT-stream snapshot and the
   `rows` mode are v1 or later.
3. **Where the code lives**: no new packages is the rule. Model, protocol,
   server, client and CLI need a home: `twk_term` (has Pty and emulator),
   `twk_ssh`, `twk_dev`, or a decision to allow a package. And a per-user
   address path, since `LocalAddress` files are per project.
4. **Windows server**: needs a ConPTY backend (not in the repository) and
   named pipes or the loopback + token path; is a Windows *server* in scope for
   the first release or only a Windows client?
5. **Wire serialization**: JSON for control (recommended, debuggable, matches
   socket.dart and Rex's API) versus protobuf (zellij) for size. And compression:
   zlib (SDK) only, since zstd needs FFI.
6. **Images** in snapshots and over the wire (sixel, kitty graphics): in v1 or
   dropped on attach?
7. **Scripting**: external-process hooks and clients in any language
   (recommended) versus an embedded language. Rex's Lua cannot be matched
   without an interpreter or FFI.
8. **Program resume (OSC 7577) and agent hooks**: in scope for this base?
   It needs a trust-rule model and a token in each pane's environment; the
   Claude Code hook of Rex is not described in the public pages read here
   (`rex skill setup`, session-restore.md only names it).
9. **Roaming transport**: is a mosh-style UDP transport wanted for mobile, or
   is resumable TCP (position-based) enough?
10. **Size policy default**: `latest` (recommended) or smallest-wins.
11. **Compatibility**: should the server speak tmux control mode too (so
    iTerm2 and the many `-CC` clients attach to it)? It is a text protocol
    with a defined subset; cheap as an adapter, not as a core.

## 14. Sources read for this document

Rex: https://www.superlogical.com/rex/docs/ what-is-rex, build/program-status.md,
build/program-resume.md, automate/server-api.md, automate/cli.md,
automate/lua-events.md, features/session-restore.md.
tmux: https://github.com/tmux/tmux/wiki/Control-Mode; control.c, server-client.c,
CHANGES at https://raw.githubusercontent.com/tmux/tmux/master/.
iTerm2: https://iterm2.com/documentation-tmux-integration.html,
https://iterm2.com/documentation-escape-codes.html.
WezTerm: https://wezterm.org/multiplexing.html, and in
https://raw.githubusercontent.com/wezterm/wezterm/main/: codec/src/lib.rs,
mux/src/lib.rs, wezterm-mux-server-impl/src/sessionhandler.rs;
https://wezterm.org/config/lua/mux-events/index.html.
zellij: https://zellij.dev/documentation/plugin-api-events.html,
https://github.com/zellij-org/zellij/blob/main/zellij-utils/src/ipc.rs.
mosh: https://www.usenix.org/system/files/conference/atc12/atc12-final32.pdf.
Eternal Terminal: https://eternalterminal.dev/howitworks/.
shpool: https://github.com/shell-pool/shpool. abduco:
https://github.com/martanne/abduco.
kitty: https://sw.kovidgoyal.net/kitty/remote-control/, /rc_protocol/,
/desktop-notifications/.
OSC: https://uapi-group.org/specifications/specs/osc_context/,
https://conemu.github.io/en/AnsiEscapeCodes.html.
ConPTY: https://learn.microsoft.com/en-us/windows/console/creating-a-pseudoconsole-session.
libghostty: include/ghostty/vt.h in https://github.com/ghostty-org/ghostty and
https://libghostty.tip.ghostty.org/ (via search results).
Warp (only third-party and blog summaries found; no protocol material):
https://www.warp.dev/blog/how-warp-works. Not retrieved: mosh source
(transportsender.cc 404), iTerm2 Python API architecture, Windows Terminal
internals beyond ConPTY, kitty watchers.
Twk: `doc/internals/perf/terminal-cores.md`, `packages/twk_core/lib/src/terminal/socket.dart`,
`address.dart`, `packages/twk_term/lib/src/emulator/{events,dispatch,emulator,buffer}.dart`,
`packages/twk_term/lib/src/pty/pty.dart`.
