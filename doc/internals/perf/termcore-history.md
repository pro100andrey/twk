# twk_term: scrollback growth without GC pressure (S8), not adopted

Task `termcore-history-pool`. Base: `4407859e` (rows as indices into a pool,
F37). Two prototypes, measured against it, neither landed: no code change.

## The question

While the history fills, every scrolled-off row is replaced by a new
`TerminalLine` (an object and a `Uint64List`, 120 columns = 960 B), so a round
that scrolls 10000 lines allocates and the scavenger copies about 10 MB. Once
the history is full, the ring recycles its oldest line as the new bottom row:
no allocation, no copy, no write to history memory at all.

How much the growth costs, from one emulator fed the same load once and
twice (`perf stat`, AOT, minus process start): `cat` 17 M instructions and
about 20 M cycles more in the first pass than in the second (a round is 61 M
instructions, 25 to 33 M cycles); vte-scrolling-lines 17 M instructions, 13 M
cycles. So growth is up to half of a `cat` round and about a third of a
scrolling-lines one: the room is real, and only the rounds that do not scroll
much past the limit see it.

## Prototypes (scratch copies, `/tmp/tm-fleet/tui/a074`, s1 `varA`, `varE`)

- **A, copy into blocks.** The history leaves `_Rows`: a `Scrollback` of
  blocks of 64 lines' words (one allocation per block, filled with blanks),
  a ring of slots over them, per-slot `used` and `wrapped`. Scrolling copies
  row 0's `used` words in and the row's own `TerminalLine` goes on as the
  bottom row, so no line is ever allocated after construction; a history line
  read back is a copy; the style/glyph sweep walks the blocks. 791 tests of
  twk_term pass (JIT, asserts on).
- **E, lines as views.** The growth takes lines whose words are
  `Uint64List.sublistView` slices of 256 KB blocks (one allocation per block,
  old space, never scavenged); the ring is untouched, so the steady state
  stays zero-copy. Public API untouched.

## Method

s1, `flock ~/twk-dn/timing.lock`, CPU 15, `time 15`, 3 runs per variant
alternating (base, A, E), AOT (`tb_vm`) and dart2wasm `-O2` under node 26.15.
Load average 2.4 to 3.4 (others' jobs, not pinned to CPU 15), the sibling
CPU 7 idle (user ticks unchanged across the runs): the times count, and
agree with the instruction counts. Instructions, cycles and page faults:
`perf stat` of `time 6` minus `time 1` over five rounds (kernel instructions
are not countable on s1: `perf_event_paranoid` 2, `instructions:k` not
supported; page faults stand for the kernel side). Allocation under wasm:
`gcsum.py`. Peak RSS: `VmHWM` of `tb_vm time 3`, history limit 10000, 120
columns.

## Results

Per round, AOT (median of 3 runs, range as % of base in brackets):

| load | base | A | E |
|---|---|---|---|
| cat ms | 9.17 | 11.52 (+26 %) | 10.74 (+17 %) |
| cat instr / cycles / page faults | 61.5 M / 24.6 M / 2149 | 74.0 / 28.3 / 1853 | 81.5 / 29.5 / 2918 |
| scrolling-lines ms | 13.75 | 21.90 (+59 %) | 19.30 (+40 %) |
| scrolling-lines instr / cycles / pf | 164.0 / 34.0 / 1146 | 179.6 / 55.9 / 1870 | 217.5 / 51.6 / 3186 |
| region-top ms | 15.77 | 22.58 (+43 %) | 18.52 (+17 %) |
| region-top instr / cycles / pf | 175.3 / 36.6 / 1145 | 198.0 / 57.1 / 1878 | 229.1 / 52.9 / 3173 |
| vte-scrolling ms | 97.36 | 173.65 (+78 %) | 105.26 (+8 %) |
| vte-scrolling instr / cycles / pf | 1242.7 / 241.5 / 1146 | 1843.8 / 423.0 / 1875 | 1278.1 / 258.7 / 3217 |
| frames-list-scroll ms | 0.20 | 0.22 | 0.23 |

Under wasm (ms per round): cat 16.7 / 19.1 / 41.5, scrolling-lines
25.1 / 28.4 / 61.0, region-top 27.8 / 32.0 / 63.7, vte-scrolling
106.6 / 123.8 / 128.2, frames-list-scroll 0.45 / 0.35 (A, 68 to 88 % of base)
/ 0.72 (E). Allocation under wasm, frames-list-scroll: 5.69 B per input
byte base, 5.00 A (-12 %), 39.9 E (cat 29.8 B/byte under E, none in base).
Peak RSS (VmHWM, MB): base 58.5 to 59.5 (75.6 with cat's round), A 61.4 to
61.8, E 87.1 to 87.5.

## Why neither wins

- **A** removes the growth but pays for every scroll after it: row 0's words
  are written to history memory (up to 960 B of cold lines, past the caches),
  where the base writes nothing, because the oldest line is the new row.
  vte-scrolling (4 M one-character lines) goes from 1243 M to 1844 M
  instructions, +48 %, 150 instructions a line, the two `setRange` calls and
  the slot bookkeeping; the cycles of every scrolling load go up 1.5 to 1.8 x.
  The one thing it gains is wasm's frames-list-scroll (a load of 44 KB that
  hardly leaves the growth), by 12 to 30 %. A copy cannot be made as cheap as
  a rotation of pointers.
- **E** keeps the rotation but puts views on the hot path: once the ring has
  recycled, the screen's rows are views, and `words[x]` on a view does not
  take the typed-data fast path (+30 % instructions on scrolling-lines, +33 %
  on cat, with 1.4 to 2.8 x the page faults: the 256 KB blocks go to the old space and
  are mapped and unmapped each round). Under wasm a view is a slow path
  everywhere (2 to 2.6 x). A micro benchmark of a view in a field read had
  shown nothing, the emulator's loops show it.
- A history stored by `used` columns only (variable-length lines) would cut
  the memory for text, but is the same copy as A.

## Decision

Not adopted: by the task's rule the scroll loads must gain and RSS must not
grow; both prototypes lose on every scroll load but one tiny wasm one, A and
E by 8 to 78 % in time, and E grows RSS by 48 %. The base's steady state (a
pointer rotation, no allocation, no copy) is the floor to beat, and what
growth costs (a third to a half of a short `cat` round, none of a long
scroll) is not recoverable by moving the bytes, only by fewer bytes: a line
that allocates less than its width, which `TerminalLine.width == words.length`
and the reflow forbid today. A bound for a future try: growth is 17 M
instructions and 13 to 20 M cycles a round on these loads; a design must not
add more than that to the steady state, which A (+15 to +600 M) does.

No code was changed, so there are no tests or wasm budgets to ratchet, and
the cross-version state dump has nothing to compare (the tree is the base).
