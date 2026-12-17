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
  (`CSI > 1 ; 10 ; 0 c`), DA3, XTVERSION (`twk_term 0.4.0`), DSR 5 and 6,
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

Not spoken: left and right margins (DECLRMM, reported unknown, so programs
don't use them), double-width and double-height lines (drawn single), 132
columns, sixel and other images (their strings skipped: APC, PM and SOS end at ST,
CAN or SUB, only an OSC at BEL), rectangle operations
(DECFRA, DECERA, …), C1 controls as single bytes (in UTF-8 they are parts of
characters; as characters they print nothing).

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

**DA2**, `CSI > 1 ; 10 ; 0 c`, **XTVERSION**, `DCS > | twk_term 0.4.0 ST`:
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
