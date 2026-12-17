/// The cases of the imported oracles that twk_term does not pass, and why.
/// A case that fails and is not here fails the check; so does one that is
/// here and passes: the list only shrinks.
library;

/// Why a case is allowed to fail.
enum Why {
  /// twk_term is wrong; a tm task says what to do.
  bug,

  /// twk_term does it differently on purpose, or the oracle's own choice is
  /// not a standard one.
  intended,

  /// A feature twk_term does not have (and does not claim to).
  unsupported,
}

/// One allowed failure.
final class Known {
  /// A bug, tracked as the tm task [task].
  const Known.bug(String this.task, this.reason) : why = Why.bug;

  /// A difference on purpose.
  const Known.intended(this.reason) : why = Why.intended, task = null;

  /// A feature that is not there.
  const Known.unsupported(this.reason) : why = Why.unsupported, task = null;

  /// What kind of difference.
  final Why why;

  /// The tm task, for a bug.
  final String? task;

  /// What differs, in a sentence.
  final String reason;
}

const _decaln = Known.intended(
  'DECALN homes the cursor (VT510 reference: it also resets the margins); '
  "Alacritty leaves the cursor where it was, so the shell's prompt after it "
  'lands on another row',
);

const _deccolm = Known.intended(
  'DECCOLM (mode 3) is not spoken: twk_term answers DECRQM with "permanently '
  'reset" and ignores it, as xterm does unless mode 40 allows it; Alacritty '
  'clears the screen and homes the cursor on every `CSI ? 3 h` and `l`',
);

const _margins = Known.intended(
  'left and right margins (DECLRMM, mode 69) are not spoken, and reported '
  'unknown, so that programs do not use them (emulation.md, "Not spoken")',
);

const _dwl = Known.unsupported(
  'double-width and double-height lines (DECDWL, DECDHL) are not spoken '
  '(emulation.md): a line is always single width',
);

const _decsca = Known.unsupported(
  'DECSCA protection is not kept: DECSED and DECSEL erase as ED and EL '
  '(emulation.md), and DECRQSS answers `0 " q`',
);

const _sgrQuery = Known.intended(
  'the DECRQSS SGR answer begins `0;` as xterm does (`CSI 0 ; 1 ... m`); '
  "libvterm's has no reset first. What it says after the 0 is the same",
);

const _hv = Known.unsupported(
  'HPB and VPB (`CSI j`, `CSI k`) are ECMA-48 and libvterm only: xterm does '
  'not have them, nor does terminfo xterm-256color use them',
);

/// The cases of Alacritty's ref tests that differ, by name.
const alacrittyKnown = <String, Known>{
  'decaln_reset': _decaln,
  'deccolm_reset': _deccolm,
  'grid_reset': _deccolm,
  'erase_in_line': Known.bug(
    'term-bug-el-pending-wrap',
    'EL 0 with a wrap pending: Alacritty keeps the last cell and the wrap, '
        'twk_term erases the cell and the wrap is gone',
  ),
  'saved_cursor_alt': Known.bug(
    'term-bug-decsc-wrap',
    'DECSC does not save a pending wrap: after DECRC the next character '
        'overwrites the last column instead of going to the next row',
  ),
  'selective_erasure': _decsca,
  'underline': Known.intended(
    '`CSI 4:3;21 m` (curly, then double) leaves a double underline in '
    'twk_term, as SGR 21 says; Alacritty keeps the curly one',
  ),
};

/// The blocks of libvterm's tests that differ, by `file: heading`.
const libvtermKnown = <String, Known>{
  '02parser: CSI greater': Known.intended(
    'a parser-only test: libvterm answers nothing to `CSI > c` without a '
    'state layer, twk_term answers DA2',
  ),
  '11state_movecursor: Horizontal Position Backward': _hv,
  '11state_movecursor: Vertical Position Backward': _hv,
  '12state_scroll: DECRQSS on DECSLRM': _margins,
  '15state_mode: Origin mode with DECSLRM': _margins,
  '13state_edit: DECRQSS on DECSCA': _decsca,
  '65screen_protect: Selective erase': _decsca,
  '13state_edit: IL': Known.intended(
    'IL moves the cursor to the left margin (DEC, xterm); libvterm leaves '
    'the column',
  ),
  '16state_resize: Resize shrink moves cursor': Known.intended(
    'a resize rewraps the primary screen and the cursor stays on its '
    'character (emulation.md); libvterm clips it to the last column',
  ),
  '17state_mouse: Bounds checking': Known.intended(
    'a mouse position outside the screen is not sent; libvterm sends it '
    'clipped to 255',
  ),
  '17state_mouse: rxvt extended encoding mode': Known.intended(
    'urxvt mode 1015 sends the button as 32 + code (urxvt, xterm); libvterm '
    'sends the code',
  ),
  '26state_query: DA': Known.intended(
    'DA1 says a VT220 with ANSI color and clipboard access (`62;22;52`), '
    'libvterm a VT100 with AVO (`1;2`)',
  ),
  '26state_query: XTVERSION': Known.intended(
    'XTVERSION names the terminal honestly (`twk_term 0.4.0`)',
  ),
  '26state_query: DECRQSS on SGR': _sgrQuery,
  '26state_query: DECRQSS on SGR ANSI colours': _sgrQuery,
  '26state_query: DECRQSS on SGR ANSI hi-bright colours': _sgrQuery,
  '26state_query: DECRQSS on SGR 256-palette colours': _sgrQuery,
  '26state_query: DECRQSS on SGR RGB8 colours': _sgrQuery,
  '26state_query: S8C1T on DSR': Known.unsupported(
    'S8C1T (`ESC SP G`) is not spoken: replies always use 7-bit C1',
  ),
  '28state_dbl_wh: Double Width, Single Height': _dwl,
  '67screen_dbl_wh: Double Width, Single Height': _dwl,
  '67screen_dbl_wh: Double Height': _dwl,
  '67screen_dbl_wh: Late change': _dwl,
  "67screen_dbl_wh: DWL doesn't spill over on scroll": _dwl,
  '30state_pen: Bold+ANSI colour == highbright': Known.intended(
    'bold does not brighten the ANSI color (SGR 1 with 37 is bold color 7, '
    "not color 15): the host's theme decides how bold looks",
  ),
  '61screen_unicode: 10 combining accents should not crash': Known.intended(
    'libvterm keeps 6 characters per cell; twk_term keeps the whole cluster',
  ),
  '61screen_unicode: 40 combining accents in two split writes of 20 '
      'should not crash': Known.intended(
    'libvterm keeps 6 characters per cell; twk_term keeps the whole '
    'cluster',
  ),
  '63screen_resize: Resize taller attempts to pop scrollback': Known.intended(
    'a growing screen takes lines back from the scrollback through '
    "libvterm's `sb_popline` callback; twk_term has its own scrollback and "
    'the test supplies none',
  ),
  '64screen_pen: Font': Known.unsupported(
    'alternative fonts (SGR 10 to 19) are not kept',
  ),
  '64screen_pen: Super/subscript': Known.unsupported(
    'SGR 73 and 74 (superscript, subscript) are not kept',
  ),
  '64screen_pen: EL sets only colours to end of line, not other attrs':
      Known.intended(
        'erased cells take the background only (BCE, xterm); libvterm gives '
        'them the foreground too',
      ),
  '64screen_pen: DECSCNM xors reverse for entire screen': Known.intended(
    'DECSCNM is applied when the screen is painted (`paint`), not in the '
    'cells libvterm reads back with its screen reversed',
  ),
  '69screen_reflow: Shell wrapped prompt behaviour': Known.intended(
    'reflow differs: a widening screen takes back the lines that scrolled '
    'off above it and keeps the rest below, where libvterm keeps the rows '
    'it had',
  ),
};
