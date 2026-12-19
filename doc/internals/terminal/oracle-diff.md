# Differential oracle: twk_term against libghostty-vt and alacritty_terminal

Task `term-oracle-diff`, part of `term-conformance`. Tested commit: `66d82e07786f6cfa7db6091e006a503f66ba433b`
(`packages/twk_term` built from `git archive` of that commit, not from the working tree). Re-run by
`term-conformance-refresh` on `679f2581ad3bef57956058d1e8b632c2e9dc021c` (after the nine twk_term fixes: osc8,
utf8, string-bel, sgr-subparams, zero-width, ris-scrollback, decsc-wrap, autowrap-pending, decid), same seeds, on s1
in `~/twk-dn/term-conformance-refresh/oracle`. Re-run again by `term-bugs-2` on `f15cb434` (after `term-bug-wide-last-column-nowrap`,
`term-bug-zero-width-more`, and `term-bug-el-pending-wrap` found to be twk_term's right), same seeds, on s1 in
`~/twk-dn/term-bugs-2/oracle`. Re-run again by `term-bug-rep-zero-width` on that commit plus its fix, same seeds, on s1 in
`~/twk-dn/term-bug-rep-zero-width/oracle`; the numbers below are that re-run's.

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
`dart pub get` done; `bash build.sh` builds the three dumpers from the termbench subjects; `dart/dump_twk.dart` reads cells through `glyphAt` and `styleAt` since the packed-cell change):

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
| fuzz, `spoken` grammar, seeds 0..19 | 10000 | 5344 | 4260 | 396 | 0 |
| fuzz, `full` grammar, seeds 100..119 | 10000 | 5540 | 4114 | 346 | 0 |
| fuzz, `spoken`, twk in `TextMode.graphemes` | 10000 | 4590 | 2940 | 2470 | 0 |
| fuzz, `spoken`, `CSI ? 2027 h` first, no family left out | 10000 | 4528 | 4559 | 913 | 0 |
| fuzz, `spoken`, no family left out, seeds 300..359 | 30000 | 16191 | 12610 | 1199 | 0 |
| the 22 standard loads (whole, 120x50) | 22 | 6 | 16 | 0 | 0 |
| the 6 fixtures (bash, htop, less, nano, git log, chat demo) | 6 | 5 | 1 | 0 | 0 |

(The grammar fuzzer runs at 200 to 1000 cases a second. The 2027 run is twk against libghostty-vt in effect:
alacritty_terminal has no mode 2027.)

Where the oracles disagree among themselves, in the first run's first row (not re-counted), as cases having an aspect with that odd one out
(a case can count in several): libghostty-vt alone 2916 times in the cell text, 1936 in the cursor, 1370 in the
width, 490 in wrap flags; alacritty_terminal alone 1420, 565, 356, 257; no two agree (`all`) 644, 418, 118, 0.
libghostty-vt is the odd one far more often: it prints a character for DEL, resolves a count of 0 and a lone `;`
differently (IL/DL/SU with 0 do nothing), limits the scrollback by pages (its count is 9664 to 9963 where the
others have 10000). alacritty_terminal keeps the column on IL/DL, executes C1 bytes (libghostty-vt and twk_term print
U+FFFD), piles a combining mark onto one cell on REP and has no blink or overline.

**The standard loads.** 6 agree on every cell and the whole state (the `vte-*` loads without scrolling, and `frames-shift` since the pending-wrap fix). 16 differ
only among the oracles: the scrollback count (libghostty-vt trims by pages: 9664 to 9963 lines of 10000 on `cat`, `color`, `uni-*`, the
`vte-*` loads that scroll; alacritty_terminal has one history line more than the others on seven `frames-*` loads),
libghostty-vt's width of a regional indicator at the last column of `frames-list-scroll`, `-log-bar`, `-spinner`
and `-wrap` (8 to 16 cells) and its handling of
emoji in `uni-emoji` (1883 cells). No load differs with twk_term alone any more (`frames-shift` did, in one aspect:
the pending wrap after text at the last column with autowrap off, fixed by `term-bug-autowrap-pending`).

**The fixtures.** 5 agree on all three; `bash` differs in 2 cells of alacritty_terminal alone.

## twk_term bugs (each a tm task under `term-conformance`, area `packages/twk_term`)

All six filed by the first run are fixed (`term-bug-osc8-crash` e3626b41, `-utf8-invalid` d20709be, `-string-bel`
2dc95ab0, `-sgr-subparams` 6e2d8fd0, `-zero-width-chars` a5e5954d, `-ris-scrollback` 260538a4), and so are
`term-bug-decsc-wrap` and `term-bug-autowrap-pending` (c35efd3d, edefcb62). In the re-run no subject died (19 and 21
did), the families `ESC ] 8`, `RIS keeps the scrollback`, `APC/PM/SOS end at BEL` are gone from the shrunk reproducers,
and `spoken` seeds 0..19 went from 1113 to 435 cases where twk_term differs. What the families still show is, by the
labels of `py/families.py` (shrunk reproducers of the first row: IL/DL cursor column 221, other 146, C1 bytes 144, REP
61, wrap flag after erase 60, invalid UTF-8 53, zero-width 44, SGR colon 31, blink/overline 14; the first four
the judged-not-a-bug and intended kinds below):

| task | family | reproducer |
|---|---|---|
| `term-bug-zero-width-more` (fixed, ef12e638) | a second zero-width character, a combining mark after U+200B or U+FEFF, and U+202A..U+202E were dropped from the cell text; both oracles keep them (xterm drops them, so the kept set follows the oracles: see emulation.md) | `B\xe2\x80\x8b\xe2\x80\x8d`, `g\xef\xbb\xbf\xcc\x82` |
| `term-bug-wide-last-column-nowrap` (fixed, 7b8f23b9, f15cb434) | a wide character at the last column with autowrap off was written over the previous cell; both oracles drop it, and so does xterm (`dotext`) | `\e[?7l` 19 characters `\xef\xbc\xa3` |
| `term-bug-el-pending-wrap` (held: twk_term is right, 1cd5dd3d) | EL at a pending wrap: xterm's `ClearInLine` resets the wrap and erases the cursor's cell, as twk_term does; Alacritty keeps both (`erase_in_line` of ref-tests.md is now `intended`) | `abcde\e[0KX` on 5 columns |

The third run (`term-bugs-2`, `f15cb434`): `spoken` seeds 0..19 went from 435 to 407 cases where twk_term differs (the label
`zero-width` from 44 to 19 reproducers: what is left of it is other families, IL/DL and REP, whose reproducer has a ZWNJ or
a byte order mark in it, and a REP after a zero-width character, which twk_term repeated the cell before it for and
libghostty-vt did not: filed and fixed by `term-bug-rep-zero-width`, below), `full` 367 to 348, seeds 300..359 1273 to 1221, the standard loads (6 agree, 16
oracles disagree, 0 twk_term) and the fixtures (5 agree, 1 oracles disagree, 0) as before.

The fourth run (`term-bug-rep-zero-width`): the REP after a zero-width character, which was left unfiled above, was a twk_term
bug: xterm's `CASE_REP` repeats `lastchar` only where `CharWidth(lastchar) > 0`, and `lastchar` is the last character
printed, a mark or a format character included, so REP after one repeats nothing (it does not fall back to the base
before it); both oracles agree with xterm, twk_term repeated the cell it had joined it to (`e\xcc\x81\e[b`, `\xe2\x80\x8b`
after a letter, `\xf0\x9f\x87\xb8\xe2\x80\x8d\e[b`). Fixed in `emulator.dart` (`_lastGlyph` is none after a join or a
cluster that ends in a zero-width code point). `spoken` seeds 0..19 went from 407 to 396 cases where twk_term differs, `full`
348 to 346, graphemes 2477 to 2470, 2027 926 to 913, seeds 300..359 1221 to 1199; the standard loads (6 agree, 16 oracles
disagree, 0 twk_term) and the fixtures (5 agree, 1 oracles disagree, 0) as before.

Not tasks yet: the `SGR colon` residuals are `38;5;` with an empty index (`\e[38;5;m`: twk_term takes colour 0, libghostty-vt
the default, the two oracles are not alike) and `58;2;;;` ones, which the oracles disagree on; a count of 0 after a
region that does not fit (`\e[30;100r\e[0S`, twk_term scrolls once). The 2027 and the 300..359 rows are run without any
family left out, which is why their counts rose against the first run's, which left five families out.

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
- **Autowrap off leaves no pending wrap**: settled the other way (xterm keeps the pending wrap whatever DECAWM says,
  see esctest.md); twk_term does since edefcb62 and `frames-shift` agrees on all three.
- **Mode 2027 and Thai or Indic clusters.** With `CSI ? 2027 h` or `TextMode.graphemes` twk_term joins a spacing
  mark (U+0E33, a virama conjunct) to its base by UAX #29, libghostty-vt does not; with `TextMode.graphemes` set from
  the start the emoji, ZWJ and flag cases (2496 cases) are twk_term's deliberate grapheme clustering against two
  oracles that are code-point terminals when 2027 is off. Not bugs; the default mode is the oracles' (435 cases in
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
