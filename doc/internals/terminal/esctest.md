# esctest2 against twk_term

Task `term-esctest`, part of `term-conformance`. Tested commit: the `HEAD` of `perf-port` at the run
(`packages/twk_term` as committed, before `termcore-port-packed`), run on s1 (Linux x86-64, Dart 3.14.1, Python 3.14.10).
Re-run by `term-conformance-refresh` on `679f2581` (after the nine twk_term fixes of 2026-12-17: osc8, utf8, string-bel,
sgr-subparams, zero-width, ris-scrollback, decsc-wrap, autowrap-pending, decid), esctest2 at the same commit: the first
re-run on `679f2581` had 305 pass (only `DECIDTests.test_DECID_Basic` moved, already out of `known.tsv`); on `af6290b1`
(`term-query-answers`: DECRQM 4 for modes left reset, XTGETTCAP from the terminfo table) 315 pass: 13 DECRQM tests left
`known.tsv`, and three `ChangeSpecialColor` tests (Hash6, Multiple, RGB) went in as `unsupported-specialcolor`: they
passed by accident before, esctest read the palette size from XTGETTCAP `Co`, got nothing and fell back to 16, and now
`Co` is 256 so they use index 256 (special colors, not kept).

esctest2 is Thomas Dickey's fork of George Nachman's esctest: about 640 automatic checks of control sequences with
xterm as the reference. It drives the terminal it runs in and reads state back with queries (CPR, DECRQM, DECRQSS,
XTWINOPS 18, OSC queries and DECRQCRA, the checksum of a rectangle of cells, to read what is on the screen).

- Source: https://github.com/ThomasDickey/esctest2, commit `82893b9fcf97cedc5c856d70dc2fbfde8a3bc6bb` (2026-12-01,
  "document option ecma48section9"). Licence: GNU GPL version 2 (`LICENSE` in the repository; `xwininfo.py` carries
  Dickey's MIT-style notice). **Nothing of it is in this repository**: it is cloned where it is run (a GPL suite is
  run, not copied; what is committed here is the host, the runner and the list of results, which are ours).
- Reference sources used to settle questions below: xterm-414 (`ThomasDickey/xterm-snapshots`, commit
  `fe8ad111b0c8da7193a055341890a4703d49cd2f`), read, not built (no xterm on s1, no X server).

## How to run

On a machine with `python3` and `dart` (s1 has both), from a checkout with `dart pub get` done:

```sh
git clone https://github.com/ThomasDickey/esctest2.git            # at the commit above
dart compile exe tool/term_conformance/bin/esctest_host.dart -o host
dart compile exe tool/term_conformance/bin/esctest_run.dart  -o run
./run --esctest=$PWD/esctest2/esctest --host=$PWD/host --out=$PWD/out \
      --known=tool/term_conformance/esctest/known.tsv --jobs=8
```

The whole suite takes about 45 s with 8 jobs. `out/results.tsv` has class, test, status, reason; `out/<Class>.log` is
esctest2's own log of a class; `out/report.md` the tables below. The runner exits 1 when a test fails that
`known.tsv` does not list, when a listed test passes (remove it), when a test began and did not end, or when a listed
test was not run (a full run only; `--include=REGEX` runs classes whose names match, and does not judge).

- **`bin/esctest_host.dart`** is the terminal: `esctest_host [--width=80 --height=25] [--raw=FILE] [--dump] -- command`
  starts the command in a `Pty` with a `TerminalEmulator` fed from its output and its answers written back
  (`onOutput`). It resizes emulator and pty on `ResizeRequested` (XTWINOPS 8, which esctest does at the start of every
  test), and answers DECRQCRA itself (below). Its exit code is the command's.
- **`bin/esctest_run.dart`** runs one host and one `esctest.py` per class (a hang or a crash costs one class) with
  `--expected-terminal=xterm --xterm-version=400 --options xtermWinopsEnabled disableWideChars` (arguments after `--`
  replace the options) and reads the logs (`lib/src/esctest_log.dart`).
- **`lib/src/decrqcra.dart`: DECRQCRA is answered by the host, not the emulator.** The emulator does not speak
  DECRQCRA (a rectangle operation, "not spoken" in emulation.md) and no test-only flag was added to it: esctest reads
  every cell back through DECRQCRA, so the host watches the byte stream for `CSI Pid ; Pp ; Pt ; Pl ; Pb ; Pr * y`,
  feeds the emulator up to its end, and answers `DCS Pid ! ~ XXXX ST` with the sum of the code points of the cells
  of the rectangle (an empty cell counts as a space, as in xterm 334 and later: `--xterm-version=400`). It reads the
  cells through the emulator's public `cellText` / `cellAt`, so the packed-cell change of `termcore-port-packed`
  does not touch it. The rectangle is the screen's, DECOM and margins not applied (xterm applies the origin; the
  tests that need it need DECLRMM anyway).
- **Options**: `--max-vt-level` stays at its default 5 (esctest asks for the level from DA2, and lowering it skips the
  checksum tests, which are most of the suite); `xtermWinopsEnabled` runs the title and selection tests;
  `disableWideChars` runs the 8-bit C1 tests (xterm in UTF-8 mode fails them without it), so they are counted as
  failures, not skipped; twk_term speaks no C1 controls.

## Results

640 tests in 87 classes (six more have none: base classes of the rectangle tests): **315 pass, 302 fail, 23 skipped** (a
skip is esctest's own: a "known bug" it does not try for xterm, 18 of them DECRQM modes "Not supported" by xterm,
or a missing capability). All 302 failures are in `tool/term_conformance/esctest/known.tsv`, each with a category:

- **unsupported-*** (270): a feature emulation.md lists as not spoken, or one it does not list yet (see below). The
  tests of the largest groups, left and right margins (78) and rectangle operations (77), are the part of esctest
  that stays red until those exist; each also covers lines of the other classes (IL, DL, SU, SD, BS, CR, DCH, ICH,
  REP ... "RespectsLeftRight...").
- **intended-*** (28): decided differences (the DA identity, the fixed conformance level, 8-bit color storage, DECRQM
  answering 4 for modes xterm answers 2 for).
- **xterm-*** (4): tests of xterm's own known bugs and an xterm-only query.
- **bug:*** (0): none open (`term-bug-decid` was fixed, 8c09ff3e).

### Per class

| class | tests | pass | fail | skip | failures by category |
|---|--:|--:|--:|--:|---|
| APCTests | 2 | 1 | 1 | 0 | unsupported-c1 1 |
| BSTests | 15 | 7 | 8 | 0 | unsupported-lrm 3, unsupported-revwrap 5 |
| CBTTests | 4 | 4 | 0 | 0 |  |
| CHATests | 6 | 5 | 1 | 0 | unsupported-lrm 1 |
| CHTTests | 3 | 2 | 1 | 0 | unsupported-lrm 1 |
| CNLTests | 5 | 3 | 2 | 0 | unsupported-lrm 2 |
| CPLTests | 5 | 3 | 2 | 0 | unsupported-lrm 2 |
| CRTests | 5 | 2 | 3 | 0 | unsupported-lrm 3 |
| CUBTests | 7 | 4 | 3 | 0 | unsupported-lrm 1, unsupported-revwrap 2 |
| CUDTests | 5 | 5 | 0 | 0 |  |
| CUFTests | 5 | 4 | 1 | 0 | unsupported-lrm 1 |
| CUPTests | 6 | 5 | 1 | 0 | unsupported-lrm 1 |
| CUUTests | 5 | 5 | 0 | 0 |  |
| ChangeColorTests | 13 | 3 | 10 | 0 | intended-colorscale 3, unsupported-colorspec 7 |
| ChangeDynamicColorTests | 13 | 3 | 10 | 0 | intended-colorscale 3, unsupported-colorspec 7 |
| ChangeSpecialColorTests | 14 | 0 | 14 | 0 | intended-colorscale 3, unsupported-colorspec 7, unsupported-specialcolor 4 |
| DA2Tests | 2 | 0 | 2 | 0 | intended-identity 2 |
| DATests | 2 | 0 | 2 | 0 | intended-identity 2 |
| DCHTests | 6 | 3 | 3 | 0 | unsupported-lrm 3 |
| DCSTests | 1 | 1 | 0 | 0 |  |
| DECALNTests | 3 | 3 | 0 | 0 |  |
| DECBITests | 5 | 1 | 4 | 0 | unsupported-colops 2, unsupported-lrm 2 |
| DECCARA_RectangleTests | 12 | 1 | 11 | 0 | unsupported-rect 11 |
| DECCARA_StreamTests | 12 | 1 | 11 | 0 | unsupported-rect 11 |
| DECCRATests | 10 | 2 | 8 | 0 | unsupported-lrm 2, unsupported-rect 6 |
| DECDCTests | 7 | 1 | 6 | 0 | unsupported-colops 3, unsupported-lrm 3 |
| DECDSRTests | 10 | 3 | 7 | 0 | intended-identity 1, unsupported-dsr 6 |
| DECERATests | 7 | 2 | 5 | 0 | unsupported-lrm 2, unsupported-rect 3 |
| DECFITests | 5 | 1 | 4 | 0 | unsupported-colops 2, unsupported-lrm 2 |
| DECFRATests | 10 | 2 | 8 | 0 | unsupported-lrm 3, unsupported-rect 5 |
| DECICTests | 7 | 1 | 6 | 0 | unsupported-colops 4, unsupported-lrm 2 |
| DECIDTests | 2 | 1 | 1 | 0 | unsupported-c1 1 |
| DECRARA_RectangleTests | 12 | 1 | 11 | 0 | unsupported-rect 11 |
| DECRARA_StreamTests | 12 | 1 | 11 | 0 | unsupported-rect 11 |
| DECRCTests | 10 | 10 | 0 | 0 |  |
| DECRQMTests | 52 | 22 | 12 | 18 | intended-decrqm 11, xterm-bug-not-shared 1 |
| DECRQSSTests | 14 | 3 | 8 | 3 | intended-level 1, unsupported-decrqss 6, unsupported-protect 1 |
| DECSCLTests | 6 | 3 | 2 | 1 | intended-level 2 |
| DECSEDTests | 18 | 9 | 9 | 0 | unsupported-lrm 3, unsupported-protect 5, xterm-bug-not-shared 1 |
| DECSELTests | 11 | 5 | 6 | 0 | unsupported-lrm 1, unsupported-protect 4, xterm-bug-not-shared 1 |
| DECSERATests | 8 | 2 | 6 | 0 | unsupported-lrm 2, unsupported-rect 4 |
| DECSETTests | 8 | 4 | 4 | 0 | unsupported-132 2, unsupported-lrm 1, unsupported-moreFix 1 |
| DECSET_DECAWM_Tests | 6 | 3 | 3 | 0 | unsupported-lrm 3 |
| DECSET_DECLRMM_Tests | 5 | 2 | 3 | 0 | unsupported-lrm 3 |
| DECSET_DECOM_Tests | 3 | 1 | 2 | 0 | unsupported-lrm 2 |
| DECSET_RevWrap_Tests | 5 | 2 | 3 | 0 | unsupported-revwrap 3 |
| DECSET_TiteInhibit_Tests | 10 | 10 | 0 | 0 |  |
| DECSTBMTests | 11 | 11 | 0 | 0 |  |
| DECSTRTests | 11 | 11 | 0 | 0 |  |
| DLTests | 10 | 6 | 4 | 0 | unsupported-lrm 4 |
| DirectColorSGRTests | 4 | 0 | 4 | 0 | unsupported-rect 4 |
| ECHTests | 6 | 5 | 1 | 0 | unsupported-protect 1 |
| EDTests | 10 | 9 | 1 | 0 | unsupported-protect 1 |
| ELTests | 7 | 6 | 1 | 0 | unsupported-protect 1 |
| FFTests | 6 | 5 | 1 | 0 | unsupported-lrm 1 |
| HPATests | 4 | 4 | 0 | 0 |  |
| HPRTests | 4 | 3 | 1 | 0 | unsupported-lrm 1 |
| HTSTests | 2 | 1 | 1 | 0 | unsupported-c1 1 |
| HVPTests | 6 | 5 | 1 | 0 | unsupported-lrm 1 |
| ICHTests | 6 | 4 | 2 | 0 | unsupported-lrm 2 |
| ILTests | 6 | 4 | 2 | 0 | unsupported-lrm 2 |
| INDTests | 7 | 5 | 2 | 0 | unsupported-c1 1, unsupported-lrm 1 |
| IndexedColorSGRTests | 2 | 0 | 2 | 0 | unsupported-rect 2 |
| LFTests | 6 | 5 | 1 | 0 | unsupported-lrm 1 |
| ManipulateSelectionDataTests | 1 | 0 | 1 | 0 | xterm-only 1 |
| NELTests | 7 | 5 | 2 | 0 | unsupported-c1 1, unsupported-lrm 1 |
| NonColorSGRTests | 10 | 0 | 9 | 1 | unsupported-rect 9 |
| PMTests | 2 | 1 | 1 | 0 | unsupported-c1 1 |
| REPTests | 4 | 3 | 1 | 0 | unsupported-lrm 1 |
| RISTests | 8 | 6 | 2 | 0 | unsupported-132 1, unsupported-title-modes 1 |
| RITests | 7 | 5 | 2 | 0 | unsupported-c1 1, unsupported-lrm 1 |
| RMTests | 1 | 1 | 0 | 0 |  |
| ResetColorTests | 2 | 2 | 0 | 0 |  |
| ResetSpecialColorTests | 5 | 0 | 5 | 0 | unsupported-specialcolor 5 |
| S8C1TTests | 3 | 0 | 3 | 0 | unsupported-c1 3 |
| SCORCTests | 10 | 9 | 1 | 0 | unsupported-lrm 1 |
| SDTests | 9 | 5 | 4 | 0 | unsupported-lrm 4 |
| SMTests | 6 | 4 | 2 | 0 | unsupported-lrm 2 |
| SMTitleTests | 4 | 0 | 4 | 0 | unsupported-title-modes 4 |
| SOSTests | 2 | 1 | 1 | 0 | unsupported-c1 1 |
| SUTests | 9 | 5 | 4 | 0 | unsupported-lrm 4 |
| TBCTests | 4 | 4 | 0 | 0 |  |
| VPATests | 4 | 4 | 0 | 0 |  |
| VPRTests | 4 | 3 | 1 | 0 | unsupported-lrm 1 |
| VTTests | 6 | 5 | 1 | 0 | unsupported-lrm 1 |
| XtermSaveTests | 2 | 2 | 0 | 0 |  |
| XtermWinopsTests | 28 | 9 | 19 | 0 | unsupported-winops 19 |
| **all** | 640 | 315 | 302 | 23 | |

| category | failures | what |
|---|--:|---|
| intended-colorscale | 9 | colors are kept in 8 bits and #rgb is read as X11 does (ffff), where xterm scales to what the tests name (f0f0) |
| intended-decrqm | 11 | DECRQM answers 4 (permanently reset) for modes xterm answers 2 (reset) for (KAM, SRM, DECCOLM, DECSCLM, ...): twk_term does not implement them and says so |
| intended-identity | 5 | DA1, DA2 and the keyboard DSR identify twk_term (62;22;52, 1;0;0), not a VT520 as xterm |
| intended-level | 3 | no conformance levels: the level is fixed at 62 and DECRQM answers at every level |
| unsupported-132 | 3 | 132 columns (DECCOLM): not spoken |
| unsupported-c1 | 11 | C1 controls as single bytes: not spoken |
| unsupported-colops | 11 | column insert, delete and index (DECIC, DECDC, DECBI, DECFI): not spoken |
| unsupported-colorspec | 21 | X11 color forms CIE*, RGBI, TekHVC (Xcms) are not parsed by OSC 4, 10, 11 |
| unsupported-decrqss | 6 | DECRQSS for DECSACE, DECSASD, DECSLPP, DECSNLS, DECSSDT, DECSLRM: answers 0$r |
| unsupported-dsr | 6 | DECDSR queries (DECCKSR, DECMSR, locator, data integrity, multiple session): not answered |
| unsupported-lrm | 78 | left and right margins (DECLRMM, DECSLRM): not spoken |
| unsupported-moreFix | 1 | xterm's DECSET 41 (the curses tab fix): not spoken |
| unsupported-protect | 13 | protected cells (DECSCA, SPA, EPA; selective erase and ED, EL, ECH that respect them): not spoken |
| unsupported-rect | 77 | rectangle operations (DECCRA, DECFRA, DECERA, DECSERA, DECCARA, DECRARA) and XTREPORTSGR: not spoken |
| unsupported-revwrap | 10 | reverse wraparound (DECSET 45 and 1045): not spoken, DECRQM says 4 |
| unsupported-specialcolor | 9 | special colors (OSC 4 index 256 and up, OSC 5, 105): not kept |
| unsupported-title-modes | 5 | title modes (CSI > Pt t and T: hex and UTF-8 titles): not spoken |
| unsupported-winops | 19 | XTWINOPS window management (iconify, move, pixel resize, DECSLPP rows, title reports and the icon/window title stack): not applied or answered |
| xterm-bug-not-shared | 3 | the test marks a known bug of xterm and expects it ("Should have failed"); twk_term does not have it |
| xterm-only | 1 | OSC 52 query: xterm answers with its own selection, twk_term hands the query to the host (ClipboardRead) |

`known.tsv` is the list the gate holds the run to; a category of `unsupported-*` is a statement that the sequences
are not spoken, not a verdict that they should be. Things that the run found that emulation.md does not say:
protected cells (DECSCA, SPA/EPA), the column controls DECIC, DECDC, DECBI and DECFI, reverse wraparound (DECSET 45,
1045), the Xcms color forms of OSC 4/10/11 and the special colors (OSC 4;256+, OSC 5), XTREPORTSGR, DECDSR other than
15, 25, 26 and 996, title modes, and the DECRQM 0 answers: emulation.md's "Not spoken" paragraph
should name them (it is not in this task's area; this is the list).

## Questions of oracle-diff.md settled

esctest2 itself covers few of them; where it does not the answer is xterm-414's source, which is the reference esctest
is written against.

- **Pending wrap at the last column with autowrap off: a twk_term bug (fixed, `term-bug-autowrap-pending`, edefcb62).** esctest has no case (its DECAWM tests never
  turn autowrap back on after text at the margin). xterm's `dotext` stores `screen->do_wrap` when the text fills the
  width whatever DECAWM says, and the next character wraps only if DECAWM is then on (charproc.c ~7158, ~7248, 7310);
  libghostty-vt and alacritty_terminal do the same. twk_term: `\e[?7labcde\e[?7hf` on 5 columns prints `abcdf`.
  Before the fix; no esctest case sees it either way.
- **IL, DL and SU with a count of 0: twk_term is right.** xterm's `one_if_default` turns a 0 into 1 (`use_default_value`:
  `result <= 0` is the default), so a count of 0 does what 1 does, twk_term's rule; libghostty-vt and alacritty_terminal
  differ. esctest's IL/DL/SU cases use no count of 0 (they pass). The cursor moves to the left margin, column 0 here.
- **REP's cap is a deliberate difference.** xterm repeats `count` times with no limit (`while (count-- > 0) dotext`);
  twk_term stops at one screen (width x height). Kept (an unbounded count is a way to hang a terminal); to be added to
  emulation.md. esctest's REP cases (count 1 to 3) pass.
- **APC, PM and SOS ended by BEL: a twk_term bug (fixed, 2dc95ab0), as `term-bug-string-bel` says.** xterm's CASE_BELL ends only an OSC
  (`string_mode == ANSI_OSC`); for APC, PM, SOS and DCS it rings the bell and the string goes on to ST. esctest's APC,
  PM and SOS cases end with ST (its `WriteAPC` has a `bel=` option no test uses), so they pass here and say nothing.
  Evidence added to the task.
- **RIS and the scrollback: a twk_term bug (fixed, 260538a4), as `term-bug-ris-scrollback` says.** xterm's RIS is `VTReset(full, saved)`
  with `saved` true, which sets `savedlines = 0`; DECSTR keeps it. esctest's RIS cases do not look at the scrollback
  (the eight pass or fail on other things). Evidence added to the task.

## Bugs

Filed then, all fixed since: `term-bug-decid` (`DECIDTests.test_DECID_Basic`; twk_term sends nothing for ESC Z, xterm answers as DA1) and
`term-bug-autowrap-pending` (above). Evidence added to `term-bug-string-bel` and `term-bug-ris-scrollback` (xterm's
source), and the DECRQM, DA and DA2 differences to `term-query-answers` (they are answers, not bugs: 0 for a mode the
emulator does not implement is honest but not what xterm says; that task decides).
No other failure is a twk_term bug as far as the grouping goes: the failures of the `unsupported-*` categories were
assigned by what each test uses (a test that sets DECLRMM is "lrm" even where it would pass otherwise), so a bug
under one of them shows only once the feature is there. The passes (315) include everything of IND, RI, NEL, DECSTBM,
DECSTR, DECRC, TBC, CUx, HPA, VPA, ED, EL, ECH, ICH, DCH, IL, DL, SU, SD, DECALN, DECSET 1049 (tite inhibit) without
margins.

## Not in a gate

An xtask task for this needs python3, the network (the clone) and the host's compile, and is not added: `ci` could
run `esctest_run` where `python3` is, skipped with a reason elsewhere. The unit tests of the pieces that need none of
them (`test/decrqcra_test.dart`, `test/esctest_test.dart`: the scanner, the checksum, the log reader, the format of
`known.tsv` and the gate's verdict) run in `pkg-test` as any test of the package.
