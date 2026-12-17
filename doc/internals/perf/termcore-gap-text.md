# Printing paths against Ghostty (termcore-gap-text)

Task `termcore-gap-text`, a research slice: nothing under `packages/` changed
here. The prototypes are in `~/Projects/dart/my/twk-termbench/gap-text` (branch
`gap-text`, from `perf-port` `9bad4bbf`, commits G1 to G22) and the FFI study
in `~/Projects/dart/my/twk-termbench/gap-text-ffi`. The loads and the protocol
are those of [terminal-cores.md](terminal-cores.md): 120 x 50, 10000 lines of
scrollback, 64 KiB feeds (4 KiB where said), AOT and dart2wasm, s1 CPU 15 under
the timing lock, three runs alternating, medians. Four loads trail Ghostty by
more than 10 % in text printing: `uni-cjk` 0.46, `vte-light-cells` 0.55,
`uni-emoji` 0.71, `vte-cursor-motion` 0.89 (`vte-region-bottom` and
`vte-scrolling-lines` are row moves, the other slice's).

## Result in brief

- **Pure Dart, two slices, no regression above noise on AOT or wasm** (A and C
  below, both together measured as `vAC`):
  - `uni-cjk` AOT 421 to 802 MB/s (1.90x), wasm 283 to 509 (1.80x);
    instructions per byte 49.1 to 28.2. Against Ghostty 0.46 becomes 0.90.
  - `uni-emoji` AOT 338 to 421 (1.25x), wasm 264 to 320 (1.22x); 52.3 to 41.3
    per byte. Against Ghostty 0.71 becomes 0.88.
  - `uni-mixed` AOT +8 %, wasm +3 %.
  - `vte-cursor-motion` AOT 250 to 287 (1.15x), 88.4 to 80.9 per byte; wasm
    unchanged (1.00x). Against Ghostty 0.89 becomes 1.02.
  - `vte-light-cells`: pure Dart does not move it (1.02x AOT); it stays at 0.55.
- **Not worth porting:** SWAR over a `Uint64List` (AOT +9 to +14 % on rows of
  119 to 120 columns but -8 to -15 % on short lines of text, and -27 to -33 %
  on wasm), `Int32x4` (5.7 times slower on AOT), a four-byte wide loop for
  emoji (no gain), a `ByteData` load for UTF-8 (slower).
- **FFI** (AOT only; a native function over native memory): `vte-light-cells`
  1.42x (17.2 to 7.2 instructions per byte, Ghostty 6.8), `vte-scrolling-lines`
  1.32x, `vte-region-bottom` 1.33x; but `cat` 0.79x and `vte-medium-cells`
  0.90x as measured (short runs, untuned). A leaf call costs 2.4 ns, a
  non-leaf one 4.9 ns. It needs a native-assets build hook (a new dependency),
  toolchains per platform, native memory for every buffer the native code
  reads or writes, and a second path that wasm and the web keep using.
  **Recommendation: against, for now.** Port A and C; revisit FFI only if
  light-cell throughput on full rows becomes a goal worth a build hook.
- The instruction count and the time of one build disagree by up to 10 %
  where code only moved (`cat` is the example below), as `FLEET.md` warns;
  every claim here is on a run that repeated, or says it did not.

## Where the instructions go (AOT, `perf record` of the base)

A snapshot built with `dart compile aot-snapshot` keeps function symbols, so
`perf annotate` shows them (`dart compile exe` strips them). Shares of the
instructions of one round, base `9bad4bbf`:

| load | per byte | where |
|---|---:|---|
| uni-cjk | 49.1 | `fillRun` 82 %, `_printUtf8` 4.6, `_clearAll` 2.7, `_scrollUp` 2.5 |
| uni-emoji | 52.3 | `fillRun` 72 %, `_printUtf8` 18, the glyph table 1.4 |
| vte-light-cells | 17.2 | `copyAscii` 66 % (11.4 per byte), `_printAscii` 31 % (5.3) |
| vte-cursor-motion | 88.4 | `_printAscii` 34 %, `_fastCsi` 19, `csiDispatch` 18, `feed` 11, `_moveTo` 9, `mode` 9 |

**CJK.** A character is three bytes and costs about 113 instructions in
`fillRun`, 147 in all. The loop's source is about 45 operations. What the
compiler makes of it:

- `utf8At`, inlined, kept its bounds checks (an `inline` callee is built with
  its own flags, not the caller's `vm:unsafe` pragma): six `jae` per character.
- Two table loads (`wt`, `st`) and four tests of them per character.
- The length of the character recomputed by a chain of compares, then added.
- Ten to fifteen stack reloads and spills at the loop's back edge: it keeps
  about 17 values live (`data`, `end`, tables, `words`, `hi`, `cw`, `wide`,
  `out`, `i`, `x`, `cp`, `wp`, `last`, `lastW`, ...) and x86-64 has 13
  registers. `mov %eax,%eax` before each 32-bit mask is the compiler's
  truncation of an `int` it cannot prove narrow.

**Light cells.** `copyAscii` is 15 instructions a byte on a loop of one load,
two compares, one store and the bookkeeping of the delayed write (`b = c`,
`k++`, `x++`, the bound), against Ghostty's vector store of 4 to 16 cells.
`_printAscii` is 390 instructions per 120-column row, spread flat over about
80 places (a wrap, the row lookup through the ring, the pen's word, `touch`,
the continuation check, the fields of the last glyph): no single line to cut.

**Cursor motion.** About 850 instructions per `ESC [ r ; c H x` (9.6 bytes):
`_printAscii` 280 for one character, `_fastCsi` 160, `csiDispatch` 150, `feed`
95, `_moveTo` 80, `mode` 75. `mode(TerminalMode.origin)` is `1 << index` read
from the enum object, a variable shift behind a range test, and
`_autowrapBit`, `_insertBit` and `_newLineBit` are `static final` (a
read of each checks its initialisation).

**What Ghostty does per byte** (source `5d1dc62`, in `src/simd/vt.cpp`,
`src/terminal/stream.zig` and `Terminal.zig`'s `printSliceBatched`,
`printSliceFill`, `printSliceMixed` and `printSliceStoreRun`):

- The UTF-8 is decoded in bulk up to the next ESC (`vt.cpp`: Highway and
  simdutf's `convert_utf8_to_utf32`, which write the code points of the whole
  stretch to a `u32` array), so decode is a few instructions per character,
  not a branch chain; ASCII is not decoded at all, the caller reads the input.
- The width of a run comes from a table lookup in a short scalar loop, and
  the cells are stored 4 to 16 at a time from a template word with the code
  point ORed in: one store per 2 to 8 cells. That is 13 instructions a byte on
  CJK (39 a character) and 6.8 on ASCII.
- There is no write barrier, no bounds check, no object per row, and the cell
  is one word with the style in it (twk's packed cells are the same since F36).

Two differences cannot be copied in Dart: the vector decode and store, and a
cell store that is not one instruction each. What can be is the scalar part:
the decode, the lookups, the checks and the live values.

## Candidates, each alone against the base (`9bad4bbf`)

Variants: `vA` the CJK slice, `vB7` the SWAR copy, `vC` the cursor slice,
`vAC` the first and third together; `g22` is A, B and C together (the branch's
head). All built from the base with only their own patch. Correctness of each:
`xdump` (1000 seeds, width at least 2) and `xdump1` (600 seeds, at least 1),
80 pieces per seed, identical to the base; `dart test` of `twk_term` (801
tests) passes on the branch's head; `print_runs_test.dart` is extended
(below), and for `vAC` `print_runs_test` and `parser_fast_test` pass on a
copy of its own.

### A: text beyond ASCII (CJK, emoji, mixed)

Four steps, measured in sequence on `uni-cjk` (instructions per byte, AOT):

| step | what | uni-cjk | uni-emoji |
|---|---|---:|---:|
| base | | 49.14 | 52.33 |
| G1 | `utf8At` gets the same `vm:unsafe:no-bounds-checks` pragma as its callers | 44.52 | 47.27 |
| G2-G3 | one run table instead of the width and segmentation tables: per code point below 0x20000 a byte, 0 where `fillRun` cannot write it (no width, not a cluster of its own, a surrogate), else the width (the ambiguous one resolved: two tables, one per `ambiguousWidth`), the emoji bits and the "uncertain" bit; the length of the next character from its lead byte; the three-byte overlong and surrogate checks folded into one compare and the table; four-byte limited to U+10000 to U+1FFFF as the tables are; the last glyph written derived from the bytes after the loop, not carried in it | 36.60 | 40.81 |
| G5 | `kCont`, `kWide` ORed at the store, not held in locals | 36.26 | 40.34 |
| G9 | `wide3`: a loop of its own for runs of three-byte wide characters (class 2: the CJK ideographs and kana), a few live values; `fillRun` is a wrapper: the prelude (a wide glyph's right half under the first), `wide3` when the first character qualifies, the general loop for the rest, the last glyph | **28.28** | **41.44** |

Time, medians of three alternating runs (s1, CPU 15, sibling idle), `vA`
and `vAC`:

| load | AOT base | AOT vAC | | wasm base | wasm vAC | |
|---|---:|---:|---:|---:|---:|---:|
| uni-cjk | 421 | 802 | 1.90x | 283 | 509 | 1.80x |
| uni-emoji | 338 | 421 | 1.25x | 264 | 320 | 1.22x |
| uni-mixed | 175.5 | 190 | 1.08x | 131 | 136 | 1.03x |
| cat | 451 | 454 | 1.01x | 332, 238 (see below) | 297, 242 | 0.89x, 1.02x |
| vte-medium-cells | 247 | 252 | 1.02x | 250 | 246 | 0.98x |
| vte-dense-cells | 217 | 225 | 1.03x | 221 | 218 | 0.99x |

Gotchas, in the order the loop taught them:

- **A rarely taken branch in a loop costs the whole loop.** `wide3` written
  inside `fillRun`'s loop (G6, G7) made `uni-emoji` 10 % worse and
  `uni-mixed` 9 % worse, with the branch never taken there; moved out and
  called from the wrapper it costs nothing. The allocator keeps the loop's
  values in registers only while the loop is small.
- **One loop for three- and four-byte wide characters** (a `wideRun` over
  `cp >> 16`) made CJK worse (290 against 238 M instructions). A four-byte
  loop beside `wide3` (`wide4`, G10) gave `uni-emoji` nothing: the emoji
  load alternates emoji with one ASCII character 30 % of the time, and the
  run ends at each. Yielding back to the fast loop after an ASCII character
  (G11) made it 25 % worse (the call and exit cost more than the loop saves
  at three characters a run: 435 against 347 M). Emoji text stays on the
  general loop; its 41.3 per byte against Ghostty's 25 (209 M a round) is
  what is left of its gap.
- **A `ByteData` view for one 32-bit load per character** (G4): 328 against
  307 M. The view's indirection and the SDK's own bounds checks cost more
  than the two shifts they save.
- **Cost of the table.** Two 128 KiB `Uint8List`s, built lazily at the first
  `fillRun` (about 5 M instructions, 1.5 to 3 ms, for the first; the second
  only when `ambiguousWidth` is 2). It can be cut by building only the
  ranges that occur, or by deriving the class from the core's two tables in
  `fillRun` as now and keeping the new loop only for `wide3`.
- **Small costs where `fillRun` is not the work.** `frames-spinner`
  instructions +3.6 %, `frames-list-scroll` +1.9 % (the short runs pay the
  wrapper), `frames-wrap` -7.7 %, `color` -2.3 %, the rest within 1.5 %
  either way (22 loads, `instructions:u` over five rounds). The frame
  benchmark of `twk_core` does not run this path; the emulator's loads are
  the measure here.

Tests added in the prototype (`print_runs_test.dart`): `fillRun` against
`fillRunOld` (the loop of `perf-port`, kept in the file for it) on 200000
random byte strings of valid characters, corrupted at random places and cut,
over 22 code points that hit the edges (U+0800, U+D7FF, U+E000, U+FFFD,
U+10000, U+1FFFF, SHY, jamo, regional indicators, ASCII); 5000 or more of
them end in runs of four bytes or more. It was written first and is the
test that would catch a wrong overlong or surrogate rule.

### B: SWAR over eight bytes (not adopted)

`copyAscii8`: the run's end found by reading `Uint64List` words of the
parser's buffer (the parser keeps `_in` and a 64-bit view of it; `_in` is
allocated 8-aligned), the test per word three subtractions and masks, then a
copy unrolled by eight.

- Instructions: `vte-light-cells` 17.2 to 13.9 per byte, `vte-scrolling-lines`
  19.6 to 16.4. The first version (expanding the bytes from the word by
  shifts) was no better than the scalar loop: Dart emits six instructions per
  cell either way, and the head and tail loops of an unaligned run cost 150.
- Time, AOT, `vB7` (SWAR for runs over 48 bytes, the first 48 plain):
  `vte-light-cells` 0.99x, `vte-scrolling-lines` 1.09x, `vte-region-bottom`
  1.11x, `cat` 0.90x (in cycles `g22`, which has it, read 1.03x: layout). Without the 48-byte
  prefix, `cat` read 0.85x with 14 % more cycles and twice the branch
  misses (88 k to 160 k a round): the run handed to `copyAscii` is the row's
  remainder (`stop` is the right margin, 120 columns), not the line's, so
  every call of `cat` (28 characters a line) took the word path and mispredicted
  at the end of each line. `stop - i` is not the run's length; only a scan of
  it is.
- **wasm:** `vte-light-cells` 0.68x, `vte-scrolling-lines` 0.67x,
  `vte-region-bottom` 0.73x. dart2wasm reads a `Uint64List` view of a byte
  buffer as eight byte loads.
- Verdict: not adopted. A gain of 0 to 11 % on full rows against a loss of up
  to a third on wasm and on short lines.

### C: cursor motion

- `static const` for `_autowrapBit`, `_insertBit`, `_newLineBit` and a new
  `_originBit` (1 << index, with a test that each equals `TerminalMode.x.bit`
  to write at the port), and `_moveTo` and `_reportRow` read `_modes &
  _originBit`: 88.42 to 84.15 per byte.
- `CSI ... H` goes through `VtHandler.cursorPosition(VtParams)` from
  `_fastCsi`, the way SGR goes through `sgr`, skipping `csiDispatch`'s
  prefix and intermediate tests and its switch: 84.15 to 81.01. The test
  handler (`parser_fast_test.dart`'s `Log`) forwards it to `csiDispatch` so
  the existing fast-against-slow parser tests hold it to the same events.
- AOT: `vte-cursor-motion` 1.15x, `vte-dense-cells` 1.03x. wasm: nothing
  moves (1.00x; V8 inlines and the loop is not the cost there).
- Not tried and probably worth about the same again: a one-character run at
  the top of `_printAscii` (the 280 instructions a single character costs
  there, which `vte-cursor-motion`, spinners and every cursor-addressed UI
  pay), and `p.count` reading the parameters from the parser's locals.

### D: `Int32x4` (not adopted)

120 cells from 120 ASCII bytes, AOT, hot, one run: scalar 49.8 ns; `Int32x4`
pairs 283 ns; `Int32x4` from one 32-bit load of four bytes, 281 ns. Both are
5.7 times slower: `Int32x4` has no widening or shifts, each constructor and
list element boxes in AOT. It compiles under dart2wasm (not timed): the type
is not SIMD there.

## FFI to native SIMD

Prototype: `twk_native.c`, built by hand with the gcc on s1 (16.2.1): two
libraries from one source, `-O3` (SSE2, the x86-64 baseline) and `-O3 -mavx2`.
Functions: `tw_ascii_run` (the run's end found 32 bytes a step with
`cmpgt`/`movemask`/`ctz`, the cells written with `vpmovzxbq` and an OR; the
same result as `copyAscii`), `tw_wide3` (the loop of `wide3` in scalar C),
`tw_nop`. Called through `@Native(isLeaf: true)` with `LD_PRELOAD` of the
library (no hook package, nothing installed). `dart:ffi` of Dart 3.14.1 does not
take a `Uint8List` where the native type is `Pointer<Uint8>`, so in the
prototype:

- the parser's input buffer `_in` is native memory (`malloc`) seen through
  `asTypedList` (reading it from Dart costs the same: 0.51 against 0.52 ns a
  byte in `copyAscii`);
- the native functions write the cells into a native scratch buffer, which
  Dart copies into the line's `Uint64List` with `setRange` (a memmove;
  8 bytes a cell);
- the run tables are copied to native memory once.

### Call overhead (AOT, ns a call, hot)

| call | ns |
|---|---:|
| `@Native` leaf, a pointer and an int | 2.4 |
| `@Native` non-leaf (a frame transition) | 4.9 |
| a Dart function that is not inlined, for comparison | 1.0 |

Per feed, the cost is a few calls and a few `setRange`s; per run it is one
call (2.4 ns) and one `setRange` (about 11 ns for 120 cells).

### What a run costs (AOT micro, ns for one run of n bytes, AVX2 library)

| n | Dart `copyAscii` | FFI to scratch | FFI + `setRange` into the line |
|---:|---:|---:|---:|
| 8 | 4.6 | 6.5 | 10.2 |
| 16 | 9.9 | 10.4 | 13.1 |
| 32 | 17.2 | 12.5 | 17.6 |
| 64 | 35.2 | 17.7 | 26.0 |
| 120 | 62.5 | 18.9 | 31.2 |
| 1024 | 493 | 80 | 137 |
| 4096 | 1947 | 347 | 791 |

FFI breaks even at about 32 bytes and is 2x at a 120-column row; the SSE2
library is within 5 % of the AVX2 one (the compiler vectorises the scalar
loop) up to 120 bytes and 1.3 to 1.65x slower from 1 KiB on.

### On the loads (AOT, `vFFI` = `vAC` + native `copyAscii` for runs of 24 or
more bytes + native `wide3`; three alternating runs; the AVX2 and SSE2
libraries read the same within 1 %)

| load | `vAC` MB/s | `vFFI` MB/s | against base | instructions per byte (base, `vAC`, `vFFI`) | Ghostty MB/s |
|---|---:|---:|---:|---|---:|
| vte-light-cells | 1689 | 2369 | 1.42x | 17.2, 17.0, 7.2 | 3071 |
| vte-scrolling-lines | 1043 | 1371 | 1.32x | 19.6, 19.4, 9.7 | 1310 |
| vte-region-bottom | 929 | 1236 | 1.33x | 20.5, 20.4, 10.7 | 2217 |
| uni-cjk | 802 | 808 | 1.90x | 49.1, 28.2, 21.0 | 886 |
| uni-emoji | 422 | 426 | 1.26x | 52.3, 41.3, 41.4 | 476 |
| vte-cursor-motion | 285 | 279 | 1.11x | 88.4, 80.9, 81.9 | 280 |
| cat | 453 | 355 | 0.79x | 36.9, 36.4, 28.2 | |
| vte-medium-cells | 250 | 222 | 0.90x | 79.4, 78.9, 82.4 | |
| frames-* | | | 0.93 to 1.00x | | |

With 4 KiB feeds the same three loads read 1.39x, 1.31x and 1.80x
(light, scrolling-lines, cjk) against the base's 4 KiB run: the feed size
does not matter, a feed is hundreds of calls.

`vte-cursor-motion` and `uni-emoji` do not gain because their runs are
short, and `uni-cjk` gains no more than the Dart `wide3` does: the scalar C
decode is 21 instructions a byte against 28, and the vector decode of
Ghostty (13) was not written. The regressions are the untuned part: a
threshold of 24 bytes was a guess, `cat`'s lines are 28 characters, the input
is read through an external typed array everywhere (instructions +4 % on
`vte-medium-cells`, whose runs are short and take the Dart path), and the
copy through the scratch buffer is an extra pass for every run. A tuned
version would likely lose less, not gain more on those loads.

Correctness: `xdump` and `xdump1` are identical to the base with the AVX2
library (checked by md5 on s1).

### What adoption would cost

- **Build.** The Dart way is a native-assets build hook, `hook/build.dart`
  using `package:hooks` and `package:native_toolchain_c`. This repository
  allows no new package dependency without the person, and `twk_term` has
  none of the kind today. The hook compiles C at the user's `dart pub get` /
  `dart run`, so every user of `twk_term` needs a C toolchain.
- **Toolchains per platform:** gcc or clang on Linux, Xcode's clang on macOS
  (and NEON for Apple silicon: the prototype's intrinsics are x86; the
  portable C loop is what compiles everywhere, which is the SSE2 library's
  speed), MSVC or clang-cl on Windows, the NDK for Android, nothing for iOS
  hooks; CI to build and test each.
- **Memory.** Every buffer the native side reads or writes must be native
  (the parser's input buffer, a scratch of cells, the tables): a copy per
  run into the heap line, or `TerminalLine.words` in native memory with a
  finalizer per line (a 10000-line history is 10000 `malloc`s; the history's
  pool slice measured allocation as the cost of the history already).
- **wasm and the web.** `twk_web` and every dart2wasm build have no FFI: the
  Dart path stays, kept equal to the native one by the same cross-version
  dump. Two implementations of the same loop to maintain and a test that runs
  both on every change to the print path (feasible: `xdump` already does).
- **Safety.** A bug in native code is a segfault in the user's process; an
  out-of-bounds in Dart under `vm:unsafe` pragmas is already "silent" but is
  confined to the Dart heap.
- **Packaging and tooling.** `dart compile exe`, `flutter build` and
  `pub publish` each need the hook supported; web builds must exclude it.
- **Gain** (measured): full rows of ASCII, 1.3 to 1.4x; CJK and emoji
  nothing beyond the Dart slices; short lines a loss until tuned.

**Verdict: against, for now.** The pure-Dart slices below close most of what
text printing can; the FFI adds 1.4x on one load class (full-width ASCII rows:
light cells, scrolling, `ls` and `cat` of wide files) and takes a build
dependency, a per-platform toolchain and a second path, with no help for the
web. Revisit it with the person if throughput of full ASCII rows matters
enough to buy a hook; in that case start from `tw_ascii_run` over the
parser's native input buffer, with a threshold near 64 bytes and a scan, not
`stop - i`, to decide.

## Where this leaves the gap to Ghostty (AOT MB/s)

| load | now | with A and C | with FFI too | Ghostty |
|---|---:|---:|---:|---:|
| uni-cjk | 421 (0.46) | 802 (0.90) | 808 (0.91) | 886 |
| uni-emoji | 338 (0.71) | 421 (0.88) | 426 (0.90) | 476 |
| vte-cursor-motion | 250 (0.89) | 287 (1.02) | 279 (1.00) | 280 |
| vte-light-cells | 1660 (0.55) | 1689 (0.55) | 2369 (0.77) | 3071 |

(ratios against Ghostty in brackets; "now" is this run's base on s1, which
differs from `terminal-cores.md`'s 411, 339, 249 and 1681 by under 3 %.)

## Port slices, ranked

1. **S-text-A, CJK and emoji loops.** From `gap-text` G1 to G9: `utf8At`
   unchecked, the run table, the lead-byte decode, `wide3`, the `fillRun`
   wrapper. Gain: `uni-cjk` 1.9x (AOT) and 1.8x (wasm), `uni-emoji` 1.25x and
   1.22x, `uni-mixed` 1.08x and 1.03x, instructions -43 %, -21 %, -3 %.
   Cost: two 128 KiB tables (lazily), 3.6 % more instructions on
   `frames-spinner`. Needs: the `vm:unsafe` convention for `utf8At` (it is
   public in the library and called with `i < end <= data.length` by every
   caller; add the guarantee to its doc), the extended `print_runs_test`,
   `xdump`/`xdump1`, `wasm-alloc` (the tables are allocated once, outside the
   measured pass) and the `twk_term` `CHANGELOG`. Risk: low; `fillRunOld`
   stays as the test's reference.
2. **S-text-C, cursor motion.** `static const` mode bits (with a test against
   `TerminalMode.bit`), `cursorPosition` through `_fastCsi`. Gain:
   `vte-cursor-motion` 1.15x AOT (nothing on wasm), `vte-dense-cells` 1.03x.
   Cost: one method on `VtHandler` (internal). Risk: low.
3. **S-text-D, one-character runs** (not prototyped): a fast path at the top
   of `_printAscii` for one printable character followed by a control or an
   ESC, and `p.count` from locals. Expected 5 to 10 % on `vte-cursor-motion`
   (the 280 instructions a single character costs now) and on any
   cursor-addressed UI; measure before porting.
4. **S-text-E, row advance in `_printAscii`** (not prototyped): 390 instructions
   a row on light cells (a quarter of the load) are the wrap, the row lookup
   through the ring and the bookkeeping of the last glyph; the rows slice
   (`termcore-gap-rows`) is in the same code, so decide after its port. Expected
   3 to 6 % on `vte-light-cells`.
5. **FFI (S-text-F)**: not recommended now (above).

Not to port: SWAR over `Uint64List`, `Int32x4`, `wide4` and the yield, a
`ByteData` decode (all measured above).

## Not done, or noisy

- **wasm instructions** cannot be counted; the wasm column is time only, with
  the sibling idle and three alternating runs. Its `cat` row is noisy: 238 to
  242 MB/s for base and `vAC` when measured with 40 rounds, 0.89x in the
  15-round table (16 % spread); the 40-round result is the one to trust.
- **Layout.** `cat` on AOT read 0.92x for the SWAR variant in the 15-round
  table, while `cycles:u` over five rounds said 1.03x; `vC` (fewer
  instructions than the base) read 1.10x more cycles on `cat` one run and
  1.00x the next. Judge by instructions for anything under 10 %, as
  `FLEET.md` says; no time claim here under 10 % rests on one run.
- **FFI on macOS, Windows, ARM:** not built or measured (x86-64 only). The
  C was not written with NEON; the SSE2 build stands for "portable C".
- **FFI without the `LD_PRELOAD`** (the hook's real loading) was not
  exercised; the call overhead is the same for `@Native` with an asset.
- **No wasm alloc run** (`tool/wasm_alloc`) of the prototype.
- **Ghostty's vector decode** was read, not rebuilt: the 13 instructions a
  byte are its measured count.
- The base's own times drift between sessions on s1 (`cat`'s cycles 21.5 to
  25.2 M over the day); every ratio above is of runs alternating within one
  session.

## Files

- Prototype: `~/Projects/dart/my/twk-termbench/gap-text` (branch `gap-text`):
  G1 `utf8At`, G2 to G3 the run tables, G5, G6 to G7 (`wide3` in the loop, a
  regression), G9 the final A, G12 to G22 the SWAR copy and its tunings, G13
  and G14 C.
- FFI: `~/Projects/dart/my/twk-termbench/gap-text-ffi`: `twk_native.c`,
  `ffi_micro.dart`, `simd_micro.dart`, `ffi-prototype.patch` (over `vAC`),
  the scripts (`ins.sh` instructions, `pm.sh` cycles, `tm.sh`, `tw.sh`,
  `tf.sh`, `tf4.sh` timing, `xcheck.sh`, `med.py`) and `results/t-*.out`
  (the raw JSON lines).
- Reports: `~/Desktop/report-termcore-gap-text.md`.

## Ported: S-text-A (task `termcore-port-text-wide`)

G1, G2, G3, G5 and G9 on `6e2c93c9` (net diff of the prototype, `emulator.dart`,
`print_runs.dart`, `print_runs_test.dart`). One change from the prototype: the
emulator keeps only `runTable1` in a field, and `runTable2` is read where
`ambiguousWidth` is 2, so the second 128 KiB table is built only then.

Measured on s1 (CPU 15, timing lock, 15 rounds, three alternating runs of base
and port, medians), speedup base/port:

| load | AOT | wasm | instructions:u (AOT) |
|---|---|---|---|
| uni-cjk | 1.89x | 1.84x | -42.5 % |
| uni-emoji | 1.24x | 1.24x | -20.8 % |
| uni-mixed | 1.09x | 1.00x | -3.2 % |
| frames-list-scroll | 1.02x | 1.04x | +3.6 % |
| frames-spinner | 0.99x | 0.99x | -0.5 % |
| cat, vte-light-cells, vte-scrolling | 0.96x, 0.99x, 1.02x | 0.99x, 1.00x, 1.04x | 0.0 % |

Spread of the three runs is 1 to 2 % on these; `cat` AOT 0.96x is layout noise
over equal instructions. Loads the slice does not touch moved within 1 to 2 %,
except `frames-wrap` and `frames-wrap-bidi` (1.07x to 1.13x, both sides), which
print wide text too. `uni-mixed` on wasm did not move (the prototype saw 1.03x).
The instruction cost the task listed on `frames-spinner` shows here on
`frames-list-scroll` (+3.6 %); the spinner is -0.5 %.

Checks: `xdump` (1000 seeds) and `xdump1` (600) identical to `6e2c93c9`;
`print_runs_test` 200000 random valid, corrupted and cut strings against
`fillRunOld`, which fails when the overlong rule of the three-byte path or the
surrogate exclusion of the run table is removed; `wasm-alloc` within budget
(the tables are built outside the measured pass; no budget fell).

## Ported: S-text-C (task `termcore-port-text-cursor`)

G13 and G14 on `8cb62cda` (the prototype's patch applied as it was, over the
CJK and rows ports): `_autowrapBit`, `_insertBit`, `_newLineBit` and the new
`_originBit` are `static const`; `_moveTo` and `_reportRow` read
`_modes & _originBit`; `VtHandler.cursorPosition` is called from `_fastCsi` for
`CSI ... H` (the test handler's `Log` forwards it to `csiDispatch`). Added:
`TerminalEmulator.debugModeBits` (`@visibleForTesting`, the four constants by
mode) and `test/mode_bits_test.dart`, which holds each to `TerminalMode.bit`
and runs CUP in origin mode through a margin; with `_originBit = 1 << 3` both
of its tests fail. The only `VtHandler` implementers in the workspace are the
emulator's dispatch and the test's `Log`.

Measured on s1 (CPU 15, timing lock, 15 rounds, three alternating runs of base
and port, medians), base `8cb62cda`:

| load | AOT | wasm | instructions:u (AOT) |
|---|---|---|---|
| vte-cursor-motion | 1.19x | 1.01x | -8.7 % |
| vte-scrolling | 1.05x | 1.02x | -4.5 % |
| vte-dense-cells | 1.02x | 0.98x | -0.7 % |
| cat | 1.00x | 1.01x | -1.8 % |
| uni-cjk, uni-emoji, uni-mixed | 1.01x, 1.00x, 1.00x | 1.00x, 1.01x, 1.04x | -0.3 % to -0.1 % |
| frames-* (22-load sweep) | 0.97x to 1.01x | 0.94x to 1.18x (spinner, list-scroll, small) | -0.0 % to -2.0 % |
| vte-light-cells | 0.97x | 0.99x | -1.0 % |
| vte-region-bottom, vte-region-top, vte-scrolling-lines | 0.84x, 0.83x, 0.83x | 1.00x, 1.01x, 1.00x | -0.8 % |

All 22 loads: instructions down, never up (-0.0 % to -8.7 %). The three
scroll loads on AOT read 17 to 19 % slower over 0.8 % fewer instructions; this
is layout, not the slice: `cycles:u` 203.6 M to 242.3 M on `vte-region-bottom`
with the same branch misses and L1i misses (IPC 5.7 to 4.7), identical in all
three runs; and each half alone does it too: the mode bits alone (236 M) and
`cursorPosition` alone (241 M, with instructions equal to the base's to 0.001
%, a path `vte-region-bottom` does not run). The base is the lucky build:
`termcore-gap-rows.md` has the same load at 825 to 1230 MB/s across seven
builds. The wasm side of those loads does not move.

Checks: `xdump` (1000 seeds) and `xdump1` (600) identical to `8cb62cda`;
`twk_term`'s `dart test` 883 tests pass.

## Ported: S-text-D (task `termcore-text-one-char`)

One printable character followed by an ESC (or the end of the chunk) is
written by `TerminalEmulator._printOne`, reached from `_Dispatch.printAscii`
through `_printAsciiOne`: `vte-cursor-motion`, spinners and every
cursor-addressed UI write that (`ESC [ r ; c H x`) and used to pay the 280
instructions of `_printAscii`'s set-up for it. The runs of more than one
character, and a character followed by CR or LF, take `_printAscii` as before.

Where the gate sits matters. The same code at the top of `_printAscii` cost
`vte-scrolling` +3.8 % instructions (+2.4 % with `_printOne` out of line):
the loop of that function (the one-character-a-line load lives in it) lost
registers to the new locals. In `_Dispatch.printAscii` the function is
untouched, and `vte-scrolling` has the same instructions to 0.001 %. The gate
reads the byte after the character: only `next < end && data[next] != 0x1B`
goes straight to `_printAscii`, the common case with one compare more.
A gate that took a character before CR/LF too (`vte-scrolling`: `y\r\n`)
returned to the parser for every line, 18 % more instructions and 47 % more
cycles than the loop that goes on over the lines: left out.

`_printOne` declines (returns false, nothing written, the loop does it) for a
wrap pending, insert mode, another charset or a single shift, and a glyph that
may join what follows in a graphemes mode. A character in the last column
sets the wrap pending as the loop does. A first version, with the checks of
insert mode and the charsets left at the top of `_printAscii`, bypassed them:
`one_char_run_test.dart` showed it (insert mode wrote over the cell, the
screen said `axc` for `axbc`).

Measured on s1 (CPU 15, timing lock), base `f525de75`; instructions:u and
cycles:u are `time 6` minus `time 1`:

| load | instructions | cycles (5 padded builds, med; range of new/base) | AOT time (3 alternating runs x2, med / best) | wasm time (med / best) |
|---|---|---|---|---|
| vte-cursor-motion | -18.9 % | -11.4 % (-12.3 % to -6.2 %) | 1.13x / 1.16x | 1.16x / 1.16x |
| frames-dash | -13.2 % | -7.8 % (-10.0 % to -6.2 %) | 1.10x / 1.11x | 1.08x / 1.10x |
| frames-tree-all | -11.2 % | -6.1 % (-8.6 % to -6.5 %) | 1.08x / 1.08x | 1.09x / 1.09x |
| vte-dense-cells | -6.8 % | +2.0 % (-0.2 % to +0.1 %; one build high) | 1.01x / 1.02x | 1.06x / 1.06x |
| vte-scrolling, vte-scrolling-lines, vte-region-*, vte-light-cells, cat | 0.00 % | layout only | 0.99x to 1.02x | 1.00x |
| color, frames-log-bar | -1.7 %, -2.0 % | | 0.98x, 1.02x | 1.01x, 1.00x |
| frames-shift, frames-spinner | +0.7 %, +0.8 % | | 1.00x, 1.03x | 0.99x, 1.01x |
| uni-*, vte-medium-cells, frames-wrap* | -0.4 % to +0.1 % | | 0.98x to 1.01x | 0.99x to 1.01x |

The two small increases are the gate on the loads' calls that are not a
single character (15 000 calls on `frames-shift`: 12 instructions each; the
`frames-spinner` load is 400 calls and its counts move 1 % between runs of
the same binary). No load is worse than 1 % in instructions. The unchanged
loads' cycles move 3 to 5 % over the padded builds (`vte-scrolling` one build
at +8.7 %, `vte-region-bottom` +3 %, `color` +2.6 % median) over equal
instructions: the layout of `termcore-layout.md`, not the slice.

`f525de75` itself on wasm (it was not measured there): against `9214e2f3`
the 22 loads read -0.2 % to -5.3 % (medians of three alternating runs):
`vte-medium-cells` -5.3 %, `cat` -4.6 %, `color` -3.7 %, `vte-light-cells`
-3.2 %, the row loads (`vte-region-*`, `vte-scrolling-lines`) -2.3 % to
-2.6 %, `frames-*` -0.2 % to -2.4 %, `vte-cursor-motion`, `vte-dense-cells` and
`vte-scrolling` +0.1 % to +0.2 %. The four-characters-a-pass `copyAscii`
costs dart2wasm a few percent on the ASCII loads that the AOT's 17 % swing
bought; a reviewer who weighs wasm higher can lower the stride.

Not done: `p.count` reading the parameters from the parser's locals (the
`Int32List` read is one load behind a bounds test, and `cursorPosition` has
already skipped `csiDispatch`); `vte-scrolling`'s 7 % after the lazy blank
(`termcore-port-rows-lazy`) was not found here: the load is `y\r\n`, which
this slice never routes to `_printOne` (a character before CR/LF stays in
`_printAscii`'s loop), so it is left at the same instructions as `f525de75`
and its cycles within the layout noise of the padded builds (1212 to 1344 M
against 1213 to 1236 M); no `perf annotate` of the settle per line was done.

Checks: `xdump` (1000 seeds), `xdump1` (600) and `xdump2` (1500) identical to
`f525de75`; `one_char_run_test.dart` (13 tests) passes, and each of seven
mutations of `_printOne` (no wrap-pending check, no join check, no left or
right half blanked, wrap not set in the last column, no charset check, no
`wrote`) fails it.
