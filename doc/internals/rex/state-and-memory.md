# Terminal state, snapshots and history memory (Rex research: state)

Task `rex-r-state`. Research only: no code changed. The question is what a
twk-based session server (the Rex-like app: PTYs and emulators kept alive
with no client, clients attaching and detaching, sessions restored after a
restart) needs of `twk_term` for **state**: how the emulator's state is
captured and restored, how history is stored and bounded for many sessions,
and how other terminals and multiplexers do each. The current core is
described in the survey this builds on (`packages/twk_term/lib/src/emulator/`:
`buffer.dart`, `rows.dart`, `emulator.dart`; `packages/twk_core/lib/src/`:
`style.dart`, `surface.dart`).

How to read the numbers. **Quoted** means read from the cited source or
document. **Derived** means arithmetic by me on quoted figures (marked "d").
**Measured** means a probe I ran on this machine (below). Nothing here was
timed for speed; the one probe counts bytes.

## 1. Where twk stands

- One cell is one 64-bit word: glyph id (low 32, with wide/continuation
  flags) and style id (high 32). `TerminalLine` is a `Uint64List` of the
  full width, plus `used`, `stale` and `wrapped` (`buffer.dart:21-35`). A
  120-column line is 960 B in every state, however little is on it.
- Screen and history share one ring of indices into a line pool (`rows.dart`,
  after Alacritty's storage); with the history full the oldest line becomes
  the new bottom row, so scrolling at the limit writes no history memory.
- Style and glyph ids index tables of the emulator's own, `StyleTable`
  (`style.dart:376`, with OSC 8 URIs) and `GlyphTable` (`surface.dart:75`),
  swept when twice the live count passes `sweepFloor` (`emulator.dart:754`).
  Ids are unstable across a sweep.
- Default scrollback is 1000 lines (`emulator.dart:171`): 960 KB of words at
  120 columns, plus the objects. At 10 000 lines 9.6 MB, at 100 000 lines
  96 MB (d), per session, resident, none of it compressible by the VM.
- **No state capture exists**: no snapshot, no dump, no restore. Recording
  is asciicast bytes (`twk_dev/lib/src/record.dart`). No damage tracking
  either (`ScreenView` compares rows, 2-12 us for 120x50).
- A variable-length or block-copied history was prototyped and **not
  adopted**: +26 to +78 % on scrolling loads, because every scroll then writes
  the row into cold memory, where today it writes nothing
  (`doc/internals/perf/termcore-history.md`). Any cold storage below must
  respect that finding: it may not sit on the per-line path.

## 2. The others, per project

### Ghostty (the reference for the hot path and the one to follow for cold history)

- `src/terminal/page.zig`: `Cell` is `packed struct(u64)`: 2-bit content tag,
  24-bit content (a codepoint, or a palette index, or RGB), 16-bit style id,
  2-bit width, protected, hyperlink, 2-bit semantic content, 16 spare. `Row`
  is `packed struct(u64)`: an offset to its cells plus flags (wrap,
  continuation, grapheme, styled, hyperlink, prompt, dirty). So **8 B a
  cell and 8 B a row**, the same cell cost as twk's.
- A `Page` is one contiguous mmap'd block, `[rows][cells][styles, graphemes,
  strings, hyperlinks]`, everything addressed by offset, so `Page.clone` is
  one linear `memcpy` of the backing buffer. Styles are a **page-local,
  reference-counted set** with `u16` ids; extra codepoints of a grapheme and
  URIs live in page-local side tables. A page needs no table from outside:
  it is self-contained. `std_capacity` in the source I read: 215 columns,
  215 rows, 128 styles, 8192 B of grapheme storage (the cell region alone is
  215 x 215 x 8 = 369 800 B, d). Pages are demand-paged, so an empty
  terminal touches little: the 1.4.0 notes say 16 KiB of page memory,
  down from 128 KiB in 1.3.1.
- `PageList.zig`: a doubly linked list of pages; the history bound is **bytes**
  (`max_size`, "rounded down to the nearest terminal page size", raised to
  hold the active area) and, since 1.4, also lines (`max_lines`), pruned
  **page by page**; the oldest page is reused as the newest, as twk's ring
  reuses a line. Default `scrollback-limit` rose from 10 MB to 50 MB in 1.4.0
  (release notes, `ghostty.org/docs/install/release-notes/1-4-0`).
  In discussion 8593 a user found the bytes limit hard to map to lines;
  1.4.0 added `scrollback-limit-lines` (the notes do not give the link).
- **Cold history compression** (PR #13264, 1.4.0): a hand-written,
  allocation-free **LZ4 block codec** in Zig (kept libc-free for
  libghostty-vt); a whole non-visible page is the unit; compression is
  kept only when strictly smaller; the page keeps its metadata and virtual
  mapping and **releases physical memory** (`MADV_DONTNEED` on Linux,
  `MADV_FREE_REUSABLE` on macOS) so restoring cannot fail; triggered by an
  **idle debounce timer**, bounded work per pass (eight candidates, one page
  attempted), only when the terminal lock is free; search and the inspector
  read pages without restoring. Measured by the author: 121 pages 49.56 MB
  -> 3.03 MB (6.11 %) on a very repetitive corpus (7.3 MB of repeated `gh
  --help`), **101 us to compress and 26 us to restore a page**; the author
  expects 10 to 30 % on typical text. Release notes: 70 to 90 % less
  resident memory, no measurable throughput change; macOS and 64-bit Linux
  only; "in libghostty-vt, compression is caller-driven, so embedders
  define idle". A resize decompresses everything today.
- `src/terminal/formatter.zig`: the **state dump is a VT stream**, not a
  binary format: `TerminalFormatter` emits palette (OSC 4), modes (those
  differing from default), tab stops, the content with styles and
  hyperlinks, scroll region (DECSTBM/DECSLRM), modifyOtherKeys, OSC 7, and,
  last so as not to move the cursor, cursor position (with pending wrap),
  current SGR, active hyperlink, DECSCA, kitty keyboard flags and charsets.
  **Only the active screen**; the alternate must be formatted apart; the
  docs call the result an approximate reconstruction. A `PinMap` maps output
  bytes back to cells, "a significant performance cost".
- Memory bug history worth knowing (Mitchell Hashimoto, 2026-01,
  `mitchellh.com/writing/ghostty-memory-leak-fix`): 37 GB after ten days from
  non-standard (oversized) pages that pruning reset without freeing. A
  design with variable page sizes needs a rule for oversized pages; twk's
  fixed width lines have none, which is a point for staying simple.

### Alacritty

- `alacritty_terminal/src/term/cell.rs`: `Cell { c: char, fg, bg, flags: u16,
  extra: Option<Arc<CellExtra>> }`; a test caps it at **24 B** on 64-bit.
  Zero-width characters (up to 9), underline colour and hyperlink go to the
  shared `CellExtra`. Colours are stored per cell: no style interning.
- `grid/storage.rs`: `Vec<Row>` ring with a `zero` offset ("rotate" is a
  modular add), `Row<T>` is 32 B (assert in `swap`) over its `Vec` of
  cells; history grows in chunks (`MAX_CACHE_SIZE`) and is truncated lazily.
  `grid/row.rs`: `occ`, an upper bound of columns written since the last
  reset, so a reset touches only `[0, occ)`; twk's `used` is the same idea.
- Full-width rows: a 120-column line is at most 120 x 24 = 2880 B (d). No
  cold compression, no state export that I found.

### WezTerm (the reference for a compact line and for a mux wire)

- `wezterm-cell/src/lib.rs` size asserts: `Cell` 24 B, `CellAttributes`
  16 B (rare attributes spill to a boxed `FatAttributes`), `TeenyString`
  8 B (a short string inline in a u64, else a heap pointer).
- `wezterm-surface/src/line/line.rs`: a `Line` holds `CellStorage::V` (one
  `Cell` per column) **or** `CellStorage::C(ClusteredLine)`: `text: String`,
  `clusters: Vec<Cluster{cell_width: u16, attrs}>`, a lazy double-width
  bitset, 64 B struct (assert in `clusterline.rs`). A cluster is **a run of
  cells with the same attributes, their text stored once**. `term/src/
  screen.rs` calls `compress_for_scrollback()` in `scroll_up` on the rows
  about to enter scrollback, so **history is clustered by default** and is
  re-materialized to cell vectors when mutated. For a 35-character line of
  one style that is about 64 + 35 + 24 B (d, a cluster being u16 + 16 B
  attrs, 8-aligned) against 120 x 24 = 2880 B in cell form: roughly 20x
  smaller with no general compressor, and a cheap conversion (once per line,
  at scroll time, a cost WezTerm pays on its hot path).
- Mux (`wezterm-mux-server-impl/src/sessionhandler.rs`, `codec/src/lib.rs`):
  the server keeps panes when a client goes (`unregister_client` removes
  only metadata). A client is brought up to date by **sequence numbers**:
  each line carries `seqno`; `compute_changes` asks the pane for lines
  changed since the last number sent to this client; dirty rows in the
  viewport go as full lines, the rest as bare indices; `GetLines` serves
  explicit ranges (scrollback) on request, each line `compress_for_scrollback`
  first. PDU framing: leb128 tagged length, serial, ident; payload zstd
  above 32 B when smaller; hyperlinks sent once per message and re-attached
  by cell run. I found no persistence of the mux across a server restart in
  these sources.

### kitty

- `kitty/line.h`: `CPUCell` **12 B** (static assert): codepoint or index into
  a `TextCache` (`ch_is_idx`), 16-bit hyperlink id, multicell geometry
  bits, and a `style_idx` "using all the bits remaining"; `GPUCell` **20 B**
  (fg, bg, decoration colour, sprite index, attrs). `data-types.h`: "Styles
  are interned per screen in a CellStyleTable". So kitty **interns styles
  and clusters, as twk does**, and keeps colours out of the cell.
- `history.c`: the history stores **only `CPUCell`s** (12 B, d: 1440 B a
  120-column line) plus a `LineAttrs`, in mmap'd segments of 2048 lines,
  segments added on demand up to the line limit. A second, separate
  structure `pagerhist` is a **byte-bounded ring of UTF-8 with ANSI** text
  for `scrollback_pager_history_size`: lines are rendered by `line_as_ansi`
  as they are evicted, 1 MiB initial, grown 1 MiB at a time up to the
  limit. That is a cold tier of exactly the kind proposed in section 5,
  text form, not restorable into cells.
- `line-buf.c`: the live screen's `LineBuf` is `CPUCell + RenderCell` per
  cell plus per-line maps.

### tmux

- `tmux.h`, `grid.c`: a line is `celldata` (an array of `grid_cell_entry`, a
  packed union of a u32 `offset` or four bytes `attr, fg, bg, data`, plus a
  `u_char flags`: **5 B a cell**, d) and `extddata`, an array of full
  cells for anything that does not fit (wide or multi-byte, RGB, attr > 0xff,
  hyperlink, tab). `cellused` and `cellsize` are separate: **a line stores only
  the cells used**, extended slots start at 8 and double, and
  `grid_compact_line` removes the unused ones. A plain line of 35 ASCII
  characters is about 175 B (d). History is by lines (`history-limit`);
  `grid_collect_history` drops `hlimit / 10` lines at once, a batch to keep
  the cost off the per-line path.
- tmux **keeps no state across a server exit**. The tmux-resurrect plugin
  restores layout and, if `@resurrect-capture-pane-contents` is on, the
  visible area from `capture-pane` (README and `docs/restoring_pane_contents.md`);
  full history only with an option, as joined (`-J`) text. A VT-text dump
  with no styles tables, in other words.

### Windows Terminal

- `src/buffer/out/Row.hpp`: a row is a `_chars` UTF-16 buffer (inline or
  heap), `_charOffsets` (**u16 a column**, the start of each column's text,
  top bit marks a trailing half), and attributes as
  `til::small_rle<TextAttribute, uint16_t, 2>`: **run-length encoded, two
  inline runs**. So about 4 B a column (2 + 2) plus the runs, instead of a
  record a cell (d). Rows are allocated 16-aligned; the header says this
  "wastes up to 5.8% memory but increases overall scrolling performance by
  around 40%", the same trade twk made for `Uint64List` words. A ring of
  rows; no cold compression, no state export (ConPTY relays VT).

### foot, xterm.js, Contour

- foot (`terminal.h`): `struct cell { char32_t wc; attributes }` asserted
  **12 B** ("larger cells means fewer scrollback lines"); URI and underline
  ranges live per row in `row_data`, not per cell.
- xterm.js (`BufferLine.ts`): `CELL_INDICIES = 3`, **three u32 a cell, 12 B**,
  combined characters and extended attributes in sparse per-line maps. The
  serialize addon (`addons/addon-serialize`) emits a **VT string**: SGR
  diffed against the last, blanks as `C`/`X`, wrapped rows rejoined by
  writing and erasing filler, DECSET/DECRST for the listed modes, scroll
  region, cursor by relative moves; the source says "(EXPERIMENTAL)" and
  uses internal APIs, and it leaves synchronized output out on purpose. It
  has a `scrollback` count, `excludeModes`, `excludeAltBuffer`, `range`.
- Contour: not checked (the source I tried, `Line.h`, was not reachable);
  I cannot confirm its trivial-line buffer from a primary source, so it is
  left out of the table.

### Multiplexers and session servers

- **mosh** (`mosh.org/mosh-paper.pdf`, section on SSP): state synchronization
  of the **screen only**. The server holds the authoritative framebuffer; SSP
  sends "a diff between a numbered source and target state"; the paper says
  state synchronization "causes trouble for a task like catting a large
  file ... where the user might rely on having accurate history on the
  scrollback buffer" and defers scrollback to "future versions". History is
  not part of its state, by design.
- **zellij** (`zellij.dev/documentation/session-resurrection.html`): saves
  the layout and the **command** of each pane every 60 s
  (`serialization_interval`); pane contents only with
  `serialize_pane_viewport`, scrollback with `scrollback_lines_to_serialize`
  (0 = all); commands are not run on resurrect without an ENTER, unless forced.
- **shpool-vterm** (docs.rs, the daemon of `shpool`, a Rust emulator kept per
  session): `Scrollback` is a `VecDeque<Line>` capped by lines;
  `dump_contents_into(ContentRegion::{All, Screen, BottomLines(n)})` writes
  the content as terminal bytes; `reflow` rebuilds logical lines from the
  wrap flags. The same VT-dump approach as Ghostty and xterm.js, with a
  region argument so a reattach can ask for the screen only.
- **Rex** (`superlogical.com/rex/docs/features/session-restore`): the server
  keeps "each terminal's screen and history"; a client restart restores
  "as-is with full history"; a server restart restores sessions, tabs and
  panes with labels, then each program restarts by its own resume protocol,
  a detection rule, or as a shell in the directory it was in; the state is
  in `servers/<id>/snapshot`, mode 0600. **The page gives no history limit and
  no file format**, so the memory and format questions are ours to answer.

## 3. Comparison

Bytes a cell are for the structure that holds **history**; "line at 120"
is d. "Hot path" is how the live line is written.

| project | cell / line storage in history | line at 120 cols (d) | history bound | cold tier | state capture |
|---|---|---|---|---|---|
| twk_term today | 8 B word (glyph id + style id), full width | 960 B + object | lines (1000) | none | none |
| Ghostty | 8 B cell + 8 B row, page-local ref-counted styles | 960 B + 8 | bytes (50 MB) and lines; page granular | **LZ4 per page when idle, physical memory released** | VT formatter, active screen |
| Alacritty | <= 24 B cell, `Arc` extras | <= 2880 B + 32 | lines | none | none found |
| WezTerm | 24 B cell, or **clustered runs: text + attrs per run** | 2880 B, or ~125 B for a plain line | lines | clusters at scroll time; zstd on the wire | mux PDUs, `seqno` lines |
| kitty | 12 B CPUCell (styles and clusters interned) | 1440 B | lines, segments of 2048 | `pagerhist`: ANSI text ring in bytes | none (kitten dumps text) |
| tmux | 5 B inline + extended slots, only `cellused` cells | ~175 B plain | lines (batch drop of 10 %) | none | none (resurrect: `capture-pane`) |
| Windows Terminal | 2 B char + 2 B offset a column + RLE attrs | ~480 B + runs | lines | none | none |
| foot | 12 B cell | 1440 B | lines | none | none |
| xterm.js | 12 B cell | 1440 B | lines | none | serialize addon (VT) |
| mosh | n/a: no history | n/a | n/a | n/a | numbered framebuffer diffs |
| zellij | n/a (text on disk) | n/a | `scrollback_lines_to_serialize` | n/a | layout + commands, opt. viewport |
| shpool-vterm | line objects | n/a | lines | none | VT dump by region |

### Measured here: what a history line costs in other forms

Probe `scratchpad/hist/probe.dart` (not in the repo): twk_term's emulator,
120 x 50, fed the output of `git log -p` of this repository, CRLF, filtered of
controls (3.0 MB: 78 547 history lines plain; with `--color=always`, 60 438
lines, 6 styles), then each history line costed four ways. The corpus is
source diffs, ordinary text with long and short lines; a build log or an
agent's transcript will differ.

| form | plain, B a line | colour, B a line |
|---|---|---|
| words, full width (today) | 960.0 | 960.0 |
| words, trimmed to `contentWidth` | 297.0 | 293.4 |
| UTF-8 text + style runs (varint run lengths, 2-byte style ids) | 41.1 | 40.7 |
| zlib (level 6) of the trimmed words | 18.8 | 21.3 |
| zlib (level 6) of the text + runs | 12.8 | 12.8 |
| zlib level 1 of the trimmed words (proxy for LZ4's speed class) | 33.5 | 37.1 |

Reading it: trimming alone is 3.2x (lines are short: mean content width
37 columns). The text + style-run form is **23x** smaller than today with
no compressor, at the density WezTerm's clusters have. A general compressor
on top gives another 3x, as Ghostty's 10 to 30 % on page images suggests
(Ghostty compresses 8 B cells directly, so its ratio is not comparable to
ours on text + runs). zlib is slower than LZ4 and compresses better; the
LZ4 figure is not measured and will sit between the `zlib 1` and the packed
columns.

## 4. What is fastest, and why

- **Hot path**: Ghostty's page (8 B cell, offset-addressed, page-local
  tables, clone = memcpy) and twk's word-per-cell ring are the same design; the
  twk survey already measured twk ahead on 18 of 22 loads. Nothing in the
  field has a faster per-cell write than one 64-bit store. WezTerm's
  clustered line is **not** a hot-path structure: it is converted at scroll
  time. Windows Terminal's offsets + RLE gains memory at a price in write
  cost. So: keep the cell, change nothing in the print loop.
- **Density without compression**: text + attribute runs (WezTerm clusters,
  Windows Terminal RLE, tmux's used-only cells, zellij/kitty pagerhist as
  text). The data are mostly ASCII in one or two styles; storing text once
  and styles per run is the structural win, 10 to 25x, and costs nothing at
  rest and a decode at read.
- **Density on top**: LZ4 per block, Ghostty's choice, for its speed and
  because decoding a page is 26 us. Only pages not on screen, only when idle.
- **Cost model that works**: do the conversion where there is slack. Ghostty
  does it on an idle timer with bounded work; WezTerm at scroll time per
  line; tmux drops history in 10 % batches. The idle timer is the one that
  does not touch the throughput benchmarks, which is the constraint here
  (`bench`, `wasm-alloc`).
- **State capture**: the field uses VT replay (Ghostty, xterm.js,
  shpool, tmux-resurrect) because it needs no versioning and any emulator
  can read it. Its price is parsing on restore, and loss at the edges
  (Ghostty says "approximately"; xterm.js omits synchronized output;
  one screen at a time). WezTerm and mosh use **structured state** between
  two instances of the same program, with sequence numbers to send only
  changes. A server and its client on the same code, as here, can do both.

## 5. Recommended design for `twk_term`

Principles: (1) the hot path does not change: print loop, `Rows` scroll, the
word cell stay as measured; (2) every new cost is on a **separate call** the
session server makes (snapshot, restore, compact), or on the **end of a
`feed`**, which already runs `_sweepIfDue`, and is off by default; (3) a
snapshot is **self-contained and remapped**: no dependence on this process's
style or glyph ids; (4) the history is stored as **self-contained blocks**,
so persistence is appending and dropping a block is deleting.

### 5.1 Snapshot format (versioned, remapped)

One binary container, little-endian, sections as type-length-value so a reader
skips what it does not know:

```
magic "TWKS" | u16 format | u16 flags
section*  : u8 tag | varint length | payload
  META    : cols, rows, scrollbackLimit, textMode, ambiguousWidth, title, icon,
            cwd (OSC 7), absolute line counter (scrollbackAdded)
  PALETTE : the 256 palette overrides, default fg/bg/cursor, colour-scheme bits
  MODES   : the mode word, saved modes, kitty keyboard stack per screen,
            cursor shape, pointer shape, mouse modes, charsets G0-G3, GL
  CURSOR  : per screen x, y, pending wrap, pen (fg, bg, ul, attrs, link),
            saved cursor, scroll region (_top/_bottom), origin, tab stops
  STYLES  : n, then n x (fg u32, bg u32, ul u32, attrs u32, link index)
  LINKS   : n URI strings
  GLYPHS  : n clusters (UTF-8, max width) - only the multi-code-point ones
  SCREEN  : primary and alternate: per row: flags (wrapped), content width,
            cell runs (5.2)
  HISTORY : count, then either inline blocks or block references (5.4)
  IMAGES  : kept image payloads and their cell rectangles (optional section)
```

**Remapping**: the snapshot's style and glyph ids are 0..n in order of first
use, found in one walk of the words that the sweep already does
(`StyleTable.sweepWordRows` and `GlyphTable.sweepWordRows` mark exactly the
ids in use over screens and history; the export is the same walk plus
renumbering). Restore interns each entry in the target emulator's tables
(`StyleTable.style(...)`, `GlyphTable.intern(...)`), builds `remap[]`
arrays and rewrites each word `(remapStyle[s] << 32) | remapGlyph[g]` as
it decodes the row; code points below `kFirstInterned` (0x110000) are
unchanged. The restored emulator's tables therefore hold only what the
snapshot used, and the restore is also a sweep.

**Cell runs** (the line body): per row, `contentWidth` then runs of cells of one
style: `varint styleLocal`, then a run of `n` cells, which is either an ASCII
run (`n` bytes of text) or a general run (`n` varint words
`glyphLocal << 2 | wide/continuation flags`). Blanks in the default style at the
end are the `contentWidth`. This is the "text + style runs" form measured in
3: 41 B a line on that corpus, plus the general-run overhead for non-ASCII
(estimate 45 to 60 B a line, d; not measured).

**VT dump as a second output**, `toVt({region})`, after Ghostty's formatter
and shpool's `dump_contents_into`: for clients that are not twk (the VS Code
xterm.js path, a debugging terminal), for `tmux`-like capture, for the
asciicast. It is lossy by nature and **never the restore path**. The order of
Ghostty's formatter is the right one (palette, modes, tab stops, content,
scroll region, cursor and pen last).

**API**, in `package:twk_term/emulator.dart` (no `dart:io`, runs under
dart2wasm, `emulator_library_test.dart` keeps it so):

```dart
final class TerminalSnapshot {            // an opaque, versioned Uint8List
  Uint8List get bytes;
  int get format;                          // reader refuses newer majors
  static TerminalSnapshot parse(Uint8List b);   // validates magic, lengths, CRC
}
// on TerminalEmulator:
TerminalSnapshot snapshot({SnapshotScope scope = SnapshotScope.screens});
//   scope: screens | screensAndHot | all  (history: none, ring only, ring + cold)
void restoreFrom(TerminalSnapshot s);       // on a fresh emulator of any size:
                                            // rewraps through reflow() if it differs
String toVt({ContentRegion region = ContentRegion.screen});
```

`restoreFrom` on an emulator whose width differs reuses `reflow`
(`buffer.dart:176`); the wrap flag in each line is what makes that exact, which
is why `wrapped` is in the format. The snapshot restores terminal state;
what a PTY child believes (SIGWINCH, its own state) is the server's job and
not in this document.

### 5.2 Interned tables

- `StyleTable` and `GlyphTable` need no change in shape. Needed (small):
  - `Color` has a private constructor (`Color._`, `style.dart:33`); a
    snapshot reads `fgOf(id).value` and must make `Color` back from the
    integer. Either a public `Color.fromValue(int)` or a `StyleTable.styleOfRaw(
    fg, bg, ul, attrs, uri)` and `StyleTable.rawOf(id)`; the second keeps the
    private layout private. ~25 lines, plus `doc/internals/api/*.txt`.
  - `GlyphTable`: `stringOf` and `maxWidthOf` exist; `intern(s, 0, s.length)`
    exists. No change.
- Ids stay unstable and local; **never persist a style id outside a
  snapshot**; the format carries its own tables. This is what Ghostty does
  with page-local sets and kitty's per-screen `CellStyleTable`.
- A **sweep before each snapshot** (the existing call) is not needed: the
  walk already filters to ids in use.
- Per-block local tables (5.4) bound the table growth of long histories
  too: a block's table is about the styles of 256 lines, in practice a
  handful (6 live styles over 60 438 lines in the colour corpus; a
  truecolor-heavy session will have hundreds, which is why they are local).

### 5.3 Restoring and attaching without waiting for history

A client attaching asks for `SnapshotScope.screens` first (a few KB: 6000
words of screen, 120 x 50, packed to 4 to 10 KB, d), paints, then fetches
history by absolute range (`scrollbackAdded`-based, like WezTerm's
`GetLines` by stable row index) in blocks, as it scrolls. Then the live
stream. Damage stays the clients' job (compare against a shadow copy, as
`ScreenView` and the `Presenter` do): putting a sequence number on every
line write is a store on the hot path and WezTerm is the only project that
pays it. The sequence of a *snapshot* is the absolute line counter plus a
byte offset of the PTY stream, so a client can say "I have everything up to
here".

### 5.4 History: self-contained blocks, append-only on disk

- A **block** = 256 consecutive history lines (Ghostty's page analogue; 256
  keeps the block table small and the decode a few tens of us, d). Header: u64
  absolute index of its first line, u16 line count, u8 codec (0 none, 1 LZ4),
  u32 uncompressed length, u32 CRC; body: the block's own STYLES, LINKS,
  GLYPHS, then the lines as cell runs (5.1). **No reference outside the
  block.**
- In memory: a **cold history** (`ColdHistory`) is a list of blocks (typed
  `Uint8List`s) and a tiny index (first line, count, offset). `scrollbackLine(i)`
  with `i` in the cold range decodes the block into a scratch
  `TerminalLine` (one block cached; sequential scroll decodes once per 256
  lines). `scrollbackLength` is cold + ring; the ring keeps the newest lines.
- On disk: blocks are **appended** to `history/<session>/<first-line>.blk`;
  the snapshot's HISTORY section holds references (first line, count, CRC), not
  the bytes. Dropping the oldest block is deleting a file: the same cost as
  Ghostty's page prune, and the file set is the "append-only history" with no
  rewrite. A crash loses at most the lines not yet sealed into a block,
  and the snapshot, written to a temp name and renamed, is the commit point.
- **Compression**: block bodies are LZ4 where it is strictly smaller
  (Ghostty's rule). The codec must run on the VM and under dart2wasm and
  be allocation-free in steady state: **write it in Dart in `twk_term`**
  (an LZ4 *block* codec is a few hundred lines; Ghostty's is the same
  kind, scalar). `dart:io`'s zlib is not available to this library and the
  repo forbids new dependencies and FFI. It is the second slice: the packed
  form alone is 23x; compression buys the next 3x. Decide it from a
  measurement of the packed form on real session transcripts, not from this
  corpus.
- **The eviction seam** (the one real hot-path question). A line leaves the
  ring when the history is over its limit; today it is simply reused. With a
  cold tier, the oldest ring lines must be **moved to the cold tier before
  they are reused**, or the history has a hole. Design: the ring's limit is
  raised to `hot + slack` while the cold tier is on; at the **end of
  `feed`** (next to `_sweepIfDue`, one integer compare when off) lines
  beyond `hot` are encoded into the open block, the block sealed at 256,
  and the ring's `history` shrunk with a new `Rows.dropOldest(k)`; `feed`
  splits an input chunk into pieces of at most `slack` bytes while the tier
  is on (a scroll costs at least one byte per line for LF and IND; `CSI n S`
  is clamped by the same rule), so `slack` lines can never be passed in one
  piece. Off by default: an app that does not enable it runs today's code
  and today's `bench`/`wasm-alloc` numbers exactly. See open question 2.
- Hot window sizes: `hot` 1000 lines (today's default) and `slack` 4096.
  When the **session is detached**, the server calls `compactHistory(hot: 0
  .. screen height)`, which encodes the whole ring but the screen into cold
  blocks and frees the pooled lines (the pool is the `_free` list in
  `rows.dart`; a detached emulator holds the pool at the screen only). On
  attach it is not undone: the ring refills as lines scroll, cold lines are
  decoded on demand.

### 5.5 Memory budget per session

At 120 columns. Words: today. Packed: 41 to 60 B a line (3, d). Compressed:
12.8 to 37 B (3; zlib 6 to zlib 1, LZ4 in between).

| history | today (words) | trimmed words | packed blocks | packed + compression |
|---|---|---|---|---|
| 1 000 lines | 0.96 MB | 0.30 MB | 0.04 to 0.06 MB | 0.01 to 0.04 MB |
| 10 000 lines | 9.6 MB | 3.0 MB | 0.4 to 0.6 MB | 0.13 to 0.37 MB |
| 100 000 lines | 96 MB | 29.7 MB | 4.1 to 6.0 MB | 1.3 to 3.7 MB |

Fixed per session (d): two screens 2 x 6000 x 8 = 96 KB, tables and the
parser a few tens of KB (not measured), the hot ring (1000 lines, ~1 MB).
A **detached** session with 100 000 lines of history is therefore about
1.5 to 7 MB resident (hot ring freed, cold packed, optionally LZ4) against
about 96 MB today; 100 such sessions are 150 to 700 MB against 9.6 GB.
Beyond that, **spill**: sealed blocks older than the newest K (say 64
blocks = 16 384 lines) live only in their files and the index
(~32 B a block, d); resident cost is then bounded by `K x block size`
whatever the history length. Per-session limit as **both bytes and lines**
(Ghostty 1.4.0 has both, whichever is reached first applies): bytes protect the
machine, lines are what a user sets.

### 5.6 Keeping it off the hot path (the guard)

- AGENTS.md lists the files whose change calls for `bench` (the core's
  frame path: `canvas.dart`, `presenter.dart`, `render/` and so on). The
  emulator's `rows.dart`, `buffer.dart` and `feed` are not in that list; their
  guards are the terminal-core harness of
  `doc/internals/perf/terminal-cores.md` (`tb_vm`, the wasm build, instruction
  counts) and `wasm-alloc`. Both apply to any change to `Rows` and `feed`
  here, and `bench` is run too if `twk_core`'s `style.dart` changes.
- Proof obligations per slice: (1) with the tier off, **instruction counts
  of every terminal-core load equal today's within 0.01 %** (the counter
  reproduces to that, per AGENTS.md); (2) `wasm-alloc` budgets unchanged
  (the new code must not allocate on the print, scroll or CSI paths);
  (3) with the tier **on**, a new scenario in the harness: sustained
  scrolling into a full history (`vte-scrolling-lines`) with eviction, to
  state what the tier costs per line and per `feed`; the answer is the
  price the server pays, not a regression of the library.
- Snapshot and restore get their own timings in the harness
  (not part of any frame): screens-only snapshot of 120 x 50, restore of the
  same, history encode and decode in lines per second; a budget in
  `tool/wasm_alloc/lib/budgets.dart` for the encoders' allocation.
- Tests (first, failing first, per the repo): round trip of every
  `fixtures` file (`packages/twk_term/test/fixtures`) fed, snapshotted,
  restored, then **fed the rest** and compared cell by cell against an
  emulator that was never snapshotted (this is what catches state left out:
  pending wrap, `_lastGlyph` for REP, `_over*` for a wide glyph in the last
  column, tab stops, charsets); a fuzz test that cuts a snapshot anywhere and
  expects a refusal, never an exception from inside the decoder; sweep and
  snapshot interleaved; restore into a different width.

### 5.7 Changes per file, with size (estimates, d)

| file | change | size |
|---|---|---|
| `twk_term/lib/src/emulator/snapshot.dart` (new, `part of 'emulator.dart'`, as `dispatch.dart`, `paint.dart` are) | the container, section writers and readers, remap, `snapshot`, `restoreFrom` | 500 to 700 lines |
| `twk_term/lib/src/emulator/history_block.dart` (new, plain library) | block encode and decode of lines; cell runs; no emulator knowledge | 250 to 350 |
| `twk_term/lib/src/emulator/cold_history.dart` (new) | block list, index, decode cache, drop-oldest, absolute-line lookup | 200 to 300 |
| `twk_term/lib/src/emulator/lz4.dart` (new, later slice) | LZ4 block compress and decompress, no allocation in steady state | 200 to 300 |
| `twk_term/lib/src/emulator/vt_dump.dart` (new, `part of`) | `toVt` after Ghostty's order | 250 to 350 |
| `emulator.dart` | `scrollbackLine(i)` and `scrollbackLength` routed through the cold tier; `feed` end: eviction check and piece splitting (off by default); `compactHistory()` | 60 to 100 |
| `rows.dart` | `Rows.dropOldest(k)`; a `limit` raised by `slack` | 30 to 50 |
| `buffer.dart` | none (a `TerminalLine` decoded into a scratch line needs `words =` setter, exists) | 0 |
| `twk_core/lib/src/style.dart` | `StyleTable.styleOfRaw` / `rawOf`, or `Color.fromValue` | 20 to 40 |
| `twk_core/lib/src/surface.dart` | none | 0 |
| tests, per the repo's rules | `snapshot_test`, `history_block_test`, `cold_history_test`, fixtures round trip, fuzz, `lz4_test` | 700 to 1000 |
| `doc/internals/api/*.txt`, `packages/twk_term/CHANGELOG.md` | generated names, changelog lines | generated |

Total: about 1500 to 2200 lines of library, the same again of tests. **No new
package and no dependency**; `twk_term` stays free of `dart:io`; the file I/O
(block files, the snapshot file, the rename) belongs to the server app, which
calls the emulator's byte-level API.

Slices, in order of value: (1) snapshot of screens + modes + remap, round
trip tests; (2) history blocks, `ColdHistory`, `compactHistory` on demand
(host-driven), snapshot with history; (3) the eviction seam at the end of
`feed`; (4) LZ4; (5) `toVt`; (6) block files and spill, in the app.
Slices 1 and 2 do not touch `feed` or the ring's scroll path and need no
`bench` change beyond an unchanged-numbers check.

## 6. Open questions for the user

1. **Restore guarantees.** Is a snapshot only for the same twk build
   (a cache) or a stored format that must read older versions? The second
   costs migration code for every format change; the proposal assumes a
   major-version refusal plus a VT fallback (`toVt`) for old data.
2. **Eviction seam: no hole, or no hot-path touch?** The no-hole design
   (5.4) puts an integer compare and a chunk split at the end of `feed`
   when the tier is on, off by default. The alternative is host-driven only
   (the server calls `compactHistory()` on an idle timer, as Ghostty's
   libghostty-vt does), zero touch to `feed`, but a flood between two calls
   can scroll lines past `hot` and lose them: the history then has a hole
   (marked by the absolute line counter). Which is acceptable for an
   agent-transcript product?
3. **History limits**: lines, bytes, or both, and the defaults (the
   proposal: 1000 hot, 100 000 total per session, a byte cap per server). And
   what happens when the cap is reached across sessions: oldest block of the
   biggest session, or refuse?
4. **Disk spill**: may the server keep per-session history files in a state
   directory (Rex uses `servers/<id>/`)? Rex stores saved commands in
   plain text with 0600 modes and says encryption is planned. History may
   hold secrets (a pasted token), so is plain storage with 0600 modes
   acceptable, or is encryption part of the first version?
5. **Images in snapshots**: kept sixel/kitty payloads are large (up to 32 MB
   a string, `image_store.dart`). Snapshot them (restore exact), keep them
   by reference in a side file, or drop them on restore?
6. **Alternate screen**: snapshot both screens (the restored program, e.g.
   an editor, repaints itself on SIGWINCH anyway) or only the active one as
   Ghostty's formatter does? The proposal stores both; it is cheap.
7. **Compression**: write LZ4 in Dart (proposed), or leave blocks as packed
   only until a real session's data say whether the 3x is worth the code?
   Measure on the user's real transcripts first.
8. **Reflow of cold blocks**: a resize rewraps the ring and ring history
   (`reflow`); cold blocks would stay at the old width, and are rewrapped at
   read (the wrap flag is stored) or re-encoded lazily. Ghostty decompresses
   everything on resize today. Is a slow first scroll after a resize
   acceptable?

## 7. Sources

Source files are on the default branch of each project, read 2026-12-19.

- Ghostty: `github.com/ghostty-org/ghostty/blob/main/src/terminal/page.zig`,
  `PageList.zig`, `formatter.zig`; PR `/pull/13264` (compression); release
  notes `ghostty.org/docs/install/release-notes/1-4-0`; discussion
  `/discussions/8593`; `mitchellh.com/writing/ghostty-memory-leak-fix`.
- Alacritty: `github.com/alacritty/alacritty/blob/master/alacritty_terminal/src/`
  `term/cell.rs`, `grid/storage.rs`, `grid/row.rs`.
- WezTerm: `github.com/wezterm/wezterm/blob/main/` `wezterm-cell/src/lib.rs`,
  `wezterm-surface/src/line/line.rs`, `clusterline.rs`, `cellref.rs`,
  `term/src/screen.rs`, `mux/src/lib.rs`,
  `wezterm-mux-server-impl/src/sessionhandler.rs`, `codec/src/lib.rs`.
- kitty: `github.com/kovidgoyal/kitty/blob/master/kitty/` `line.h`,
  `data-types.h`, `history.c`, `line-buf.c`.
- tmux: `github.com/tmux/tmux/blob/master/` `grid.c`, `tmux.h`;
  tmux-resurrect `github.com/tmux-plugins/tmux-resurrect` (`docs/restoring_pane_contents.md`
  in forks of it).
- Windows Terminal: `github.com/microsoft/terminal/blob/main/src/buffer/out/Row.hpp`.
- foot: `codeberg.org/dnkl/foot/src/branch/master/terminal.h`.
- xterm.js: `github.com/xtermjs/xterm.js/blob/master/` `src/common/buffer/BufferLine.ts`,
  `addons/addon-serialize/src/SerializeAddon.ts`.
- mosh: `mosh.org/mosh-paper.pdf` (Winstein and Balakrishnan, USENIX ATC 2012).
- zellij: `zellij.dev/documentation/session-resurrection.html`.
- shpool-vterm: `docs.rs/crate/shpool-vterm/0.1.0/source/src/scrollback.rs`.
- Rex: `superlogical.com/rex/docs/what-is-rex`,
  `.../features/session-restore.md`.
- twk: `doc/internals/perf/termcore-history.md`, `terminal-cores.md`,
  `widget-memory.md`; `packages/twk_term/lib/src/emulator/`.

Not covered, for want of a reachable primary source: Contour's line storage;
libghostty-vt's own state API beyond the formatter; Rex's snapshot format.
