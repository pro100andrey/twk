# twk_term: what F37 costs under dart2wasm (termcore-f37-wasm)

Research slice 4 of `termcore-gap-rows.md`; nothing in `packages/` of this
repository changed. Prototype: `twk-termbench/f37-wasm` (a worktree of this
repository, branch `f37-wasm`, from `d1459f1f`): `1d114c1a` is **cache-only**,
HEAD with `_Rows` put back to the pre-F37 ring of references (a
`List<TerminalLine?>`, `moveUp`/`_moveDown` by `setRange` under dart2wasm) and
`rotateUp`/`rotateDown` over it, the cursor-row cache kept; the `twk_term`
suite passes (800 tests). It is the "reference ring for wasm only" of the task
in its simplest form, so the conditional import was not written: its result
is this build's. Method as in `termcore-rows.md`: s1, `flock
~/twk-dn/timing.lock`, CPU 15, `time 15`, wasm `-O2` under node 26.15,
`perf stat instructions:u` over `time N` minus `time 1`. The harness is
`twk-termbench/dart/tb_*.dart` copied to `~/twk-dn/termcore-f37-wasm-loss/h/`
with four compile-time switches (below); the data are in that directory
(`q-*.out`, `wi-steady.txt`, `gc*.log`, `prof/`).

## Answer in short

- **The `uni-cjk` loss (-8 to -10 % in the protocol) is not in F37's code.** It
  is where the protocol's median lands relative to V8's scavenges. The best of
  15 rounds is level (13.5 ms against 13.4 ms, three runs each); with the
  history already full (one terminal for all rounds) it is level (638 against
  637 MB/s); with a semi-space too big to scavenge in it is level (445 against
  451 MB/s, -1.5 %, the +1.5 % of instructions); with a collection forced
  before each round it is level; the instructions a round retires are +1.5 %
  (+0.2 % with the history full). Only the median of rounds that start on a
  fresh terminal, 10 000 lines of 1 KB each allocated in every round and a
  scavenge landing in or after that fill, shows it.
- **`vte-region-top` (-5 %) and `vte-scrolling-lines` (-2 %) are the same
  thing**: best-of-15 12.5 against 12.4 ms and 11.4 against 11.2 ms.
- **`vte-scrolling` (1 character per line) is a real, small loss on wasm**:
  best-of-15 52.5 against 50.4 ms (+4 %), 147 against 155 MB/s by the median,
  151 against 158 with the history full. It is **not** the bounds checks
  (a build with `--omit-bounds-checks` still retires +1.4 % instructions,
  1167.5 against 1150.9 M, and its times are level, best 51.4 against 51.6 ms,
  where the checked ones read 54.7 against 53.9) and
  not many instructions (+0.1 to +0.65 %): about 0.7 ns a line, the second
  dependent load of `_pool[_ring[p]]`, on a line that takes 13 ns.
- **Everywhere else F37 retires fewer or equal instructions under wasm** with
  the history full: scrolling-lines -5.7 %, region-top -4.0 %, region-bottom
  -0.8 %, uni-emoji -1.6 %, cat -1.4 %, uni-cjk -0.4 %, light-cells -0.2 %.
- **Recommendation: no port, no conditional import.** Keep F37 on wasm. What a
  reference ring would buy there is 4 % of one synthetic load, for a second
  implementation of `_Rows` (about 200 lines) and a test matrix to hold it
  equal. The earlier reading in `termcore-gap-rows.md` ("on wasm it is a net
  loss", option (b)) rests on medians the GC moves and is withdrawn; its slice
  4 is **none**. One thing to port to the harness, not the core: a median over
  rounds that start on a new terminal is not a measurement of the code (below).

## What was measured

Builds: `head` (`d1459f1f`, F37 + cache) and `cache` (`1d114c1a`). The same
two with `-DSTEADY=true` (one emulator for all rounds, the first round fills the
history: no allocation, no collection afterwards), `-DGCROUND=true` (a forced
collection before each round, outside its timing), `-DSPLIT=n`, `-DPAD=n` (an
`n`-byte `Uint8List` allocated per round), `-DMAXCHUNK`; and with dart2wasm
`--omit-bounds-checks` (`nobc`).

### The protocol's medians (runs 1 to 3, sibling CPU 7 at 0 to 1 %, load 1)

wasm, MB/s (median of three, best of 15 rounds in ms), alternating head and cache:

| load | head | cache | head / cache | best head | best cache |
|---|---|---|---|---|---|
| uni-cjk | 526 | 588 | 0.895 | 13.53 | 13.44 |
| uni-emoji | 321 | 327 | 0.98 | | |
| vte-scrolling | 147 | 155 | 0.95 | 52.5 | 50.4 |
| vte-region-top | 601 | 635 | 0.95 | 12.49 | 12.44 |
| vte-scrolling-lines | 693 | 708 | 0.98 | 11.41 | 11.23 |
| vte-region-bottom | 682 | 675 | 1.01 | | |
| cat | 231 | 235 | 0.98 | 4.70 | 4.63 |
| vte-light-cells | 871 | 871 | 1.00 | | |

(Reproduces `termcore-gap-rows.md`: 8.4 % and 5.7 %.) AOT, same runs: uni-cjk
797 against 804, vte-scrolling 165 against 161, region-bottom 921 against 733
(F37's gain, +26 %), region-top 972 against 962, scrolling-lines 1032 against
1054, cat 423 against 447 (the history filling, +1.5 % instructions
there): nothing on the AOT side moves with this slice.

Runs 4 to 6, taken when s1's memory system was loaded by other jobs (sibling
CPU 7 at 0 % but the same loads 15 to 25 % slower, AOT cjk 660 instead of
800), keep the order: wasm cjk 401 to 429 against 438 to 475, best 15.8 to 16.5
against 15.6 to 17.4 ms.

### The history full, no allocation (`-DSTEADY`)

The same loads fed into one emulator, round 0 filling the history. wasm MB/s,
median of 3: uni-cjk 638 / 637 (head / cache), uni-emoji 342 / 338,
region-bottom 681 / 677, scrolling-lines 744 / 736, scrolling 151 / 158.
Only the last differs.

Instructions per round, wasm, the history full (M, `perf stat`, steady to
about 0.3 %; cycles in the same runs moved by 20 % with the neighbours and are
not used):

| load | head | cache | head / cache |
|---|---|---|---|
| cat | 90.3 | 91.6 | 0.986 |
| uni-cjk | 333.7 | 335.1 | 0.996 |
| uni-emoji | 492.2 | 500.3 | 0.984 |
| vte-light-cells | 274.4 | 275.0 | 0.998 |
| vte-region-bottom | 314.7 | 317.2 | 0.992 |
| vte-region-top | 310.9 | 323.8 | 0.960 |
| vte-scrolling-lines | 297.9 | 316.0 | 0.943 |
| vte-scrolling | 1250.5 / 1255.2 | 1251.4 / 1248.1 | 1.000 to 1.006 |

(vte-scrolling twice: the two reads differ by 0.5 %.) With the protocol's fresh
terminal, uni-cjk retires 354.3 and 354.8 M against 346.3 and 350.4 M: +1.5 %.

### Where the protocol's median comes from

- **GC**, `--trace-gc-nvp` of a uni-cjk run, quiet: 14 scavenges and one
  mark-compact against 13, pauses 41.3 against 36.1 ms in 16 rounds (+0.33 ms a
  round of the 1.6 ms of the median). Allocation is the same (194 against 192 MB
  in 16 rounds, 12 MB a round: the 10 000 lines). A scavenge whose young space
  holds the new terminal's lines copies them (3 to 5 ms), one that comes before
  the fill does not (0.2 to 0.5 ms); head's pauses in the steady rounds were
  1.8 to 1.9 ms three times running where cache's were 0.2, 0.2, 1.9 ms
  (`gcn-*`, `gc-*` logs). Which round a scavenge lands in is a function of the
  bytes allocated in the rounds before; F37's growth of its ring and pool
  (a few 100 KB of garbage in the 10 000-line fill: the doubling of two arrays
  and the free list) is enough to move it. I did not find a smaller cause.
- **V8 CPU profile** (`node --cpu-prof`, names kept: dart2wasm
  `--no-strip-wasm --no-minify`, then the SDK's `wasm-opt` passes with `-g`;
  `dart compile wasm` strips the names, and the build without them is
  `wasm-function[289]`), uni-cjk: `_Dispatch.printUtf8` 57.2 % (head) against
  58.5 %, `TerminalEmulator._scrollUp` 11.8 % (the line clear inlined in it;
  cache has `TerminalLine.clear` 5.0 % and `feed` 10.2 % against head's 4.6 %),
  `_Rows.scrollUp` 1.8 % against 1.6 %, `(garbage collector)` **12.5 % against
  8.5 %**. By ms of a round that is +0.7 ms in `printUtf8` (cold young
  lines after a scavenge) and +0.8 ms in the collector, no function of the rows.
- **Semi-space** `--min-semi-space-size=256 --max-semi-space-size=256` (no
  scavenge in the run): uni-cjk 445, 439, 443 (head) against 452, 448, 451
  (cache) MB/s; vte-scrolling 150.8 and 148.0 against 148.2 and 148.6 (a
  third head read of 134.8 was a disturbed run).
- **A collection before each round** (`-DGCROUND`, `--expose-gc`; the machine
  was loaded by other jobs, load 12 to 17, so only the pairs count): uni-cjk
  median 19.97, 19.45, 19.69 ms (head) against 20.14, 19.75, 17.74 (cache),
  region-top 16.2 against 15.9 to 17.1 (level), vte-scrolling 62.4, 64.4, 65.0
  against 59.5, 58.4, 59.7 (the real loss, here +5 to +10 % under load).
- A **padding** of the protocol (100 KB to 1.5 MB allocated per round) moved
  both builds by tens of percent and flipped their order in the one clean
  read, then the machine was taken over; I do not claim numbers from it, only
  that the protocol is that sensitive.

### Ruled out

- **The ring read or the two bounds checks of `_pool[_ring[p]]`**: the
  `--omit-bounds-checks` ceiling (not something a library can ask for: the
  `vm:unsafe:no-bounds-checks` pragma is VM only and dart2wasm has no
  counterpart) leaves the instructions +1.4 % (1167.5 against 1150.9 M) and
  the times level (best 51.4 against 51.6 ms; loaded machine, three pairs). An unchecked read that works under dart2wasm does not
  exist for a package, and would not help.
- **`call_indirect`, boxing, a conditional the VM-only pragma removed**: the
  wasm of `_Rows.scrollUp` (`wasm-dis` of the named build) has the checks and
  `array.get`s expected and no call; the steady wasm allocation is zero for
  both (`--trace-gc-nvp` of the alloc mode, the three loads).
- **F37's fill phase**: the first 24 chunks (the history fills in them) take
  5.21 ms (head) against 5.40 and 5.69 (cache) under wasm, the head faster.
- **A different ring layout**: the only candidates are the reference ring
  (cache-only: the table above) and the same ring with identity indices; the
  second is not worth the code (it would give the one-character line its
  0.7 ns back until the first region scroll, then lose it for the life of the
  terminal).

## Port slices

None. In particular:

1. **No reference ring behind a conditional import** (`dart.tool.dart2wasm`):
   +4 % of `vte-scrolling` on wasm only (best of 15), nothing measured on the
   rest, for a second `_Rows`, its tests and the cost of keeping both equal.
   AOT keeps F37 (region-bottom +26 %).
2. **Do not read the wasm medians of the frame-less term loads as a measure of
   the rows or the print loops.** A change that adds or removes a few 100 KB of
   allocation in a history fill moves `uni-cjk` by ±10 % on wasm without a
   changed instruction. For wasm judge by best of rounds and by instructions
   (`perf stat` with the history full), as `FLEET.md` says for AOT, and
   quote the median only beside them. The termbench harness would do better
   with a forced collection before each round (the switch used here); that is
   `twk-termbench`'s to take, which is read-only for this slice.
3. Withdraw "F37 is a net loss on wasm" and option (b) from
   `termcore-gap-rows.md` and `termcore-rows.md`'s decision paragraph when the
   port slices land.

## Honest notes

- s1 was taken over by other agents' jobs (load 13 to 25) for most of the time
  after the first third; what is claimed rests on the first three alternating
  runs of each build (quiet, sibling idle), the best-of-15 columns, and the
  instruction counts. The `-DGCROUND`, `nobc`, `PAD` and split timings were
  taken loaded and are quoted only as pairs.
- Why head's scavenges land worse is not explained; the sign of the effect is
  not even stable across padding. I did not find F37 code responsible.
- `vte-scrolling`'s 4 % is in the cycles, not the instructions (+0.1 to +0.65 %),
  and cycle counts on a shared s1 were not usable; "the second dependent load"
  is the reading that fits, not a measured cause.
- The named wasm build is slower than the stripped one (uni-cjk 458 against
  526 MB/s), so the profile shares are of its shape only.
- `wasm_alloc` and the frame benchmark were not run: nothing here is a port.
