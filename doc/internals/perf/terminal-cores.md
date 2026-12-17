# Terminal cores compared after the ports (S7), re-taken at `7c06d49e`

Task `termcore-cores-doc`, re-taken by `termcore-cores-refresh` after the
ports that answered the Ghostty gap (`termcore-gap-text.md`,
`termcore-gap-rows.md`, `termcore-layout.md`, `termcore-f37-wasm.md`). This
repeats the comparison of
`~/Desktop/report-termcore-bench.md` (task `termcore-bench-spike`, twk_term
0.4.0) on the branch's twk_term, after every slice of the research landed:
`termcore-row-cache`, `termcore-history-pool` (measured, not adopted),
packed cells (F35-F36), Ghostty's paths (F33-F34), the ports of F1-F32, and
now the text, cursor, lazy-blank, one-character, four-a-pass and CR LF
slices. The cores only: parsing and the screen's state, nothing drawn.
The previous run (twk_term at `155b4753`) is kept at the end, and its twk
builds were timed again here, beside the new ones, in the same sets, so the
"now / prev" columns compare builds measured together.

## Result in brief

- **Against 0.4.0** (same loads, same machine): AOT is 2.10 to 9.30 times
  faster (median 2.80), dart2wasm 1.75 to 8.51 times (median 3.31), on every
  one of the 22 loads. Instructions per byte on AOT are a median 0.32 of
  0.4.0's (0.12 to 0.52).
- **Against the previous run (`155b4753`), AOT**: `uni-cjk` 1.88x
  (424 to 797 MB/s; instructions 49.1 to 28.3 a byte), `vte-region-bottom` 1.54x,
  `vte-scrolling-lines` 1.35x, `vte-region-top` 1.34x, `vte-cursor-motion`
  1.29x, `uni-emoji` 1.23x, `frames-dash` 1.11x. The rest are within 8 %,
  and two loads read slower, `color` 0.96 and `vte-medium-cells` 0.95, over
  instructions that fell 2.0 % and rose 0.6 %: layout, not the code
  (`termcore-layout.md`). **wasm**: `uni-cjk` 1.85x, `uni-emoji` 1.24x,
  `vte-region-bottom` 1.13x, `vte-cursor-motion` 1.13x, `frames-wrap-bidi`
  1.14x, `frames-wrap` 1.12x; nothing below 0.97.
- **Against the others, AOT** is ahead of xterm.js on all 22 loads, of kitty
  on 21 (not `frames-img-sixel`, 0.70), of Alacritty on 21 (not
  `vte-dense-cells`, 0.93) and of Ghostty on **18 of 22** (16 before). It is
  ahead of every other core on 16. It trails Ghostty on four loads, down
  from six: `vte-light-cells` 0.56 (was 0.55), `vte-region-bottom` 0.64
  (0.42), `uni-emoji` 0.87 (0.71), `uni-cjk` 0.90 (0.46).
  `vte-scrolling-lines` (0.79 to **1.07**) and `vte-cursor-motion` (0.89 to
  **1.14**) are now ahead.
- **dart2wasm**, medians: ahead of xterm.js on 22, of kitty on 20 (not
  `frames-img-sixel`, `uni-mixed`), of Alacritty on 21 (not
  `vte-dense-cells`, 0.98) and of Ghostty on **15** (13 before). Taking
  twk's best of the 15 rounds (termcore-f37-wasm.md: the median of rounds
  that each start on a fresh terminal is moved by where V8's scavenges fall)
  against the others' medians: ahead of Alacritty on 22, kitty on 21, Ghostty on 16. It trails Ghostty on `vte-light-cells`
  0.28 (best round 0.30), `vte-region-bottom` 0.35 (0.37), `vte-scrolling-lines`
  0.52 (0.65), `uni-cjk` 0.59 (0.70), `uni-emoji` 0.68 (0.73), `vte-region-top`
  0.71 (0.87) and, by the median only, `cat` 0.82 (best round 1.25).
- **What is left of the gap to Ghostty** on the six loads of the previous
  run is in "Where the gap to Ghostty stands" below: it is instructions on
  plain text and wide characters (14.5 against 6.8 a byte on light cells,
  28 against 13 on CJK; no byte SIMD in Dart) and, for region-bottom
  and light cells, rows written one `Uint64` at a time where Ghostty copies
  8-byte structs with `memmove` and a vectorised scan.

## Protocol

Everything in this section is the research's protocol (`twk-termbench`'s
README), unchanged. The harness stays in `~/Projects/dart/my/twk-termbench`
(on s1 `~/twk-dn/termbench`); nothing of it is checked in here. The
pieces this run added are the `rows` checkers (below), which live with the run,
and the per-load peak RSS.
This file was re-taken at `7c06d49e` (task `termcore-cores-refresh`); the
previous run's tables are kept under "History" at the end.

### Subjects

| subject | version | how built |
|---|---|---|
| twk_term, now | `7c06d49e` (HEAD of `perf-port`) |
| twk_term, prev | `155b4753` (HEAD of `perf-port` at the previous run; its `tb_vm` and wasm kept from it, **timed again in this run's sets**) | AOT: `dart compile exe` (Dart 3.14.1). wasm: `dart compile wasm -O2`, run under node 26.15.0 |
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
  30 timing runs (3 sets x 10 builds: 0.4.0, prev and now for each of AOT and
  wasm, and the four other cores; set 2 in the reverse order) ran alone: load
  average 0.17 to 1.38 at start and end of a run (the runs themselves are
  about 1), **CPU 7 busy 0 % in all 30** (from `/proc/stat` before and after
  each). The instruction, allocation and RSS runs were made after them under
  the same lock. The times count. The other cores' binaries (Ghostty,
  Alacritty, kitty, xterm.js) and 0.4.0's are the ones of the previous run,
  not rebuilt; so is the history check below, **not repeated** (twk's
  `scrollbackLength` was not re-read; the changes since do not touch what a
  load pushes into history, and the xdump oracles of every slice held the
  state identical).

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

Each time is the **median of three runs, alternating** (as in Protocol); the
three runs of one build agree within 5.1 % on AOT now (widest `color`) and within 4.6 %
on wasm now (widest `cat`). "prev" is `155b4753`, built and timed in this
run's sets; its numbers agree with the previous run's table within 3.3 %
on the loads compared (cat, color, cjk, dash, medium cells, light cells,
region-bottom, scrolling).

### Throughput, AOT, MB/s (higher is better)

| load | 0.4.0 | prev (`155b4753`) | now | now / prev | Ghostty | Alacritty | kitty | xterm.js | now vs best other |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| cat | 162 | 440 | **444** | 1.01 | 296 | 67 | 98 | 43 | 1.50 (ghostty) |
| color | 93 | 233 | **225** | 0.96 | 206 | 131 | 56 | 80 | 1.09 (ghostty) |
| frames-dash | 118 | 236 | **263** | 1.11 | 211 | 166 | 27 | 58 | 1.25 (ghostty) |
| frames-img-sixel | 156 | 1 451 | **1 447** | 1.00 | 82 | 330 | 2 062 | 195 | 0.70 (kitty) |
| frames-list-scroll | 85 | 207 | **209** | 1.01 | 100 | 119 | 25 | 40 | 1.75 (alacritty) |
| frames-log-bar | 96 | 221 | **233** | 1.06 | 83 | 145 | 43 | 24 | 1.61 (alacritty) |
| frames-shift | 122 | 258 | **262** | 1.02 | 94 | 88 | 35 | 32 | 2.78 (ghostty) |
| frames-spinner | 60 | 135 | **134** | 0.99 | 50 | 49 | 22 | 21 | 2.69 (ghostty) |
| frames-tree-all | 121 | 246 | **263** | 1.07 | 219 | 166 | 32 | 74 | 1.20 (ghostty) |
| frames-wrap | 91 | 314 | **337** | 1.07 | 164 | 192 | 93 | 87 | 1.75 (alacritty) |
| frames-wrap-bidi | 88 | 282 | **304** | 1.08 | 150 | 116 | 69 | 62 | 2.02 (ghostty) |
| uni-cjk | 95 | 424 | **797** | 1.88 | 886 | 149 | 232 | 137 | 0.90 (ghostty) |
| uni-emoji | 81 | 338 | **416** | 1.23 | 477 | 182 | 217 | 91 | 0.87 (ghostty) |
| uni-mixed | 67 | 175 | **185** | 1.06 | 108 | 102 | 151 | 44 | 1.23 (kitty) |
| vte-cursor-motion | 114 | 250 | **323** | 1.29 | 283 | 242 | 41 | 117 | 1.14 (ghostty) |
| vte-dense-cells | 91 | 220 | **227** | 1.03 | 197 | 244 | 84 | 127 | 0.93 (alacritty) |
| vte-light-cells | 496 | 1 668 | **1 710** | 1.03 | 3 073 | 206 | 734 | 103 | 0.56 (ghostty) |
| vte-medium-cells | 111 | 246 | **233** | 0.95 | 211 | 215 | 92 | 123 | 1.08 (alacritty) |
| vte-region-bottom | 362 | 926 | **1 430** | 1.54 | 2 229 | 162 | 640 | 58 | 0.64 (ghostty) |
| vte-region-top | 329 | 975 | **1 312** | 1.34 | 894 | 136 | 331 | 56 | 1.47 (ghostty) |
| vte-scrolling | 26 | 163 | **165** | 1.01 | 87 | 156 | 15 | 15 | 1.06 (alacritty) |
| vte-scrolling-lines | 349 | 1 042 | **1 407** | 1.35 | 1 314 | 137 | 329 | 80 | 1.07 (ghostty) |

### Throughput, dart2wasm, MB/s (higher is better)

"Best round" is the best of the 15 rounds of each run, in MB/s, median of
the three runs; it is twk's only (the other cores' columns are medians), so
the last column is a bound, not a like-for-like ratio.

| load | 0.4.0 | prev (`155b4753`) | now, median | now / prev | now, best round | Ghostty | Alacritty | kitty | xterm.js | median vs best other | best round vs best other |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|---|
| cat | 55 | 235 | **242** | 1.03 | 371 | 296 | 67 | 98 | 43 | 0.82 (ghostty) | 1.25 |
| color | 74 | 220 | **230** | 1.05 | 247 | 206 | 131 | 56 | 80 | 1.12 (ghostty) | 1.20 |
| frames-dash | 86 | 202 | **215** | 1.06 | 229 | 211 | 166 | 27 | 58 | 1.02 (ghostty) | 1.09 |
| frames-img-sixel | 195 | 1 063 | **1 039** | 0.98 | 1 128 | 82 | 330 | 2 062 | 195 | 0.50 (kitty) | 0.55 |
| frames-list-scroll | 60 | 151 | **163** | 1.08 | 174 | 100 | 119 | 25 | 40 | 1.37 (alacritty) | 1.46 |
| frames-log-bar | 67 | 177 | **185** | 1.04 | 209 | 83 | 145 | 43 | 24 | 1.27 (alacritty) | 1.44 |
| frames-shift | 98 | 214 | **214** | 1.00 | 227 | 94 | 88 | 35 | 32 | 2.27 (ghostty) | 2.40 |
| frames-spinner | 49 | 86 | **86** | 1.01 | 92 | 50 | 49 | 22 | 21 | 1.73 (ghostty) | 1.84 |
| frames-tree-all | 97 | 241 | **250** | 1.04 | 267 | 219 | 166 | 32 | 74 | 1.14 (ghostty) | 1.22 |
| frames-wrap | 75 | 268 | **301** | 1.12 | 324 | 164 | 192 | 93 | 87 | 1.57 (alacritty) | 1.68 |
| frames-wrap-bidi | 72 | 223 | **253** | 1.14 | 269 | 150 | 116 | 69 | 62 | 1.69 (ghostty) | 1.79 |
| uni-cjk | 62 | 284 | **525** | 1.85 | 621 | 886 | 149 | 232 | 137 | 0.59 (ghostty) | 0.70 |
| uni-emoji | 57 | 263 | **327** | 1.24 | 349 | 477 | 182 | 217 | 91 | 0.68 (ghostty) | 0.73 |
| uni-mixed | 47 | 140 | **139** | 0.99 | 151 | 108 | 102 | 151 | 44 | 0.92 (kitty) | 1.00 |
| vte-cursor-motion | 101 | 251 | **285** | 1.13 | 300 | 283 | 242 | 41 | 117 | 1.01 (ghostty) | 1.06 |
| vte-dense-cells | 83 | 231 | **239** | 1.03 | 254 | 197 | 244 | 84 | 127 | 0.98 (alacritty) | 1.04 |
| vte-light-cells | 238 | 879 | **871** | 0.99 | 917 | 3 073 | 206 | 734 | 103 | 0.28 (ghostty) | 0.30 |
| vte-medium-cells | 101 | 252 | **245** | 0.97 | 259 | 211 | 215 | 92 | 123 | 1.14 (alacritty) | 1.20 |
| vte-region-bottom | 205 | 690 | **783** | 1.13 | 824 | 2 229 | 162 | 640 | 58 | 0.35 (ghostty) | 0.37 |
| vte-region-top | 161 | 631 | **632** | 1.00 | 779 | 894 | 136 | 331 | 56 | 0.71 (ghostty) | 0.87 |
| vte-scrolling | 25 | 149 | **159** | 1.07 | 168 | 87 | 156 | 15 | 15 | 1.01 (alacritty) | 1.08 |
| vte-scrolling-lines | 164 | 697 | **680** | 0.98 | 851 | 1 314 | 137 | 329 | 80 | 0.52 (ghostty) | 0.65 |

### Time per frame, us, p50 (the frames loads; lower is better)

| frames scenario (bytes per frame) | 0.4.0 AOT | prev AOT | now AOT | 0.4.0 wasm | prev wasm | now wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| dash (388 B) | 2.92 | 1.46 | 1.27 | 4.00 | 2.00 | 2.00 | 1.55 | 1.69 | 13.44 | 5.04 |
| img-sixel (32440 B) | 198.05 | 21.11 | 21.16 | 158.00 | 29.00 | 29.00 | 377.92 | 93.10 | 14.63 | 145.52 |
| list-scroll (147 B) | 1.35 | 0.52 | 0.53 | 2.00 | 1.00 | 1.00 | 1.09 | 0.66 | 4.88 | 2.34 |
| log-bar (279 B) | 2.62 | 1.15 | 1.10 | 4.00 | 1.00 | 1.00 | 2.59 | 1.23 | 5.77 | 5.25 |
| shift (1046 B) | 8.05 | 3.79 | 3.74 | 10.00 | 4.00 | 4.00 | 10.25 | 11.17 | 27.93 | 30.57 |
| spinner (31 B) | 0.26 | 0.09 | 0.10 | 0.00 | 0.00 | 0.00 | 0.08 | 0.08 | 1.03 | 0.30 |
| tree-all (2461 B) | 14.89 | 7.25 | 6.07 | 18.00 | 8.00 | 7.00 | 6.85 | 8.02 | 64.98 | 20.30 |
| wrap (551 B) | 0.19 | 0.12 | 0.12 | 0.00 | 0.00 | 0.00 | 0.14 | 0.36 | 0.93 | 0.61 |
| wrap-bidi (200 B) | 0.19 | 0.12 | 0.12 | 0.00 | 0.00 | 0.00 | 0.14 | 0.36 | 0.91 | 0.53 |

### Instructions per input byte (user, lower is better)

| load | 0.4.0 AOT | prev AOT | now AOT | now / prev | Ghostty | Alacritty | kitty | xterm.js | 0.4.0 wasm | prev wasm | now wasm | now / prev |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| cat | 133.9 | 36.8 | **34.0** | 0.92 | 20.6 | 132.0 | 59.0 | 335.8 | 224.0 | 66.8 | **66.7** | 1.00 |
| color | 213.4 | 93.5 | **91.7** | 0.98 | 70.1 | 99.2 | 299.9 | 234.9 | 246.5 | 102.6 | **99.1** | 0.97 |
| frames-dash | 164.5 | 96.2 | **85.6** | 0.89 | 103.7 | 129.2 | 556.9 | 596.0 | 245.7 | 150.6 | **207.3** | 1.38 |
| frames-img-sixel | 105.7 | 17.6 | **17.6** | 1.00 | 172.6 | 38.7 | 3.7 | 134.6 | 138.8 | 25.4 | **24.6** | 0.97 |
| frames-list-scroll | 218.4 | 87.6 | **90.2** | 1.03 | 135.0 | 171.4 | 310.5 | 1 096.8 | 850.4 | 304.9 | **239.6** | 0.79 |
| frames-log-bar | 190.9 | 86.4 | **83.1** | 0.96 | 156.7 | 127.3 | 234.0 | 1 022.4 | 454.0 | 283.3 | **265.0** | 0.94 |
| frames-shift | 150.8 | 77.2 | **76.8** | 1.00 | 235.5 | 205.5 | 473.5 | 838.2 | 258.8 | 137.5 | **101.5** | 0.74 |
| frames-spinner | 301.0 | 142.8 | **142.6** | 1.00 | 175.8 | 409.9 | 692.1 | 2 993.7 | 1 968.7 | 2 335.7 | **2 769.0** | 1.19 |
| frames-tree-all | 166.7 | 93.2 | **84.7** | 0.91 | 102.9 | 113.2 | 559.9 | 321.7 | 217.8 | 100.3 | **113.6** | 1.13 |
| frames-wrap | 222.7 | 67.4 | **62.7** | 0.93 | 129.6 | 99.8 | 167.3 | 402.2 | 252.1 | 117.8 | **127.8** | 1.09 |
| frames-wrap-bidi | 219.2 | 68.5 | **64.3** | 0.94 | 135.8 | 153.0 | 194.7 | 947.9 | 548.5 | 169.3 | **361.1** | 2.13 |
| uni-cjk | 244.7 | 49.1 | **28.3** | 0.58 | 13.1 | 87.5 | 53.3 | 134.2 | 296.4 | 83.4 | **42.4** | 0.51 |
| uni-emoji | 251.0 | 52.3 | **41.7** | 0.80 | 25.0 | 75.6 | 54.8 | 168.6 | 294.2 | 78.6 | **61.9** | 0.79 |
| uni-mixed | 276.4 | 96.6 | **94.2** | 0.98 | 78.2 | 120.5 | 80.2 | 280.3 | 338.5 | 127.0 | **119.8** | 0.94 |
| vte-cursor-motion | 169.3 | 88.4 | **68.1** | 0.77 | 73.7 | 85.2 | 474.8 | 203.8 | 204.2 | 97.4 | **75.3** | 0.77 |
| vte-dense-cells | 201.1 | 89.6 | **84.1** | 0.94 | 64.7 | 69.9 | 221.9 | 187.3 | 233.7 | 91.7 | **85.7** | 0.93 |
| vte-light-cells | 53.4 | 17.2 | **14.5** | 0.84 | 6.8 | 106.2 | 15.5 | 164.1 | 108.0 | 33.0 | **32.8** | 0.99 |
| vte-medium-cells | 166.1 | 79.4 | **79.9** | 1.01 | 57.3 | 79.3 | 197.0 | 178.6 | 203.9 | 82.8 | **84.3** | 1.02 |
| vte-region-bottom | 70.0 | 20.5 | **16.6** | 0.81 | 8.9 | 128.4 | 16.9 | 251.4 | 113.7 | 38.2 | **35.8** | 0.94 |
| vte-region-top | 71.0 | 20.9 | **17.6** | 0.84 | 9.2 | 118.7 | 22.5 | 227.4 | 124.0 | 39.0 | **37.8** | 0.97 |
| vte-scrolling | 806.4 | 148.1 | **130.2** | 0.88 | 175.7 | 150.1 | 467.8 | 799.7 | 840.0 | 151.5 | **145.6** | 0.96 |
| vte-scrolling-lines | 71.2 | 19.5 | **16.2** | 0.83 | 5.8 | 118.3 | 22.5 | 179.9 | 123.5 | 37.6 | **36.1** | 0.96 |

The wasm instruction counts of the small `frames-*` loads move between runs
of the same binary (node's JIT warms differently per run; `frames-wrap-bidi`
now 361, prev 169, 0.4.0 549 and the same build read 159 in the previous
run's table; `frames-shift` 101 against 119): read the wasm times of those
loads, not their instructions. On AOT the counts agree to 0.01 %.

### Steady-state allocation, bytes per input byte

0.4.0 AOT is not repeated here (it was 0 to 6.3, see History); "now AOT" is
the profiler's objects' bytes in the JIT VM.

| load | now AOT | 0.4.0 wasm | prev wasm | now wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| cat | 0.01 | 29.98 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 5.02 |
| color | 0.00 | 27.17 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 4.08 |
| frames-dash | 0.14 | 18.44 | 0.04 | **0.04** | 0.00 | 0.00 | 0.00 | 2.11 |
| frames-img-sixel | 0.00 | 1.04 | 0.01 | **0.01** | 0.00 | 0.00 | 0.02 | 31.88 |
| frames-list-scroll | 0.39 | 69.35 | 5.68 | **5.71** | 0.01 | 0.19 | 0.00 | 10.88 |
| frames-log-bar | 0.21 | 44.15 | 0.12 | **0.12** | 0.14 | 0.51 | 0.00 | 32.05 |
| frames-shift | 0.05 | 35.00 | 0.01 | **0.01** | 0.00 | 0.00 | 0.00 | 7.44 |
| frames-spinner | 1.83 | 56.79 | 0.41 | **0.41** | 0.12 | 0.50 | 0.00 | 45.47 |
| frames-tree-all | 0.02 | 30.51 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 0.67 |
| frames-wrap | 0.10 | 34.96 | 0.02 | **0.02** | 0.00 | 0.12 | 0.00 | 2.56 |
| frames-wrap-bidi | 0.28 | 38.28 | 0.05 | **0.05** | 0.00 | 0.00 | 0.00 | 4.79 |
| uni-cjk | 0.00 | 32.77 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 0.81 |
| uni-emoji | 0.00 | 35.22 | 0.00 | **0.00** | 0.00 | 0.26 | 0.00 | 16.53 |
| uni-mixed | 0.00 | 35.32 | 0.00 | **0.00** | 0.00 | 6.59 | 0.00 | 13.83 |
| vte-cursor-motion | 0.00 | 17.65 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 0.01 |
| vte-dense-cells | 0.06 | 41.68 | 0.07 | **0.07** | 0.00 | 0.00 | 0.00 | 9.24 |
| vte-light-cells | 0.00 | 31.99 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 0.01 |
| vte-medium-cells | 0.05 | 39.50 | 0.06 | **0.06** | 0.00 | 0.00 | 0.00 | 4.00 |
| vte-region-bottom | 0.00 | 31.47 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 6.62 |
| vte-region-top | 0.00 | 31.47 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 6.95 |
| vte-scrolling | 0.00 | 10.67 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 48.01 |
| vte-scrolling-lines | 0.00 | 31.47 | 0.00 | **0.00** | 0.00 | 0.00 | 0.00 | 1.20 |

Wasm under 0.005 B a byte on 12 loads and under 0.5 on 21 of 22 (the
exception is `frames-list-scroll`'s 5.7: the 200 history lines it allocates while
the scrollback fills); prev and now agree to the second decimal.

### Peak RSS, MB (one load per process)

| load | 0.4.0 AOT | prev AOT | now AOT | 0.4.0 wasm | prev wasm | now wasm | Ghostty | Alacritty | kitty | xterm.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| cat | 62.3 | 62.0 | 62.1 | 178.6 | 132.8 | 134.6 | 15.6 | 34.1 | 70.7 | 133.5 |
| color | 59.7 | 54.1 | 54.2 | 190.4 | 139.1 | 141.2 | 19.6 | 35.4 | 76.7 | 168.9 |
| frames-dash | 8.9 | 9.0 | 10.2 | 74.5 | 73.6 | 72.9 | 4.2 | 7.6 | 30.3 | 72.4 |
| frames-img-sixel | 18.2 | 18.2 | 19.4 | 96.1 | 93.6 | 95.2 | 13.4 | 16.6 | 48.9 | 115.2 |
| frames-list-scroll | 9.7 | 10.1 | 10.8 | 75.7 | 74.2 | 74.5 | 4.3 | 7.5 | 34.1 | 75.2 |
| frames-log-bar | 9.0 | 9.0 | 9.8 | 78.3 | 75.0 | 74.5 | 4.2 | 7.6 | 32.0 | 79.0 |
| frames-shift | 8.9 | 9.3 | 9.4 | 75.2 | 71.3 | 71.8 | 4.4 | 4.9 | 30.7 | 75.1 |
| frames-spinner | 8.7 | 8.9 | 9.7 | 74.0 | 73.8 | 75.5 | 4.1 | 7.5 | 30.2 | 74.1 |
| frames-tree-all | 9.0 | 9.7 | 9.8 | 76.3 | 73.8 | 75.0 | 4.8 | 8.1 | 32.8 | 76.6 |
| frames-wrap | 10.5 | 9.1 | 9.3 | 75.3 | 73.0 | 75.4 | 4.3 | 4.8 | 31.7 | 77.2 |
| frames-wrap-bidi | 9.0 | 9.0 | 9.2 | 73.7 | 73.0 | 74.8 | 4.1 | 7.5 | 31.9 | 75.6 |
| uni-cjk | 65.4 | 57.2 | 57.4 | 160.0 | 145.7 | 148.1 | 22.1 | 38.7 | 83.2 | 180.1 |
| uni-emoji | 79.5 | 57.2 | 57.3 | 163.4 | 147.1 | 149.2 | 22.1 | 41.4 | 83.8 | 213.5 |
| uni-mixed | 79.2 | 57.0 | 57.4 | 160.3 | 148.0 | 148.5 | 33.3 | 58.8 | 83.1 | 297.1 |
| vte-cursor-motion | 16.2 | 16.8 | 17.1 | 90.7 | 90.2 | 89.7 | 11.8 | 10.6 | 46.3 | 79.9 |
| vte-dense-cells | 25.8 | 19.9 | 22.0 | 122.3 | 93.5 | 92.8 | 12.2 | 10.8 | 46.4 | 96.4 |
| vte-light-cells | 16.3 | 16.6 | 17.1 | 91.3 | 89.8 | 90.3 | 11.8 | 10.6 | 46.3 | 80.1 |
| vte-medium-cells | 25.4 | 19.0 | 19.3 | 120.5 | 90.7 | 90.9 | 12.1 | 10.6 | 46.3 | 82.2 |
| vte-region-bottom | 16.2 | 16.9 | 17.0 | 90.3 | 89.5 | 89.8 | 11.8 | 10.6 | 47.9 | 97.8 |
| vte-region-top | 57.6 | 57.1 | 58.4 | 193.9 | 144.4 | 144.7 | 22.1 | 38.6 | 83.2 | 237.7 |
| vte-scrolling | 57.6 | 57.1 | 57.3 | 193.7 | 144.1 | 146.0 | 22.0 | 38.6 | 83.7 | 216.4 |
| vte-scrolling-lines | 57.5 | 57.1 | 58.3 | 194.1 | 143.1 | 144.9 | 22.0 | 38.6 | 83.1 | 177.1 |

## Where the gap to Ghostty stands (the six loads)

AOT times are medians of three; spread of the three runs in brackets.

| load | prev | now | Ghostty | now / Ghostty (prev) | instr. a byte, now / Ghostty (prev) | wasm now (best round) / Ghostty |
|---|---:|---:|---:|---|---|---|
| `uni-cjk` | 424 | 797 (795 to 806) | 886 | **0.90** (0.46) | 28.3 / 13.1 (49.1) | 525 (621) / 0.59 (0.70) |
| `vte-region-bottom` | 926 | 1 430 (1 376 to 1 433) | 2 229 | **0.64** (0.42) | 16.6 / 8.9 (20.5) | 783 (824) / 0.35 (0.37) |
| `vte-light-cells` | 1 668 | 1 710 (1 710 to 1 715) | 3 073 | **0.56** (0.55) | 14.5 / 6.8 (17.2) | 871 (917) / 0.28 (0.30) |
| `uni-emoji` | 338 | 416 (415 to 419) | 476 | **0.87** (0.71) | 41.7 / 25.0 (52.3) | 327 (349) / 0.68 (0.73) |
| `vte-scrolling-lines` | 1 042 | 1 407 (1 404 to 1 413) | 1 314 | **1.07** (0.79) | 16.2 / 5.8 (19.5) | 680 (851) / 0.52 (0.65) |
| `vte-cursor-motion` | 250 | 323 | 283 | **1.14** (0.89) | 68.1 / 73.7 (88.4) | 285 (300) / 1.01 (0.90) |

What moved it, with the reasons in the research notes:

- **`uni-cjk`, `uni-emoji`, `vte-cursor-motion`**: `termcore-gap-text.md`'s
  slices A (a run table for UTF-8 and wide cells: `uni-cjk` -42 % instructions)
  and C (mode bits as constants, `CUP` straight to its handler) and the
  one-character path before an ESC (`vte-cursor-motion` -19 %, `frames-dash`
  -13 %). CJK is 28 instructions a byte against Ghostty's 13 and 0.90 of its
  time; what remains is the scan and the wide-cell store, scalar in Dart
  (`termcore-gap-text.md` measured SWAR over a `Uint64List` and `Int32x4`:
  slower on short lines and on wasm, and not adopted).
- **`vte-region-bottom`, `vte-scrolling-lines`, `vte-region-top`**: the lazy
  blank of a recycled line (`termcore-gap-rows.md`: +28 %, +12 %, +12 %
  there), then `copyAscii` four characters a pass (`termcore-layout.md`: the
  17 to 21 % swing of the loop with its code layout narrowed to 1.4 to
  4.3 %, instructions -13 % on the three) and, for dart2wasm, the
  one-character loop again (`termcore-layout.md`, "Under dart2wasm": four
  a pass cost the wasm ASCII loads 2 to 5 %). `vte-scrolling-lines` is now ahead of
  Ghostty (1.07), `vte-region-top` 1.47. Region-bottom is 0.64: 16.6
  instructions a byte against 8.9; the row work is the smaller half there
  (`termcore-gap-rows.md`), the ASCII scan and store is the rest.
- **`vte-light-cells`, unchanged at 0.56**: plain ASCII on full rows. It
  retires 16 % fewer instructions than before (17.2 to 14.5) but not 16 %
  fewer cycles: AOT time here is bound by the loop's front end and stores, not
  by the count (`termcore-layout.md`), and Ghostty's vectorised ASCII scan does
  6.8 instructions a byte. What the research found would close it is FFI to a
  native copy: `termcore-gap-text.md` measured 1.42x on light cells
  (17.2 to 7.2 instructions a byte, level with Ghostty's 6.8), 1.32x on
  scrolling-lines, 1.33x on region-bottom, but 0.79x on `cat` and 0.90x on
  medium cells, with a native-assets build hook, native memory for every buffer
  and a second path for wasm and the web: recommended against, for now,
  and not changed by this run.
- **wasm**: 1.8 to 2.3 times AOT's instructions on plain text (light cells
  33 against 14.5; region-bottom 36 against 16.6); wasm's gap to
  Ghostty on these loads is 0.28 to 0.71, and the research found nothing
  that closes it (SWAR was -27 to -33 % on wasm, FFI is AOT-only).
- **wasm medians and best rounds** (`termcore-f37-wasm.md`): `cat` (242 by the
  median, 371 by the best round), `vte-scrolling-lines` (680, 851) and
  `vte-region-top` (632, 779) differ by up to 25 % between them because V8's
  scavenges fall in the first rounds, which each build a terminal with 10 000
  lines of 1 KB; with the history already full the same code reads the
  best-round figure. F37 is therefore not a net loss on wasm; `vte-scrolling`
  (one character a line) reads 159 here against 149 in the previous run (+7 %, with
  CR LF now in one turn of the print loop).

## Where twk is ahead, where it trails, and why

**Ahead of every other core on AOT (16 loads)**: `cat`, `color`,
`uni-mixed` (kitty 151, us 185), `vte-cursor-motion`, `vte-medium-cells`,
`vte-region-top`, `vte-scrolling` (Alacritty 157, us 165), `vte-scrolling-lines`
and every `frames-*` load but the sixel one. **Behind**: Ghostty on the four
loads above, Alacritty on `vte-dense-cells` 0.93 (227 against 244 MB/s;
84 against 70 instructions a byte: an SGR sequence per few characters, not
analysed further), kitty on `frames-img-sixel` 0.70 (1 447 against 2 062: both
skip the DCS, kitty at 3.7 instructions a byte, ours 17.6).

**`cat` and `vte-region-top` against Ghostty: ahead with more
instructions.** `cat`: 34.0 against 20.6 instructions a byte and still 1.50
times faster; `vte-region-top` 17.6 against 9.2 and 1.47. The previous run
measured why (its page-fault and system-time table, `perf stat`, kept in
git at `8fa1c964`): with the history at the protocol's 10 000 lines Ghostty's
page memory comes from the kernel (1.25 times our page faults on `cat`, 2.4 on
the scrolling loads, 1.8 to 2.9 times our system time), while once our ring is full the
rows are recycled with no allocation. That table was not re-measured here.

**Allocation.** Wasm is at 0 on 12 loads, under 0.5 on 21 of 22; AOT under
0.4 B a byte except `frames-spinner`'s 1.8 (31 bytes a frame). Unchanged from the previous run.

**twk AOT's RSS** is 57 MB with a full history against 22 (Ghostty) and 39
(Alacritty) (the history's words alone are 9.6 MB; the rest is Dart heap
headroom), as before.

**Layout noise.** Of the 22 AOT loads, 13 moved by more than 5 % against
prev. Nine of them have a port behind them and instructions down 6 to 42 %
(`uni-cjk`, `uni-emoji`, `vte-cursor-motion`, `vte-region-*`,
`vte-scrolling-lines`, `frames-dash`, `frames-tree-all`, `frames-wrap`,
`frames-wrap-bidi`; `frames-wrap*` -6 to -7 %). Four have not: `vte-medium-cells` 0.95
(instructions +0.6 %), `color` 0.96 (-2.0 %), `frames-log-bar` 1.06 (-3.8 %)
and `uni-mixed` 1.06 (-2.5 %), within the up to 10 % that code placement
alone moves an AOT time (`termcore-layout.md`: 17 to 21 % on
`copyAscii`'s own loop), and are not claimed as changes. No claim above
rests on a time change of under 10 % on a path whose instructions did not
change. On wasm, nothing is below 0.97 against prev. The three runs of one
build agree within 5.1 % (AOT) and 4.6 % (wasm); 0.4.0's wasm read
up to 19 % apart on `frames-log-bar` and xterm.js up to 64 %
on the same load (timer granularity of 1 ms frames).


## What is not measured here

- Peak RSS, allocation counts and collections for AOT are the JIT's (the
  profiler needs the VM service); real AOT heap sizes differ a little.
- kitty's numbers include Python glue (about 1 us a chunk, 3 calls); small
  frames loads (31 to 550 B a chunk) are dominated by it.
- Ghostty's page memory is not in its allocation column; its RSS is.
- Nothing is drawn: this is not a terminal's frame rate, part 2 of the plan.

## History: the run at `155b4753` (twk_term before the Ghostty-gap ports)

Kept as it was written, labelled with its commit (`8fa1c964` is the commit of
this file with every table of that run, the frames, allocation and RSS tables
included). Its "now" columns are the build `155b4753`.

### Its result in brief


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
  against 21), it is time Ghostty spends in the kernel (the page-fault table in `8fa1c964`).


### Its throughput table, MB/s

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


### Its instructions per input byte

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


