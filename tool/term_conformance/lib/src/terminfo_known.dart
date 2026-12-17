/// The capabilities whose check fails, and why that is as it is.
library;

/// Why a check is allowed to fail.
final class Known {
  /// A difference twk_term has on purpose, for [reason].
  const Known.intended(this.reason) : task = null;

  /// A bug, tracked as the tm task [task], which says what it is.
  const Known.bug(this.task, this.reason);

  /// What it is, in a line.
  final String reason;

  /// The tm task alias of the bug; null for an intended difference.
  final String? task;
}

const _margins = Known.intended(
  'left and right margins (DECLRMM, mode 69) are not spoken, and reported '
  'unknown, so that programs do not use them (emulation.md, "Not spoken"); '
  'ncurses sends these only with use_left_right_margin',
);

const _da2 = Known.intended(
  'the secondary device attributes reply is `CSI > 1 ; 10 ; 0 c`, a VT220 as '
  "the primary reply says (62); terminfo describes xterm's, a VT420 "
  '(`> 41 ; version ; 0`). twk_term is not xterm and does not say it is',
);

const _xtversion = Known.intended(
  'the XTVERSION reply names the terminal honestly (`twk_term 0.4.0`); '
  "terminfo describes xterm's (`XTerm(version)`)",
);

/// The capabilities of the table whose check fails today, by name. A check
/// that fails and is not here fails the gate; so does one that is here and
/// passes: the list only shrinks.
const terminfoKnown = <String, Known>{
  'mgc': _margins,
  'smglp': _margins,
  'smglr': _margins,
  'smgrp': _margins,
  'RV': _da2,
  'rv': _da2,
  'XR': _xtversion,
  'xr': _xtversion,
};
