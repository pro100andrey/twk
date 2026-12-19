# twk_term against the published lists of xterm.js and Ghostty

Task `term-feature-table`, part of `term-conformance`. The rows of twk_term's feature table
(`tool/term_conformance/lib/src/features_table.dart`, written into `packages/twk_term/doc/emulation.md`) set beside
what two other emulators publish as supported. Read on 2026-12-17.

## Sources

| emulator | page | version | read |
| --- | --- | --- | --- |
| xterm.js | https://xtermjs.org/docs/api/vtfeatures/ | the page says xterm.js 6.0.0 (release 6.0.0, 2025-12-22; the repository's `master` at the reading: `196f7bca6f8c`, 2026-11-27); the page has no date | 2026-12-17 |
| Ghostty | https://ghostty.org/docs/vt/reference and https://ghostty.org/docs/vt/external | none on the pages (Ghostty's `main` at the reading: `96dfdb43eef4`, 2026-12-17, tag `vt-1.1.0`; the website repository `14e7b544`, 2026-12-01) | 2026-12-17 |

Both were read through a fetch tool that summarises the page, not from the source of the page: a row below may be
wrong where the summary was, and a candidate is to be checked against the page before work is planned on it.

What the pages cover decides what can be compared:

- xterm.js's page lists C0, C1, ESC, CSI, DCS, the modes of SM, RM, DECSET and DECRST, SGR and OSC, each with a status
  (supported, partial, not supported, broken, external), so a row is compared on both sides.
- Ghostty's reference lists only what it supports, no status, and only C0, ESC, CSI and OSC (and, in "external", OSC 8 and
  OSC 21): no modes, no DCS, no APC, no SGR. What Ghostty supports beyond them (kitty graphics, the kitty keyboard
  protocol, synchronized output, DECRQM) is true but not on those pages, and is not compared here.

## What twk_term speaks that they do not

On the xterm.js page: XTGETTCAP (`DCS + q`; the page says not supported), mouse encodings 1005 (UTF-8) and 1015 (urxvt),
OSC 1 (icon name), SGR 5 and 6 (blink; the page says not supported), the kitty keyboard protocol (not on the page),
grapheme clustering (2027), color scheme notifications (2031) and synchronized output (2026; not on the page), DECRQSS for
SGR (the page says broken). Ghostty's pages are short and list no queries, so nothing of twk_term's answers (DA, DECRQM, XTGETTCAP,
XTVERSION) can be set beside them.

## Candidates: what they support and twk_term does not

"Programs" is how many of the 27 programs of `census.md` send it: the census counts only what the emulator did not
know (an unknown sequence, a mode, an OSC, a string), so a sequence that twk_term parses and ignores (DECSCA) is not in
it, and is counted 0 here: the programs were not asked. "esctest" is the number of esctest2 tests of the category
(`esctest.md`), which stay red until the feature exists. No task was created: no census program needs one of these
(the two that send anything are in the census's own gap table, decided there).

| candidate | xterm.js | Ghostty | twk_term status | programs | esctest | note |
| --- | --- | --- | --- | ---: | ---: | --- |
| left and right margins: DECLRMM (DEC 69), DECSLRM (`CSI Pl ; Pr s`) | no | yes (DECSLRM) | not spoken; DECRQM 0 | 1 (`reset` clears 69, `CSI ? 69 l`) | 78 | the largest group of red tests, each also covering lines of other classes; no program of the 27 sets margins |
| rectangle operations: DECFRA, DECERA, DECSERA, DECCRA, DECCARA, DECRARA, DECRQCRA, XTREPORTSGR | no | no | not spoken | 0 | 77 | neither published list has them, they matter for esctest only (it reads cells back with DECRQCRA) |
| kitty graphics (`APC G`) | external (an addon speaks sixel and images; the page lists none) | yes (not on the reference pages) | not spoken, the string skipped, the query `a=q` unanswered | 2 (`fastfetch-kitty`, `mpv-kitty`; 453 sequences) | 0 | the census decided "not supported, honestly": a program that asks gets no answer and falls back to text; `kitten-icat` asks and gets none |
| sixel (`DCS q`) | external | no | not spoken, skipped | 0 | 0 | `fastfetch-sixel` and `mpv --vo=sixel` did not send one (mpv aborts in its own libsixel) |
| reverse wraparound (DEC 45, 1045) | yes (45) | no | answered 4, BS stops at the left edge | 0 | 10 | |
| DECCOLM (DEC 3, 132 columns) | yes (reset broken) | no | answered 4 | 0 | 3 | twk_term never has 132 columns; a `TerminalView` is the size of the widget |
| protected cells: DECSCA, DECSED, DECSEL semantics, SPA, EPA | yes (DECSCA, DECSED, DECSEL listed) | no | DECSCA ignored, DECSED and DECSEL as ED and EL | 0 | 13 | cells are never protected, so an erase never skips one |
| column insert and delete: DECIC, DECDC (`CSI Ps ' }`, `' ~`) | yes | no | not spoken | 0 | 11 (with DECBI, DECFI) | |
| SL and SR (`CSI Ps SP @`, `SP A`) | yes | no | not spoken | 0 | 0 | |
| 8-bit C1 controls (IND, NEL, HTS, CSI, OSC, DCS, ST, PM, APC as single bytes) | yes | no | not spoken (parts of UTF-8 characters; printed as nothing) | 0 | 11 | in UTF-8 mode a C1 byte is a continuation byte; esctest tests them with `disableWideChars` |
| OSC 5 and 105 (special colors), OSC 4 with 256 and up | no | yes | not spoken | 0 | 9 | |
| OSC 13 to 19 and 113 to 119 (pointer, Tektronix and highlight colors) | no | yes | not spoken | 0 | 0 | xterm's dynamic colors twk_term does not keep |
| OSC 21 (kitty color protocol) | no | yes | not spoken | 0 | 0 | |
| XTSHIFTESCAPE (`CSI > Pn s`) | no | yes | not spoken, counted | 0 | 0 | whether Shift overrides a program's mouse reporting; the host decides that in twk_term |
| DECANM (DEC 2) | yes (set) | no | answered 0, unknown | 0 | 0 | VT52 mode |
| title modes (`CSI > Pt t`, `T`) | no | no | ignored | 0 | 5 | listed for the esctest tests only |

Rows both lists support that twk_term does too make up the rest of the table (C0 BEL to CR, IND, NEL, HTS, RI, DECSC and
DECRC, DECALN, DECKPAM and DECKPNM, RIS, the CSI cursor, erase and edit sequences, DECSTBM, DECSTR, DECSCUSR, DECRQM,
SGR with its underline styles and `:` colors, OSC 0, 2, 4, 7, 8, 9, 10 to 12, 22, 52, 104, 110 to 112, the mouse
modes 9, 1000, 1002 to 1004, 1006, 1016, bracketed paste and the alternate screens 47, 1047, 1048, 1049).

## Reading the table

The candidates are not ranked by the lists but by the programs that send them, and that is none of them beyond the two of
the census, which is why no task follows. The way to make one worth doing is to record another program: the census
records what programs send, and a new row of its gap table with a program count is the trigger (`census.md`,
"Gaps, ranked"). The next recording to make is a program that sets margins (a pager or an editor on a terminal that
advertises DECLRMM through its terminfo, `vim` and `emacs`: not installed on this machine nor on s1).
