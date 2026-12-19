# What twk_term emulates

The [README](../README.md) is where to start. This is the dialect the emulator
speaks, and what it does not.

xterm's dialect, permissively: a sequence it doesn't know is ignored (`strict:
true` makes it a `FormatException`, for tests).

- **Screens**: the primary one with a scrollback (`scrollbackLimit` lines,
  1000 by default; lines scrolled off its top, by text or SU, while the top
  margin is its first row) and the alternate one (modes 47, 1047, 1049 with
  the cursor saved and restored), which keeps none.
- **Text**: UTF-8 (a malformed sequence printed as U+FFFD, one for each maximal
  subpart as the Encoding Standard's decoder gives them, at once even at the
  end of a write when no byte could complete it; a character split between
  writes put together), split into cells by the core's `TextSegmenter`
  — code point by code point like wcwidth by default, by grapheme clusters
  with `textMode: TextMode.graphemes` or once the program sets DEC mode 2027.
  Two-column glyphs take a leading and a trailing cell; overwriting either
  half blanks the other. A combining mark, a variation selector or the rest of
  an emoji sequence joins the cell left of the cursor, also when it comes in a
  later write; a VS16 that makes it two columns wide widens it. A format character
  of no width (U+200B to U+200F, the bidi controls U+202A to U+202E and
  U+2060 to U+206F, the byte order mark U+FEFF, U+180E, U+FFF9 to U+FFFB) is
  kept in that cell too, with no cell of its own and no cell at all where
  there is none before it; a mark after one joins the letter before it.
  (xterm drops them; Ghostty and Alacritty keep them. U+2028 and U+2029 are
  dropped, as xterm does.) Autowrap with
  a pending wrap (DECAWM; set at the last column also with autowrap off,
  where the next character clears it and overwrites that column, so one that
  follows `CSI ? 7 h` wraps; a two-column glyph that doesn't fit in the last
  column wraps whole, or is not printed where autowrap is off), insert mode (IRM), LNM, REP.
- **Cursor**: CUP, HVP, CUU, CUD, CUF, CUB, CNL, CPL, CHA, HPA, HPR, VPA, VPR,
  IND, RI, NEL, CR, LF, VT, FF, BS, HT, CHT, CBT, HTS, TBC, DECSC, DECRC,
  SCOSC, SCORC, origin mode (DECOM), its visibility (DECTCEM), blinking (12)
  and shape (DECSCUSR).
- **Editing**: ED (3 clears the scrollback), EL, ECH, ICH, DCH, IL, DL, SU,
  SD, DECSTBM, DECALN; erased and scrolled-in cells take the current
  background (BCE); an erase (ED, EL, ECH) cancels a wrap pending, as xterm's
  does, so the next character is printed over the cursor's cell. DECSED and DECSEL as ED and EL.
- **Attributes**: SGR bold, dim, italic, underline in its styles (`4:0` to
  `4:5`, 21 double), blink, reverse, hidden, strike, overline; the 16 colors
  and their bright forms, 256 and 24-bit ones with `;` and `:` (`38;5;n`,
  `38;2;r;g;b`, `38:2::r:g:b`, `38:2:r:g:b`), and underline colors (58, 59). Only 4, 38,
  48 and 58 take `:` sub-parameters: any other parameter given some, or a
  color made of `;` parameters one of which has some, is ignored.
  Reverse video of the whole screen (DECSCNM) is applied when it is painted.
- **Character sets**: G0 to G3 designated as ASCII, DEC special graphics or
  UK, SO, SI, SS2, SS3, LS2, LS3.
- **Modes the host acts on** (see below): DECCKM, DECKPAM/DECNKM, the mouse
  (X10 9, 1000, 1002, 1003; UTF-8 1005, SGR 1006, urxvt 1015), focus (1004),
  alternate scroll (1007), bracketed paste (2004), synchronized output (2026).
  XTSAVE and XTRESTORE, DECSTR, RIS (which clears the scrollback, as ED 3
  does; DECSTR keeps it).
- **Keys**: xterm's (`keySequence`), or the kitty keyboard protocol's once the
  program set its flags (`kittyKeySequence`): `CSI > flags u` pushes them,
  `CSI < n u` pops, `CSI = flags ; mode u` sets, ors or and-nots them, `CSI ?
  u` asks (`CSI ? flags u`); a stack of 16 for each screen, which RIS empties.
  Disambiguated keys, event types (repeats and releases), alternate keys (the
  capital of a letter typed with Shift), all keys as escape codes and their
  text, as kitty sends them.
- **Answers**: DA1 (`CSI ? 62 ; 22 ; 52 c`; DECID, `ESC Z`, the same), DA2
  (`CSI > 1 ; 10 ; 0 c`), DA3, XTVERSION (`twk_term 0.5.0`), DSR 5 and 6,
  DECXCPR, DSR 15, 25, 26 and 996 (the color scheme: the host's
  `colorSchemeDark`, else dark where `defaultBackground` is; mode 2031 is sent
  `CSI ? 997 ; 1 n` or `2 n` when it changes),
  DECRQM (see "What it answers" below), DECRQSS for SGR, DECSTBM, DECSCUSR,
  DECSCL and DECSCA, XTGETTCAP (from the terminfo table, below), XTWINOPS 14,
  16 (once the host has set `cellPixelWidth` and `cellPixelHeight`, which a
  `TerminalView` does from the app's terminal; with the size unknown there is
  no answer, not xterm's guess, so a program that sizes images by pixels falls
  back as it does on a terminal that cannot say), 18 and 19, OSC 4, 10, 11
  and 12 queries, ended as the query was (BEL or ST); of OSC
  4, the first 256 queries of a sequence, so that its replies are not many
  times its length.
- **OSC**: titles and icon names (0, 1, 2, with the title stack of XTWINOPS 22
  and 23), the palette (4, 104), the default colors (10, 11, 12 and their
  resets), the working directory (7, a `file:` URI only), hyperlinks (8, kept
  in the cells' styles, a URI of at most 2083 characters, VTE's limit; an
  erase takes them), notifications (9, 777) and progress (9;4), shell prompts
  (133), the pointer shape (22), the clipboard (52) — handed to the host as
  events, none executed. A title, an icon name, a notification's title and
  body and a pointer shape keep their first 4096 code units.

<!-- not-spoken:begin -->
Not spoken (an unknown sequence is dropped and counted by `onUnsupported`; the evidence is the conformance report that found it):

- C1 controls as single bytes: in UTF-8 they are parts of characters, as characters they print nothing (esctest: unsupported-c1)
- DECDHL, DECSWL, DECDWL: double-width and double-height lines are drawn single (doc: oracle-diff)
- SPA, EPA: protected areas: no cell is protected: DECSCA is ignored, DECSED and DECSEL erase as ED and EL (esctest: unsupported-protect)
- DECBI, DECFI: column index (esctest: unsupported-colops)
- S7C1T, S8C1T: C1 controls as single bytes are not spoken (esctest: unsupported-c1)
- DECIC, DECDC, locator: column insert and delete are not spoken (esctest: unsupported-colops)
- DECSLRM: left and right margins are not spoken; DEC 69 is told unknown, so programs do not use them (esctest: unsupported-lrm, census: CSI ? 69 l)
- DECFRA, DECERA, DECSERA, DECCRA, DECCARA, DECRARA, DECRQCRA, DECINVM: rectangle operations are not spoken (esctest: unsupported-rect)
- XTREPORTSGR, XTPUSHSGR, XTPOPSGR: not spoken (esctest: unsupported-rect)
- SL, SR: scrolling sideways is not spoken
- reverse wraparound: BS and CUB stop at the left edge; DECRQM says 4 (esctest: unsupported-revwrap)
- DECLRMM, left and right margins: DECRQM 0 (unknown), so programs do not use them (esctest: unsupported-lrm, census: CSI ? 69 l)
- xterm's curses tab fix (esctest: unsupported-moreFix)
- special colors (esctest: unsupported-specialcolor)
- pointer, Tektronix and highlight colors: the other dynamic colors of xterm; OSC 10 to 12 are spoken
- color specs of OSC 4, 10, 11, 12: `rgb:`, `#rgb` and the names of the X11 forms are read; the Xcms forms are not (esctest: unsupported-colorspec)
- DECUDK, any other DCS: skipped to ST
- DECCKSR, DECMSR, locator, data integrity, multiple sessions (esctest: unsupported-dsr)
- XTWINOPS: move, raise, iconify, state, title reports: no window to manage (esctest: unsupported-winops)
<!-- not-spoken:end -->

## The table

Every sequence, mode, query and protocol is one row of `tool/term_conformance/lib/src/features_table.dart`, with its
status and the tests that hold it; the tables below are written from it (`dart run
tool/term_conformance/bin/features.dart --write`), and `features-check` (`handover` and `ci`) fails where they are
stale, where a row names a test the package's suite does not have or that did not pass, and where a supported row
names none. The paragraphs above and below say what the rows cannot: why. A test is named in the table by its file
(`emulator_test`), its full name is in the row's source. The statuses: *supported*; *ignored on purpose* (parsed, no
effect); *answered as not supported* (a query told 4 or 0, so a program falls back); *not spoken* (an unknown sequence,
dropped and counted by `onUnsupported`, with the report that says so: `doc/internals/terminal/esctest.md`,
`census.md`, `oracle-diff.md`).

<!-- features:begin -->
169 rows: 131 supported, 12 ignored on purpose, 7 answered as not supported, 19 not spoken.

### Controls

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `0x00 NUL, 0x05 ENQ, 0x7F DEL` | NUL, ENQ, DEL | ignored on purpose | `features_test` | nothing; ENQ sends no answerback |
| `0x07` | BEL | supported | `emulator_test` | a `BellRang` event for the host |
| `0x08` | BS | supported | `emulator_test` |  |
| `0x09` | HT | supported | `emulator_test` |  |
| `0x0A, 0x0B, 0x0C` | LF, VT, FF | supported | `emulator_test` | all three are LF (xterm's) |
| `0x0D` | CR | supported | `emulator_test` |  |
| `0x0E, 0x0F` | SO, SI | supported | `emulator_test` |  |
| `0x18, 0x1A` | CAN, SUB | supported | `parser_test` | abort a sequence or string |
| `0x1B` | ESC | supported | `parser_test` |  |
| `0x80 to 0x9F` | C1 controls as single bytes | not spoken | `emulator_test` | in UTF-8 they are parts of characters, as characters they print nothing (esctest: unsupported-c1) |

### ESC

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `ESC 7, ESC 8` | DECSC, DECRC | supported | `emulator_test` |  |
| `ESC D` | IND | supported | `features_test` |  |
| `ESC E` | NEL | supported | `features_test` |  |
| `ESC H` | HTS | supported | `emulator_test` |  |
| `ESC M` | RI | supported | `emulator_test` |  |
| `ESC Z` | DECID | supported | `emulator_test` | answered as DA1 |
| `ESC c` | RIS | supported | `emulator_test` | clears the scrollback, as xterm; DECSTR keeps it |
| `ESC =, ESC >` | DECKPAM, DECKPNM | supported | `emulator_test` |  |
| `ESC N, ESC O` | SS2, SS3 | supported | `emulator_test` |  |
| `ESC n, ESC o` | LS2, LS3 | supported | `features_test` |  |
| `ESC ~, ESC }, ESC \|` | LS1R, LS2R, LS3R | ignored on purpose |  | the right-hand sets are not spoken: UTF-8 has no GR |
| `ESC ( ) * + Pc` | designate G0 to G3 as ASCII (B), DEC special graphics (0) or UK (A) | supported | `emulator_test` x3 | other sets are taken as ASCII |
| `ESC # 8` | DECALN | supported | `emulator_test` |  |
| `ESC # 3, # 4, # 5, # 6` | DECDHL, DECSWL, DECDWL | not spoken |  | double-width and double-height lines are drawn single (doc: oracle-diff) |
| `ESC \` | ST | supported | `parser_test` |  |
| `ESC V, ESC W` | SPA, EPA: protected areas | not spoken |  | no cell is protected: DECSCA is ignored, DECSED and DECSEL erase as ED and EL (esctest: unsupported-protect) |
| `ESC 6, ESC 9` | DECBI, DECFI: column index | not spoken |  | (esctest: unsupported-colops) |
| `ESC SP F, ESC SP G` | S7C1T, S8C1T | not spoken |  | C1 controls as single bytes are not spoken (esctest: unsupported-c1) |
| `ESC [ ] P X ^ _` | CSI, OSC, DCS, SOS, PM, APC introducers | supported | `parser_test` |  |

### CSI

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `CSI Ps @` | ICH | supported | `emulator_test` |  |
| `CSI Ps A` | CUU | supported | `emulator_test` x2 |  |
| `CSI Ps B` | CUD | supported | `emulator_test` x2 |  |
| `CSI Ps C` | CUF | supported | `emulator_test` |  |
| `CSI Ps D` | CUB | supported | `emulator_test` | no reverse wrap (DEC 45 is answered 4) |
| `CSI Ps E` | CNL | supported | `emulator_test` |  |
| `CSI Ps F` | CPL | supported | `emulator_test` |  |
| `CSI Ps G` | CHA | supported | `emulator_test` |  |
| `CSI Ps ; Ps H` | CUP | supported | `emulator_test` |  |
| `CSI Ps I` | CHT | supported | `emulator_test` |  |
| `CSI Ps J` | ED | supported | `emulator_test` | 3 clears the scrollback; erased cells take the background (BCE) |
| `CSI ? Ps J` | DECSED | supported | `emulator_test` | as ED: no cell is protected (esctest: unsupported-protect) |
| `CSI Ps K` | EL | supported | `emulator_test` |  |
| `CSI ? Ps K` | DECSEL | supported | `emulator_test` | as EL: no cell is protected (esctest: unsupported-protect) |
| `CSI Ps L` | IL | supported | `emulator_test` |  |
| `CSI Ps M` | DL | supported | `emulator_test` |  |
| `CSI Ps P` | DCH | supported | `emulator_test` |  |
| `CSI Ps S` | SU | supported | `emulator_test` |  |
| `CSI Ps T` | SD | supported | `emulator_test` | with more parameters (mouse highlighting) ignored |
| `CSI Ps X` | ECH | supported | `emulator_test` |  |
| `CSI Ps Z` | CBT | supported | `emulator_test` |  |
| `` CSI Ps ` `` | HPA | supported | `emulator_test` |  |
| `CSI Ps a` | HPR | supported | `emulator_test` |  |
| `CSI Ps b` | REP | supported | `emulator_test`, `conformance_bugs_test` | the count is held to one screen (width times height): xterm has no cap, a deliberate difference; after a zero-width last character (a mark, a format character) it repeats nothing, as xterm |
| `CSI Ps d` | VPA | supported | `emulator_test` |  |
| `CSI Ps e` | VPR | supported | `emulator_test` |  |
| `CSI Ps ; Ps f` | HVP | supported | `emulator_test` |  |
| `CSI Ps g` | TBC | supported | `emulator_test` |  |
| `CSI Ps ; Ps r` | DECSTBM | supported | `emulator_test` |  |
| `CSI s, CSI u` | SCOSC, SCORC | supported | `emulator_test` | as DECSC and DECRC; with parameters, CSI s is not DECSLRM (not spoken) |
| `CSI Ps SP q` | DECSCUSR | supported | `emulator_test` |  |
| `CSI ! p` | DECSTR | supported | `emulator_test` |  |
| `CSI Ps " q` | DECSCA | ignored on purpose | `features_test` | parsed, protects nothing (esctest: unsupported-protect) |
| `CSI " p` | DECSCL | ignored on purpose | `features_test` | no conformance levels: the level is fixed at 62 (esctest: intended-level) |
| `CSI Ps * x` | DECSACE | ignored on purpose |  | no rectangle operations |
| `CSI Ps q, CSI Ps x` | DECLL, DECREQTPARM | ignored on purpose | `features_test` | no keyboard LEDs; a terminal parameters report is not sent |
| `CSI > Pp ; Pv m, > n, > Pt t, > T, > f, > p` | XTMODKEYS, XTFMTKEYS, title modes, pointer mode | ignored on purpose | `features_test` | (esctest: unsupported-title-modes) |
| `CSI ? Pm m, CSI ? S, CSI ? W` | XTQMODKEYS, XTSMGRAPHICS, DECST8C | ignored on purpose |  | parsed, without effect |
| `CSI Ps ' }, CSI Ps ' ~, CSI Ps ' w` | DECIC, DECDC, locator | not spoken |  | column insert and delete are not spoken (esctest: unsupported-colops) |
| `CSI Pl ; Pr s` | DECSLRM | not spoken |  | left and right margins are not spoken; DEC 69 is told unknown, so programs do not use them (esctest: unsupported-lrm, census: CSI ? 69 l) |
| `CSI Pt;Pl;Pb;Pr$ x / $ z / $ { / $ v / $ r / $ t / * y / * z` | DECFRA, DECERA, DECSERA, DECCRA, DECCARA, DECRARA, DECRQCRA, DECINVM | not spoken |  | rectangle operations are not spoken (esctest: unsupported-rect) |
| `CSI # \|, CSI # {, CSI # }, CSI # ~` | XTREPORTSGR, XTPUSHSGR, XTPOPSGR | not spoken |  | not spoken (esctest: unsupported-rect) |
| `CSI Ps SP @, CSI Ps SP A` | SL, SR | not spoken |  | scrolling sideways is not spoken |
| `CSI ? Pm l with 45 or 1045` | reverse wraparound | not spoken |  | BS and CUB stop at the left edge; DECRQM says 4 (esctest: unsupported-revwrap) |

### Modes

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `ANSI 4` | IRM, insert mode | supported | `emulator_test` |  |
| `ANSI 20` | LNM, new line mode | supported | `emulator_test` |  |
| `DEC 1` | DECCKM, application cursor keys | supported | `input_test` | the host acts on it (`sendKey`) |
| `DEC 5` | DECSCNM, reverse video | supported | `features_test`, `paint_test` | applied when painted |
| `DEC 6` | DECOM, origin mode | supported | `emulator_test` |  |
| `DEC 7` | DECAWM, autowrap | supported | `emulator_test` x2 | a wrap pending at the last column also with autowrap off, as xterm |
| `DEC 8` | DECARM, autorepeat | supported | `query_answers_test` | the mode is kept and told; the host's keyboard repeats as it does |
| `DEC 9` | X10 mouse | supported | `input_test` x2 |  |
| `DEC 12` | cursor blink | supported | `emulator_test`, `query_answers_test` |  |
| `DEC 25` | DECTCEM, cursor visible | supported | `emulator_test`, `view/terminal_view_test` |  |
| `DEC 47, 1047` | alternate screen | supported | `emulator_test`, `query_answers_test` |  |
| `DEC 66` | DECNKM, application keypad | supported | `emulator_test` |  |
| `DEC 1000, 1002, 1003` | mouse: buttons, drags, motion | supported | `input_test` x2 |  |
| `DEC 1004` | focus events | supported | `input_test` |  |
| `DEC 1005, 1006, 1015, 1016` | mouse encodings: UTF-8, SGR, urxvt, SGR-Pixels | supported | `input_test` x3 |  |
| `DEC 1007` | alternate scroll | supported | `input_test` |  |
| `DEC 1048` | save and restore the cursor | supported | `query_answers_test` | a command: DECRQM says 2 always |
| `DEC 1049` | alternate screen with the cursor saved | supported | `emulator_test` |  |
| `DEC 2004` | bracketed paste | supported | `input_test` |  |
| `DEC 2026` | synchronized output | supported | `features_test` | the host holds painting while it is set |
| `DEC 2027` | grapheme clustering | supported | `emulator_test` |  |
| `DEC 2031` | color scheme notifications | supported | `conformance_bugs_test` |  |
| `DEC 2048` | in-band resize | supported | `in_band_resize_test` x2 | only where `AnswersPolicy.inBandResize` is set: the report is `CSI 48 ; rows ; cols ; height ; width t` at once and at each resize; otherwise unknown, DECRQM 0 |
| `XTSAVE, XTRESTORE: CSI ? Pm s, CSI ? Pm r` | save and restore private modes | supported | `emulator_test` |  |
| `DEC 3, 40, 45, 1045` | DECCOLM, 132-column enable, reverse wraparound | answered as not supported | `query_answers_test` | DECRQM 4, setting one changes nothing (esctest: unsupported-132, esctest: unsupported-revwrap) |
| `DEC 4, 18, 19, 35, 42, 60, 67` | smooth scroll, print form feed and extent, DECHEBM, DECNRCM, DECHCCM, DECBKM | answered as not supported | `query_answers_test` x5 | DECRQM 4 (permanently reset) (esctest: intended-decrqm) |
| `DEC 1001, 1034 to 1037, 1039, 1042, 1043, 1070` | xterm's hilite mouse, 8-bit input, Alt and Meta behaviors, bell and raise, private color registers | answered as not supported | `query_answers_test` | DECRQM 4 |
| `ANSI 1, 2, 5, 7, 10 to 19` | GATM, KAM, SRTM, VEM, HEM to TSM and the forms modes | answered as not supported | `query_answers_test` | DECRQM 4; xterm answers 2 for several of them (esctest: intended-decrqm) |
| `ANSI 12 (SRM)` | send/receive | answered as not supported | `query_answers_test` |  |
| `DEC 69` | DECLRMM, left and right margins | not spoken | `query_answers_test` | DECRQM 0 (unknown), so programs do not use them (esctest: unsupported-lrm, census: CSI ? 69 l) |
| `DEC 41` | xterm's curses tab fix | not spoken |  | (esctest: unsupported-moreFix) |
| `every other mode number` | unknown modes | answered as not supported | `query_answers_test` | DECRQM 0; setting one is counted by `onUnsupported` |

### SGR

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `0` | reset | supported | `emulator_test` |  |
| `1, 2, 3, 5, 6, 7, 8, 9, 53` | bold, dim, italic, blink (5 and 6 alike), reverse, hidden, strike, overline | supported | `emulator_test` |  |
| `21, 22, 23, 24, 25, 27, 28, 29, 55` | double underline, not bold or dim, not italic, not underlined, not blinking, not reverse, not hidden, not struck, not overlined | supported | `emulator_test` |  |
| `4, 4:0 to 4:5` | underline and its styles (none, single, double, curly, dotted, dashed) | supported | `emulator_test` |  |
| `30 to 37, 40 to 47, 90 to 97, 100 to 107, 39, 49` | the 16 colors and the defaults | supported | `emulator_test` |  |
| `38, 48 with 5 or 2` | 256 and 24-bit colors, with `;` and `:` | supported | `emulator_test` x2 |  |
| `58, 59` | underline color, and its default | supported | `emulator_test` |  |
| `a sub-parameter on any other parameter` | ignored whole | ignored on purpose | `emulator_test` | only 4, 38, 48 and 58 take `:` |

### OSC

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `0, 1, 2` | icon name and title | supported | `emulator_test`, `tables_port_test` |  |
| `4, 104` | palette: set, query, reset | supported | `emulator_test` x2 | queries ended as the query was (BEL or ST) |
| `7` | working directory | supported | `emulator_test` x2 | a `file:` URI only |
| `8` | hyperlinks | supported | `emulator_test` x3 | kept in the cells' styles, 2083 characters at most (VTE's limit) |
| `9, 777` | notifications | supported | `emulator_test` |  |
| `9;4` | progress | supported | `emulator_test` |  |
| `10, 11, 12` | default colors: set and query | supported | `emulator_test` x2 |  |
| `110, 111, 112` | default colors: reset | supported | `emulator_test`, `features_test` |  |
| `22` | pointer shape | supported | `emulator_test` |  |
| `52` | clipboard | supported | `emulator_test` | handed to the host as an event: written, read and answered by it, none executed |
| `133` | shell prompt marks (A, B, C, D) | supported | `emulator_test` |  |
| `1337, 99, 5522, 3008` | iTerm2's, kitty's notifications and clipboard, context | ignored on purpose |  | dropped without being counted |
| `5, 105, 4;256 and up` | special colors | not spoken |  | (esctest: unsupported-specialcolor) |
| `13 to 19, 113 to 119` | pointer, Tektronix and highlight colors | not spoken |  | the other dynamic colors of xterm; OSC 10 to 12 are spoken |
| `Xcms color forms CIE*, RGBI, TekHVC` | color specs of OSC 4, 10, 11, 12 | not spoken |  | `rgb:`, `#rgb` and the names of the X11 forms are read; the Xcms forms are not (esctest: unsupported-colorspec) |

### DCS and strings

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `DCS + q Pt ST` | XTGETTCAP | supported | `query_answers_test` x2 | from the terminfo table; a name not in it is `DCS 0 + r` |
| `DCS $ q Pt ST` | DECRQSS | supported | `emulator_test` | SGR, DECSTBM, DECSCUSR, DECSCL and DECSCA; any other is `0 $ r` (esctest: unsupported-decrqss) |
| `DCS > \| ... ST` | XTVERSION reply | supported | `query_answers_test` |  |
| `DCS Ps q Pt ST` | sixel | supported | `parser_test`, `image_store/image_store_test` x3 | where `keepImages` is set: told as an `ImageCommand` and placed in `images` at the cursor, as many cells as its pixels, scrolled with the text, removed by erasing and writing over it, the cursor left at the start of the line under it; off, the string is skipped to ST. The pixels are the host's to decode |
| `DCS ... \| ... ST` | DECUDK, any other DCS | not spoken | `parser_test` | skipped to ST |
| `APC G ... ST` | kitty graphics | supported | `parser_test` x2, `image_store/image_store_test` x6 | where `keepImages` is set: transmitted, placed (ids, placement ids, z, cell and pixel crops, virtual placements), chunked and deleted (`a=d`, every `d=`) as kitty does, the cursor moved unless `C=1`; files and shared memory are refused, animation is ignored, and a query (`a=q`) is not answered, so a program falls back to text; off, the string is skipped (census: APC G) |
| `PM, SOS ... ST` | privacy message, start of string | ignored on purpose | `parser_test` x2 | skipped to ST (BEL does not end them) |

### Queries

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `CSI Ps c` | DA1 | supported | `query_answers_test` | `CSI ? 62 ; 22 ; 52 c` |
| `CSI > Ps c` | DA2 | supported | `query_answers_test` | `CSI > 1 ; 10 ; 0 c`: twk_term says what it is (esctest: intended-identity) |
| `CSI = Ps c` | DA3 | supported | `query_answers_test` |  |
| `CSI > Ps q` | XTVERSION | supported | `query_answers_test` |  |
| `DA1 parameters 1, 4, 6, 28` | 132 columns, sixel, selective erase, rectangular editing | answered as not supported | `query_answers_test` | not claimed, as not done |
| `CSI 5 n, CSI 6 n` | DSR: status, cursor position | supported | `emulator_test` |  |
| `CSI ? 6 n` | DECXCPR | supported | `emulator_test` |  |
| `CSI ? 15 n, 25 n, 26 n` | DECDSR: printer, UDK, keyboard | supported | `features_test` |  |
| `CSI ? 996 n` | color scheme | supported | `emulator_test`, `conformance_bugs_test` |  |
| `CSI ? Ps n, other DECDSR` | DECCKSR, DECMSR, locator, data integrity, multiple sessions | not spoken |  | (esctest: unsupported-dsr) |
| `CSI Ps $ p, CSI ? Ps $ p` | DECRQM | supported | `query_answers_test`, `emulator_test` | 1 or 2 for a mode it has, 2 for 1048, 4 for one left reset on purpose, 0 for unknown |
| `CSI 14 t, CSI 16 t` | XTWINOPS: pixels of the window and of a cell | supported | `emulator_test`, `view/session_cell_pixels_test` | answered once the host has set the cell size; unknown, no answer rather than a guess |
| `AnswersPolicy` | answers a host denies or takes over: DECRQM of a mode, DA1, XTVERSION, CSI 16 t, DSR 996, OSC 4, 10, 11, 12 | supported | `answers_policy_test` x7 | the default answers as the emulator always has; a denied query is as a terminal without it (nothing, or DECRQM 0 and the mode left alone); `ColorQueries.event` hands an OSC color query to the host as `ColorQueryRequested` |
| `CSI 18 t, CSI 19 t` | XTWINOPS: size in cells, of the screen | supported | `emulator_test` |  |
| `CSI 8 ; r ; c t` | XTWINOPS: resize | supported | `emulator_test` | a `ResizeRequested` event; the host decides |
| `CSI 22 ; Ps t, CSI 23 ; Ps t` | XTWINOPS: push and pop the title | supported | `emulator_test` |  |
| `CSI Ps t other` | XTWINOPS: move, raise, iconify, state, title reports | not spoken |  | no window to manage (esctest: unsupported-winops) |
| `OSC 4 ; n ; ?, 10 ; ?, 11 ; ?, 12 ; ?` | color queries | supported | `emulator_test` x2 |  |
| `OSC 52 ; c ; ?` | clipboard read | supported | `emulator_test` | handed to the host, which answers |
| `CSI ? u` | kitty keyboard flags | supported | `input_test` |  |

### Protocols

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `CSI > Ps u, CSI < Ps u, CSI = Ps ; Ps u, CSI ? u` | kitty keyboard protocol | supported | `input_test` x5 | a stack of 16 for each screen |
| `xterm keys` | sendKey: characters, cursor, editing and function keys, with modifiers | supported | `input_test` x3 |  |
| `numeric keypad keys under DECKPAM (ESC =) and DECNKM (ESC >)` | keypad keys | supported | `input_test` x3 | under DECKPAM `KeyEvent.keypad` keys go as SS3 p to y (digits), SS3 j k l m n o (* + , - . /), SS3 X (=), SS3 M (Enter), SS3 E (5 with Num Lock off), with modifiers as SS3 m x; under DECNKM as the character they type, Enter as CR, Begin as CSI E; with the kitty keyboard protocol as KP codes 57399 to 57416 and 57427 where a key is an escape code (flag 8, or modifiers) |
| `kitty graphics (APC G), sixel (DCS q), iTerm2 images (OSC 1337)` | images | supported | `parser_test`, `image_store/image_store_test` x4 | sixel, kitty and iTerm2 (`inline=1`) images are placed in `TerminalEmulator.images` where `keepImages` is set, off by default (then skipped); a query is not answered, so a program falls back to text (census: APC G) |

### Text

| sequence | name | status | tests | note |
| --- | --- | --- | --- | --- |
| `UTF-8` | decoding | supported | `emulator_test`, `parser_test` | one U+FFFD for each maximal subpart, as the Encoding Standard |
| `wide characters` | two columns, a leading and a trailing cell | supported | `emulator_test` x2 |  |
| `combining marks, VS16, ZWJ sequences` | joined to the cell left of the cursor | supported | `emulator_test` x2 |  |
| `format characters of no width` | kept in the cell left of the cursor | supported | `emulator_test` | xterm drops them; Ghostty and Alacritty keep them |
| `grapheme clusters` | TextMode.graphemes or DEC 2027 | supported | `emulator_test` |  |
| `resize` | rewraps the primary screen and its scrollback | supported | `emulator_test` x2 |  |
| `scrollback` | lines scrolled off the top of the primary screen | supported | `emulator_test` x2 |  |
| `BCE` | erased and scrolled-in cells take the current background | supported | `emulator_test` |  |
| `C1 as characters` | print nothing | ignored on purpose | `emulator_test` |  |
| `unknown sequences` | ignored, counted by `onUnsupported`, an error under `strict` | supported | `emulator_test`, `unknown_census_test` |  |
<!-- features:end -->

## What it answers

A program that is told a feature exists uses it, and one told nothing falls
back, so each answer is held to what is implemented and tested
(`test/query_answers_test.dart` unless another is named).

**DA1**, `CSI ? 62 ; 22 ; 52 c`: 62 is the VT220 level (the screens of
`vttest_test.dart`); 22 is color (`22: the 8 ANSI colors, bright ones, 256 and
24 bit`; `emulator_test.dart` "16, 256 and 24-bit colors in both notations");
52 is the clipboard (`52: OSC 52 writes, reads and is answered by the host`;
`emulator_test.dart` "the clipboard is the host's"). Not claimed, as not done:
1 (132 columns: `not claimed, and not done`), 4 (sixel: the string is
skipped), 6 (selective erase: DECSCA is ignored), 28 (rectangular editing),
and the rest. **DECID** (`ESC Z`) is DA1 (`emulator_test.dart` "DECID (ESC Z)
is answered as DA1").

**DA2**, `CSI > 1 ; 10 ; 0 c`, **XTVERSION**, `DCS > | twk_term 0.5.0 ST`:
twk_term says what it is. DA2 reads as a VT220 (Pp 1, as the 62 of DA1 says)
and firmware 10, the answer of Ghostty, which is not xterm either; Pp 41
with a version over 95 would make vim and others take xterm-only paths (the
xterm mouse and cursor-shape protocols, and the `XTerm(n)` string of
XTVERSION that tmux and others read for the same) that twk_term has its own
way to speak, or not at all. The two are the differences of `rv`, `RV`, `xr`
and `XR` in `doc/internals/terminal/terminfo.md`, intended; their XTGETTCAP
answers are `DCS 0 + r`.

**DECRQM** is told for each mode, ANSI and private:

| value | modes | held by |
| --- | --- | --- |
| 1 or 2, the state | every `TerminalMode` (IRM, LNM, DECCKM, DECSCNM, DECOM, DECAWM, DECARM, X10, blink, DECTCEM, DECNKM, the mouse modes and encodings, focus, alternate scroll, SGR-Pixels, 1049, bracketed paste, 2026, 2027, color scheme 2031), and 47, 1047 | `every mode the emulator has: reset, set, reset`, `the screens`; the effect of each in `emulator_test.dart` (printing, cursor, modes, screens), `input_test.dart` (keys, mouse), `conformance_bugs_test.dart` (2031) |
| 2, always | 1048 (save and restore the cursor: a command) | `the screens` |
| 4, permanently reset | DEC 3, 4, 18, 19, 35, 40, 42, 45, 60, 67, 1001, 1034 to 1037, 1039, 1042, 1043, 1070; ANSI 1, 2, 5, 7, 10 to 19 | `permanently reset (4)`, and for 3 and 40 and 45, 4, 42, 67, KAM and SRM their own behaviour tests. Setting one changes nothing and is no unknown sequence |
| 0, unknown | everything else, 69 (DECLRMM) among them | `unknown modes are 0` |

4 is for a mode whose reset state is what twk_term does: it never has 132
columns, smooth scroll, reverse wraparound, a printer, national replacement
sets or a locked keyboard, and Backspace sends DEL. xterm answers 2 (can be
set) for several of these (KAM, SRM, DECBKM, DECCOLM, DECHEBM, DECNRCM,
DECPEX, DECPFF, DECSCLM); a program that sets one and asks is told it did not
take. 0 is for what twk_term does not know, so a program that would use it
does not.

**The answers policy** (`TerminalEmulator.answers`, an `AnswersPolicy`) says
which of these answers are given. The default is everything above, byte for
byte. A host that wants a terminal that does less sets: `unrecognisedModes`
(private mode numbers answered DECRQM 0 and left alone by DECSET and DECRST,
a census entry each, and DSR 996 unanswered with 2031), `deviceAttributes`
(DA1 and DECID), `version` (XTVERSION's name, null for none), `cellSize`
(`CSI 16 t`), `kittyKeyboard` (false: `CSI ? u` unanswered and `CSI > u`, `CSI < u`,
`CSI = u` ignored, as a terminal without the protocol) and `colorQueries`: `answer` (the default), `deny` (OSC 4, 10, 11
and 12 queries unanswered) or `event` (a `ColorQueryRequested`, which the host
answers from its theme with `answerColorQuery`). `inBandResize` makes DEC 2048
a mode (otherwise unknown, DECRQM 0): setting it is answered at once with the
size, `CSI 48 ; rows ; cols ; height ; width t` (the pixels 0 where
`cellPixelWidth` and `cellPixelHeight` are not set), and each resize that
changes the grid after it. `answers_policy_test.dart` holds one row per query,
the default reply and the denied one; `in_band_resize_test.dart` holds 2048.

**XTGETTCAP** (`DCS + q hex-name ; hex-name ... ST`): for each name one
`DCS 1 + r name = value ST` (hex both; a flag is its name alone) where it is
in the table, one `DCS 0 + r ST` where it is not or is not hex, at most 256
names a query, the name never echoed (the reply goes to the program's input).
The table (`lib/src/emulator/tcap_table.dart`, generated by
`tool/term_conformance/bin/gen_xtgettcap.dart`; a test of the tool fails where
it is stale) holds the capabilities of `xterm-256color` whose check of
`doc/internals/terminal/terminfo.md` passes, the extended names the checks
hold (Smulx, Setulc, Sync, setrgbf, setrgbb, Smol, Rmol), `TN`
(`xterm-256color`, the TERM of the pty: `TN is the TERM of the pseudo-terminal`)
and `RGB` (`8/8/8`: the 24-bit colors SGR 38;2 and 48;2 set), and the termcap
names vim and tmux ask by (`Co`, `kb`, `ku`, `k1`, `F1`, ...), each an alias of
a name in it. Not answered: what fails its check (the margins, `rv`, `xr`, the
keypad keys), what is not an emulator's (`pairs`, `mc5i`) and the size (`cols`,
`lines`: the size is read with an ioctl or `CSI 18 t`, not told 80 x 24 of a
screen that was resized). The table is built on the first query, not at start.

## Resizing

`resize` rewraps the primary screen and its scrollback: lines the program's
text wrapped are joined and split again at the new width (a two-column glyph
never cut), the cursor staying on the character it was on, a wrap pending
where it ends up past the last column. The screen then shows the last lines
with the cursor's among them: the blank rows below the cursor go first, then
lines go to the scrollback when it gets shorter, and come back from it when it
gets taller. The alternate screen, which its program redraws on SIGWINCH, is
cut or padded, keeping the cursor's row. The margins are reset, the tab stops
extended.
