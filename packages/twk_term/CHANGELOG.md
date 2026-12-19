# Changelog

## Unreleased

Fixed:

- `AnswersPolicy.cellSize: false` holds back every answer that tells the
  cell's size, not only `CSI 16 t`: `CSI 14 t` (the window in pixels, the
  cells times the cell) is not answered, and the pixel fields of an in-band
  resize report (DEC 2048) are 0.

Added:

- `package:twk_term/pty.dart`: the `Pty`, `PtyOutput` and `RawTty` without
  the view and without `package:twk`, for a host that runs processes and the
  emulator but not twk's widgets (an import-graph test holds it to that).
  `twk_term.dart` exports the same declarations as before.

- Images: `TerminalEmulator.images`, an `ImageStore` where `keepImages` is
  set: sixel, kitty graphics and iTerm2 images placed as cell rectangles
  (`ImagePlacement`: absolute row, column, columns, rows, z, kitty ids,
  virtual) that scroll with the text, fall off with the scrollback, and are
  removed by erasing, writing over (sixel, iTerm2), kitty's `a=d` and ED 2/3,
  the cursor moved after as each protocol says; `imageSize` reads PNG, GIF,
  JPEG and WebP sizes. Not done: DECSDM (mode 80), sixel aspect `P1`, `a=q`
  answers, kitty files and shared memory (refused), kitty's virtual
  placements are kept but nothing draws them, `f=100` with `o=z`.
- Image decoders: `decodeSixel` (pure Dart), kitty raw RGB/RGBA
  (`decodeKittyRaw`), the `KittyGraphics` and `ITerm2File` parsers, the
  `ImageDecoder` port with `CommandImageDecoder` over injected zlib and file
  decoders.
- Image strings kept where `TerminalEmulator.keepImages` is set: a sixel DCS,
  a kitty graphics APC and an iTerm2 `OSC 1337;File=` are told as
  `ImageCommand` events (`ImageProtocol`, the payload, the cell they start
  at), a string past `imageLimit` (32 MB) as refused. Off, the default,
  nothing changes: the strings are skipped as before.
- `AnswersPolicy` on `TerminalEmulator.answers` (and `ColorQueries`): which
  answers the emulator gives. DECRQM of chosen modes as not recognised (the
  mode then left alone), DA1, XTVERSION's name, `CSI 16 t` and OSC 4, 10, 11
  and 12 colour queries can be denied, or the colour queries handed to the
  host as `ColorQueryRequested` and answered with `answerColorQuery`. The
  default answers exactly as before.
- DEC mode 2048, in-band resize (`TerminalMode.inBandResize`), where
  `AnswersPolicy.inBandResize` is set: the size is reported as
  `CSI 48 ; rows ; cols ; height ; width t` when a program sets the mode and
  on each resize. Without the policy the mode is unknown, as before.
- `package:twk_term/emulator.dart`, the emulator alone: `TerminalEmulator`,
  `TerminalLine`, the events, the modes and the key, mouse and paste
  encoders, with no pty, view or `package:twk` behind it, so a browser widget
  compiles it with dart2wasm (a program importing only it: 217 kB, 79 kB
  gzip). `twk_web` depends on it.
- The kitty keyboard encoder's additions for a browser host: with flag 4 a
  key told by its place (`KeyEvent.baseChar`) has the base layout's key
  after the alternates (`CSI 1089 : 1057 : 99 ; 6 u`); with flag 8 the Caps
  Lock and Num Lock bits (64, 128) of `KeyEvent.modifiers` are among the
  modifiers; F13 to F24 (a `KeyCode.media` of code 57376 to 57387) are sent
  from flag 1 on; the keypad's navigation keys (a `KeyEvent.kittyCode` on an
  arrow, Home, PageUp, Insert and the like) are their own codes with flag 8;
  and a release of a modified Enter, Tab or Backspace is sent with flag 2,
  not only with flag 8.
- `TerminalEmulator.defaultPalette`: the palette OSC 104 and RIS return
  `palette` to, xterm's until a host writes its own entries (a theme's
  sixteen colors), as `twk_web`'s terminal widget does.
- `AnswersPolicy.kittyKeyboard` (default true): false speaks no kitty
  keyboard protocol, so `CSI ? u` is not answered and `CSI > u`, `CSI < u`
  and `CSI = u` are ignored, as in a terminal without it.
- `TerminalEmulator.imageProtocols`: the protocols whose image strings are
  kept while `keepImages` is set, all three by default (read back
  unmodifiable); a string of another protocol is skipped by the parser,
  silently and never buffered, one open when the set changes at its end,
  and a changed set drops the images kept so far.
- `KeptImage.params`: the sixel DCS parameters of a kept image, so a
  renderer's decode honours P2 (transparent background).
- ED 3 sent on the alternate screen clears the primary screen's history
  placements too; the parser's string buffer shrinks back to `maxString`
  after an image string.

Changed:

- Breaking, small: `ProgressChanged.percent` is `int?`, null where
  `OSC 9 ; 4 ; state` has no value (it was 0, which is a value).
- Breaking: `TerminalLine`'s lazy-blank protocol (`stale`, `lazyMin`, the
  `words` setter, `wordsFrom`, `wrote`, `touch`, `used` and `debugUsedHolds`)
  is `@internal`, and `Pty.debugUnreadOutput` `@visibleForTesting`: they were
  the emulator's own bookkeeping. `cellWord`, `kGlyphWord` and `kStyleWord`
  are no longer exported; twk_core's `packCell`, `kGlyphHalf` and
  `kStyleHalf` are the same.
- A `TerminalParser` reset inside a handler (a RIS) no longer turns off the
  debug re-entrancy guard for the rest of the feed.
- The emulator's ring of rows is checked in a debug run (an assert on each row
  read, write, rotate and history read, and `debugAssertInvariants` walks the ring);
  a release build runs the same code as before. `debugCorrupt` takes
  `deadRow`, `strayRingSlot`, `sharedLine` and `leakedFree` to show it.
- Breaking: `TerminalSession`'s `onResize` is `(width, height, cellWidth,
  cellHeight)`, the cell size in pixels (0 where the host has not said) added,
  so a custom transport can send it (an ssh window-change has the fields).
  It is told also when only the pixels changed, with the same grid.
- `TerminalView` follows the app terminal's `cellPixelsChanges`: a cell size
  that arrives after layout (the reply to a re-ask, a font zoom) lays the view
  out again and reaches the session, with no window resize.
- `TerminalSession.resize` takes a cell size outside 0 to 65535 as none
  (it stays as it was), where `Pty.resize` threw from layout on one.

Added:

- `keySequence(keypad: true)` (DECKPAM, `TerminalEmulator.sendKey` passes the
  mode): the keypad's keys (`KeyEvent.keypad`) as `SS3 p` to `SS3 y`,
  `SS3 j` to `SS3 o`, `SS3 X`, `SS3 M` and `SS3 E`, as the character they
  type without it; `kittyKeySequence` sends them as the kitty codes 57399 to
  57416, 57427 where a key is an escape code. The 19 keypad capabilities of
  terminfo's `xterm-256color` now pass the conformance check.
- `TerminalEmulator.onUnsupported`: told each sequence the emulator ignores
  because it does not know it, as an `UnsupportedSequence` (its `kind`,
  private marker, intermediates, final byte, parameters, mode or OSC number,
  and a stable `key` for counting): an ESC, CSI, DEC or ANSI mode number, OSC
  or DCS, and the strings the parser skips whole (APC such as kitty's
  graphics, PM, SOS, sixel). Nothing is built while it is unset. `strict`
  throws the same lines as before, after the hook has been told. The census
  of real programs it serves is in `doc/internals/terminal/census.md`.
- XTGETTCAP answers (`DCS + q`): the capabilities of `xterm-256color` whose
  check against the emulator passes, `TN`, `Co`, `RGB` and the termcap names
  of the keys, from a table generated from the checks; `DCS 0 + r` for any
  other. tmux, vim and notcurses ask before they use truecolor, extended
  underlines and the like, and were told nothing.
- DECRQM tells 4 (permanently reset) for ANSI modes KAM, SRM, GATM, SRTM, VEM,
  HEM, PUM, FEAM, FETM, MATM, TTM, SATM, TSM and EBM and for DEC modes 18, 19,
  35, 42, 60 and 67, where it said 0, and 2 for 1048; setting them is not an
  unknown sequence.

- DEC mode 2031 (color scheme change notifications, as Contour, kitty and
  Ghostty have it; tmux sets it): `TerminalMode.colorScheme`, DECRQM 1 or 2.
  While it is set, a change of the host's scheme is sent to the program as
  `CSI ? 997 ; 1 n` (dark) or `CSI ? 997 ; 2 n` (light). The host says it with
  the new `TerminalEmulator.colorSchemeDark` (null: read it from
  `defaultBackground`, whose change from dark to light, or back, is a change
  too). DSR `CSI ? 996 n` answers from the same, and no longer from a color a
  program set with OSC 11.

- `Pty.start` and `Pty.resize` take the size of a cell in pixels
  (`cellWidth`, `cellHeight`, 0 for not known, as before), which the program
  reads as the terminal's size in pixels (`ws_xpixel`, `ws_ypixel`): `kitten
  icat`, chafa and other programs that size an image by it refused to run.
  `TerminalSession.resize` takes `cellPixels`, and a `TerminalView` gives it
  the app terminal's cell size, also for the emulator's `CSI 14 t` and
  `CSI 16 t`, which are still unanswered where the size is not known.

Fixed:

- DECRQM of a mode denied by `AnswersPolicy.unrecognisedModes` is now 0 for
  47, 1047 and 1048 too, which answered 1, 2 or as a command before.
- A full reset (RIS) and a new size forget what the print path remembered of the
  text before: a cluster a mark without a base had ended, and the wide glyph
  dropped for want of room on a one-column screen. A mark that came after a
  reset, or after a resize, wrongly found no base to join, and a glyph that
  continued the dropped one (a skin tone) was dropped with it, on the
  screen that no longer held it.
- A glyph that continues one dropped for want of room, which may itself join
  what follows, lifts the ASCII shortcut as every other such glyph does.
- A feed that threw (`strict` on an unknown sequence, an `onOutput` or
  `onEvent` callback that raised) left the debug re-entrancy flag of
  `VtParser.feed` set, so the next feed threw a false "called from a handler
  of its own feed" until `reset()`. The flag is cleared however the feed
  ends.
- A glyph widened with no room in the last column (autowrap off) put back a
  cell that was gone: the memory of what the narrow glyph covered, and of a
  glyph dropped for want of room, was not kept by a sweep of the glyph and
  style tables between two feeds, and was trusted after a line written by a
  path that does not remember (ASCII, the runs, REP in another form) had
  replaced the one it was about. A freed glyph id came back to the screen, or
  the cell of an old screen did.

Changed:

- The parser reads a chunk longer than its 64 KiB buffer in slices of that
  size instead of growing the buffer to it (a 50 MB feed no longer keeps 50 MB
  per parser); an emulator reads the unicode tables of its text path on the
  first character beyond ASCII, not when it is made.

- Runs of text are written in one pass, as Ghostty's batched print: printable
  ASCII by a small unchecked loop, and runs of characters beyond it that are
  each a cluster of their own (CJK, Cyrillic, Greek, box drawing, a lone
  emoji, with one ASCII character between them, of width 1 or 2) by another,
  each character written once the next is known not to join it; the width and
  segmentation tables are held in locals. The screen is the same as before
  for every input.
- Wide text prints faster (CJK, emoji, mixed): `utf8At` runs without bounds
  checks, the loop for characters beyond ASCII reads one lazily built table
  per ambiguous width (128 KiB, the second only where `ambiguousWidth` is 2)
  and decodes by the lead byte, and runs of three-byte wide characters have
  a loop of their own. The screen is the same as before for every input.
- Scrolling a region, or a screen of long lines, is faster: a line recycled
  by a scroll or an erase is not blanked at once but left stale until the
  text of the next line overwrites it (only what that text does not cover is
  blanked), a region turned by one row is one block move, and the steady
  scroll reads its row without bounds checks. The screen is the same as
  before for every input.

- The emulator is faster on every kind of output: the parser reads a CSI
  sequence whole in one loop and skips the body of an APC, PM, SOS or ignored
  DCS string at once, from a buffer of its own that every read knows (under
  dart2wasm a byte of a list of several kinds is boxed); an extended SGR color
  is read without a record; no look-up of what a character joins is made
  before a glyph that may join something is printed, nor for a spacing
  character after a cell that does not join; scrolling the whole screen moves
  a window over the rows, not the rows; and the cells of a row are filled by a
  loop of stores, which dart2wasm does not box as it does `fillRange`'s.
  Text beyond ASCII reaches the cells as UTF-16 code units, with no String
  for a cluster of one code unit or for one already known to the glyph table;
  the style and glyph tables are swept a row at a time; `CSI ? h` and `l`
  look a mode up in a list, and an OSC title or link of the bytes of the last
  one is not decoded again; a region scroll and inserted or deleted lines
  move the rows with `setRange`. What the emulator makes of any input is
  unchanged.
- The emulator's screen and its scrollback are one ring of lines (as
  Alacritty's storage is): a line fed at the bottom of a full screen turns
  the ring, and its oldest history line is the new bottom row, so no line is
  moved or allocated. ASCII text, with the CR and LF in it, is put into the
  cells in one call that says where it stopped; text beyond ASCII in
  `TextMode.legacy` is read as UTF-8 in one pass (decoded, sized and
  clustered as it is read, with no String); an SGR sequence is handed over
  whole, and the erase style is made only when an erase needs it. A line
  clears only the columns that were written.
- `TerminalLine.used`, the columns written so far (every one after it is a
  blank in the default style), and `TerminalLine.touch`, which raises it: a
  writer of `words` past `used` calls `touch`.
- Breaking: `TerminalLine` keeps each cell in one 64-bit word, the glyph
  word in the low half and the style id in the high half: `words`
  (a `Uint64List`) replaces `cells` and `styles`, with `glyphAt(x)`,
  `styleAt(x)` and `setGlyph(x, glyph)` (the style kept), and `cellWord`,
  `kGlyphWord` and `kStyleWord` to build and cut a word. A printed cell is
  one store; clearing, copying rows and inserting or deleting cells work on
  one array; a blank in the default style is the word `kBlank`.
  `TerminalEmulator.cellAt` and `styleAt` are unchanged.
- twk_term compiles for dart2wasm, no longer dart2js (a `Uint64List` throws
  there, as the core's cells already did).
- Fixed: ASCII that overwrites the right half of a two-column glyph now
  leaves the left half blank in the pen's style, as every other write does
  (it kept the old style).
- Fixed: marks after a letter join it whole, up to 256 code units in the fast
  path, whatever the amount of ASCII before the letter in the same write (it
  was cut at 32 units unless fewer than 16 ASCII characters came before).
- Fixed: malformed UTF-8 prints one U+FFFD for each maximal subpart, as the
  Encoding Standard's decoder and other terminals do: `ED A0`, `C0 AF`, an
  overlong form or a code point above U+10FFFF were one U+FFFD for the whole
  sequence, and a byte that can never begin or continue a character (`C0`,
  `F5`, `ED A0`) at the end of a write was held back for the next one.
- Fixed: an APC, a PM and a SOS string end at ST (or CAN, SUB), not at BEL,
  as in xterm; the rest of one with a BEL in it was printed.
- Fixed: an SGR parameter given sub-parameters it does not take (`1:`, `40:`,
  `31:2`, `38;5:`) is not read, as in Ghostty and Alacritty (it was applied
  as if it had none, and an empty one after `;` reset everything: `58:2:::;:m`
  lost its color).
- Fixed: U+200B (zero-width space) and U+FEFF are kept in the cell left of the
  cursor, as in Ghostty and Alacritty, so text read back from the screen has
  them (they were dropped; U+200C already joined). They take no cell.
- Fixed: RIS (`ESC c`) clears the scrollback, as xterm, Ghostty and Alacritty
  do (it kept it); DECSTR keeps it.
- Fixed: a pending wrap is not cleared by switching between the primary and
  the alternate screen (modes 47, 1047, 1049), as in xterm and Alacritty, so
  DECSC there saves it and DECRC brings it back (after `ESC [?1049h ESC 7`
  at the last column the next character was written over the last column
  instead of wrapping).
- Fixed: text that reaches the last column with autowrap off leaves a wrap
  pending, as in xterm, Ghostty and Alacritty (the next character overwrites
  the last column, and wraps if autowrap was turned on in between); the
  emulator no longer tracks where the last glyph was for that.
- DECID (`ESC Z`) is answered as DA1, as xterm does (it was an unknown
  sequence).
- Fixed: `OSC 8` with no `;` (`ESC ] 8 BEL`) ends the link; it threw a
  `RangeError` out of `feed`.
- Fixed: the format characters of no width other than U+200B and U+FEFF
  (U+200C to U+200F, the bidi controls U+202A to U+202E and U+2060 to U+206F,
  U+180E, U+FFF9 to U+FFFB) are kept in the cell left of the cursor too, as
  in Ghostty and Alacritty (they were dropped, and a second one after a kept
  one with them), and a combining mark after one joins the letter before it
  (it was dropped).
- Fixed: a two-column character that finds one column left with autowrap off
  is not printed, as in xterm, Ghostty and Alacritty (the last column keeps
  what it had and the wrap pending is cleared); it was written over the
  previous column. A cluster that becomes two columns wide at the last column
  (a flag completed, a VS16) with autowrap off is not printed either, though
  its first half arrived in an earlier `feed`: the cell is put back as it
  was (it was blanked, and a Hangul syllable cut by the first half lost its
  other column), so what the screen shows does not depend on how the input
  was cut into reads.
- `VtParser.feed` documents that it is not re-entrant (a handler that feeds
  its own parser overwrites the buffer the outer call reads) and, in debug
  builds only, throws a `StateError` on it.
- Fixed: REP (`CSI b`) repeats nothing after a zero-width last character (a
  combining mark, a variation selector, a kept format character such as
  U+200B), as xterm, Ghostty and Alacritty; it repeated the base cell it had
  joined.
- Fixed: in graphemes mode a skin tone (U+1F3FB to U+1F3FF) after a mark with
  no base (a VS16 or a combining mark at the start of a line) was shown with
  that mark as one two-column cell when the bytes arrived whole, and as the
  tone alone when the feed was cut between them (0.4.0 did the same). The
  mark with no base is dropped in both, as Ghostty does, and the tone stands
  alone.
- Fixed: what the screen shows no longer depends on how the input was cut
  into reads, found by a fuzz over every class the segmenter tells apart
  (kept format characters, ZWJ, VS15 and VS16, marks, Hangul jamo, regional
  indicators, pictographs, skin tones, Prepend, SpacingMark, controls, CJK),
  with autowrap on and off, insert mode, a mode switch, pens, REP, both text
  modes and widths 1 to 7, whole against random cuts, cuts between
  sequences and byte by byte. The disagreements it found:
  - after a kept format character (U+200B and the like) a mark joined the
    cell only as the first of a chain: "a", U+200B, VS16, a skin tone left
    the cursor at column 4 cut between the VS16 and the tone, and at 2 whole.
    The cell is read as without the format characters, so the whole chain
    joins; a SpacingMark, a jamo or a Prepend after them starts a cell, as
    whole text did; a ZWJ or ZWNJ after one is joined as a mark, not only
    kept; a cluster of marks of no width after one keeps its first format
    character, as when cut after it.
  - a format character joined to a cell never written to (a line feed under
    text, then U+200E) left the line's used length short: an assertion in
    debug builds, a lost glyph in release.
  - a wide glyph dropped for want of room at the last column (autowrap off,
    or a one-column screen) was followed by what continues its cluster (a
    SpacingMark, a Thai vowel, a mark after a ZWJ) printed on its own when
    the pieces came apart: it is dropped with it.
  - the narrow glyph put back by a widening that finds no room kept the
    wrong cell when the glyph had been written by the UTF-8 path of legacy
    mode, in insert mode (the insertion moved what it covered first), or
    after a join that did not widen it: the cell was blanked with the pen
    instead of as it was.
  - ASCII after a Prepend in insert mode, or on the last column of an
    autowrap-off line, did not join as it does in the same write.
  - REP after a dropped cluster that ends in a mark repeated it.
  - a dropped wide glyph on a one-column screen is now remembered as the last
    glyph (REP repeats it and drops it again, as at the end of a line with
    autowrap off), and what continues it is dropped; before, the narrow
    glyph before it was repeated.
  - not fixed: a digit, `#` or `*` written by the ASCII paths in the last
    column with autowrap off (or on a one-column screen) and widened by a
    keycap (VS16, U+20E3) in the next feed blanks the cell with the pen,
    where whole text leaves the cell as it was. The ASCII paths keep no
    record of the cell they cover; recording it cost 0.6 to 1.6 % more
    instructions on `cat`, 2 to 5 % on `vte-scrolling` and 1 to 3 % on the
    frames of the benchmark (`frames-shift`, `frames-tree-all`), over the
    0.5 % allowed.

## 0.4.0

Added:

- SGR-Pixels (mode 1016): `TerminalMode.mousePixels`, answered by DECRQM;
  with it set and a cell size known, `sendMouse` and `mouseSequence`
  (`cellWidth:`, `cellHeight:`) report pixels: the cell's origin plus the
  event's `offsetX` and `offsetY` (the cell's middle without them).
- `Pty.start(output: PtyOutput.terminal)` sets the slave's output flags a
  terminal has (OPOST and ONLCR on, tabs not expanded, no OCRNL, ONOCR or
  ONLRET) before the program runs. `Pty.nlToCrNl` says whether the tty writes
  the program's NL as CR NL (OPOST and ONLCR both on), what a driver counts
  the program's bytes by; it answers from `modesAtEnd` once the master is
  closed.
- `Pty.foregroundProcessGroup`, the process group in the foreground of the
  terminal: another than the program's while a shell runs a job, to ask
  before closing one that is busy.
- `TerminalView(canRequestFocus: false)`: a terminal to read only, as of a log
  a program writes, which a press does not focus and no key reaches; the
  wheel scrolls its scrollback. The parameter is `bool?`, null by default, so
  a given `focusNode` keeps its own `canRequestFocus`.
- `TerminalEmulator.debugAssertInvariants`, the emulator's own state checked
  (cursor, margins, screens, tab stops, saved cursors, scrollback); `feed` and
  `resize` end with it as an `assert`. Input bytes are still clamped or
  ignored.

Fixed:

- XTGETTCAP is answered `DCS 0 + r ST` whatever its body: the body was echoed
  into the program's input, where control characters in it (^U, CR) were
  typed to its line editor by whatever printed the query.
- On macOS a program whose name or path has a `=` is run through
  `/usr/bin/nice -n 0`; `env` took it for an assignment. The program keeps
  the environment the plain path gives (no second shell to add PWD and
  SHLVL or unset PS1 and PS2).
- Ctrl and a letter of another layout (`с` of a Russian one, with the key it
  is on a US layout told) sends the control character of that key (`^C`), not
  the letter.
- `TerminalSession.resize` gave the program's terminal the size asked for
  where the emulator kept at least one column and row: `resize(0, 0)` outside
  a `TerminalView` threw a `RangeError` from `Pty.resize`. Both get the size
  kept.
- `RawTty` closes cleanly if initialization fails, and surfaces errno clearly
  when restoring or reading tty modes.

## 0.3.0

Fixed:

- The emulator makes one screen wherever the program's writes are cut: a cluster
  continued in a later write acts as in one write, and a control ends it.
- A `TerminalSession` disposed before its program started completes `exitCode`
  with null.
- A color spec with a sign or whitespace in a channel is no color for OSC 4, 10,
  11 and 12.

## 0.2.0

- On macOS `Pty.start` fails when the SIGCONT that lets its suspended
  program run is refused, killing and waiting for the program, where the
  program stayed stopped and the `Pty` never ended; and the kqueue that
  watches the program is closed when setting it up fails.
- A program `Pty.start` spawned and killed when setting it up failed after
  the spawn is waited for, so no zombie of it is left until the process
  ends.
- `Pty` leaves the CI variables (`CI`, `CONTINUOUS_INTEGRATION`,
  `BUILD_NUMBER`, `RUN_ID`) out of its program's environment, as it does
  the host terminal's: a twk app in it draws in the emulator, not as for a
  CI log. `Pty.exitCode` knows the code on macOS too when the VM waited
  for the program first, and `Pty.tellsExitCode` says where it does.
- `Pty.debugUnreadOutput`: the bytes of the program's output the master
  holds unread (FIONREAD), for a test's report of a wait that failed.
- `Pty.exitCode` knows the code of a program that ends at once on macOS
  too: the program is spawned suspended (POSIX_SPAWN_START_SUSPENDED) and
  let run once its kqueue watch is set, which a VM reaping it could beat
  before. On Linux `Pty.tellsExitCode` is true only where the pidfd is made
  with the program (pidfd_spawn, glibc 2.39), not opened after it.

Breaking:

- A cell's style id is a `StyleId` (package:twk_core): `TerminalEmulator.styleAt`
  answers one, and `TerminalLine`'s constructor, `clear`, `erase` and
  `resize` take one, `StyleId.base` for the default style where 0 was.
  `TerminalLine.styles` stays a `Uint32List`.

## 0.1.0

The first release.

- `TerminalEmulator`: a permissive VT emulator (xterm's sequences, the
  alternate screen, scroll margins, a scrollback, wide characters, SGR
  in 16, 256 and 24-bit colors, OSC 8 links, the mouse's and the
  keyboard's encodings), its screen drawn by the core's `Canvas`, resized
  keeping what it shows. Its styles and glyphs, in tables of its own, are
  swept as a screen's are (`sweepFloor`), and its styles painted as they
  are, with no pen each, so a program of ever more 24-bit colors or new
  clusters (a video, an image viewer) keeps those on its screens and
  scrollback, not every one it sent.
- `Pty`: a pseudo-terminal through dart:ffi on Linux and macOS, a program
  run in it with its size, environment and working directory.
- `TerminalView`: a widget that runs a program in a terminal of its own,
  keys and the mouse passed to it, its title, its bell and its selection.
- The emulator and `TerminalView` on the web too (`platforms` lists it),
  over a link of the app's own: `Pty` there throws `UnsupportedError`.
