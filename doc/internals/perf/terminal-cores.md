# Terminal cores compared after the ports (S7)

Task `termcore-cores-doc`. This repeats the comparison of
`~/Desktop/report-termcore-bench.md` (task `termcore-bench-spike`, twk_term
0.4.0) on the branch's twk_term, after every slice of the research landed:
`termcore-row-cache`, `termcore-history-pool` (measured, not adopted),
packed cells (F35-F36), Ghostty's paths (F33-F34), and the ports of F1-F32.
The cores only: parsing and the screen's state, nothing drawn.

## Result in brief

- **Against 0.4.0** (same loads, same machine): AOT is 2.1 to 9.3 times faster
  (median 2.6), dart2wasm 1.7 to 6.1 times (median 3.2), on every one of the 22
  loads. Instructions per byte fall to a median 0.34 of 0.4.0's (0.17 to 0.58)
  on AOT. Steady-state allocation under wasm falls from 10.7 to 69 bytes per
  input byte to under 0.005 on 12 loads and under 0.5 on 21 of 22 (the exception,
  `frames-list-scroll`'s 5.7, is the scrollback still filling).
- **Against the others, AOT** is ahead of xterm.js on all 22 loads, ahead of
  kitty's core on 21 (not `frames-img-sixel`), ahead of Alacritty on 21 (not
  `vte-dense-cells`, 0.94) and ahead of Ghostty on 16. It trails Ghostty on six
  loads: `uni-cjk` 0.46, `vte-region-bottom` 0.42, `vte-light-cells` 0.55,
  `uni-emoji` 0.71, `vte-scrolling-lines` 0.79 and `vte-cursor-motion` 0.89.
  In `report-termcore-bench.md` (0.4.0, Ghostty with one page of history) it
  trailed the best native core on 20 of the 22.
- **dart2wasm** is ahead of xterm.js on all 22 loads, of Alacritty on 20, of
  kitty on 20 and of Ghostty on 13 (it trails it on plain text, wide
  characters and the scrolling loads, 0.29 to 0.8).
- **Where the gap to Ghostty is left** it is instructions (no byte SIMD in
  Dart: 49 against 13 per byte on CJK, 17 against 6.8 on light cells) and
  region moves; where we are ahead of it with more instructions (cat, 37
  against 21), it is time Ghostty spends in the kernel (below).

## Protocol

Everything in this section is the research's protocol (`twk-termbench`'s
README), unchanged. The harness stays in `~/Projects/dart/my/twk-termbench`
(on s1 `~/twk-dn/termbench`); nothing of it is checked in here. The
pieces this run added are the `rows` checkers (below), which live with the run,
and the per-load peak RSS.

### Subjects

| subject | version | how built |
|---|---|---|
| twk_term, now | `155b4753` (HEAD of `perf-port`) | AOT: `dart compile exe` (Dart 3.14.1). wasm: `dart compile wasm -O2`, run under node 26.15.0 |
| twk_term, 0.4.0 | `50493038` (the merge of 0.4.0, the research's base; its `packages/twk_term` is byte-identical to tag `twk_term-v0.4.0`, `dfc8eae4`) | same flags, its own `dart pub get` |
| libghostty-vt | Ghostty `5d1dc62` (2026-12-15), Zig 0.17.1, the build under `termbench/src/ghostty/zig-out` (ReleaseFast, as the research recorded; not rebuilt here) | `tb_ghostty.c`, gcc 16.2.1 `-O2`, **`SCROLLBACK_MAX_LINES = 10000` and `SCROLLBACK_MAX_BYTES = SIZE_MAX`** (the default byte limit, 10 000 bytes, is one page: Ghostty kept 340 to 640 rows in the first comparison) |
| alacritty_terminal | 0.26.0, rustc 1.100.1 | `--release`, `opt-level 3`, thin LTO, `codegen-units 1` |
| kitty | 0.51.1, its C core (`fast_data_types.Screen`) driven through its own Python, as kitty's tests drive it | the release build under `termbench/opt/kitty` |
| @xterm/headless | 6.0.0 under node 26.15.0 | `term._core._writeBuffer.writeSync` |

kitty's core runs headless: `Screen` fed through `test_create_write_buffer`,
`test_commit_write_buffer` and `test_parse_written_data`, its callbacks no-ops.
Its time includes three Python calls per chunk (about 1 us).

### Loads and terminal

22 loads (`workloads/*.bin` with `.idx`), the same bytes for every subject:
the `frames-*` ones are a twk frame per chunk (recorded from `tool/bench`'s
scenarios), the others are 64 KiB reads of a stream (`cat`, `color` and the
vtebench-style and Unicode loads of `gen_loads.py`, about 8 MB each). Terminal:
120 x 50, 10 000 lines of scrollback.

### History check (not assumed)

Every subject was fed every load once and asked how many scrollback rows it
holds. `rows` for Ghostty is `tb_ghostty rows LOAD...`; the others are small
checkers written for this run, in `s1:~/twk-dn/termcore-cores-doc/rows/`:
twk `scrollbackLength`, xterm.js `buffer.normal.length - 50`, Alacritty
`grid().history_size()`, kitty `historybuf.count`.

| load | twk | xterm.js | Alacritty | Ghostty | kitty |
|---|---:|---:|---:|---:|---:|
| cat, color, uni-cjk, uni-emoji, uni-mixed, vte-region-top, vte-scrolling-lines, vte-scrolling | 10 000 | 10 000 | 10 000 | 9 664 to 9 963 | 10 000 |
| frames-list-scroll | 200 | **0** | 201 | 200 | 200 |
| frames-dash, img-sixel, log-bar, spinner, tree-all, wrap-bidi | 0 | 0 | 1 | 0 | 0 |
| frames-shift, frames-wrap, the other vte-* loads | 0 | 0 | 0 | 0 | 0 |

(Ghostty keeps whole pages, so it holds a little under the limit: 9 725 on
`cat`, 9 937 on `color`.) The loads that scroll past 10 000 lines fill the
history in every subject. One difference is a behaviour, not the protocol:
`frames-list-scroll` scrolls a region, and xterm.js does not push the lines a
region scroll pushes off into its scrollback (its history stays 0), where the
other five do. Its allocation and time on that load are therefore for less work.

### Measurements

- **Time.** `time 15`: 15 rounds after one warm-up round, each round a new
  terminal fed every chunk; MB/s by the median round. Each cell below is the
  **median of three runs, alternating**: three sets, each running the eight
  builds one after the other (set 2 in the reverse order), CPU 15 under
  `flock ~/twk-dn/timing.lock`. Frames loads' MB/s includes making a terminal
  with 10 000 lines, so for them read the per-frame table too.
- **Instructions.** `perf stat -e instructions:u` of `time 6` minus `time 1`,
  over five rounds, divided by the load's bytes, on CPU 15. Wasm and xterm.js
  count node's whole user side (the V8 JIT warms during the warm-up, which
  cancels in the difference).
- **Allocation, per input byte, steady state.** One terminal fed the load once
  (history filled), then once more, counted. Natives: a counting allocator
  (Ghostty: only its `GhosttyAllocator`, so its page memory, mapped by
  `page_allocator`, is not seen; Alacritty: a `GlobalAlloc`; kitty: an
  `LD_PRELOAD` malloc shim). twk AOT: **objects' bytes from twk's profiler
  (`tool/alloc`) in the JIT VM**, the same code the AOT build runs. wasm and
  xterm.js: bytes from V8's `--trace-gc-nvp` between two forced collections.
  Counts across subjects are guides ("zero" against "some"), not equal
  measures.
- **Peak RSS.** `VmHWM` of one process per load, `time 3` (four terminals in
  turn). Includes each runtime (node about 70 MB, kitty's Python and the
  loads in memory), so only the native cores and the two Dart builds compare
  with each other.
- **Machine.** s1, AMD Ryzen 7 8745HS, CPU 15 with its sibling CPU 7. The
  24 timing runs (3 sets x 8 builds) ran on a quiet machine, alone: load
  average 0.7 to 1.4 at start and end of a run (the runs themselves are
  about 1), **CPU 7 busy 0 % in all 24** (from `/proc/stat` before and after
  each). No other job was on s1; the instruction, allocation, RSS and
  page-fault runs were made after them under the same lock. The times count.

### Rerun

```sh
# on s1, in your own dir; the harness in ~/twk-dn/termbench is read-only
D=$HOME/twk-dn/<dir>; cd ~/twk-dn/termbench
P=$D/head/.dart_tool/package_config.json            # a checkout, after dart pub get
dart compile exe  --packages=$P -o $D/tb_vm dart/tb_vm.dart
dart compile wasm --packages=$P -O2 -o $D/wasm/tb_web.wasm dart/tb_web.dart
L="cat color frames-dash ... vte-scrolling"           # the 22 loads, in bash -c on zsh
flock ~/twk-dn/timing.lock taskset -c 15 $D/tb_vm time 15 $L
flock ~/twk-dn/timing.lock taskset -c 15 node js/run_wasm.mjs ../<dir>/wasm time 15 $L
flock ~/twk-dn/timing.lock taskset -c 15 bin/tb_ghostty time 15 $L     # also bin/tb_alacritty, js/tb_xterm.mjs, kitty +runpy
perf stat -x, -e instructions:u -- taskset -c 15 $D/tb_vm time 1 $L1   # then time 6
bin/tb_ghostty rows $L                                                 # the history check
```

`run.sh` runs all subjects and `analyze.py res` tables them; `run_wasm.mjs`
takes its directory relative to the current one. Alternate builds between
sets, never run two builds at the same time on CPU 15.

## Results

### Throughput, MB/s (median of 3 runs; higher is better)

`x` is now over 0.4.0. The last two columns are twk over the best of the four
others (above 1: ahead).

| load | 0.4.0 AOT | AOT | x | 0.4.0 wasm | wasm | x | Ghostty | Alacritty | kitty | xterm.js | AOT vs best other | wasm vs best other |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| cat | 162 | **439** | 2.7 | 56.2 | **237** | 4.2 | 295 | 66.7 | 94.9 | 44.0 | 1.49 (Ghostty) | 0.80 |
| color | 92.4 | **234** | 2.5 | 73.9 | **229** | 3.1 | 204 | 131 | 56.7 | 79.4 | 1.15 (Ghostty) | 1.12 |
| uni-cjk | 94.5 | **411** | 4.3 | 61.1 | **285** | 4.7 | 886 | 149 | 229 | 137 | 0.46 (Ghostty) | 0.32 |
| uni-emoji | 80.1 | **339** | 4.2 | 56.4 | **266** | 4.7 | 476 | 182 | 212 | 91.3 | 0.71 (Ghostty) | 0.56 |
| uni-mixed | 67.2 | **175** | 2.6 | 46.5 | **140** | 3.0 | 109 | 102 | 150 | 44.8 | 1.17 (kitty) | 0.93 |
| vte-cursor-motion | 113 | **249** | 2.2 | 101 | **251** | 2.5 | 280 | 240 | 42.5 | 117 | 0.89 (Ghostty) | 0.90 |
| vte-dense-cells | 90.9 | **217** | 2.4 | 82.6 | **231** | 2.8 | 194 | 232 | 86.6 | 127 | 0.94 (Alacritty) | 1.00 |
| vte-light-cells | 457 | **1 681** | 3.7 | 239 | **877** | 3.7 | 3 071 | 207 | 714 | 103 | 0.55 (Ghostty) | 0.29 |
| vte-medium-cells | 111 | **248** | 2.2 | 101 | **252** | 2.5 | 211 | 215 | 92.5 | 122 | 1.15 (Alacritty) | 1.18 |
| vte-region-bottom | 362 | **926** | 2.6 | 204 | **691** | 3.4 | 2 217 | 162 | 637 | 57.8 | 0.42 (Ghostty) | 0.31 |
| vte-region-top | 350 | **976** | 2.8 | 161 | **627** | 3.9 | 893 | 136 | 322 | 55.3 | 1.09 (Ghostty) | 0.70 |
| vte-scrolling | 25.6 | **164** | 6.4 | 24.6 | **150** | 6.1 | 87.3 | 156 | 14.8 | 15.1 | 1.05 (Alacritty) | 0.96 |
| vte-scrolling-lines | 348 | **1 038** | 3.0 | 163 | **699** | 4.3 | 1 314 | 137 | 323 | 80.8 | 0.79 (Ghostty) | 0.53 |
| frames-dash | 118 | **243** | 2.1 | 85.0 | **203** | 2.4 | 212 | 167 | 27.2 | 58.9 | 1.15 (Ghostty) | 0.96 |
| frames-img-sixel | 156 | **1 454** | 9.3 | 195 | **1 063** | 5.5 | 81.2 | 330 | 2 046 | 194 | 0.71 (kitty) | 0.52 |
| frames-list-scroll | 85.1 | **207** | 2.4 | 59.4 | **150** | 2.5 | 99.1 | 119 | 24.8 | 35.8 | 1.74 (Alacritty) | 1.26 |
| frames-log-bar | 94.8 | **221** | 2.3 | 54.6 | **175** | 3.2 | 82.9 | 144 | 42.5 | 27.4 | 1.54 (Alacritty) | 1.22 |
| frames-shift | 121 | **258** | 2.1 | 97.9 | **215** | 2.2 | 94.8 | 88.0 | 35.7 | 31.7 | 2.72 (Ghostty) | 2.26 |
| frames-spinner | 58.1 | **136** | 2.3 | 49.5 | **86.4** | 1.7 | 49.7 | 49.4 | 21.6 | 20.7 | 2.74 (Ghostty) | 1.74 |
| frames-tree-all | 118 | **248** | 2.1 | 96.7 | **243** | 2.5 | 219 | 165 | 33.5 | 73.5 | 1.13 (Ghostty) | 1.11 |
| frames-wrap | 89.2 | **313** | 3.5 | 75.6 | **269** | 3.6 | 165 | 192 | 94.0 | 86.7 | 1.63 (Alacritty) | 1.40 |
| frames-wrap-bidi | 87.4 | **282** | 3.2 | 72.4 | **221** | 3.1 | 150 | 116 | 70.3 | 61.7 | 1.88 (Ghostty) | 1.48 |

Spread of the three runs (min to max): AOT now within 4 % on every load
(widest `color`, 224 to 234); 0.4.0 AOT within 6 % (`vte-region-top` 330 to
351, `vte-scrolling-lines` 328 to 349); wasm widest on 0.4.0's `frames-log-bar`
(54 to 68), now `frames-dash` 191 to 205.

### Time per frame, us, p50 (the frames loads; lower is better)

| frames scenario (p50 us per frame) | 0.4.0 AOT | AOT | 0.4.0 wasm | wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---|---|---|---|---|---|---|---|
| dash (388 B) | 2.93 | 1.41 | 4.00 | 2.00 | 1.54 | 1.68 | 13.19 | 5.10 |
| img-sixel (32440 B) | 198.08 | 21.10 | 157.00 | 29.00 | 379.90 | 93.11 | 14.58 | 145.16 |
| list-scroll (147 B) | 1.36 | 0.52 | 2.00 | 1.00 | 1.10 | 0.66 | 4.88 | 2.39 |
| log-bar (279 B) | 2.63 | 1.16 | 4.00 | 1.00 | 2.57 | 1.25 | 5.73 | 5.26 |
| shift (1046 B) | 8.11 | 3.79 | 10.00 | 4.00 | 10.22 | 11.18 | 27.64 | 30.63 |
| spinner (31 B) | 0.27 | 0.09 | 0.00 | 0.00 | 0.08 | 0.08 | 1.03 | 0.30 |
| tree-all (2461 B) | 15.31 | 7.20 | 18.00 | 8.00 | 6.83 | 8.13 | 62.48 | 20.33 |
| wrap (551 B) | 0.19 | 0.12 | 0.00 | 0.00 | 0.14 | 0.36 | 0.93 | 0.63 |
| wrap-bidi (200 B) | 0.19 | 0.12 | 0.00 | 0.00 | 0.14 | 0.36 | 0.91 | 0.55 |

### Instructions per input byte (user, lower is better)

| load | 0.4.0 AOT | AOT | 0.4.0 wasm | wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---|---|---|---|---|---|---|---|
| cat | 134 | 36.9 | 228 | 65.9 | 20.6 | 132 | 58.9 | 326 |
| color | 213 | 93.5 | 247 | 102 | 70.1 | 99.2 | 298 | 233 |
| uni-cjk | 245 | 49.1 | 299 | 83.1 | 13.1 | 87.5 | 53.3 | 135 |
| uni-emoji | 251 | 52.3 | 294 | 80.0 | 25.0 | 75.6 | 54.8 | 170 |
| uni-mixed | 276 | 96.6 | 337 | 127 | 78.2 | 120 | 80.2 | 280 |
| vte-cursor-motion | 169 | 88.4 | 203 | 98.4 | 73.7 | 85.2 | 469 | 208 |
| vte-dense-cells | 201 | 89.6 | 233 | 92.8 | 64.7 | 69.9 | 225 | 188 |
| vte-light-cells | 53.5 | 17.2 | 110 | 33.0 | 6.8 | 106 | 15.5 | 185 |
| vte-medium-cells | 166 | 79.4 | 204 | 85.3 | 57.3 | 79.3 | 198 | 180 |
| vte-region-bottom | 70.0 | 20.5 | 114 | 38.1 | 8.9 | 128 | 17.0 | 259 |
| vte-region-top | 71.0 | 20.9 | 123 | 37.8 | 9.2 | 119 | 22.5 | 229 |
| vte-scrolling | 806 | 148 | 839 | 152 | 176 | 150 | 468 | 817 |
| vte-scrolling-lines | 71.2 | 19.5 | 124 | 37.4 | 5.8 | 118 | 22.5 | 178 |
| frames-dash | 165 | 96.2 | 323 | 213 | 104 | 129 | 552 | 547 |
| frames-img-sixel | 106 | 17.6 | 138 | 25.4 | 173 | 38.7 | 3.7 | 135 |
| frames-list-scroll | 218 | 87.6 | 761 | 366 | 135 | 171 | 307 | 1 156 |
| frames-log-bar | 191 | 86.5 | 602 | 176 | 157 | 127 | 236 | 916 |
| frames-shift | 151 | 77.2 | 252 | 119 | 236 | 205 | 473 | 845 |
| frames-spinner | 300 | 142 | 1 861 | 1 038 | 176 | 410 | 680 | 2 058 |
| frames-tree-all | 167 | 93.1 | 224 | 131 | 103 | 113 | 554 | 322 |
| frames-wrap | 223 | 67.4 | 346 | 134 | 130 | 99.8 | 166 | 402 |
| frames-wrap-bidi | 219 | 68.5 | 267 | 159 | 136 | 153 | 196 | 914 |

### Steady-state allocation, bytes per input byte

| load | 0.4.0 AOT | AOT | 0.4.0 wasm | wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---|---|---|---|---|---|---|---|
| cat | 0.02 | 0.01 | 30.0 | 0 | 0 | 0 | 0 | 5.05 |
| color | 1.15 | 0 | 27.2 | 0 | 0 | 0 | 0 | 4.08 |
| uni-cjk | 0.81 | 0 | 32.8 | 0 | 0 | 0 | 0 | 0.81 |
| uni-emoji | 1.15 | 0 | 35.2 | 0 | 0 | 0.26 | 0 | 16.5 |
| uni-mixed | 1.01 | 0 | 35.3 | 0 | 0 | 6.59 | 0 | 13.8 |
| vte-cursor-motion | 0 | 0 | 17.7 | 0 | 0 | 0 | 0 | 0.01 |
| vte-dense-cells | 3.70 | 0.06 | 41.7 | 0.07 | 0 | 0 | 0 | 9.24 |
| vte-light-cells | 0 | 0 | 32.0 | 0 | 0 | 0 | 0 | 0.01 |
| vte-medium-cells | 2.39 | 0.05 | 39.5 | 0.06 | 0 | 0 | 0 | 4.00 |
| vte-region-bottom | 0 | 0 | 31.5 | 0 | 0 | 0 | 0 | 6.62 |
| vte-region-top | 0 | 0 | 31.5 | 0 | 0 | 0 | 0 | 6.95 |
| vte-scrolling | 0 | 0 | 10.7 | 0 | 0 | 0 | 0 | 48.0 |
| vte-scrolling-lines | 0 | 0 | 31.5 | 0 | 0 | 0 | 0 | 1.20 |
| frames-dash | 0.42 | 0.14 | 18.4 | 0.04 | 0 | 0 | 0 | 1.89 |
| frames-img-sixel | 0.01 | 0 | 1.04 | 0.01 | 0 | 0 | 0.02 | 31.9 |
| frames-list-scroll | 1.92 | 0.39 | 69.3 | 5.68 | 0.01 | 0.19 | 0 | 10.1 |
| frames-log-bar | 2.17 | 0.21 | 44.1 | 0.12 | 0.14 | 0.51 | 0 | 31.6 |
| frames-shift | 0.08 | 0.05 | 35.0 | 0.01 | 0 | 0 | 0 | 7.43 |
| frames-spinner | 6.30 | 1.66 | 56.8 | 0.41 | 0.12 | 0.50 | 0 | 44.0 |
| frames-tree-all | 0.02 | 0.02 | 30.5 | 0 | 0 | 0 | 0 | 0.68 |
| frames-wrap | 2.33 | 0.10 | 35.0 | 0.02 | 0 | 0.12 | 0 | 2.45 |
| frames-wrap-bidi | 1.74 | 0.28 | 38.3 | 0.05 | 0 | 0 | 0 | 4.78 |

### Peak RSS, MB (one load per process)

| load | 0.4.0 AOT | AOT | 0.4.0 wasm | wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---|---|---|---|---|---|---|---|
| cat | 62.4 | 62.5 | 176.9 | 132.5 | 15.6 | 34.1 | 70.9 | 134.6 |
| color | 59.8 | 54.2 | 190.7 | 139.4 | 19.6 | 35.4 | 76.7 | 183.5 |
| uni-cjk | 65.4 | 57.2 | 159.7 | 145.0 | 22.1 | 38.6 | 83.2 | 179.8 |
| uni-emoji | 80.0 | 57.8 | 184.1 | 147.2 | 22.1 | 41.5 | 83.5 | 213.1 |
| uni-mixed | 79.4 | 58.2 | 159.7 | 148.1 | 33.3 | 58.8 | 83.1 | 296.4 |
| vte-cursor-motion | 17.3 | 17.0 | 89.1 | 89.1 | 11.8 | 10.6 | 46.2 | 79.0 |
| vte-dense-cells | 26.0 | 20.1 | 121.6 | 92.4 | 12.2 | 10.7 | 46.4 | 96.1 |
| vte-light-cells | 16.3 | 17.8 | 90.2 | 90.0 | 11.9 | 10.6 | 46.2 | 79.8 |
| vte-medium-cells | 25.4 | 19.2 | 120.3 | 90.7 | 12.1 | 10.6 | 46.2 | 81.5 |
| vte-region-bottom | 16.3 | 17.5 | 89.6 | 90.3 | 11.8 | 10.6 | 46.2 | 97.0 |
| vte-region-top | 57.6 | 57.2 | 193.4 | 144.1 | 22.1 | 38.6 | 83.2 | 242.6 |
| vte-scrolling | 58.7 | 58.2 | 187.5 | 142.5 | 22.0 | 38.6 | 83.1 | 215.4 |
| vte-scrolling-lines | 57.7 | 57.2 | 193.4 | 143.7 | 22.0 | 38.6 | 83.2 | 177.3 |
| frames-dash | 8.9 | 9.1 | 74.2 | 73.2 | 4.2 | 7.5 | 31.8 | 75.1 |
| frames-img-sixel | 18.4 | 18.8 | 93.4 | 94.0 | 13.4 | 16.6 | 48.9 | 114.6 |
| frames-list-scroll | 10.3 | 10.2 | 76.0 | 74.1 | 4.3 | 7.6 | 34.4 | 75.2 |
| frames-log-bar | 9.2 | 9.0 | 77.9 | 74.0 | 4.2 | 7.6 | 31.7 | 76.8 |
| frames-shift | 8.9 | 9.8 | 74.4 | 72.1 | 4.4 | 5.0 | 31.6 | 75.5 |
| frames-spinner | 9.4 | 9.1 | 73.8 | 73.9 | 4.1 | 7.5 | 30.2 | 72.7 |
| frames-tree-all | 9.7 | 9.7 | 74.6 | 72.3 | 4.6 | 8.1 | 31.5 | 76.3 |
| frames-wrap | 10.6 | 9.1 | 75.1 | 74.1 | 4.3 | 4.8 | 30.4 | 77.2 |
| frames-wrap-bidi | 9.0 | 9.9 | 75.8 | 72.0 | 4.2 | 7.5 | 30.3 | 75.1 |

## Where twk is ahead, where it trails, and why

**Ahead of every other core** (AOT): `color`, `uni-mixed` (kitty 150, us 175),
`vte-medium-cells`, `vte-scrolling` (156 for Alacritty, 164 for us, level), and
every `frames-*` load but the sixel one. These are the loads the work was aimed
at: per-cell work (SGR, tables swept a row at a time), line scrolls (the ring)
and short writes.

**`cat`, `vte-region-top` against Ghostty: ahead with more instructions.** On
`cat` we run 37 instructions a byte to Ghostty's 21 (`perf stat`, user) and are
still 1.5 times faster. The per-round user and system seconds (`perf stat`,
`time 11` minus `time 1`, over ten rounds), AOT twk against Ghostty:

| load | twk user / system, ms | Ghostty user / system, ms | page faults per round, twk / Ghostty |
|---|---:|---:|---:|
| cat | 4.3 / 1.4 | 3.6 / 2.5 | 2 151 / 2 689 |
| vte-scrolling-lines | 7.8 / 1.3 | 3.0 / 3.8 | 1 147 / 2 726 |
| uni-cjk | 19.0 / 1.5 | 6.8 / 2.9 | 1 146 / 2 737 |

With its history at the 10 000 lines of the protocol (Ghostty's byte limit
lifted, see Subjects), Ghostty takes 1.25 times our page faults on `cat` and
2.4 times on the scrolling loads, and 1.8 to 2.9 times our system time: each
round builds a new terminal and its page memory comes from the kernel (the
mechanism is not traced further), while once our ring is full the history
rows are recycled with no allocation (a pointer rotation). That is why
Ghostty's lead on `vte-scrolling-lines` is 1.3 times (instructions 3.4 times
ours) and not 3 or 4, and why it is behind us on `cat` and, with 21 against 9.2
instructions a byte, on `vte-region-top` (1.09). An earlier figure of 2 000 to 3 000
MB/s for Ghostty on these loads (`report-termcore-bench.md`) was with the one
page of history.

**Behind Ghostty: SIMD and rows as plain memory.**

- `uni-cjk` 0.46 and `uni-emoji` 0.71: 49 and 52 instructions a byte against
  13 and 25. Ghostty decodes and classifies runs of UTF-8 with SIMD and writes
  wide cells in batches; we have no byte SIMD in Dart (and no 64-bit lists on
  the web), so the width table and the cell store are scalar, one wide glyph
  a step. 0.4.0 was at 245 and 251 instructions a byte; the remaining gap is the
  scan and the wide-cell store.
- `vte-light-cells` 0.55 (17 against 6.8) and `vte-scrolling-lines` 0.79
  (19.5 against 5.8): plain ASCII lines and their scrolls. Ghostty's ASCII
  scan is vectorised and its rows are 8-byte structs in a page, moved by one
  `memmove` (`report-termcore-ghostty-paths.md`); ours are a ring of `Int32`
  indices into a pool of `Uint64List` lines (F37), a scroll one `setRange` of
  ints, and the text is written by scalar loops.
- `vte-region-bottom` 0.42 (20.5 against 8.9): a region scroll is one
  rotation of ints for us, a `memmove` of 8-byte row structs for Ghostty. Under wasm the
  rotation was already a `setRange` and F37 gave nothing (688 against 692
  MB/s, `termcore-rows.md`).
- `vte-cursor-motion` 0.89: CUP and short writes; 88 against 74 instructions
  (not analysed further).

**Behind Alacritty, kitty.** `vte-dense-cells` 0.94 against Alacritty (232
against 217 MB/s; 90 against 70 instructions a byte): an SGR sequence per few
characters; our SGR path allocates almost nothing now (0.06 B a byte, down
from 3.7) and uses 90 instructions a byte against Alacritty's 70 (not analysed
further). On `frames-img-sixel` kitty
is 1.4 times ahead (2 046 against 1 454): both skip the DCS, kitty's skip
costs 3.7 instructions a byte, ours 17.6.

**dart2wasm.** About 1.8 times AOT's instructions on plain text (cat 66
against 37; light cells 33 against 17) and 1.1 times on SGR-heavy loads
(`color` 102 against 94), and its time equals AOT's on those loads (`color`
229 against 234 MB/s, `vte-medium-cells` 252 against 248, `vte-dense-cells`
231 against 217), so wasm is level with or ahead of Ghostty on them and on
the small frames loads. It trails Ghostty by 0.29 to 0.80 on plain text, wide
characters and scrolls (AOT's gaps, wider). It trails kitty on `uni-mixed` (0.93) and on
sixel (0.52). Allocation: under 0.005 B a byte on 12 loads (0.4.0: 10.7 to 69), 0.07 at
most on the SGR loads, 5.7 on `frames-list-scroll` (the 200 history lines it
allocates while the scrollback fills, 1 KB each; the history-pool prototypes
did not beat the base, `termcore-history.md`).

**twk AOT's RSS** is 57 MB with a full history against 22 (Ghostty) and 39
(Alacritty): the history's words alone are 9.6 MB (10 000 lines of 120 x 8 B); the
rest is Dart heap headroom and the emulators of earlier rounds awaiting
collection (`time 3` builds four; not analysed). 0.4.0's was 58 to 80 MB;
now 54 to 63 MB. Wasm's 132 to 148 MB is node's, with the
same heap.

**Layout noise.** An unchanged path's time moves by up to 10 % between builds
of the same code (`FLEET.md`: `uni-cjk` read 457, 506 and 454 MB/s in three
builds). Here the three runs of one build agree within 4 % (AOT now; `color`
224 to 234) or 6 % (0.4.0's `vte-region-top` and `vte-scrolling-lines`);
changes between builds are judged by instructions, and no claim above is a
time change of under 10 % on a path that was not changed (the `x` columns are
2.06 or more on AOT and 1.75 or more on wasm). The wide range of 0.4.0's wasm
`frames-log-bar` (54 to 68) is an outlier of the wasm timer, as in
`termcore-rows.md`.

## What is not measured here

- Peak RSS, allocation counts and collections for AOT are the JIT's (the
  profiler needs the VM service); real AOT heap sizes differ a little.
- kitty's numbers include Python glue (about 1 us a chunk, 3 calls); small
  frames loads (31 to 550 B a chunk) are dominated by it.
- Ghostty's page memory is not in its allocation column; its RSS is.
- Nothing is drawn: this is not a terminal's frame rate, part 2 of the plan.
