# twk_term: row moves against Ghostty, and whether F37 stays (termcore-gap-rows)

Research slice; nothing in `packages/` of this repository changed. Prototype:
`twk-termbench/gap-rows` (a worktree of this repository, branch `gap-rows`, from
`9bad4bbf`): `a3f5310a` is the combined candidate (v6), `25a62bc7` the micro
benchmarks, `xdump2` and every variant as a patch (`micro/patches/`). Loads and
method as in `termcore-rows.md`: s1 (Ryzen 7 8745HS), `flock
~/twk-dn/timing.lock`, CPU 15, sibling CPU 7 at 0 to 3 % busy in every run,
`time 15`, AOT `tb_vm`, wasm `-O2` under node 26.15; instructions and cycles
`perf stat :u`, `time 6` minus `time 1`, over five rounds. Where a cell says
"3 runs" it is the median of three alternating runs; one run in a few read
100 to 200 MB/s low while another agent's job shared the machine (p99 of 3 ms
instead of 0.4 ms) and the median drops it.

## Answer in short

- **After F37 the rows are not the main cost any more.** On `vte-region-bottom`
  and `vte-scrolling-lines` the byte path (`copyAscii`, `_printAscii`) is about
  half of the cycles at HEAD and two thirds once the blank is lazy; the row work
  (rotation, blanking, scroll) the rest. Ghostty does the same row work (a `memmove` of the rows and a `memset`
  of the new one, `cursorScrollRegionUp`); it is ahead because its byte path
  is, not because its rows move differently.
- **Blanking the new row is the largest row cost, and it can go.** Writing the
  blanks of a recycled line out lazily (the text of the next line overwrites
  them) gives, with the other two small changes, `vte-region-bottom` +28 %,
  `vte-region-top` +12 %, `vte-scrolling-lines` +12 % on AOT (cycles per round
  -22 %, -8 %, -11 %; instructions only -5 %, -2 %, -2 %, as the blank is a
  `memmove`) and +12 %, +20 %, +17 % on wasm, steady across seven builds. It costs
  `vte-scrolling` (one character per line) 5 % on AOT and 2 % on wasm.
- **FFI (native `memmove`/`memset`): against.** Measured on s1, a leaf call
  costs 1.8 ns over an empty loop; native `memmove` of the 49-int rotation takes 8.3 ns against
  7.8 ns for one Dart `setRange`; of a 119-word row 16.7 ns against 17.3 ns.
  Only `memset` (9.2 ns against 17.3 ns) is ahead, and the lazy blank removes
  that work altogether.
- **F37: keep it on AOT, with one change, and on wasm.** The wasm loss read
  here was the GC phase of the protocol (`termcore-f37-wasm.md`); see the
  section below.

## Where the time goes (local perf, AOT, symbolised)

Share of the cycles, `perf record` on the `time 20` runs (local, only for the
shares):

| load | copyAscii | _printAscii | clear (`_clearAll`+`clear`) | `_rotate` | _scrollUp + Rows.scrollUp |
|---|---|---|---|---|---|
| vte-region-bottom, F37 | 38 % | 9 % | 16 % | 19 % | 4 % |
| vte-region-top | 34 % | 10 % | 16 % | 2 % | 6 % |
| vte-scrolling-lines | 39 % | 12 % | 11 % | | 4 % |
| vte-scrolling (1 char/line) | | 58 % | 9 % | | 26 % |
| vte-region-bottom, v6 | 54 % | 13 % | 1 % | 15 % | 8 % |
| vte-scrolling-lines, v6 | 51 % | 16 % | 1 % | | 6 % |

Per row: a rotation of 49 ints is three `setRange` calls (11.7 ns on s1, 49
ints), the blank of a 119-word row one `setRange` from a blank row (17.3 ns),
the ring turn of a whole-screen scroll a few instructions. There is no dirty
mark, no history push beyond `_zero++` (the ring already is the history), no
per-row table sweep: `onScrolled` is a null check, `_scrollbackAdded` an
increment. A new line in the history phase costs an allocation
(`AllocateUint64Array`, 2 to 3 %), which a fresh terminal pays 10 000 times
and a steady terminal never.

Ghostty, from `src/terminal/Screen.zig` and `Terminal.zig` in the harness:
`index()` on the bottom margin with a left/right-full region calls
`cursorScrollRegionUp`, which `memset`s the top row's cells to 0 when the row
has no managed memory (styles, graphemes, links) and the blank is the zero
cell, writes the reset row header, and rotates the region's `Row` structs
(8 bytes each) with `fastmem.rotateIn`: one `memset` and one `memmove`, as
here. A whole-screen scroll with scrollback grows the page list (the new row
cleared by the page's allocator), a screen without scrollback (alternate)
shifts the rows with `eraseRow`. Its rows are offsets into a page, ours are
indices into a pool; the cost of the move is the same, a `memmove` of 196 bytes
against its 392.

## Candidates

Each applied alone to `9bad4bbf` (base = F37 + the cursor-row cache), `xdump`
(1000 seeds), `xdump1` (600) and `xdump2` (1500 seeds at width 20 to 69, longer
lines, written for this slice because the others never clear a line longer
than 16 columns) identical to the base, the `twk_term` suite (799 tests)
passing. A probe that skips the tail blanking of the lazy blank, and one that
breaks the outside rotation, each fail `xdump`/`xdump2`.

- **v1, one `setRange` for the one-row rotation.** `_rotate` with `k == 1` or
  `k == n - 1` and `n >= 16`: `t = r[a]; r.setRange(a, a+n-1, r, a+1);
  r[a+n-1] = t` instead of `held.setRange` + two more. Instructions on
  region-bottom -3.1 % (172.1 to 166.8 M); micro 11.7 to 7.8 ns per rotation.
  Time: within layout noise (+8 % in one layout, 0 in another).
- **v2, lazy blank.** `TerminalLine.clear` for the default style with more
  than 16 columns used writes nothing: `stale = used`, `used = 0`; `words`
  (the getter every other reader goes through) writes the blanks out first; the
  print loop reads `wordsFrom(0)`, which does not, writes its text over them
  and `wrote(end)` blanks only what the text did not cover (`[end, stale)`). A
  new line's zeros are stale the same way. 21 `.words` sites, none changed;
  the code that read the field now reads a getter. `_clearAll`, 11 to 16 % of
  the cycles of the three loads, is gone. Costs `vte-scrolling` +1.4 %
  instructions and up to +9 % cycles (the getter and `wordsFrom`/`wrote` inlined
  into `_printAscii`; with the lazy part switched off, the same new methods
  alone already cost +1.6 % instructions, so it is the shape of the code there,
  not the stale check, which I did not manage to remove). A variant with the extent in a negative `used`
  (v8, v9: no second field) did not make the one-character path cheaper
  (1237 and 1235 M against 1232 M), and it has a hazard the field does not: any
  writer of `used` that has not read `words` first loses the stale blanks
  (`reflow` did: found by `xdump`, fixed with `setUsed`). Not adopted.
- **v3, unchecked steady-state read.** `_Rows.scrollUp` returns
  `_pool[_ring[p]]` with its two bounds checks; a one-line helper with
  `vm:unsafe:no-bounds-checks` (the guarantee is the one `[]` has) takes
  `vte-scrolling` from 1242.7 to 1214.8 M instructions per round, the
  cache-only build's 1216.2 M. Time level (162 against 163 MB/s).
- **v5, growth by `setRange`.** The pool and ring regrowth copies as blocks:
  cat 61.5 to 61.4 M instructions. No effect: the history phase is not the
  loop's cost. Dropped.
- **v7, rotate the rows outside the margins** (ring turned, the one or few rows
  outside put back, when there is no history): alternate screen
  `alt-region-bottom` 1152 to 1186 MB/s (+3 %), wasm +2 %; `alt-region-mid`
  (top 3, bottom 48 of 50) +0.5 % AOT and **-7 % wasm**. Instructions -0.7 %,
  cycles equal. The rotation of ints is not on the critical path any more;
  the time stays in `copyAscii`. Dropped.
- **FFI.** See below. Dropped.
- **Cheaper blanking by other means.** Micro, s1, per 119-word row: `setRange`
  from blanks 17.3 ns, `fillRange` 52 ns, a loop of stores 86 ns (AOT); wasm
  20.5, 42, 42. The existing `setRange` is the best eager blank; only skipping
  it beats it.

### Timings, base and the candidates (3 to 6 runs, single build each)

MB/s, median of 3 to 6 runs; AOT first, then wasm. One batch of runs was
disturbed on s1 (base's wasm `cat` reads 162 to 235, `region-top` 286 to 610; the
steady base numbers are in the seven-build table below). `base` is HEAD (F37 + cache), `cache` is
the cursor-row cache alone (HEAD with F37 taken out), `v6` is v1 + v2 + v3, `c6`
is the cache alone with v2.

| load | base | cache | v1 | v2 | v3 | v6 | c6 |
|---|---|---|---|---|---|---|---|
| **AOT** | | | | | | | |
| vte-region-bottom | 923 | 825 | 1001 | 1230 | 1033 | 1183 | 832 |
| vte-region-top | 970 | 1100 | 967 | 1313 | 1092 | 1095 | 1103 |
| vte-scrolling-lines | 1040 | 1192 | 1035 | 1396 | 1164 | 1164 | 1179 |
| vte-scrolling | 162 | 163 | 161 | 149 | 162 | 156 | 157 |
| cat | 425 | 445 | 428 | 430 | 428 | 448 | 446 |
| uni-cjk | 407 | 420 | 440 | 420 | 465 | 421 | 448 |
| vte-light-cells | 1654 | 1650 | 1671 | 1661 | 1662 | 1614 | 1670 |
| **wasm** | | | | | | | |
| vte-region-bottom | 683 | 672 | 696 | 747 | 686 | 767 | 768 |
| vte-region-top | 589 | 615 | 583 | 680 | 585 | 679 | 664 |
| vte-scrolling-lines | 651 | 709 | 693 | 790 | 698 | 793 | 787 |
| vte-scrolling | 147 | 158 | 147 | 144 | 149 | 149 | 147 |
| cat | 203 | 213 | 235 | 237 | 234 | 242 | 241 |
| uni-cjk | 283 | 311 | 285 | 281 | 286 | 282 | 306 |
| vte-light-cells | 867 | 873 | 872 | 864 | 869 | 867 | 865 |

Instructions per round (M), s1:

| load | base | cache | v1 | v2 | v3 | v6 | c6 |
|---|---|---|---|---|---|---|---|
| cat | 61.5 | 57.7 | 61.5 | 62.2 | 61.0 | 61.9 | 58.7 |
| vte-scrolling | 1242.7 | 1216.2 | 1242.7 | 1259.7 | 1214.8 | 1232.0 | 1236.2 |
| vte-region-bottom | 172.1 | 255.5 | 166.8 | 169.2 | 172.1 | 163.9 | 252.6 |
| vte-region-top | 175.3 | 174.4 | 175.3 | 173.0 | 174.7 | 172.4 | 172.0 |
| vte-scrolling-lines | 164.0 | 162.0 | 164.0 | 161.5 | 163.4 | 160.9 | 159.6 |
| uni-cjk | 412.2 | 410.6 | 412.2 | 413.9 | 411.8 | 413.6 | 412.3 |
| vte-light-cells | 144.4 | 145.1 | 144.4 | 144.7 | 144.4 | 144.5 | 145.2 |

### The AOT times move with the build, not only with the change

HEAD's `region-top` and `scrolling-lines` read 970 and 1040 MB/s, the cache-only
build 1100 and 1192, with the same instructions (175.3 and 174.4 M): +13 % and
+15 % of layout, as `FLEET.md` warns. The v2 build (alone) reads 1313 and 1396,
v6 (v2 plus two more changes) 1095 and 1164. So for AOT only the instruction
counts, the cycles of the changed path and the micro numbers are claims; the
time columns of the AOT half are one layout each. I tried to sample layouts by
padding (a dead function of 1 to 29 statements before `TerminalLine`): it moved
HEAD once (731 MB/s for pad 5, then 922 for 13 and 29), not the others, so the
seven pads are seven repeats of one layout, not seven layouts:

| AOT, 7 pads | base | cache | v6 | v6 / base |
|---|---|---|---|---|
| vte-region-bottom | 923 | 826 | 1188 (1170 to 1363) | x1.285 |
| vte-region-top | 972 | 1111 | 1093 (1065 to 1302) | x1.122 |
| vte-scrolling-lines | 1041 | 1194 | 1160 (1136 to 1393) | x1.115 |
| vte-scrolling | 163 | 165 | 154 | x0.946 |
| cat | 442 | 443 | 433 | x0.978 |
| uni-cjk | 415 | 426 | 431 | x1.037 |

The wasm numbers are steady across the same seven builds (v6 / base: region-bottom
x1.123, region-top x1.197, scrolling-lines x1.165, cat x1.022, scrolling x0.982,
cjk x0.991, every ratio within 2 % across the builds).

### Alternate screen (no scrollback), `alt-*` loads written for this slice

| load | base AOT | cache | v6 | v7 | base wasm | cache | v6 | v7 |
|---|---|---|---|---|---|---|---|---|
| alt-region-bottom | 929 | 824 | 1152 | 1186 | 690 | 701 | 802 | 819 |
| alt-region-mid | 924 | 841 | 1156 | 1162 | 697 | 710 | 810 | 751 |
| alt-region-top | 1018 | 1168 | 1131 | 1125 | 684 | 699 | 762 | 776 |
| alt-scrolling-lines | 1119 | 1281 | 1254 | 1255 | 726 | 731 | 812 | 819 |

## FFI

Micro (`micro/micro_ffi.dart`, `@Native(isLeaf: true)` on libc's `memmove` and
`memset`, no hook needed for libc's symbols on Linux), s1, CPU 15:

| per op | ns |
|---|---|
| empty leaf call (memmove of 0) | 3.6 (nop loop 1.8): 1.8 over a call |
| rotation of 49 ints: three Dart `setRange` (now) / one / native `memmove` | 11.7 / 7.8 / 8.3 (with `Pointer` objects 12.9) |
| blank of 119 words: `setRange` / native `memmove` / native `memset` | 17.3 / 16.7 / 9.2 |
| read or write a 119-word list in native memory vs the heap | 74 / 78 (writes), 74 / 62 (reads) |

Only `memset` pays. Its work (the blank of a recycled row, 17 ns of about 90)
is the work the lazy blank removes entirely, for no dependency. For the
rotation a native call is level with one `setRange`, and it needs the ring in
native memory (a `malloc`ed `Int32List` view, its address held as an `int`; a
`Pointer` argument allocates and costs 4.6 ns more), `free` on a finalizer, a
platform lookup (`DynamicLibrary.process()` is not available on Windows, so
`msvcrt`/ucrt by name), a conditional import so that wasm keeps the `setRange`
path, and a test matrix for all of it. TypedData cannot be passed to a leaf call
in this SDK (3.14: "Only classes extending NativeFieldWrapperClass1 can be
passed as Pointer"), so rows' own `Uint64List`s could not be the arguments.
**Recommendation: against.** Nothing here is worth a platform split.

## F37: does it stay

Measured today, F37 + cache (HEAD) against the cache alone, on s1:

| | AOT | wasm |
|---|---|---|
| vte-scrolling | 163 against 165 (-1.0 %, 7 repeats, 0.7 to 2 %); instructions +2.2 %, cycles level | 150 against 159 (**-5.7 %**) |
| cat | 442 against 443; instructions +6.6 % | 235 against 235 |
| uni-cjk | 415 against 426 (layout) | 285 against 311 (**-8.4 %**, every build) |
| vte-region-bottom | 923 against 826 (+12 %); instructions -32 %, cycles -11 % | 689 against 673 (+2.4 %) |
| region-top / scrolling-lines | -12 % / -13 % (layout; instructions level) | -7 % / -9 % |

With the lazy blank in both (`v6` against `c6`): AOT region-bottom 1183 against
832 (**+42 %**, the blank had been hiding the rotation's cost), region-top 1095
against 1103, scrolling-lines 1164 against 1179, scrolling 156 against 157,
cjk 421 against 448 (layout); wasm region-bottom 767 against 768 (**0**),
region-top 679 against 664, lines 793 against 787, scrolling 149 against 147,
cat 242 against 241, **cjk 282 against 306 (-8 %)**.

Can the loss be won back?

- **AOT instructions: yes.** v3 returns `vte-scrolling` to the cache-only build's
  count (1214.8 against 1216.2 M). `cat`'s +6 % is the history filling (`_put`,
  the growth branch of `scrollUp`, about 1.3 % and 1.5 % of the instructions
  each); it is paid for the first 10 000 lines of a terminal, not per line
  (the steady rows cost 9.5 instructions per line more, which v3 takes back). The
  one-line change to growth by block copy (v5) did not move it.
- **wasm: not by the rows.** The extra dependent load and two bounds checks per
  scroll (about 1 ns of the 20 ns a one-character line takes) is the
  `vte-scrolling` loss, and the pragma that removes the checks is VM-only. The
  `uni-cjk` loss (8 %, the same in every build and with or without v2) is
  **not** in the rows: the load runs in `fillRun` (60 % of the AOT cycles) and
  `_printUtf8`, which read a row once per line, and I did not find the cause
  (the build with the pre-F37 `_Rows` reads 306 to 311 MB/s, with F37 282 to
  285; a different inlining or tiering decision of V8 in the print loop is my
  suspicion, not a finding). It needs a look at the wasm of `fillRun` with and
  without F37, which the text slice (`termcore-gap-text`) is in a position to do.

My read for the decision: **on AOT F37 pays** (region-bottom +12 % today, +42 %
once the blank is lazy; the loss on `vte-scrolling` is a code-layout-sized 1 %
and its instructions come back with v3). **On wasm it does not**: it buys +0 to
+2 % on region-bottom (the pre-F37 `setRange` of references already moved the
rows there) and costs -6 % on `vte-scrolling` and -8 % on `uni-cjk`. Options:
(a) keep F37 as it is, after v3 and v2; (b) keep it for the VM and give
dart2wasm the reference ring again, behind a conditional import of `_Rows`
(+6 % and +9 % on those two loads on wasm, one more implementation to keep
equal; `row_cache_test`'s oracle already compares a ring against a list of rows,
so the second implementation has its test); (c) drop F37 and keep the cache,
which gives up the AOT region gain (826 against 923, or 832 against 1183 with the
lazy blank). I recommend (a) now and (b) only if the wasm `uni-cjk` loss cannot be
found and removed in the text slice.

**Settled by `termcore-f37-wasm-loss` (`termcore-f37-wasm.md`): (a).** The
wasm `uni-cjk` (and region-top) loss is where V8's scavenges fall in this
protocol (a fresh terminal each round): best of 15 rounds and runs with the
history already full are level, and with the history full F37 retires fewer
or equal instructions on every load but `vte-scrolling`, whose wasm loss is
real and about 4 % (cycles, not the bounds checks). F37 is not a net loss on
wasm, and (b) is not taken.

## Port slices

In the order I would do them. Gains are against HEAD, AOT / wasm, from the
tables above; AOT times are one layout each, so quote the instructions with
them.

1. **Lazy blank of recycled lines (v2).** With slices 2 and 3 (v6 together):
   region-bottom +28 % / +12 %, region-top +12 % / +20 %, scrolling-lines
   +12 % / +17 % (cycles -22 %, -8 %, -11 %); costs `vte-scrolling` -5 % / -2 % (+1.4 % instructions). Tests
   to add: every accessor of a line cleared lazily (`words`, `glyphAt`,
   `styleAt`, `erase`, `resize`, `reflow`, `text`, `contentWidth`, paint) against
   an eagerly cleared line; the print loop over a stale line starting at a
   column other than 0, covering all, part and none of the stale extent; `xdump`
   with `lazyMin = 0` (done: identical) and `xdump2`. `wasm_alloc`'s budgets
   must be run (no allocation was added, not measured under wasm). Keep the
   second field; do not take the negative-`used` form. About 120 lines.
2. **Unchecked steady-state read (v3).** `vte-scrolling` -2.2 % instructions on
   AOT (back to the cache-only count), time level. Five lines. Do it with 1.
3. **One `setRange` for the one-row rotation (v1).** Region-bottom -3 %
   instructions, a measured 3.9 ns per rotation, time within noise. Ten lines.
4. **A look at the wasm `uni-cjk` and `vte-scrolling` loss of F37**: done
   (`termcore-f37-wasm.md`), no slice: the `uni-cjk` loss is the protocol's GC
   phase, `vte-scrolling`'s 4 % does not pay a second ring.
5. **Not worth doing:** FFI (level with `setRange`, against by cost), the
   outside rotation (v7: no gain, -7 % on wasm for a middle region), growth by
   block copy (v5, no effect), a separate rows ring and history ring (its only
   gain was the rotation, which v7 showed is not on the critical path).

What the rows cannot do: with the blank lazy and the rotation as one call,
`vte-region-bottom` reaches 1180 to 1230 MB/s on AOT against Ghostty's 2217
(`copyAscii` is then 54 % of the cycles). The remaining gap is the byte path
(`copyAscii` alone takes about 0.45 ns per ASCII byte at v6, which is Ghostty's
whole cost per byte), which is `termcore-gap-text`'s.

## Honest notes

- AOT times of the candidates are single builds; the layout swing is up to
  +15 % on unchanged code (HEAD against the cache-only build, same
  instructions). The padding did not sample layouts (above).
- Two of the 63 AOT runs of the seven-build comparison read 100 to 200 MB/s low
  while another agent's job ran on s1 (p99 3 ms); medians drop them. Sibling CPU
  7: 0 % busy except one run at 3 %.
- The wasm per-function profile was not available (the module is stripped), so
  the wasm findings are by variant timing only.
- The wasm `uni-cjk` loss of F37 is unexplained.
- `wasm_alloc` and the `bench` frame benchmark were not run: nothing here is a
  port, and the loads are the terminal-core ones.
- Per-op micro numbers were taken on s1 (CPU 15, under the lock); the local
  ones I took first differ by a factor of 1.5 to 3 and are not used.
- Files: `~/Projects/dart/my/twk-termbench/gap-rows/micro/` (micro benchmarks,
  `xdump2.dart`, `patches/`), results in `~/twk-dn/termcore-gap-rows/` on s1
  (`q-*.out`, `qa-*.out`, `lay.py`, `sum2.py`).

## Ported

Slices 1 to 3 (v6: lazy blank of a recycled line, unchecked steady-state row
read, one `setRange` for the one-row rotation) landed in `twk_term`
(`buffer.dart`, `emulator.dart`; task `termcore-port-rows-lazy`), onto
`d1459f1f` (the text-wide slice): the prototype's `a3f5310a` applied without
change. Tests: `test/lazy_blank_test.dart` (81 tests: every reader of a line
cleared lazily, read first, in four ways of clearing; text printed over a stale
extent from column 0 covering 1, 7, 16, 17, 39 and 40 of 40 columns; from
another column; `TerminalLine` alone). They run in one `feed` or on a line
cleared after it, because in debug mode a `feed` ends with the invariants
check, which reads every line and so writes the stale blanks out. Planted
faults, each failing the tests: the settle skipped (78 failures), the tail
blank of the print loop skipped (21), a stale extent 4 columns short (57),
`wordsFrom` settling only from column 6 (1). `xdump` (1000 seeds), `xdump1`
(600) and `xdump2` (1500, width 20 to 69) of the port identical to the base,
and again with `lazyMin = 0` (every cleared line lazy, every new line stale).

Measured on s1 (Ryzen 7 8745HS, `flock ~/twk-dn/timing.lock`, CPU 15,
`time 15`, medians of 5 alternating runs, base `d1459f1f`):

| load | AOT base | AOT port | x | wasm base | wasm port | x |
|---|---|---|---|---|---|---|
| vte-region-bottom | 925 | 1398 | 1.51 | 688 | 776 | 1.13 |
| vte-region-top | 973 | 1307 | 1.34 | 630 | 621 | 0.99 |
| vte-scrolling-lines | 1037 | 1397 | 1.35 | 702 | 676 | 0.96 |
| vte-scrolling | 165.3 | 154.2 | 0.93 | 147.6 | 147.3 | 1.00 |
| cat | 425 | 429 | 1.01 | 233 | 236 | 1.01 |
| uni-cjk | 799 | 789 | 0.99 | 527 | 520 | 0.99 |

Instructions:u and cycles:u per round (AOT, `time 6` minus `time 1`): region-bottom
172.1 to 163.9 M (-4.8 %), cycles -34 %; region-top 175.3 to 172.4 (-1.6 %),
cycles -26 %; scrolling-lines 164.0 to 160.9 (-1.9 %), cycles -25 %;
vte-scrolling 1242.7 to 1232.0 (-0.9 %) with cycles +9.5 %. Across the other
loads instructions are +0 to +2.1 % (frames-tree-all +2.1 %, frames-wrap
+1.9 %, color +1.1 %, cat +0.6 %) and the times within 3 % but
vte-medium-cells (1.05, instructions +0.4 %: layout).

What differs from the prototype's table: on AOT the gain is larger than
measured then (the AOT times are one layout each), and on wasm
`region-top` and `scrolling-lines` show no gain today (0.99, 0.96), where
the prototype read +20 and +17 %. The prototype's `a3f5310a` built and timed
the same day, beside the port, reads the same as the port on wasm (region-top
631, lines 675, bottom 764, scrolling 149, against the port's 625, 676, 774,
147), so the port is the prototype and what moved is the base: today's
`d1459f1f` base reads 630 and 702 on those two against 589 and 651 in the
tables above. `vte-scrolling` costs the 5 to 7 % on AOT that was predicted
(time and cycles; instructions go down).

## vte-scrolling after the lazy blank (termcore-scrolling-cycles)

`vte-scrolling` (`y\r\n` over and over: one character a line, the whole of it
one `_printAscii` call per chunk, which scrolls at every line feed) lost 7 % at
the port of the lazy blank with instructions level. Is it real, where do the
cycles go, can they come back. s1, CPU 15 under the timing lock, AOT `tb_vm`,
`perf stat :u`, `time 6` minus `time 1`; builds of three trees,
`d1459f1f` (before), `9e623f3c` (the port) and `b854f5e0` (HEAD), the
`twk_term` sources of each on one harness.

### It is real, and it was the shape of `_printAscii`, not where it sits

Cycles (M, five rounds), eight builds of each with a dead function of 0 to 11
statements before `TerminalLine` (`termcore-layout.md`'s method):

| tree | cycles, min to median to max | MB/s | instructions |
|---|---|---|---|
| `d1459f1f` (before) | 1176 to **1190** to 1212 | 161.1 to 163.8 | 6213 M |
| `9e623f3c` (the port) | 1272 to **1283** to 1299 | 152.0 to 154.3 | 6160 M |
| `b854f5e0` (HEAD) | 1208 to **1217** to 1229 | 159.2 to 161.5 | 5881 M |

The port is +7.8 % cycles in every one of the eight builds, the ranges do not
touch; HEAD (the cursor and one-character ports since) has taken most of it
back, +2.3 % cycles and -1.2 % MB/s against the before, on 5 % fewer
instructions. Counters, one run each, before / port / HEAD (M, five rounds):
cycles 1186 / 1290 / 1224, `de_no_dispatch_per_slot.no_ops_from_frontend`
**95 / 160 / 150**, `ls_stlf` 67 / 64 / 70, `ls_bad_status2.stli_other` 25 / 25 /
38, branch mispredictions 0 in all, op cache misses 0.8 to 0.9, L1i misses
0.4 to 0.5. Instructions retire at 5.2 a cycle: a front end of 6 wide that
starves, and every instruction counts. `perf record` of
`dart compile aot-snapshot` builds (they keep function symbols): `_printAscii`
61.5 / 64.7 / 60.3 % of the cycles, `_scrollUp` 22.1 / 20.1 / 25.8,
`_Rows.scrollUp` 9.2 / 9.2 / 7.9, `TerminalLine.clear` 4.3 / 3.0 / 2.9. All of
the port's 104 M extra cycles are in `_printAscii` (728 to 834 M); in the port
one spot stands out where the before is diffuse, `line.wrote(x)` (the load of
`used` and the compare 6.8 % of the function, the `stale` check after it 3.7 %),
the extra work of a line that cannot be stale.

The pads before `TerminalLine` do not move a loop inside `_printAscii` (a
function starts on an aligned address, so they are repeats of one layout, as
the section above found). What does sample the layouts of a function is code
before its loop: K dead stores (`if (w < 0) { _x += 1; _y += 2; ... }`) at the
top of `_printAscii`. With seven of those and the build without, the
instruction counts of `vte-medium-cells` are equal in all (3351.6 to 3354.8 M)
and its MB/s swings 235 to 250 (cycles 777 to 841 M, 8 %), so on that load a
change anywhere in `_printAscii` is a draw of layout, and the table below is
over eight such layouts for each tree.

### The fix: CR LF in one turn of the loop

Most of the instructions of this load are the loop's per-iteration overhead
(a control byte takes the whole turn: `i < end`, the read, the range checks,
`fresh`, the loop back), 100 and more instructions a line for each of CR and
LF. A CR followed by an LF in the same chunk, which is how a terminal's output
ends its lines, now does both in one turn (`emulator.dart`, the control branch
of `_printAscii`): the CR's `_x = 0`, and if the next byte is the LF the LF's
scroll or step down. A CR alone, a LF alone, and a pair split by the chunk's
end go the way they did. No cell, row or ring code changed: the lazy blank,
the row hand-over and the region paths are untouched.

`vte-scrolling`, AOT, eight layouts each (the in-function pads), cycles M and
MB/s, min to median to max:

| | HEAD | CR LF in one turn |
|---|---|---|
| cycles | 1209 to **1216** to 1242 | 1148 to **1170** to 1203 (-3.8 %) |
| MB/s | 158.5 to **160.8** to 161.2 | 164.1 to **166.2** to 168.7 (+3.4 %) |
| instructions | 5880.6 M | 5461.1 M (-7.1 %) |

Against the before-the-lazy-blank tree (1190 M, 162.4 MB/s), it is 1.7 %
faster; the loss is won back. The first form (a flag set in the CR branch, the
LF code shared) reads the same on cycles (1175 M, -4 % against HEAD in eight
pads) with 5587 M instructions; the form kept has fewer.

The other loads, AOT, four layouts (`vte-region-bottom`, `-top`,
`vte-scrolling-lines`, `cat`), cycles M HEAD then CR LF: region-bottom 140.2 to
142.9 then 138.2 to 139.5 (instructions 706.1 to 695.7 M, -1.5 %), region-top
155.2 to 159.3 then 153.6 to 157.5 (748.7 to 738.3, -1.4 %), scrolling-lines
146.1 to 148.1 then 143.5 to 147.7 (691.0 to 680.6, -1.5 %), cat 106.6 to 109.8
then 104.9 to 110.5 (292.1 to 283.4, -3.0 %): the region loads keep the lazy
blank's gain and gain a little more. Sixteen other loads (`color`, `uni-*`,
`vte-dense-cells`, `vte-light-cells`, `vte-cursor-motion`, every `frames-*`):
instructions equal within 0.2 % (frames-spinner -1.5 % of 6.7 M, frames-shift
+0.17 %), cycles within the layout's swing. wasm (`-O2`, node 26, three runs,
the GC-phase caveat of `termcore-f37-wasm.md`): `vte-scrolling` 156.1 / 150.9 /
148.6 against 150.6 / 154.9 / 149.9 MB/s (level), `uni-cjk` level, `cat`,
`vte-region-bottom` and `vte-scrolling-lines` higher (230 to 313 against 245 to
338, 748 to 751 against 775 to 785, 692 to 779 against 709 to 807).

### What was not found

The 2.3 % that HEAD still lost was not one instruction. `ls_bad_status2.stli_other`
(a load blocked by an earlier store it cannot forward from) rose 25 to 38 M
between the before and HEAD, concentrated at the ring read of
`_Rows.scrollUp` and the `fresh._w` load that follows it in `_scrollUp`; I did
not find the store that blocks them, and the change above does not depend on it.
Not measured: `bench` (the frame benchmark; the emulator is not in its path).

### Checks

`xdump` (1000 seeds), `xdump1` (600) and `xdump2` (1500, width 20 to 69) of the
change identical to HEAD's. `lazy_blank_test.dart` gains the group "CR LF in
one chunk is a CR then an LF" (40 tests: a stream of CR LF, CR CR LF, LF CR LF
and a CR at the end, from the top row, the bottom row, the bottom of a region,
inside a region, below it, in new line mode, with a pending wrap and with
autowrap off, in one chunk against a byte a time, comparing the cursor,
scrollback length and every row's text, wrapped flag and used extent). Faults
planted in the pair path: the LF not applied (34 fail), the pending wrap not
cleared (2 fail).
