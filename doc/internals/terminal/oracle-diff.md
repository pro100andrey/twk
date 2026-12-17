# Differential oracle: twk_term against libghostty-vt and alacritty_terminal

Task `term-oracle-diff`, part of `term-conformance`. Tested commit: `66d82e07786f6cfa7db6091e006a503f66ba433b`
(`packages/twk_term` built from `git archive` of that commit, not from the working tree).

The same bytes go to three emulators and the final grids are compared cell by cell:

- twk_term (`TerminalEmulator`, Dart AOT; default text mode, `TextMode.legacy`),
- libghostty-vt (Ghostty's core, C API, as built under `~/twk-dn/termbench` on s1),
- alacritty_terminal 0.26 (Rust).

A difference is a finding only when twk_term is the odd one out (both others agree) and the sequence is one
`packages/twk_term/doc/emulation.md` says is spoken. Everything else is classified and counted, not acted on.

## Method

**Harness.** Locally `/tmp/tm-fleet/tui/01a2/oracle` (a git repository), on s1 `~/twk-dn/term-oracle-diff/oracle`
(results in `res/*.json`). `twk-termbench` is not touched; its loads and subjects are reused.

- `c/dump_ghostty.c`, `rust/src/main.rs`, `dart/dump_twk.dart`: three dumpers with one protocol. stdin: cases
  (`u32 nchunks`, per chunk `u32 len` and bytes; the high bit of `nchunks` asks for a dump after every chunk). A case
  is a fresh terminal. Output per case: cursor `x y pending visible`, scrollback line count, the last 8 scrollback
  lines, every screen row, `@end`.
- `py/oracle.py`: the three as persistent processes, parse, normalise, compare, classify, shrink.
  `py/gen.py`: the grammar fuzzer. `py/run.py`: `fuzz` and `files` modes. `py/probe.py`: one case by hand.
  `py/families.py`, `py/summ.py`: grouping of the shrunk reproducers. `py/intended.py`: the unspoken-feature cases.
- A cell is dumped as text (all code points, so a combining mark or a ZWJ sequence is part of it), width (1, 2, or
  0 for the trailing half of a wide glyph), SGR attributes (bold, dim, italic, blink, reverse, hidden, strike,
  overline), underline style 0..5, foreground, background and underline colour.

**Normalisation** (differences of representation only): blank, space and erased cell are one (`20`); the leading
spacer of a wide glyph that did not fit at the end of a row is a blank of width 1; colours are `d` (default), `pN`
(palette entry) or `xRRGGBB`, alacritty's named colours mapped to palette 0..15 and its Foreground/Background/Cursor
to `d`; a hyperlink, semantic prompt marks and the cursor shape are not dumped. alacritty_terminal has no blink and no
overline attribute: those two bits are compared between twk_term and libghostty-vt only (class `twk1` below).
Compared per case: cursor x/y, pending wrap, cursor visibility, scrollback count, scrollback text and wrap flag of
the last 8 lines, and per screen row its wrap flag and per cell the seven fields above.

**Classification.** Per differing aspect (a category at a location): `twk` = twk_term against two agreeing
oracles; `ghostty` / `alacritty` = that terminal alone differs (twk agrees with the other); `all` = three different
answers; `twk1` = blink/overline, twk against libghostty-vt only. A case is `agree`, `oracles-disagree` (no `twk`
aspect, at least one other) or `twk-differs` (at least one `twk` or `twk1` aspect); `crash` when a subject died.
Intended differences are the features emulation.md says are not spoken (table below), found by a rule on the
minimal reproducer.

**Shrinking.** Every `twk-differs` case is shrunk (delta debugging over bytes, chunk cuts kept only while needed, a
candidate must keep the same category differing with twk alone). When the original input was valid UTF-8 a
candidate that cuts a character is refused: without that rule the shrinker rediscovers the invalid-UTF-8 family
below from every case. Reproducers are grouped in families by their shape (`py/families.py`).

**Fuzzer.** A grammar of xterm's ctlseqs over a 20x8 screen with 1000 lines of scrollback: text (ASCII, CJK,
emoji, ZWJ sequences, flags, skin tones, VS15/VS16, combining marks, Thai, Devanagari, malformed UTF-8, C1 bytes in
the `full` grammar), C0 controls, ESC sequences (charsets, DECSC/DECRC, IND/RI/NEL, DECALN, RIS...), CSI with
random parameters (empty, 0, 1, small, huge, `;` and `:` sub-parameters, private markers, intermediates) for every
final emulation.md lists (`spoken` grammar) and in the `full` grammar also rectangle operations, DECLRMM, DECCOLM and
random finals, SGR with every colour form including truncated ones, OSC (0 1 2 4 7 8 9 10 11 12 22 52 104 133 777),
DCS, APC/PM/SOS, a control byte or a cancel inserted in the middle of a sequence (5 %), and in 30 % of the cases
the bytes cut into 2 to 4 writes. Half the cases first fill the screen with coloured rows so that erases and
scrolls show.

**Rerun** (on s1, in `~/twk-dn/term-oracle-diff/oracle`; `twk/` beside it is the `git archive` of the commit, with
`dart pub get` done; `bash build.sh` builds the three dumpers from the termbench subjects):

```sh
python3 py/run.py fuzz --grammar spoken --seeds 0:20 --per-seed 500      # 10000 cases, about 15 s + shrinking
python3 py/run.py fuzz --grammar full   --seeds 100:120 --per-seed 500
python3 py/run.py fuzz --grammar spoken --mode graphemes --seeds 0:20     # twk with TextMode.graphemes
python3 py/run.py fuzz --grammar spoken --mode2027 --seeds 0:20           # CSI ? 2027 h first
python3 py/run.py fuzz ... --exclude badutf8,strbel,zwchars,oscnosemi,ilcol,ris,sgrcolon   # known families out
python3 py/run.py files --kind loads --shrink     # the 22 standard loads of termbench (120x50, 10000 lines)
python3 py/run.py files --kind fixtures           # packages/twk_term/test/fixtures (80x24)
python3 py/intended.py                            # the unspoken features
python3 py/probe.py '\e[1:mb'                     # one case by hand, the three answers
python3 py/families.py res/fuzz-spoken-legacy-0-20.json [--list FAMILY]
```

## What was compared, and the counts

| input | cases | agree | oracles disagree | twk differs | subject died |
|---|---:|---:|---:|---:|---:|
| fuzz, `spoken` grammar, seeds 0..19 | 10000 | 4999 | 3869 | 1113 | 19 (twk) |
| fuzz, `full` grammar, seeds 100..119 | 10000 | 5291 | 3875 | 813 | 21 (twk) |
| fuzz, `spoken`, twk in `TextMode.graphemes` | 10000 | 4313 | 2658 | 3010 | 19 (twk) |
| fuzz, `spoken`, `CSI ? 2027 h` first, known families left out | 10000 | 5101 | 4017 | 882 | 0 |
| fuzz, `spoken`, known families left out, seeds 300..359 | 30000 | 18065 | 11249 | 686 | 0 |
| the 22 standard loads (whole, 120x50) | 22 | 5 | 16 | 1 | 0 |
| the 6 fixtures (bash, htop, less, nano, git log, chat demo) | 6 | 5 | 1 | 0 | 0 |

(The grammar fuzzer runs at 200 to 1000 cases a second. The 2027 run is twk against libghostty-vt in effect:
alacritty_terminal has no mode 2027.)

Where the oracles disagree among themselves, in the first row, as cases having an aspect with that odd one out
(a case can count in several): libghostty-vt alone 2916 times in the cell text, 1936 in the cursor, 1370 in the
width, 490 in wrap flags; alacritty_terminal alone 1420, 565, 356, 257; no two agree (`all`) 644, 418, 118, 0.
libghostty-vt is the odd one far more often: it prints a character for DEL, resolves a count of 0 and a lone `;`
differently (IL/DL/SU with 0 do nothing), limits the scrollback by pages (its count is 9664 to 9963 where the
others have 10000). alacritty_terminal keeps the column on IL/DL, executes C1 bytes (libghostty-vt and twk_term print
U+FFFD), piles a combining mark onto one cell on REP and has no blink or overline.

**The standard loads.** 5 agree on every cell and the whole state (the `vte-*` loads without scrolling). 16 differ
only among the oracles: the scrollback count (libghostty-vt trims by pages: 9664 to 9963 lines of 10000 on `cat`, `color`, `uni-*`, the
`vte-*` loads that scroll; alacritty_terminal has one history line more than the others on seven `frames-*` loads),
libghostty-vt's width of a regional indicator at the last column of `frames-list-scroll`, `-log-bar`, `-spinner`
and `-wrap` (8 to 16 cells) and its handling of
emoji in `uni-emoji` (1883 cells). One load, `frames-shift`, differs with twk alone, in one aspect: the pending
wrap after text at the last column with autowrap off (below). No load shows a text, width, colour or attribute
difference with twk_term alone.

**The fixtures.** 5 agree on all three; `bash` differs in 2 cells of alacritty_terminal alone.

## twk_term bugs (each a tm task under `term-conformance`, area `packages/twk_term`)

Counts are shrunk cases of the first row (cases counted once per category in which twk alone differs).

| task | family | reproducer | cases |
|---|---|---|---:|
| `term-bug-osc8-crash` | `ESC ] 8 BEL` throws `RangeError` out of `feed` (dispatch.dart:697) | `1b 5d 38 07` | 19 died |
| `term-bug-utf8-invalid` | one U+FFFD where the others print two (`ED A0`, `C0 AF`); an invalid lead byte at the end of a write is held back | `a\xed\xa0b`, `a\xc0` | 783 |
| `term-bug-string-bel` | APC, PM, SOS strings end at BEL (they end at ST) | `\e_x\x07a` | 253 |
| `term-bug-zero-width-chars` | U+200B and U+FEFF are dropped from the cell text | `a​b` | 191 |
| `term-bug-ris-scrollback` | RIS keeps the scrollback | `abc\e[S\ec` | 102 |
| `term-bug-sgr-subparams` | `:` sub-parameters of a plain SGR parameter or empty parts of a colour are applied (`1:`, `40:`, `38;5:`) | `\e[1:mb` | 50 |

Each task holds the reproducer bytes, the three answers and the test to add.

## twk_term differs from both oracles, judged not to be a bug

- **IL/DL count 0 and the cursor column** (210 cases). `CSI 0 L` / `CSI 0 M`: twk_term treats 0 as 1 (xterm's
  default rule) and moves the cursor to column 0 (DEC STD 070, as `CSI L` does in libghostty-vt too); libghostty-vt
  does nothing, alacritty_terminal inserts with count 0 and keeps the column. The two oracles agree on the cursor
  only by coincidence; the grids all differ. `CSI 0 S` the same (alacritty_terminal and twk scroll, libghostty-vt not).
- **REP is capped at one screen** (`n` at most width x height; 64 cases: `a\e[300b` on 20x8 repeats 160 times,
  the oracles 300). A deliberate limit of `_repeat`, not in emulation.md: add it there.
- **The wrap flag of a row after an erase** (59 cases): ED 2, DECSED and DCH clear it in twk_term, both oracles keep
  a stale flag on a blank row. Visible only when the screen is resized and rewrapped.
- **Autowrap off leaves no pending wrap** (`frames-shift`, 1 case; `\e[?7l` text to the last column `\e[?7h` text):
  twk_term overwrites the last column as xterm does (as far as the xterm docs and source say; not verified against
  an xterm here), both oracles keep the pending flag and wrap. Check with esctest2 before deciding.
- **Mode 2027 and Thai or Indic clusters.** With `CSI ? 2027 h` or `TextMode.graphemes` twk_term joins a spacing
  mark (U+0E33, a virama conjunct) to its base by UAX #29, libghostty-vt does not; with `TextMode.graphemes` set from
  the start the emoji, ZWJ and flag cases (3010 cases) are twk_term's deliberate grapheme clustering against two
  oracles that are code-point terminals when 2027 is off. Not bugs; the default mode is the oracles' (1113 cases in
  the first row, none of them an emoji).
- **Blink and overline** (16 cases): libghostty-vt is the only oracle. `CSI 5 ; m` leaves blink in libghostty-vt but
  resets it in twk_term (the trailing empty parameter is a 0), and `CSI 5 : m` the other way round; it is the SGR
  sub-parameter family above, see `term-bug-sgr-subparams`.

## Unspoken features (emulation.md "Not spoken"): intended differences

`py/intended.py` runs one case for each; the rule labels in the fuzz results are `132 columns`, `C1 controls`,
`rectangle operations`, `left/right margins`, `double-size lines`, `sixel / kitty graphics`.

| feature | twk_term | libghostty-vt | alacritty_terminal |
|---|---|---|---|
| DECLRMM `?69h` + DECSLRM | unknown mode, margins not set | margins set, text wraps inside | as twk_term |
| DECDWL / DECDHL (`ESC # 3..6`) | single width | single width | single width |
| DECCOLM `?3h` | ignored | ignored | clears the screen |
| DECFRA / DECERA / DECCRA / DECCARA | ignored | ignored | ignored |
| sixel (DCS q) | string skipped | skipped | skipped |
| C1 as a single byte (`0x9b`, `0x85`) | U+FFFD | U+FFFD | the control is executed |

So the oracles run neither double-size lines nor rectangles either (libghostty-vt only DECLRMM); the unspoken
list costs twk_term a difference against exactly one oracle each time, and no cell of the standard loads or
fixtures. In the `full` grammar the labelled cases are 180 (C1 bytes) and 19 (DECCOLM).

## Limits of this comparison

- Two oracles, neither is xterm. Where both agree against twk_term and xterm does what twk_term does (autowrap off,
  IL/DL), the right answer needs xterm itself or esctest2 (`term-conformance` plans it).
- Chunk cuts are random; each case is one fresh terminal on one size (20x8, loads 120x50, fixtures 80x24). Resize,
  the alternate screen's own scrollback and mouse or key encoding are not exercised.
- Answers (DA, DSR, DECRQM) and OSC effects other than the grid are not compared.
- libghostty-vt counts scrollback by pages; its count and its trimmed text are not comparable past the limit.
- Cases are 1 to 12 sequences long; a bug needing a long history (a scroll region plus insert mode plus a resize)
  is out of reach of seeds 0..360.
