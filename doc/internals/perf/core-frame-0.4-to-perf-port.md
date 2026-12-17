# The frame benchmark: 0.4.0 against this branch, on a quiet machine

Task `core-bench-quiet`. Every core slice of `perf-port` (the scroll-run
hash, the diff and fill helpers, the text scan, the packed surface
([surface-packed-cells.md](surface-packed-cells.md)), the ambiguous-width
fix, the memory cuts of [widget-memory.md](widget-memory.md)) was judged by
`instructions:u` while s1 was loaded. This page is the one measurement of
the whole branch against release 0.4.0 with nothing else running, so the
times count. Doc only; nothing in `packages/` changed.

## Method

- Baseline `50493038` (the merge of 0.4.0), after: `8fa1c964` (HEAD of
  `perf-port`, clean `git archive` plus its `.git`). The bench builds the
  baseline from its own tree (its core sat in `packages/twk_core` already),
  so `50493038` built as it is.
- s1 (Ryzen 7 8745HS), Dart 3.14.1, AOT, 200 x 60, 5 rounds,
  `BENCH_CPU=15 BENCH_BASELINE=50493038 dart run tool/xtask.dart bench`,
  three runs one after another, nothing else on the machine 
  other agents were stopped; nothing of mine ran beside a bench).
  Judge and columns: CONTRIBUTING.md and `tool/bench_judge.dart`.
- Each cell is the **median of the three runs**. `cycles` is the report's
  ratio HEAD / 0.4.0 (the report prints no absolute cycles), also the
  median. Bytes per frame are identical in all runs and in both builds.

## Machine state, per run

| run | pinned core | sibling (CPU 7) busy | load average (start, end of run) | verdict |
|---|---|---|---|---|
| 1 | 15 | up to 0.1 % | 0.28 -> 1.05 (0.06 idle before) | no more bytes, no more instructions, none slower |
| 2 | 15 | up to 0.1 % | 0.97 -> 1.00 | same |
| 3 | 15 | up to 0.0 % | 1.00 -> 1.03 | same |

The sibling was idle in all three (limit 5 %), so no run was repeated; the
load of about 1 is the benchmark itself. Spread inside a run is 0 to 4 %
(the column `±` of the report; `dash` 4 %, `img-sixel` 4 %, the rest 3 % or
less); the three runs' times of one scenario agree within 2 %.

## Result

Time and `instructions:u` per frame, 0.4.0 against HEAD. `decided by` is
`ok (instructions)` for every scenario in every run: nothing slower, no
`layout` case, no scenario with more bytes or more instructions.

| scenario | µs 0.4.0 | µs HEAD | time | instr 0.4.0 | instr HEAD | instr | cycles | B/frame | decided by |
|---|---|---|---|---|---|---|---|---|---|
| idle | 0.27 | 0.25 | ×0.93 | 6819 | 6803 | ×0.998 | ×0.93 | 0.0 | ok (instructions) |
| spinner | 1.08 | 1.02 | ×0.94 | 19812 | 17815 | ×0.899 | ×0.90 | 15.3 | ok (instructions) |
| typing | 2.14 | 1.61 | ×0.75 | 49290 | 33078 | ×0.671 | ×0.74 | 17.3 | ok (instructions) |
| log-line | 4.67 | 4.12 | ×0.88 | 69824 | 55386 | ×0.793 | ×0.88 | 202.6 | ok (instructions) |
| log-bar | 6.74 | 5.72 | ×0.85 | 102482 | 84817 | ×0.828 | ×0.85 | 257.6 | ok (instructions) |
| repaint-all | 25 | 16.5 | ×0.66 | 627174 | 358683 | ×0.572 | ×0.67 | 15.3 | ok (instructions) |
| full-frame | 42.4 | 34.3 | ×0.81 | 1038358 | 779328 | ×0.751 | ×0.81 | 5939.8 | ok (instructions) |
| tree | 1.56 | 1.45 | ×0.93 | 34732 | 31712 | ×0.913 | ×0.94 | 50.1 | ok (instructions) |
| tree-all | 160 | 141 | ×0.88 | 3730199 | 3065025 | ×0.822 | ×0.88 | 2618.9 | ok (instructions) |
| wrap | 18.7 | 16.9 | ×0.90 | 407659 | 324009 | ×0.795 | ×0.90 | 309.6 | ok (instructions) |
| wrap-plain | 55.2 | 49.6 | ×0.90 | 1469478 | 1082162 | ×0.736 | ×0.90 | 309.6 | ok (instructions) |
| shift | 367 | 326 | ×0.89 | 9525915 | 7500809 | ×0.787 | ×0.89 | 1229.0 | ok (instructions) |
| shift-plain | 366 | 326 | ×0.89 | 9516638 | 7483907 | ×0.786 | ×0.89 | 1229.0 | ok (instructions) |
| ellipsis | 46 | 41.2 | ×0.90 | 1198981 | 883395 | ×0.737 | ×0.90 | 307.6 | ok (instructions) |
| ellipsis-dots | 46 | 41.1 | ×0.89 | 1198611 | 883164 | ×0.737 | ×0.89 | 307.5 | ok (instructions) |
| wrap-ambig | 63.2 | 61.5 | ×0.97 | 1717098 | 1316840 | ×0.767 | ×0.98 | 574.0 | ok (instructions) |
| ellip-ambig | 45.9 | 44.5 | ×0.97 | 1207197 | 922791 | ×0.764 | ×0.97 | 399.0 | ok (instructions) |
| wrap-bidi | 73.1 | 63.3 | ×0.87 | 1900992 | 1487995 | ×0.783 | ×0.87 | 563.4 | ok (instructions) |
| tint | 59.3 | 40.8 | ×0.69 | 1741398 | 1105001 | ×0.635 | ×0.69 | 270.3 | ok (instructions) |
| pens | 43.3 | 39 | ×0.90 | 1212668 | 903243 | ×0.745 | ×0.90 | 335.6 | ok (instructions) |
| layout-40k | 461 | 296 | ×0.64 | 10068589 | 5038003 | ×0.500 | ×0.63 | 4.3 | ok (instructions) |
| layout-160k | 2250 | 1570 | ×0.70 | 36758214 | 17665131 | ×0.481 | ×0.62 | 4.3 | ok (instructions) |
| rewrap | 321 | 225 | ×0.70 | 7181709 | 4179529 | ×0.582 | ×0.70 | 8519.0 | ok (instructions) |
| long-line-cut | 5.6 | 4.74 | ×0.85 | 104060 | 79462 | ×0.764 | ×0.84 | 4.4 | ok (instructions) |
| mixed-visual | 612 | 595 | ×0.97 | 15525628 | 14729108 | ×0.949 | ×0.97 | 4.3 | ok (instructions) |
| type-40k | 88.2 | 78.1 | ×0.89 | 1911252 | 1507102 | ×0.789 | ×0.89 | 134.5 | ok (instructions) |
| log-visual | 272 | 235 | ×0.86 | 6986688 | 5692800 | ×0.815 | ×0.87 | 4.3 | ok (instructions) |
| list-scroll | 7.36 | 6.3 | ×0.86 | 86819 | 73051 | ×0.841 | ×0.86 | 137.1 | ok (instructions) |
| keys | 50.7 | 48.6 | ×0.96 | 1251674 | 1252073 | ×1.000 | ×0.96 | - | ok (instructions) |
| dash | 65.1 | 51.8 | ×0.80 | 1577602 | 1070530 | ×0.679 | ×0.80 | 419.1 | ok (instructions) |
| dash-rows | 55.2 | 42.2 | ×0.76 | 1352007 | 860870 | ×0.637 | ×0.77 | 304.4 | ok (instructions) |
| dash-one | 6.67 | 6.24 | ×0.94 | 141824 | 127160 | ×0.897 | ×0.93 | 18.3 | ok (instructions) |
| dash-bd | 66.9 | 55 | ×0.82 | 1586482 | 1151406 | ×0.726 | ×0.83 | 419.1 | ok (instructions) |
| img-kitty-anim | 1.76 | 1.66 | ×0.94 | 41838 | 40091 | ×0.958 | ×0.95 | 10.4 | ok (instructions) |
| img-kitty | 8.21 | 7.04 | ×0.86 | 218318 | 181223 | ×0.830 | ×0.86 | 2851.9 | ok (instructions) |
| img-sixel | 7.48 | 6.56 | ×0.88 | 182848 | 155809 | ×0.852 | ×0.88 | 32440.1 | ok (instructions) |
| img-blocks | 22 | 19.6 | ×0.89 | 555875 | 480090 | ×0.864 | ×0.89 | 17532.7 | ok (instructions) |

Reading it:

- Every scenario is faster, none slower. Times: 0.64 to 0.97 of 0.4.0's;
  the largest wins are the paragraph layout (`layout-40k` x0.64,
  `layout-160k` x0.70, `rewrap` x0.70: the text scan), `tint` x0.69 and
  `repaint-all` x0.66 (the diff and fill helpers, the packed surface),
  `typing` x0.75.
- Instructions fall further than times (`layout-160k` x0.48 in
  instructions, x0.70 in time; `repaint-all` x0.57 against x0.66): what is
  left is memory-bound, and cycles follow time, not instructions.
- Smallest changes: `idle` (6 819 -> 6 803), `keys` (the input decoder,
  untouched by the branch: instructions x1.000, time x0.96, which is what a
  placement change alone looks like), `mixed-visual` x0.97 (the bidi and
  emoji path the slices did not touch), `wrap-ambig` and `ellip-ambig`
  x0.97.
- Bytes per frame are equal in every scenario: the branch changes the cost
  of producing the same output, not the output.

## Widget memory

Same machine, run after the benchmarks and never beside one:
`taskset -c 15 dart run tool/alloc/bin/alloc_memory.dart`, JIT, 120 x 50,
the heap by class as [widget-memory.md](widget-memory.md) describes it.
0.4.0 has no `alloc_memory`, so its tree (`git archive 50493038`) was run
with HEAD's `tool/alloc` copied over it; HEAD is a clean `git archive`
of its own. One target per process. `copies:KIND` is 1000 rows of the
kind in a scroll view; retained is a row's cost less the empty floor, the
Text of the row included.

| row | retained, 0.4.0 | retained, HEAD | ratio | elements per row, 0.4.0 -> HEAD | render objects per row |
|---|---|---|---|---|---|
| `Text` | 2 524 B | 1 962 B | x0.78 | 1 -> 1 | 1 -> 1 |
| `Button` | 15 406 B | 6 962 B | x0.45 | 19 -> 6 | 7 -> 3 |
| `Checkbox` | 12 558 B | 6 024 B | x0.48 | 15 -> 5 | 4 -> 2 |
| `TextField` | 19 081 B | 9 047 B | x0.47 | 24 -> 12 | 5 -> 2 |
| `Switch` | 14 252 B | 7 511 B | x0.53 | 16 -> 6 | 4 -> 2 |

The gallery (`gallery:*`, 155 pages, each against the heap just before it,
all in one process, the first Text of the process taken off by the default
warm-up): the **median page** keeps 597.0 KB of Dart heap on 0.4.0 and
560.8 KB on HEAD (x0.94), with 118 -> 110 elements and 48 -> 46 render
objects; the median resident-set growth of a page is 748 KB -> 624 KB.
A page is mostly the gallery's own shell, which is why it moves less than
a single control does; the sum over all pages is 100.5 MB -> 95.8 MB.

Per-row figures are JIT heap, as in the survey; they were not repeated
(the heap by class is deterministic to a few bytes between runs).

## What was and was not measured

- JIT heap, not AOT resident set, for memory (the survey's table of RSS
  per row was not redone).
- `cycles` is a ratio only; absolute `cycles:u` and L1i misses are in the
  per-run reports, not reproduced here.
- A time loss over equal instructions (`layout`) did not occur.
