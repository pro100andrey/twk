# twk_term: the cursor's row and rows as indices into a pool (F37)

Task `termcore-row-cache`. Prototype: `twk-termbench/twk-proto`, branch
`packed`, commits `cac6574`, `199a66b`, `c151743` (F37); the research is
`~/Desktop/report-termcore-row-ring.md`. Base: `de652ce2`, the tree after the
conformance fixes (a pending wrap set with autowrap off, a wide glyph at the
last column dropped).

## What landed

1. **The cursor's row from a line feed.** `TerminalEmulator._printAscii`
   keeps the cursor's row in a local, `row`. A line feed at the bottom margin
   hands it over: `_scrollUp` now returns the row now last in the margins (the
   one it blanked, which the whole-screen scroll already holds), so the text
   after the line feed does not read `_screen.lines[_y]` (screen, rows, ring,
   `_zero`, element). It is set where the loop moves the cursor to a row it
   knows (a line feed that scrolls) and forgotten where it may have moved
   (`_y++`, a wrap, text through `_printText`); it lives in one call of the
   loop, so a screen switch, a resize, a reset or a rotation made by anything
   else cannot leave it stale. The version counter of the task text was not
   needed: nothing outside the loop holds the row.
2. **Rows as indices into a pool (F37).** `_Rows` is an `Int32List` ring of
   indices into a pool of lines, with a free list. Region scrolls, IL/DL and
   SD are one rotation of k rows (`rotateUp`, `rotateDown`): `setRange` of ints
   (memmove, no write barrier per row) and, for a one-row turn of under 16 rows,
   a loop; a piece wrapping round the end of the ring goes through a static
   scratch array. `_Rows.[]` reads unchecked (`vm:unsafe:no-bounds-checks`,
   VM only); the guarantee is in its comment and `line()` and `scrollbackLine()`
   check their index for real (a `RangeError`; before, a row off the screen
   read a history line or threw from a null check). `scrollUp` itself does not
   carry the pragma (unlike the prototype): a large function.

The public API is unchanged, so there is no CHANGELOG line.

## Method

s1 (AMD Ryzen 7 8745HS), `flock ~/twk-dn/timing.lock`, CPU 15 (sibling 7),
`time 15`, three runs per variant, alternating in the order base, cache,
F37, F37 + cache (the step 1 comparison was first run with base and cache
alone, 3 runs each, and agreed with these). Load average at the start of the runs 1.1 to 1.6
(the runs themselves; nothing else was on s1), the sibling CPU 7 idle
(0 % busy) in all 12 runs, so the times count. AOT is `tb_vm`, wasm is
dart2wasm `-O2` under node 26.15. Instructions and cycles (`perf stat
instructions:u,cycles:u`, `time 6` minus `time 1`, over five rounds) on the
same CPU. Variants:

- **base**: the tree at `de652ce2`.
- **cache**: base plus 1 (step 1 alone).
- **F37**: base plus 2, without the cache.
- **F37 + cache**: both (what landed).

## Results

Throughput in MB/s (median of 3 runs, AOT range in brackets), vs base.

| load | base AOT | cache AOT | F37 AOT | F37+cache AOT | base wasm | cache wasm | F37 wasm | F37+cache wasm |
|---|---|---|---|---|---|---|---|---|
| vte-scrolling | 163.5 (163-164) | 167.8 (165-169) | 153.3 (152-153) | 165.4 (164-166) | 143.2 | 160.3 | 130.7 | 151.8 (121-154) |
| vte-region-bottom | 825.7 | 748.5 | 1038.8 (924-1041) | 1049.9 | 692.5 | 668.6 | 691.3 | 687.9 |
| vte-region-top | 1117 | 971 | 1085 | 1112 | 654 | 637 | 624 | 632 |
| vte-scrolling-lines | 1189 | 1055 | 1135 | 1179 | 712 | 708 | 702 | 692 |
| cat | 442 | 447 | 414 | 426 | 231 | 227 | 208 | 231 |
| uni-cjk | 440 | 427 | 477 | 479 | 309 | 310 | 298 | 294 |
| uni-emoji | 360 | 339 | 360 | 361 | 271 | 271 | 267 | 272 |
| vte-light-cells | 1674 | 1694 | 1675 | 1649 | 897 | 880 | 898 | 879 |
| vte-dense-cells | 219 | 220 | 220 | 220 | 236 | 233 | 233 | 232 |
| vte-medium-cells | 253 | 248 | 247 | 249 | 256 | 253 | 254 | 251 |
| vte-cursor-motion | 254 | 248 | 252 | 248 | 256 | 254 | 251 | 252 |
| color | 236 | 233 | 236 | 237 | 236 | 237 | 229 | 229 |

The frames loads (`frames-*`) are within 5 % in every variant.

Instructions and cycles per round (millions), the changed path:

| load | base instr | cycles | cache instr | cycles | F37 instr | cycles | F37+cache instr | cycles |
|---|---|---|---|---|---|---|---|---|
| vte-scrolling | 1235.8 | 243.2 | 1216.2 | 237.7 | 1262.2 | 257.8 | 1242.7 | 242.9 |
| vte-region-bottom | 254.8 | 47.7 | 255.5 | 52.0 | 172.4 | 37.7 | 172.1 | 37.5 |
| vte-region-top | 173.6 | 36.4 | 174.3 | 41.5 | 175.5 | 36.9 | 175.3 | 36.0 |
| vte-scrolling-lines | 162.3 | 34.5 | 162.0 | 38.5 | 164.3 | 35.2 | 164.0 | 34.2 |
| cat | 57.9 | 20.7 | 57.7 | 20.0 | 61.7 | 23.2 | 61.5 | 21.4 |
| vte-medium-cells | 663.2 | 156.9 | 667.4 | 157.9 | 662.4 | 156.6 | 666.5 | 157.1 |
| frames-list-scroll | 3.957 | 1.125 | 3.978 | 1.102 | 3.867 | 1.133 | 3.876 | 1.151 |

### Reading

- **Step 1 alone** takes 1.6 % of the instructions and 2.3 % of the cycles
  off vte-scrolling (the load of one-character lines): AOT +2.6 %, wasm
  +12 % (160 against 143 in all three runs). Everything else moves by under 1 %
  in instructions. The 10 to 13 % AOT losses of region-top, region-bottom
  and scrolling-lines in the cache build are layout: their instructions are
  the base's, their cycles +10 to +15 % (region-bottom 47.7 to 52.0 M,
  region-top 36.4 to 41.5 M), which this harness is known for (FLEET.md); the
  F37 + cache build puts them back (36.0 M and 34.2 M).
- **F37 alone** reproduces the prototype: region-bottom +26 % AOT (instructions
  -32 %, cycles -21 %), vte-scrolling -6 % AOT (instructions +2.1 %, cycles
  +6 %) and -9 % wasm, consistently in all three runs.
- **F37 + cache** keeps region-bottom's gain on AOT (+27 %, 1050 against 826)
  and gives vte-scrolling back: AOT +1.2 % against base (instructions +0.6 %,
  cycles -0.1 %), wasm +6 % against base (152 against 143; one of the three
  wasm runs read 121, an outlier of the wasm timer, the other two 154 and 152).
  Against step 1 alone it is 1.4 % lower on AOT (within the runs' ranges,
  165 against 168) and 5 % lower on wasm.
- **region-bottom on wasm does not gain** (688 against 692): the base already
  had the `setRange` move of references there (`_wasm`, the former
  `moveUp`), so the 12 % the prototype measured against its F36 is not
  available; the instruction count under wasm is not measured here.
- **cat** costs 6 % more instructions (the pool grows and `_put` while the
  history fills), 3 % less AOT time, wasm level with base.
- Layout noise: uni-cjk +9 % AOT in both F37 builds with instructions within
  0.4 % of base, and region-top, region-bottom, scrolling-lines in the cache
  build, are not claimed as changes.

## Decision

F37 is adopted together with the cursor-row cache. By the task's rule,
vte-scrolling is not below the build the task started from on AOT (+1.2 %) or
wasm (+6 %), and region-bottom keeps its gain on AOT (+27 %, instructions
-32 %). What it does not do is keep all of step 1's scrolling gain: against
the cache alone F37 costs vte-scrolling 1.4 % (AOT) and 5 % (wasm), in
exchange for region-bottom +40 % on AOT against the cache build (+27 % against
base), IL/DL/SU/SD of k rows in one rotation, and 32 % fewer instructions on
a region scroll. Under wasm F37 read as a small net loss against the cache
alone and a win against base; the rows' reads stay checked there (the pragma
is VM only), which is the difference to AOT.

Corrected by `termcore-f37-wasm-loss` (`termcore-f37-wasm.md`): under wasm
the losses of uni-cjk (-8 %) and region-top (-5 %) beside the cache-only
build are where V8's scavenges fall in this protocol (a fresh terminal each
round, 12 MB of lines): best of 15 rounds and runs with the history already
full are level, and with the history full F37 retires fewer or equal
instructions on every load but vte-scrolling. vte-scrolling's wasm loss is
real and about 4 % (best of 15), cycles not instructions, and not the bounds
checks. F37 is not a net loss under wasm; no wasm-only ring is kept. Judge
wasm by best of rounds beside the median.

## Checks

- `xdump` (1000 seeds, width >= 2) and `xdump1` (600 seeds, width >= 1):
  identical to the base, byte for byte (80000 and 48000 lines).
- `test/row_cache_test.dart`: every margin pair on a 7-row alternate
  screen, SU/SD/IL/DL with every k from 1 to 8, the ring turned 0, 1, 3, 6
  and 9 places before (wrap round the end of the ring included), against a
  list of rows, with the emulator's invariants after each; the primary screen
  with a full history; a rotation keeps the line objects; `line()` and
  `scrollbackLine()` refuse an index off their range; text after line feeds
  in six margin settings on both screens against a list of rows (several lines
  in one write, so that the print loop keeps its row across line feeds); whole
  against byte by byte.
- How the tests bite (probes of the code, each restored): no `row = null`
  after `_y++` (10 of 20 fail); a wrong k in `rotateDown` (6); an unchecked
  `line()` (1); `_scrollUp` returning row 0 (9); a wrap-round index mistake
  (6); no `row = null` after a wrap (31 failures across the suites
  `row_cache`, `ring_port`, `emulator`). One probe did not bite: no
  `row = null` after `_printText` in the `fresh` branch. The row is null there
  by construction (a pending wrap cannot be set after a line feed in the
  call, and a call that starts with one has no row yet), so the reset is
  defensive, not tested.
