# Surface: packed cells (spike C4)

Task `core-surface-packed-spike`. Prototype: `twk-termbench/twk-core-exp`,
branch `exp-surface-packed`, started from `perf-port` at `ad5a5fb0`
(core-diff-fill). Nothing in this repository's `packages/` changed.

## Landed (task `core-surface-packed`)

The slice below is in `packages/twk_core` as `Surface.words` with `glyphAt`,
`styleAt`, `setGlyphAt`, `setStyleAt` and the `CellWords` extension (`g`, `s`,
`setG`, `setS`, `fillS`); the prototype's `cellWord` is `packCell` there,
as twk_term's buffer has a `cellWord` of its own. The old lists
(`cells`, `styles`, `cells64`, `styles64`) and the `Uint32List` fill helpers
(`fillU32`, `firstDiffU32`, ... `view64`) are gone.

- **`dash-bd` was not the underlay copies.** A word underlay copied out with
  one `memmove` left it at x1.091; the cost was `Canvas._composeRuns`, which
  searched the runs of equal styles one cell a step and restyled them in a
  loop (it was a two-cells-a-step scan and a doubling `setRange`). Now
  `styleRunEndW` (two words a step) and `fillStylesW`, small unchecked
  helpers under the "Unchecked loops" rules, and a fill with a glyph writes
  glyph and style in one `fillU64`. The underlay keeps its `Uint32List` and
  the prototype's `copyStylesOutW` and `copyStylesInW`. `dash-bd`: x1.091 to
  x1.013 in instructions (and x0.98 in time on a quiet s1); `dash` x0.937 to
  x0.858, `dash-rows` x0.940 to x0.845. A new scenario, `tint` (a translucent
  pen over a whole screen of text, a fill over the cells' own styles), was
  the benchmark's missing case: x0.79 in instructions, x0.86 in time.
- **Instructions per frame against `4195009b`, s1** (deterministic): every
  one of the 37 scenarios at or under x1.013; 26 of them 5 % or more fewer
  (`repaint-all` x0.790, `tint` x0.791, `dash-rows` x0.845, `img-kitty` x0.852,
  `full-frame` x0.856, `dash` x0.858, `typing` x0.866), `wrap` x0.978 (it was
  x1.006 in the prototype). Bytes per frame identical everywhere.
- **Memory per cell** unchanged: 8 bytes in the surface, 8 in the presenter's
  front copy, in one typed list each.
- **`wrap-ambig` and `ellip-ambig` on a quiet s1** (CPU 15, its sibling 7
  under 0.1 % busy, load 2 to 3, three runs one after the other, each run
  5 rounds alternating the two builds): wrap-ambig x1.02, x1.03, x1.02 and
  ellip-ambig x1.02, x1.03, x1.03 in time, spreads 1 to 2 %, with x0.905 and
  x0.908 in instructions and x1.03 to x1.04 in cycles. So the prototype's
  x1.05 to x1.06 was partly noise, but a 2 to 3 % loss in time is real and
  repeats; the instructions fall by 9 %, so the work per cell is cheaper and
  the cycles per instruction higher. Not explained there; found in
  task `core-packed-ambig-time` (below).

### The cause of the ambiguous scenarios' time loss

`perf stat` and `perf record` (AMD Zen 2, local, one scenario alone, a
symbolised AOT snapshot, 24000 steady frames, counters read in the process
in windows of 2000) against `4195009b`: `wrap-ambig` 1.454 M instructions
and 380 k cycles a frame, then 1.316 M and 398 k (x0.905, x1.045). Not
store forwarding (`ls_stlf` down from 2.0 G to 1.3 G, `stli_other` nil), not
the data cache (L1d misses 243 M and 246 M), not branches (down 6 %), not the
instruction cache (L1i misses and `ic_fetch_stall` down); the front end
(`de_dis_uop_queue_empty_di0`) up 55 % (0.80 G to 1.25 G). The profile put
the extra cycles in `equalRangeW` (`fill.dart`, the presenter's check of
a dirty span against its front copy): a one-word-a-step loop, cheaper in
instructions than `equalCellsU32` but 41 k cycles a frame against 30 k. Four
words a step (XORs ORed, one branch) takes `wrap-ambig` to 1.303 M and
367 k (x0.896 instructions, x0.97 cycles; a two-word step 380 to 385 k, an
eight-word step the same as four) and `ellip-ambig` 290 k to 270 k (base
277 k), the dispatch-queue-empty count to 0.66 G. So it was code, not
layout.

`dash-bd`'s +1.3 % instructions were `RenderEffect._keep` and `_keepUnder`
copying the surface to and from the underlay in a loop of two accessor loads
(and two checked stores) a cell, where the two `setRange` memmoves of the
old lists were; `splitWordsOutW` and `joinWordsInW` (one load and two
unchecked stores a cell, one word store a cell) take it to x0.917.

## Summary

- **What changed.** `Surface` keeps one `Uint64List`, `words`: a cell is
  its glyph word (flags included) in the low 32 bits and its style id in
  the high 32 (`cellWord(glyph, style)`). Before it kept `cells` and
  `styles`, two `Uint32List`s, and 64-bit views of both for the scans.
  The presenter's front copy (`_fc`, `_fs` and their views), its committed
  rows and its blank rows are one `Uint64List` each, too.
- **Instructions per frame (`instructions:u`, deterministic; the same on
  s1 and locally, to under 0.1 %): 25 of 36 scenarios 5 to 21 % fewer, 9
  others 0 to 4 % fewer, two more.** The two: `dash-bd` +9.1 % and `wrap`
  +0.6 % (`wrap` was +5.1 % before the underlay helpers, below). Bytes per
  frame are identical in every scenario.
- **Times, s1, CPU 15, one run with the sibling idle (under 5 %): 31 of
  36 scenarios x1.00 or faster, 23 of them x0.97 or better (`img-kitty`
  x0.76, `img-sixel` x0.77, `typing` x0.84); slower: `wrap-ambig` x1.06,
  `ellip-ambig` x1.05, `dash-bd` x1.02, `pens` x1.01**, the first two with
  9 % fewer instructions. The repeats were not clean (below), so the times
  are one run's, and the instructions are the evidence.
- **Memory: unchanged per cell**: 8 bytes in the surface and 8 in the
  presenter's front copy, 16 per cell, 192 KB for a 200x60 screen. Typed
  data objects: 4 to 1 in the surface, 4 to 1 in the front copy.
- **API.** `Surface.cells`, `styles`, `cells64` and `styles64` are gone in
  the prototype, replaced by `words`, `glyphAt(i)`, `styleAt(i)` and the
  `CellWords` extension (`g`, `s`, `setG`, `setS`). Five library files of
  `packages/twk` and about 90 test files read the old lists (below).
- **Recommendation: a real slice, yes, with the API change taken once**
  (below, "Recommendation"). The gain is the presenter's and the canvas's
  hot loops, which the instruction counts show on every scenario that
  writes cells; the price is the style-only operations (compose, tint, the
  underlay copies) and one public accessor change.

## What the prototype does

Files of `packages/twk_core/lib/src` (prototype commits `6a9238bd`,
`a76fb1ce`, `0b630cde`):

- `surface.dart`: `words`, `glyphAt`, `styleAt`, `cellWord`, the
  `CellWords` extension; `resize`, `clear`, `scrollRows`, `scrollRect`,
  `blit`, `breakWideAt`, `_breakEdge`, `debugRepairWide` and `markCells`
  over one list. A scroll or a blit is one `setRange` where it was two.
- `fill.dart`: word versions of the loops, each small, unchecked and
  `never-inline` under the "Unchecked loops" rules: `fillU64`,
  `firstDiffW`, `lastDiffW`, `equalRangeW`, `blankRunEndW`, `shiftCostW`,
  `storeWideW`, `fillGlyphW`, `copyStylesOutW`, `copyStylesInW`.
  A cell is compared in one word, so the "two cells a step through the
  64-bit views" trick and its odd-start and odd-tail cases are gone.
- `canvas.dart`: `fill` over a row is one `fillU64` of one word (it was
  a glyph fill and a style fill); `placeOpaque`, `_putNarrow`,
  `_putWide`, `_asciiRun`, `blitBlocks` and `line` store one word per
  cell; `_composeRuns` takes the glyph too, so a fill that composes its pen
  writes glyph and style in one pass.
- `presenter.dart`: `_diffRow`, `_tryRowShift`, `_shiftCost`, `_differs`,
  `_blankPen`, `_bridge`, `_dominantBlank`, the row hashes, the front copy
  of a row (`fw.setRange`), the hardware scrolls of the front and the
  inline commit and blank rows over words. `_hashRow` mixes two words a
  multiply (it was two cells), and the changed span of a row is one
  `firstDiffW` and one `lastDiffW` where it was two of each.
- Readers outside the hot path (`line_encoder.dart`, `render/effect.dart`,
  `render/debug_paint.dart`, `render/pipeline.dart`, `render/text.dart`,
  `render/object.dart`) through `g`/`s`/`setS`.
- `tool/`: `bench.dart` and `frame_scenarios` read cells through
  `cellGlyphAt` and `cellRawStyleAt` (a dynamic call that builds against
  both cores, as the baseline build needs).

Correctness: the benchmark runs every scenario's first 64 frames through
the test emulator and compares its screen with the surface cell by cell
(glyphs, wide halves, colors, attributes, underline colors, links); all
36 scenarios pass. **The package's own tests were not converted** (about 90
files read `cells` and `styles`): the prototype is checked by the
benchmark's emulator only, which is what a spike can claim.

## Numbers

### Instructions and times (s1, CPU 15, sibling CPU 7 under 5 %, load 2.7)

`before` is `ad5a5fb0`, `after` the prototype at `0b630cde`; 5 rounds,
the median; one run (the repeat is below). Bytes per frame are the same in
both columns in every row.

| scenario | µs before | µs after | time | instr before | instr after | instr |
|---|---|---|---|---|---|---|
| idle | 0.29 | 0.27 | x0.94 | 6820 | 6803 | x0.998 |
| spinner | 1.08 | 1.07 | x0.99 | 18306 | 17687 | x0.966 |
| typing | 1.97 | 1.66 | x0.84 | 37568 | 32468 | x0.864 |
| log-line | 4.79 | 4.39 | x0.92 | 62508 | 54799 | x0.877 |
| log-bar | 7.08 | 6.27 | x0.89 | 96118 | 84228 | x0.876 |
| repaint-all | 23.9 | 21.6 | x0.90 | 472362 | 373274 | x0.790 |
| full-frame | 42.1 | 36.6 | x0.87 | 910531 | 779193 | x0.856 |
| tree | 1.63 | 1.56 | x0.95 | 33275 | 31604 | x0.950 |
| tree-all | 170 | 152 | x0.89 | 3352161 | 3149914 | x0.940 |
| wrap | 18.1 | 17.7 | x0.97 | 329671 | 331593 | x1.006 |
| wrap-plain | 54.8 | 53.2 | x0.97 | 1225958 | 1091363 | x0.890 |
| shift | 362 | 343 | x0.95 | 7912524 | 7505256 | x0.949 |
| shift-plain | 359 | 343 | x0.95 | 7902902 | 7482703 | x0.947 |
| ellipsis | 45.5 | 44.7 | x0.98 | 996327 | 890387 | x0.894 |
| ellipsis-dots | 45.2 | 44.5 | x0.99 | 996083 | 890156 | x0.894 |
| wrap-ambig | 63.2 | 66.9 | x1.06 | 1467359 | 1328003 | x0.905 |
| ellip-ambig | 46.3 | 48.7 | x1.05 | 1024904 | 930123 | x0.908 |
| wrap-bidi | 74.5 | 69.3 | x0.93 | 1642671 | 1493624 | x0.909 |
| pens | 43.3 | 43.8 | x1.01 | 1044109 | 916044 | x0.877 |
| layout-40k | 334 | 312 | x0.94 | 5205106 | 5050083 | x0.970 |
| layout-160k | 1773 | 1750 | x0.99 | 17834211 | 17678056 | x0.991 |
| rewrap | 249 | 239 | x0.96 | 4577351 | 4179522 | x0.913 |
| long-line-cut | 5.13 | 5.06 | x0.99 | 84279 | 79791 | x0.947 |
| mixed-visual | 637 | 623 | x0.98 | 14803013 | 14681283 | x0.992 |
| type-40k | 87.8 | 85.6 | x0.98 | 1669578 | 1519562 | x0.910 |
| log-visual | 259 | 254 | x0.98 | 5739983 | 5672850 | x0.988 |
| list-scroll | 7.56 | 6.81 | x0.90 | 80961 | 72993 | x0.902 |
| keys | 52.6 | 52.3 | x1.00 | 1251676 | 1251674 | x1.000 |
| dash | 62.4 | 57.7 | x0.92 | 1246032 | 1167539 | x0.937 |
| dash-rows | 50.7 | 47.0 | x0.93 | 1016676 | 955579 | x0.940 |
| dash-one | 7.07 | 6.61 | x0.93 | 133406 | 129067 | x0.967 |
| dash-bd | 63.7 | 65.1 | x1.02 | 1254798 | 1369992 | x1.092 |
| img-kitty-anim | 1.88 | 1.70 | x0.91 | 41670 | 40091 | x0.962 |
| img-kitty | 9.81 | 7.50 | x0.76 | 212808 | 181212 | x0.852 |
| img-sixel | 9.26 | 7.13 | x0.77 | 177322 | 155804 | x0.879 |
| img-blocks | 23.2 | 20.8 | x0.90 | 530426 | 480091 | x0.905 |

The instruction counts of the local run (a loaded machine, not pinned to
one core: the counter counts the thread's own work) agree with s1's to
under 0.1 % in every row.

### Repeats

Three more runs on s1 were not usable. One reported the sibling idle
(1.6 %) but with spreads of 30 to 45 % in most rows (other agents' jobs
on the machine), and `idle` x1.78; one had the sibling at 99.5 % busy
(`ellip-ambig` x1.32, `idle` x1.13, noise of that size in rows with
fewer instructions); the first ran an earlier prototype commit
(`a76fb1ce`, without the underlay helpers). Instructions agree in all of
them to under 0.1 %. So whether `wrap-ambig` and `ellip-ambig` are really
5 to 6 % slower with 9 % fewer instructions is not settled: it was not
reproduced in the one other run whose spreads were small enough to read
(`wrap-ambig` x1.03 under a busy sibling), and a repeat on a quiet s1 is
the first thing the slice does.

### Memory per cell

| | before | after |
|---|---|---|
| `Surface` cells + styles | 4 + 4 bytes | 8 bytes (one word) |
| presenter front copy | 4 + 4 bytes | 8 bytes |
| committed and blank rows (inline) | 4 + 4 bytes a cell | 8 bytes a cell |
| row hashes | 8 bytes a row, twice | the same |
| typed-data objects of a surface | 4 (two lists, two views) | 1 |
| typed-data objects of the front copy | 4 | 1 |

A 200x60 screen: 96 000 bytes in the surface and 96 000 in the front copy,
before and after. Packing changes the bytes by nothing; it changes the
number of streams the loops read and write, and of objects the GC walks.

## Where the instructions went, and where they came

**Fewer** (the cell is one load, one compare, one store):

- the presenter's diff of a row, the changed-span search of
  `_tryRowShift` and its cost loop, the row hash, the front copy of a
  row: `repaint-all` -21 %, `typing` -14 %, `full-frame` -14 %,
  `log-line` and `log-bar` -12 %;
- the canvas's glyph stores: a cell written is one store, a row filled
  with an opaque pen one `fillU64` (`wrap-plain`, `pens`, `ellipsis`
  -11 to -12 %, `img-kitty` -15 %).

**More** (a style-only operation reads and writes a word where it wrote
half of one):

- `dash-bd` +9.1 %: its boundaries keep and put back the styles under
  them (`RenderObject._keepUnderlay`, `_restoreUnderlay`), which was two
  `memmove`s of `Uint32List` rows and is now a gather and a scatter with
  a shift and a mask per cell. Helpers as small unchecked loops
  (`copyStylesOutW`, `copyStylesInW`) took `wrap` from +5.1 % to +0.6 % and
  left `dash-bd` where it was: +115 000 instructions a frame, about 5 a
  cell for each of the two copies if the boundaries cover the screen
  (200x60 = 12 000 cells; not counted per function).
- `_composeRuns` (a translucent pen over what is under it) and the
  effects' copies do the same per cell. `composeStyleRange` and the
  tint of `debug_paint` are cold.

## What the API gives up

`Surface.cells`, `styles`, `cells64` and `styles64` cannot stay as lists:
a view of one half of a `Uint64List` is not a typed list, and a copy on
every read costs what the packing saves. They would become
`words`/`glyphAt`/`styleAt` (and `setGlyphAt`, `setStyleAt`, `cellAt` for
the writers). The doc comments and the `debugRepairWide` messages name
`Surface.cells`.

Who reads them today, outside the core's own hot path:

- **Library code** (`packages/*/lib`): `twk` only, five files:
  `animation/switcher.dart` (copies a rectangle out and in),
  `debug/inspector.dart` (reads), `layout/shadow.dart` and
  `overlay/barrier.dart` (restyle cells under them: style-only),
  `style/gradient.dart` (restyles). `twk_term` reads its own
  `TerminalLine`, not a `Surface`; `twk_web`, `twk_test`, `twk_dev`,
  `twk_rich`, `twk_ssh` and `twk_driver` read none (they go through
  `Screen`, `LineEncoder` and the presenter's bytes).
- **Core library code** (converted in the prototype): `canvas.dart`,
  `presenter.dart`, `line_encoder.dart`, `render/effect.dart`,
  `render/debug_paint.dart`, `render/pipeline.dart`, `render/text.dart`,
  `render/object.dart`.
- **Tests**: about 90 files of `twk_core/test`, `twk/test`,
  `twk_term/test`, `twk_rich/test` and `twk_dev/test` index `cells[i]` or
  `styles[i]` in an assertion; the helper `test/support/harness.dart`
  and `tool/frame_scenarios` carry some of the reads. Almost all of them
  are one `surface.cells[i]` in an `expect`; a `glyphAt(i)` / `styleAt(i)`
  rewrite is mechanical.
- **The emulator's lines** (`twk_term`'s `TerminalLine`) are a separate
  type, packed in the same way by its own slice; they do not change.
- **dart2js**: a `Uint64List` throws there, as the core's `view64` already
  does (`tool/web_check.dart`), so nothing is lost.

A painter that writes cells itself (a `Surface.cells` writer, the
`debugRepairWide` warning's subject) must go through `words`; the glyph
half of a word is `& kGlyphMask` as before, and the flags are in the same
bits, so a flag test on a word needs no shift (`placeOpaque` does
`cells[x] & (kWide | kCont)` on the word). A style test needs `>>> 32`.

## Recommendation

**For a real slice (C4), after the open points below.** The instruction
count falls on every scenario that writes or diffs cells, by 5 to 21 %,
bytes are untouched, and the times on an idle sibling follow in 31 of 36
scenarios; the emulator's packing (S9) gave the same direction. The
slice is mostly mechanical for the readers and the hot loops are shorter
than the ones they replace (the 64-bit pair tricks are gone).

Open points for the slice:

1. **Convert the tests, with the prototype's checks first**: `twk_core`'s
   2880 tests were not run on the prototype. The slice starts from
   `glyphAt` and `styleAt` added beside `cells` and `styles`, the tests
   moved to them, and only then the lists removed, so each step passes
   `handover`.
2. **Style-only operations**: `_composeRuns`, the underlay copies, the
   effects and the tint. Either accept +9 % on `dash-bd` (the one scenario
   that keeps underlays) or keep the underlay as words and restore with a
   merge loop; neither was tried beyond the helpers above. The slice
   should add a scenario with a translucent fill over text, which the
   benchmark lacks.
3. **`wrap-ambig` and `ellip-ambig`** were x1.06 and x1.05 in the one
   clean run with 9 % fewer instructions: code placement or a real cache
   effect of 8-byte stores; not settled (see "Repeats").
4. **dart2wasm** (twk_web, the extension): the prototype was not
   measured there. The emulator's packing gained more on wasm than on
   AOT; `tool/wasm_alloc` runs the emulator only, not the core.
5. **A `Surface` constructed by a caller that passes lists** (none found)
   and the generated API listings in `doc/internals/api/*.txt` change with
   the accessors; `api-names` rewrites them in the slice.

## Reproducing

```sh
cd twk-termbench/twk-core-exp          # branch exp-surface-packed
BENCH_CPU=15 BENCH_BASELINE=ad5a5fb0 dart run tool/xtask.dart bench
```

on s1, the sibling idle; instructions agree anywhere.
