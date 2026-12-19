/// The rows of the feature table (see features.dart).
///
/// A test is named by its file under `packages/twk_term/test/` and its full
/// name, group and test, as `dart test --reporter json` lists it. A row that
/// is `supported` or `refused` names at least one; `bin/features.dart`
/// fails where one is not in the suite, or did not pass.
// A table of prose: long lines, quotes and `$` as the sequences have them, and
// rows that name tests through functions, so not const.
// ignore_for_file: lines_longer_than_80_chars, avoid_escaping_inner_quotes
// ignore_for_file: use_raw_strings, prefer_const_constructors
library;

import 'features.dart';

const FeatureStatus _s = FeatureStatus.supported;
const FeatureStatus _i = FeatureStatus.ignored;
const FeatureStatus _r = FeatureStatus.refused;
const FeatureStatus _n = FeatureStatus.notSpoken;

String _em(String name) => 'emulator_test.dart :: $name';
String _qa(String name) => 'query_answers_test.dart :: $name';
String _in(String name) => 'input_test.dart :: $name';
String _cb(String name) => 'conformance_bugs_test.dart :: $name';
String _ft(String name) => 'features_test.dart :: features $name';
String _ps(String name) => 'parser_test.dart :: $name';
String _tp(String name) => 'tables_port_test.dart :: $name';
String _is(String name) => 'image_store/image_store_test.dart :: $name';

// the tests several rows share
final String _relMoves = _em('cursor relative moves stop at the edges');
final String _cup = _em('cursor CUP and HVP, clamped to the screen');
final String _margins = _em(
  'cursor CUU and CUD stop at the margins from inside them',
);
final String _ichT = _em(
  'editing ICH inserts blanks, the end of the row falling off',
);
final String _ilT = _em(
  'editing IL and DL move the rows below the cursor in the margins',
);
final String _suT = _em('editing SU and SD scroll the margins');
final String _lfT = _em(
  'printing LF keeps the column, CR returns, LNM makes LF do both',
);
final String _tabsT = _em(
  'tabs HT goes to the next stop, the last column at most',
);
final String _tabSet = _em('tabs HTS sets a stop, TBC clears one or all');
final String _tabMany = _em('tabs CHT and CBT go several stops');
final String _decsc = _em(
  'cursor DECSC and DECRC keep the position and the attributes',
);
final String _modesT = _em(
  'modes a change is an event, a set mode set again none',
);
final String _modesMany = _em(
  'modes several modes in one sequence; XTSAVE and XTRESTORE',
);
final String _rqmAll = _qa(
  'DECRQM every mode the emulator has: reset, set, reset',
);
final String _rqm4 = _qa(
  'DECRQM permanently reset (4): told, and setting them changes nothing',
);
final String _mouseSgr = _in('mouse SGR reports with modifiers and releases');
final String _mouseOld = _in('mouse X10, UTF-8 and urxvt encodings');
final String _mouseOnly = _in(
  'mouse the emulator reports only what the program asked for',
);
final String _screens = _em(
  'screens 1049 saves the cursor, switches and clears; back restores',
);
final String _screens47 = _em(
  'screens 47 switches without clearing, 1047 clears on leaving',
);
final String _kittyFlags = _in(
  'kitty keys the program pushes, sets, asks for and pops its flags',
);
final String _sgrAttr = _em('SGR attributes on and off');
final String _sgrColors = _em(
  'SGR 16, 256 and 24-bit colors in both notations',
);
final String _osc = _em(
  'OSC directory, notifications, progress, prompts, pointer, bell',
);
final String _title = _em('OSC titles and the title stack');
final String _palette = _em('answers the palette, asked and set (OSC 4, 104)');
final String _dynamic = _em(
  'answers the default colors, asked and set (OSC 10, 11, 12)',
);
final String _hyper = _em(
  'OSC a hyperlink is in the style of the cells printed under it',
);
final String _clip = _em(
  'OSC the clipboard is the host\'s: written, read, answered',
);
final String _skipped = _ps(
  'sequences an APC, a PM and a sixel DCS are skipped',
);
final String _tcapAll = _qa('XTGETTCAP every entry of the table, by its name');
final String _wideT = _em(
  'wide and combining characters a wide character takes two cells',
);
final String _utf8 = _em(
  'wide and combining characters malformed UTF-8 prints U+FFFD',
);
final String _winops = _em(
  'answers XTWINOPS reports the size, in pixels once known',
);

/// Every row, grouped by [featureGroups] in the order they are written.
final features = <Feature>[
  // ------------------------------------------------------------ Controls --
  Feature(
    'Controls',
    '0x00 NUL, 0x05 ENQ, 0x7F DEL',
    'NUL, ENQ, DEL',
    _i,
    tests: [
      _ft('sequences left without effect on purpose are no unknown sequence'),
    ],
    note: 'nothing; ENQ sends no answerback',
  ),
  Feature(
    'Controls',
    '0x07',
    'BEL',
    _s,
    tests: [_osc],
    note: 'a `BellRang` event for the host',
  ),
  Feature(
    'Controls',
    '0x08',
    'BS',
    _s,
    tests: [
      _em('printing BS moves left, also from a pending wrap, and stops at 0'),
    ],
  ),
  Feature('Controls', '0x09', 'HT', _s, tests: [_tabsT]),
  Feature(
    'Controls',
    '0x0A, 0x0B, 0x0C',
    'LF, VT, FF',
    _s,
    tests: [_lfT],
    note: 'all three are LF (xterm\'s)',
  ),
  Feature('Controls', '0x0D', 'CR', _s, tests: [_lfT]),
  Feature(
    'Controls',
    '0x0E, 0x0F',
    'SO, SI',
    _s,
    tests: [_em('character sets SO and SI switch to G1 and back')],
  ),
  Feature(
    'Controls',
    '0x18, 0x1A',
    'CAN, SUB',
    _s,
    tests: [_ps('sequences CAN and SUB abort one')],
    note: 'abort a sequence or string',
  ),
  Feature(
    'Controls',
    '0x1B',
    'ESC',
    _s,
    tests: [_ps('sequences ESC inside one starts over')],
  ),
  Feature(
    'Controls',
    '0x80 to 0x9F',
    'C1 controls as single bytes',
    _n,
    tests: [_em('printing C1 characters and lone controls print nothing')],
    note: 'in UTF-8 they are parts of characters, as characters they print nothing',
    evidence: ['esctest: unsupported-c1'],
  ),

  // ----------------------------------------------------------------- ESC --
  Feature('ESC', 'ESC 7, ESC 8', 'DECSC, DECRC', _s, tests: [_decsc]),
  Feature(
    'ESC',
    'ESC D',
    'IND',
    _s,
    tests: [
      _ft('IND moves down, scrolling at the bottom margin; NEL also returns'),
    ],
  ),
  Feature(
    'ESC',
    'ESC E',
    'NEL',
    _s,
    tests: [
      _ft('IND moves down, scrolling at the bottom margin; NEL also returns'),
    ],
  ),
  Feature('ESC', 'ESC H', 'HTS', _s, tests: [_tabSet]),
  Feature(
    'ESC',
    'ESC M',
    'RI',
    _s,
    tests: [_em('editing RI at the top margin scrolls down')],
  ),
  Feature(
    'ESC',
    'ESC Z',
    'DECID',
    _s,
    tests: [_em('answers DECID (ESC Z) is answered as DA1, as xterm does')],
    note: 'answered as DA1',
  ),
  Feature(
    'ESC',
    'ESC c',
    'RIS',
    _s,
    tests: [
      _em(
        'screens RIS resets the screen and the modes and clears the scrollback',
      ),
    ],
    note: 'clears the scrollback, as xterm; DECSTR keeps it',
  ),
  Feature(
    'ESC',
    'ESC =, ESC >',
    'DECKPAM, DECKPNM',
    _s,
    tests: [_em('modes DECKPAM and DECKPNM')],
  ),
  Feature(
    'ESC',
    'ESC N, ESC O',
    'SS2, SS3',
    _s,
    tests: [_em('character sets a single shift takes one character from G2')],
  ),
  Feature(
    'ESC',
    'ESC n, ESC o',
    'LS2, LS3',
    _s,
    tests: [_ft('LS2 and LS3 lock G2 and G3 into GL')],
  ),
  Feature(
    'ESC',
    'ESC ~, ESC }, ESC |',
    'LS1R, LS2R, LS3R',
    _i,
    note: 'the right-hand sets are not spoken: UTF-8 has no GR',
  ),
  Feature(
    'ESC',
    'ESC ( ) * + Pc',
    'designate G0 to G3 as ASCII (B), DEC special graphics (0) or UK (A)',
    _s,
    tests: [
      _em('character sets DEC special graphics draw lines'),
      _em('character sets the UK set has a pound for #'),
      _em('character sets DECSC keeps the sets'),
    ],
    note: 'other sets are taken as ASCII',
  ),
  Feature(
    'ESC',
    'ESC # 8',
    'DECALN',
    _s,
    tests: [_em('erasing DECALN fills the screen with E')],
  ),
  Feature(
    'ESC',
    'ESC # 3, # 4, # 5, # 6',
    'DECDHL, DECSWL, DECDWL',
    _n,
    note: 'double-width and double-height lines are drawn single',
    evidence: ['doc: oracle-diff'],
  ),
  Feature(
    'ESC',
    'ESC \\',
    'ST',
    _s,
    tests: [
      _ps(
        'sequences an OSC ends with BEL, with ST, or with the ESC of what follows',
      ),
    ],
  ),
  Feature(
    'ESC',
    'ESC V, ESC W',
    'SPA, EPA: protected areas',
    _n,
    note: 'no cell is protected: DECSCA is ignored, DECSED and DECSEL erase as ED and EL',
    evidence: ['esctest: unsupported-protect'],
  ),
  Feature(
    'ESC',
    'ESC 6, ESC 9',
    'DECBI, DECFI: column index',
    _n,
    evidence: ['esctest: unsupported-colops'],
  ),
  Feature(
    'ESC',
    'ESC SP F, ESC SP G',
    'S7C1T, S8C1T',
    _n,
    note: 'C1 controls as single bytes are not spoken',
    evidence: ['esctest: unsupported-c1'],
  ),
  Feature(
    'ESC',
    'ESC [ ] P X ^ _',
    'CSI, OSC, DCS, SOS, PM, APC introducers',
    _s,
    tests: [_ps('sequences an APC, a PM and a sixel DCS are skipped')],
  ),

  // ----------------------------------------------------------------- CSI --
  Feature('CSI', 'CSI Ps @', 'ICH', _s, tests: [_ichT]),
  Feature('CSI', 'CSI Ps A', 'CUU', _s, tests: [_relMoves, _margins]),
  Feature('CSI', 'CSI Ps B', 'CUD', _s, tests: [_relMoves, _margins]),
  Feature('CSI', 'CSI Ps C', 'CUF', _s, tests: [_relMoves]),
  Feature(
    'CSI',
    'CSI Ps D',
    'CUB',
    _s,
    tests: [_relMoves],
    note: 'no reverse wrap (DEC 45 is answered 4)',
  ),
  Feature('CSI', 'CSI Ps E', 'CNL', _s, tests: [_relMoves]),
  Feature('CSI', 'CSI Ps F', 'CPL', _s, tests: [_relMoves]),
  Feature('CSI', 'CSI Ps G', 'CHA', _s, tests: [_relMoves]),
  Feature('CSI', 'CSI Ps ; Ps H', 'CUP', _s, tests: [_cup]),
  Feature('CSI', 'CSI Ps I', 'CHT', _s, tests: [_tabMany]),
  Feature(
    'CSI',
    'CSI Ps J',
    'ED',
    _s,
    tests: [_em('erasing ED below, above, all, and the scrollback')],
    note: '3 clears the scrollback; erased cells take the background (BCE)',
  ),
  Feature(
    'CSI',
    'CSI ? Ps J',
    'DECSED',
    _s,
    tests: [_em('erasing ED below, above, all, and the scrollback')],
    note: 'as ED: no cell is protected',
    evidence: ['esctest: unsupported-protect'],
  ),
  Feature(
    'CSI',
    'CSI Ps K',
    'EL',
    _s,
    tests: [
      _em('erasing EL to the end, to the start and whole, in the background'),
    ],
  ),
  Feature(
    'CSI',
    'CSI ? Ps K',
    'DECSEL',
    _s,
    tests: [
      _em('erasing EL to the end, to the start and whole, in the background'),
    ],
    note: 'as EL: no cell is protected',
    evidence: ['esctest: unsupported-protect'],
  ),
  Feature('CSI', 'CSI Ps L', 'IL', _s, tests: [_ilT]),
  Feature('CSI', 'CSI Ps M', 'DL', _s, tests: [_ilT]),
  Feature(
    'CSI',
    'CSI Ps P',
    'DCH',
    _s,
    tests: [_em('editing DCH deletes, blanks coming in at the end')],
  ),
  Feature('CSI', 'CSI Ps S', 'SU', _s, tests: [_suT]),
  Feature(
    'CSI',
    'CSI Ps T',
    'SD',
    _s,
    tests: [_suT],
    note: 'with more parameters (mouse highlighting) ignored',
  ),
  Feature(
    'CSI',
    'CSI Ps X',
    'ECH',
    _s,
    tests: [_em('erasing ECH erases in place')],
  ),
  Feature('CSI', 'CSI Ps Z', 'CBT', _s, tests: [_tabMany]),
  Feature('CSI', 'CSI Ps `', 'HPA', _s, tests: [_relMoves]),
  Feature('CSI', 'CSI Ps a', 'HPR', _s, tests: [_relMoves]),
  Feature(
    'CSI',
    'CSI Ps b',
    'REP',
    _s,
    tests: [
      _em('printing REP repeats the last character'),
      _cb(
        'REP after a zero-width character a format character repeats nothing, TextMode.legacy',
      ),
    ],
    note: 'the count is held to one screen (width times height): xterm has no cap, a deliberate difference; after a zero-width last character (a mark, a format character) it repeats nothing, as xterm',
  ),
  Feature('CSI', 'CSI Ps d', 'VPA', _s, tests: [_relMoves]),
  Feature('CSI', 'CSI Ps e', 'VPR', _s, tests: [_relMoves]),
  Feature('CSI', 'CSI Ps ; Ps f', 'HVP', _s, tests: [_cup]),
  Feature('CSI', 'CSI Ps g', 'TBC', _s, tests: [_tabSet]),
  Feature(
    'CSI',
    'CSI Ps ; Ps r',
    'DECSTBM',
    _s,
    tests: [_em('editing margins at the top row scroll into the scrollback')],
  ),
  Feature(
    'CSI',
    'CSI s, CSI u',
    'SCOSC, SCORC',
    _s,
    tests: [_em('cursor DECSC and DECRC (and CSI s, u) keep a wrap pending')],
    note: 'as DECSC and DECRC; with parameters, CSI s is not DECSLRM (not spoken)',
  ),
  Feature(
    'CSI',
    'CSI Ps SP q',
    'DECSCUSR',
    _s,
    tests: [_em('modes DECSCUSR sets the cursor shape')],
  ),
  Feature(
    'CSI',
    'CSI ! p',
    'DECSTR',
    _s,
    tests: [
      _em('screens DECSTR resets modes and attributes but not the screen'),
    ],
  ),
  Feature(
    'CSI',
    'CSI Ps " q',
    'DECSCA',
    _i,
    tests: [
      _ft('sequences left without effect on purpose are no unknown sequence'),
    ],
    note: 'parsed, protects nothing',
    evidence: ['esctest: unsupported-protect'],
  ),
  Feature(
    'CSI',
    'CSI " p',
    'DECSCL',
    _i,
    tests: [
      _ft('sequences left without effect on purpose are no unknown sequence'),
    ],
    note: 'no conformance levels: the level is fixed at 62',
    evidence: ['esctest: intended-level'],
  ),
  Feature('CSI', 'CSI Ps * x', 'DECSACE', _i, note: 'no rectangle operations'),
  Feature(
    'CSI',
    'CSI Ps q, CSI Ps x',
    'DECLL, DECREQTPARM',
    _i,
    tests: [
      _ft('sequences left without effect on purpose are no unknown sequence'),
    ],
    note: 'no keyboard LEDs; a terminal parameters report is not sent',
  ),
  Feature(
    'CSI',
    'CSI > Pp ; Pv m, > n, > Pt t, > T, > f, > p',
    'XTMODKEYS, XTFMTKEYS, title modes, pointer mode',
    _i,
    tests: [
      _ft('sequences left without effect on purpose are no unknown sequence'),
    ],
    evidence: ['esctest: unsupported-title-modes'],
  ),
  Feature(
    'CSI',
    'CSI ? Pm m, CSI ? S, CSI ? W',
    'XTQMODKEYS, XTSMGRAPHICS, DECST8C',
    _i,
    note: 'parsed, without effect',
  ),
  Feature(
    'CSI',
    'CSI Ps \' }, CSI Ps \' ~, CSI Ps \' w',
    'DECIC, DECDC, locator',
    _n,
    note: 'column insert and delete are not spoken',
    evidence: ['esctest: unsupported-colops'],
  ),
  Feature(
    'CSI',
    'CSI Pl ; Pr s',
    'DECSLRM',
    _n,
    note: 'left and right margins are not spoken; DEC 69 is told unknown, so programs do not use them',
    evidence: ['esctest: unsupported-lrm', 'census: CSI ? 69 l'],
  ),
  Feature(
    'CSI',
    'CSI Pt;Pl;Pb;Pr\$ x / \$ z / \$ { / \$ v / \$ r / \$ t / * y / * z',
    'DECFRA, DECERA, DECSERA, DECCRA, DECCARA, DECRARA, DECRQCRA, DECINVM',
    _n,
    note: 'rectangle operations are not spoken',
    evidence: ['esctest: unsupported-rect'],
  ),
  Feature(
    'CSI',
    'CSI # |, CSI # {, CSI # }, CSI # ~',
    'XTREPORTSGR, XTPUSHSGR, XTPOPSGR',
    _n,
    note: 'not spoken',
    evidence: ['esctest: unsupported-rect'],
  ),
  Feature(
    'CSI',
    'CSI Ps SP @, CSI Ps SP A',
    'SL, SR',
    _n,
    note: 'scrolling sideways is not spoken',
  ),
  Feature(
    'CSI',
    'CSI ? Pm l with 45 or 1045',
    'reverse wraparound',
    _n,
    note: 'BS and CUB stop at the left edge; DECRQM says 4',
    evidence: ['esctest: unsupported-revwrap'],
  ),

  // --------------------------------------------------------------- Modes --
  Feature(
    'Modes',
    'ANSI 4',
    'IRM, insert mode',
    _s,
    tests: [_em('editing IRM pushes the rest of the row right')],
  ),
  Feature('Modes', 'ANSI 20', 'LNM, new line mode', _s, tests: [_lfT]),
  Feature(
    'Modes',
    'DEC 1',
    'DECCKM, application cursor keys',
    _s,
    tests: [
      _in('keys cursor keys, in normal and application mode, with modifiers'),
    ],
    note: 'the host acts on it (`sendKey`)',
  ),
  Feature(
    'Modes',
    'DEC 5',
    'DECSCNM, reverse video',
    _s,
    tests: [
      _ft('DECSCNM is a mode the host paints, and DECRQM tells it'),
      'paint_test.dart :: reverse video turns every cell around',
    ],
    note: 'applied when painted',
  ),
  Feature(
    'Modes',
    'DEC 6',
    'DECOM, origin mode',
    _s,
    tests: [_em('cursor origin mode counts rows from the top margin')],
  ),
  Feature(
    'Modes',
    'DEC 7',
    'DECAWM, autowrap',
    _s,
    tests: [
      _em('printing a character in the last column leaves a wrap pending'),
      _em('printing without autowrap the last column is overwritten'),
    ],
    note: 'a wrap pending at the last column also with autowrap off, as xterm',
  ),
  Feature(
    'Modes',
    'DEC 8',
    'DECARM, autorepeat',
    _s,
    tests: [_rqmAll],
    note: 'the mode is kept and told; the host\'s keyboard repeats as it does',
  ),
  Feature('Modes', 'DEC 9', 'X10 mouse', _s, tests: [_mouseOld, _mouseOnly]),
  Feature('Modes', 'DEC 12', 'cursor blink', _s, tests: [_modesT, _rqmAll]),
  Feature(
    'Modes',
    'DEC 25',
    'DECTCEM, cursor visible',
    _s,
    tests: [
      _modesT,
      'view/terminal_view_test.dart :: the cursor shows the program\'s while the view has the focus',
    ],
  ),
  Feature(
    'Modes',
    'DEC 47, 1047',
    'alternate screen',
    _s,
    tests: [
      _screens47,
      _qa(
        'DECRQM the screens: 47, 1047, 1049 follow the alternate screen; 1048 is ready',
      ),
    ],
  ),
  Feature(
    'Modes',
    'DEC 66',
    'DECNKM, application keypad',
    _s,
    tests: [_em('modes DECKPAM and DECKPNM')],
  ),
  Feature(
    'Modes',
    'DEC 1000, 1002, 1003',
    'mouse: buttons, drags, motion',
    _s,
    tests: [_mouseOnly, _in('mouse motion only as the protocol asks')],
  ),
  Feature(
    'Modes',
    'DEC 1004',
    'focus events',
    _s,
    tests: [
      _in('paste and focus focus changes go when the program asked for them'),
    ],
  ),
  Feature(
    'Modes',
    'DEC 1005, 1006, 1015, 1016',
    'mouse encodings: UTF-8, SGR, urxvt, SGR-Pixels',
    _s,
    tests: [
      _mouseSgr,
      _mouseOld,
      _in(
        'mouse SGR-Pixels: the cell origin and the offset, clamped to the cell; only in SGR',
      ),
    ],
  ),
  Feature(
    'Modes',
    'DEC 1007',
    'alternate scroll',
    _s,
    tests: [
      _in('mouse the wheel goes as arrow keys on the alternate screen (1007)'),
    ],
  ),
  Feature(
    'Modes',
    'DEC 1048',
    'save and restore the cursor',
    _s,
    tests: [
      _qa(
        'DECRQM the screens: 47, 1047, 1049 follow the alternate screen; 1048 is ready',
      ),
    ],
    note: 'a command: DECRQM says 2 always',
  ),
  Feature(
    'Modes',
    'DEC 1049',
    'alternate screen with the cursor saved',
    _s,
    tests: [_screens],
  ),
  Feature(
    'Modes',
    'DEC 2004',
    'bracketed paste',
    _s,
    tests: [_in('paste and focus line breaks become CR, bracketed when asked')],
  ),
  Feature(
    'Modes',
    'DEC 2026',
    'synchronized output',
    _s,
    tests: [_ft('synchronized output (2026) is a mode the host acts on')],
    note: 'the host holds painting while it is set',
  ),
  Feature(
    'Modes',
    'DEC 2027',
    'grapheme clustering',
    _s,
    tests: [
      _em('wide and combining characters grapheme clusters with mode 2027'),
    ],
  ),
  Feature(
    'Modes',
    'DEC 2031',
    'color scheme notifications',
    _s,
    tests: [
      _cb(
        'color scheme notifications (mode 2031) a change of the scheme is sent while it is set, once each',
      ),
    ],
  ),
  Feature(
    'Modes',
    'DEC 2048',
    'in-band resize',
    _s,
    tests: [
      'in_band_resize_test.dart :: DEC 2048, in-band resize setting it reports the size at once, in cells and pixels',
      'in_band_resize_test.dart :: DEC 2048, in-band resize a resize reports the new size once',
    ],
    note: 'only where `AnswersPolicy.inBandResize` is set: the report is `CSI 48 ; rows ; cols ; height ; width t` at once and at each resize; otherwise unknown, DECRQM 0',
  ),
  Feature(
    'Modes',
    'XTSAVE, XTRESTORE: CSI ? Pm s, CSI ? Pm r',
    'save and restore private modes',
    _s,
    tests: [_modesMany],
  ),
  Feature(
    'Modes',
    'DEC 3, 40, 45, 1045',
    'DECCOLM, 132-column enable, reverse wraparound',
    _r,
    tests: [
      _qa('DECRQM 3, 40: 132 columns are never asked for; 45: no reverse wrap'),
    ],
    note: 'DECRQM 4, setting one changes nothing',
    evidence: ['esctest: unsupported-132', 'esctest: unsupported-revwrap'],
  ),
  Feature(
    'Modes',
    'DEC 4, 18, 19, 35, 42, 60, 67',
    'smooth scroll, print form feed and extent, DECHEBM, DECNRCM, DECHCCM, DECBKM',
    _r,
    tests: [
      _rqm4,
      _qa('DECRQM 4: scrolling is a jump, never smooth'),
      _qa('DECRQM 42: no national replacement set; # and { stay ASCII'),
      _qa('DECRQM 67: Backspace sends DEL, with the mode asked for or not'),
      _qa('DECRQM 18, 19, 35, 60 change nothing on the screen'),
    ],
    note: 'DECRQM 4 (permanently reset)',
    evidence: ['esctest: intended-decrqm'],
  ),
  Feature(
    'Modes',
    'DEC 1001, 1034 to 1037, 1039, 1042, 1043, 1070',
    'xterm\'s hilite mouse, 8-bit input, Alt and Meta behaviors, bell and raise, private color registers',
    _r,
    tests: [_rqm4],
    note: 'DECRQM 4',
  ),
  Feature(
    'Modes',
    'ANSI 1, 2, 5, 7, 10 to 19',
    'GATM, KAM, SRTM, VEM, HEM to TSM and the forms modes',
    _r,
    tests: [
      _qa(
        'DECRQM ANSI modes of no use here (4): KAM, SRM and the forms and printer modes',
      ),
    ],
    note: 'DECRQM 4; xterm answers 2 for several of them',
    evidence: ['esctest: intended-decrqm'],
  ),
  Feature(
    'Modes',
    'ANSI 12 (SRM)',
    'send/receive',
    _r,
    tests: [
      _qa(
        'DECRQM ANSI modes of no use here (4): KAM, SRM and the forms and printer modes',
      ),
    ],
  ),
  Feature(
    'Modes',
    'DEC 69',
    'DECLRMM, left and right margins',
    _n,
    note: 'DECRQM 0 (unknown), so programs do not use them',
    tests: [_qa('DECRQM unknown modes are 0')],
    evidence: ['esctest: unsupported-lrm', 'census: CSI ? 69 l'],
  ),
  Feature(
    'Modes',
    'DEC 41',
    'xterm\'s curses tab fix',
    _n,
    evidence: ['esctest: unsupported-moreFix'],
  ),
  Feature(
    'Modes',
    'every other mode number',
    'unknown modes',
    _r,
    tests: [_qa('DECRQM unknown modes are 0')],
    note: 'DECRQM 0; setting one is counted by `onUnsupported`',
  ),

  // ----------------------------------------------------------------- SGR --
  Feature('SGR', '0', 'reset', _s, tests: [_sgrAttr]),
  Feature(
    'SGR',
    '1, 2, 3, 5, 6, 7, 8, 9, 53',
    'bold, dim, italic, blink (5 and 6 alike), reverse, hidden, strike, overline',
    _s,
    tests: [_sgrAttr],
  ),
  Feature(
    'SGR',
    '21, 22, 23, 24, 25, 27, 28, 29, 55',
    'double underline, not bold or dim, not italic, not underlined, not blinking, not reverse, not hidden, not struck, not overlined',
    _s,
    tests: [_sgrAttr],
  ),
  Feature(
    'SGR',
    '4, 4:0 to 4:5',
    'underline and its styles (none, single, double, curly, dotted, dashed)',
    _s,
    tests: [_em('SGR underline styles')],
  ),
  Feature(
    'SGR',
    '30 to 37, 40 to 47, 90 to 97, 100 to 107, 39, 49',
    'the 16 colors and the defaults',
    _s,
    tests: [_sgrColors],
  ),
  Feature(
    'SGR',
    '38, 48 with 5 or 2',
    '256 and 24-bit colors, with `;` and `:`',
    _s,
    tests: [
      _sgrColors,
      _em('SGR a color left unfinished sets nothing, not the one before'),
    ],
  ),
  Feature(
    'SGR',
    '58, 59',
    'underline color, and its default',
    _s,
    tests: [_sgrColors],
  ),
  Feature(
    'SGR',
    'a sub-parameter on any other parameter',
    'ignored whole',
    _i,
    tests: [
      _em('SGR a parameter with sub-parameters it does not take is ignored'),
    ],
    note: 'only 4, 38, 48 and 58 take `:`',
  ),

  // ----------------------------------------------------------------- OSC --
  Feature(
    'OSC',
    '0, 1, 2',
    'icon name and title',
    _s,
    tests: [
      _title,
      _tp(
        'OSC titles and links of the same bytes as the last OSC 1 and 2 of the bytes of an OSC 0 each set their own',
      ),
    ],
  ),
  Feature(
    'OSC',
    '4, 104',
    'palette: set, query, reset',
    _s,
    tests: [
      _palette,
      _em('OSC a palette query answers 256 colors a sequence at most'),
    ],
    note: 'queries ended as the query was (BEL or ST)',
  ),
  Feature(
    'OSC',
    '7',
    'working directory',
    _s,
    tests: [_osc, _em('OSC a working directory not a file: URI is none')],
    note: 'a `file:` URI only',
  ),
  Feature(
    'OSC',
    '8',
    'hyperlinks',
    _s,
    tests: [
      _hyper,
      _em('OSC a hyperlink past 2083 characters is none'),
      _em('OSC OSC 8 without a semicolon ends the link and does not throw'),
    ],
    note: 'kept in the cells\' styles, 2083 characters at most (VTE\'s limit)',
  ),
  Feature('OSC', '9, 777', 'notifications', _s, tests: [_osc]),
  Feature('OSC', '9;4', 'progress', _s, tests: [_osc]),
  Feature(
    'OSC',
    '10, 11, 12',
    'default colors: set and query',
    _s,
    tests: [
      _dynamic,
      _em(
        'answers the cursor color an app sets (OSC 12) and gives back (OSC 112), as twk writes them, closed by ST',
      ),
    ],
  ),
  Feature(
    'OSC',
    '110, 111, 112',
    'default colors: reset',
    _s,
    tests: [
      _em(
        'answers the cursor color an app sets (OSC 12) and gives back (OSC 112), as twk writes them, closed by ST',
      ),
      _ft('OSC 111 gives back the default background'),
    ],
  ),
  Feature('OSC', '22', 'pointer shape', _s, tests: [_osc]),
  Feature(
    'OSC',
    '52',
    'clipboard',
    _s,
    tests: [_clip],
    note: 'handed to the host as an event: written, read and answered by it, none executed',
  ),
  Feature('OSC', '133', 'shell prompt marks (A, B, C, D)', _s, tests: [_osc]),
  Feature(
    'OSC',
    '1337, 99, 5522, 3008',
    'iTerm2\'s, kitty\'s notifications and clipboard, context',
    _i,
    note: 'dropped without being counted',
  ),
  Feature(
    'OSC',
    '5, 105, 4;256 and up',
    'special colors',
    _n,
    evidence: ['esctest: unsupported-specialcolor'],
  ),
  Feature(
    'OSC',
    '13 to 19, 113 to 119',
    'pointer, Tektronix and highlight colors',
    _n,
    note: 'the other dynamic colors of xterm; OSC 10 to 12 are spoken',
  ),
  Feature(
    'OSC',
    'Xcms color forms CIE*, RGBI, TekHVC',
    'color specs of OSC 4, 10, 11, 12',
    _n,
    note: '`rgb:`, `#rgb` and the names of the X11 forms are read; the Xcms forms are not',
    evidence: ['esctest: unsupported-colorspec'],
  ),

  // ----------------------------------------------------- DCS and strings --
  Feature(
    'DCS and strings',
    'DCS + q Pt ST',
    'XTGETTCAP',
    _s,
    tests: [
      _tcapAll,
      _qa('XTGETTCAP several names, one answer each, in order'),
    ],
    note: 'from the terminfo table; a name not in it is `DCS 0 + r`',
  ),
  Feature(
    'DCS and strings',
    'DCS \$ q Pt ST',
    'DECRQSS',
    _s,
    tests: [_em('answers DECRQSS for SGR, margins and the cursor')],
    note: 'SGR, DECSTBM, DECSCUSR, DECSCL and DECSCA; any other is `0 \$ r`',
    evidence: ['esctest: unsupported-decrqss'],
  ),
  Feature(
    'DCS and strings',
    'DCS > | ... ST',
    'XTVERSION reply',
    _s,
    tests: [_qa('device attributes DA2 and DA3 and the version')],
  ),
  Feature(
    'DCS and strings',
    'DCS Ps q Pt ST',
    'sixel',
    _s,
    tests: [
      _skipped,
      _is(
        'sixel is placed at the cursor, as many cells as its pixels, and the cursor goes to the start of the line under it',
      ),
      _is('sixel scrolls with the text; its absolute row stays'),
      _is('sixel goes with ED 2 and EL over it, and ED 0 from above it'),
    ],
    note: 'where `keepImages` is set: told as an `ImageCommand` and placed in `images` at the cursor, as many cells as its pixels, scrolled with the text, removed by erasing and writing over it, the cursor left at the start of the line under it; off, the string is skipped to ST. The pixels are the host\'s to decode',
  ),
  Feature(
    'DCS and strings',
    'DCS ... | ... ST',
    'DECUDK, any other DCS',
    _n,
    note: 'skipped to ST',
    tests: [_ps('sequences a string ESC P1\$q does not end at BEL')],
  ),
  Feature(
    'DCS and strings',
    'APC G ... ST',
    'kitty graphics',
    _s,
    tests: [
      _skipped,
      _ps('sequences a string ESC _ does not end at BEL'),
      _is(
        'kitty graphics a=T places at the cursor and the cursor goes down its rows less one and right by its columns',
      ),
      _is('kitty graphics a=t keeps the image, a=p places it, more than once'),
      _is('kitty graphics chunks (m=1) are joined; the last one places'),
      _is('kitty graphics a=d all visible, by default'),
      _is('kitty graphics a=d by id, and by id and placement id'),
      _is('kitty graphics a=d at a cell, and at a cell and z'),
    ],
    note: 'where `keepImages` is set: transmitted, placed (ids, placement ids, z, cell and pixel crops, virtual placements), chunked and deleted (`a=d`, every `d=`) as kitty does, the cursor moved unless `C=1`; files and shared memory are refused, animation is ignored, and a query (`a=q`) is not answered, so a program falls back to text; off, the string is skipped',
    evidence: ['census: APC G'],
  ),
  Feature(
    'DCS and strings',
    'PM, SOS ... ST',
    'privacy message, start of string',
    _i,
    tests: [
      _ps('sequences a string ESC ^ does not end at BEL'),
      _ps('sequences a string ESC X does not end at BEL'),
    ],
    note: 'skipped to ST (BEL does not end them)',
  ),

  // ------------------------------------------------------------- Queries --
  Feature(
    'Queries',
    'CSI Ps c',
    'DA1',
    _s,
    tests: [
      _qa(
        'device attributes DA1 says VT220, ANSI color and the clipboard; DECID the same',
      ),
    ],
    note: '`CSI ? 62 ; 22 ; 52 c`',
  ),
  Feature(
    'Queries',
    'CSI > Ps c',
    'DA2',
    _s,
    tests: [_qa('device attributes DA2 and DA3 and the version')],
    note: '`CSI > 1 ; 10 ; 0 c`: twk_term says what it is',
    evidence: ['esctest: intended-identity'],
  ),
  Feature(
    'Queries',
    'CSI = Ps c',
    'DA3',
    _s,
    tests: [_qa('device attributes DA2 and DA3 and the version')],
  ),
  Feature(
    'Queries',
    'CSI > Ps q',
    'XTVERSION',
    _s,
    tests: [_qa('device attributes DA2 and DA3 and the version')],
  ),
  Feature(
    'Queries',
    'DA1 parameters 1, 4, 6, 28',
    '132 columns, sixel, selective erase, rectangular editing',
    _r,
    tests: [
      _qa(
        'device attributes not claimed, and not done: columns, sixel, rectangles, selective erase',
      ),
    ],
    note: 'not claimed, as not done',
  ),
  Feature(
    'Queries',
    'CSI 5 n, CSI 6 n',
    'DSR: status, cursor position',
    _s,
    tests: [_em('answers status and the cursor position')],
  ),
  Feature(
    'Queries',
    'CSI ? 6 n',
    'DECXCPR',
    _s,
    tests: [_em('answers status and the cursor position')],
  ),
  Feature(
    'Queries',
    'CSI ? 15 n, 25 n, 26 n',
    'DECDSR: printer, UDK, keyboard',
    _s,
    tests: [
      _ft('DSR 15, 25 and 26 are told: no printer, UDKs locked, a keyboard'),
    ],
  ),
  Feature(
    'Queries',
    'CSI ? 996 n',
    'color scheme',
    _s,
    tests: [
      _em('answers the default colors, asked and set (OSC 10, 11, 12)'),
      _cb(
        'color scheme notifications (mode 2031) with no scheme set it follows the default background',
      ),
    ],
  ),
  Feature(
    'Queries',
    'CSI ? Ps n, other DECDSR',
    'DECCKSR, DECMSR, locator, data integrity, multiple sessions',
    _n,
    evidence: ['esctest: unsupported-dsr'],
  ),
  Feature(
    'Queries',
    'CSI Ps \$ p, CSI ? Ps \$ p',
    'DECRQM',
    _s,
    tests: [_rqmAll, _em('answers DECRQM for private, ANSI and unknown modes')],
    note: '1 or 2 for a mode it has, 2 for 1048, 4 for one left reset on purpose, 0 for unknown',
  ),
  Feature(
    'Queries',
    'CSI 14 t, CSI 16 t',
    'XTWINOPS: pixels of the window and of a cell',
    _s,
    tests: [
      _winops,
      'view/session_cell_pixels_test.dart :: the size of a cell in pixels given with a resize, they answer CSI 14 t and 16 t',
    ],
    note: 'answered once the host has set the cell size; unknown, no answer rather than a guess',
  ),
  Feature(
    'Queries',
    'AnswersPolicy',
    'answers a host denies or takes over: DECRQM of a mode, DA1, XTVERSION, CSI 16 t, DSR 996, OSC 4, 10, 11, 12',
    _s,
    tests: [
      'answers_policy_test.dart :: a policy that denies DECRQM 2026',
      'answers_policy_test.dart :: a policy that denies DA1',
      'answers_policy_test.dart :: a policy that denies XTVERSION named',
      'answers_policy_test.dart :: a policy that denies CSI 16 t',
      'answers_policy_test.dart :: a policy that denies OSC 4',
      'answers_policy_test.dart :: color queries left to the host answerColorQuery says what the host gives, ended as asked',
      'answers_policy_test.dart :: the default policy answers as the emulator always has DA1',
    ],
    note: 'the default answers as the emulator always has; a denied query is as a terminal without it (nothing, or DECRQM 0 and the mode left alone); `ColorQueries.event` hands an OSC color query to the host as `ColorQueryRequested`',
  ),
  Feature(
    'Queries',
    'CSI 18 t, CSI 19 t',
    'XTWINOPS: size in cells, of the screen',
    _s,
    tests: [_winops],
  ),
  Feature(
    'Queries',
    'CSI 8 ; r ; c t',
    'XTWINOPS: resize',
    _s,
    tests: [
      _em(
        'modes the events of icon names, modes, cursor shapes and resizes say what the program asked',
      ),
    ],
    note: 'a `ResizeRequested` event; the host decides',
  ),
  Feature(
    'Queries',
    'CSI 22 ; Ps t, CSI 23 ; Ps t',
    'XTWINOPS: push and pop the title',
    _s,
    tests: [_title],
  ),
  Feature(
    'Queries',
    'CSI Ps t other',
    'XTWINOPS: move, raise, iconify, state, title reports',
    _n,
    note: 'no window to manage',
    evidence: ['esctest: unsupported-winops'],
  ),
  Feature(
    'Queries',
    'OSC 4 ; n ; ?, 10 ; ?, 11 ; ?, 12 ; ?',
    'color queries',
    _s,
    tests: [_palette, _dynamic],
  ),
  Feature(
    'Queries',
    'OSC 52 ; c ; ?',
    'clipboard read',
    _s,
    tests: [_clip],
    note: 'handed to the host, which answers',
  ),
  Feature(
    'Queries',
    'CSI ? u',
    'kitty keyboard flags',
    _s,
    tests: [_kittyFlags],
  ),

  // ----------------------------------------------------------- Protocols --
  Feature(
    'Protocols',
    'CSI > Ps u, CSI < Ps u, CSI = Ps ; Ps u, CSI ? u',
    'kitty keyboard protocol',
    _s,
    tests: [
      _kittyFlags,
      _in('kitty keys disambiguated: text as typed, modified keys as CSI u'),
      _in('kitty keys event types: repeats and releases'),
      _in('kitty keys all keys as escape codes, with alternates and text'),
      _in('kitty keys each screen has flags of its own, which a reset clears'),
    ],
    note: 'a stack of 16 for each screen',
  ),
  Feature(
    'Protocols',
    'xterm keys',
    'sendKey: characters, cursor, editing and function keys, with modifiers',
    _s,
    tests: [
      _in('keys characters as typed, with Ctrl and Alt'),
      _in('keys cursor keys, in normal and application mode, with modifiers'),
      _in('keys editing and function keys'),
    ],
  ),
  Feature(
    'Protocols',
    'numeric keypad keys under DECKPAM (ESC =) and DECNKM (ESC >)',
    'keypad keys',
    _s,
    tests: [
      _in(
        'keypad keys under DECKPAM they are SS3 sequences, else what they type',
      ),
      _in(
        'keypad keys with modifiers the parameter goes between O and the final',
      ),
      _in(
        'keypad keys the kitty protocol: the text, or its own code as an escape',
      ),
    ],
    note: 'under DECKPAM `KeyEvent.keypad` keys go as SS3 p to y (digits), SS3 j k l m n o (* + , - . /), SS3 X (=), SS3 M (Enter), SS3 E (5 with Num Lock off), with modifiers as SS3 m x; under DECNKM as the character they type, Enter as CR, Begin as CSI E; with the kitty keyboard protocol as KP codes 57399 to 57416 and 57427 where a key is an escape code (flag 8, or modifiers)',
  ),
  Feature(
    'Protocols',
    'kitty graphics (APC G), sixel (DCS q), iTerm2 images (OSC 1337)',
    'images',
    _s,
    note: 'sixel, kitty and iTerm2 (`inline=1`) images are placed in `TerminalEmulator.images` where `keepImages` is set, off by default (then skipped); a query is not answered, so a program falls back to text',
    tests: [
      _skipped,
      _is(
        'iTerm2 placed at the cursor by its pixels; the cursor goes down and right of it',
      ),
      _is('iTerm2 wider than the screen, it is shrunk to it'),
      _is('iTerm2 goes where ED, EL and text over it go'),
      _is('sixel on the alternate screen is its own, and gone on leaving'),
    ],
    evidence: ['census: APC G'],
  ),

  // ---------------------------------------------------------------- Text --
  Feature(
    'Text',
    'UTF-8',
    'decoding',
    _s,
    tests: [
      _utf8,
      _ps(
        'text a byte that can never continue a character is an error at once',
      ),
    ],
    note: 'one U+FFFD for each maximal subpart, as the Encoding Standard',
  ),
  Feature(
    'Text',
    'wide characters',
    'two columns, a leading and a trailing cell',
    _s,
    tests: [
      _wideT,
      _em(
        'wide and combining characters overwriting either half blanks the other',
      ),
    ],
  ),
  Feature(
    'Text',
    'combining marks, VS16, ZWJ sequences',
    'joined to the cell left of the cursor',
    _s,
    tests: [
      _em(
        'wide and combining characters a combining mark joins the character before it',
      ),
      _em('wide and combining characters also when it comes in a later write'),
    ],
  ),
  Feature(
    'Text',
    'format characters of no width',
    'kept in the cell left of the cursor',
    _s,
    tests: [
      _em(
        'wide and combining characters zero-width format characters join the cell left of the cursor',
      ),
    ],
    note: 'xterm drops them; Ghostty and Alacritty keep them',
  ),
  Feature(
    'Text',
    'grapheme clusters',
    'TextMode.graphemes or DEC 2027',
    _s,
    tests: [
      _em('wide and combining characters grapheme clusters with mode 2027'),
    ],
  ),
  Feature(
    'Text',
    'resize',
    'rewraps the primary screen and its scrollback',
    _s,
    tests: [
      _em('resize a narrower screen rewraps the lines'),
      _em('resize a wider one joins them again'),
    ],
  ),
  Feature(
    'Text',
    'scrollback',
    'lines scrolled off the top of the primary screen',
    _s,
    tests: [
      _em('editing the scrollback keeps its limit, oldest lines going'),
      _em('printing wrapping at the bottom scrolls into the scrollback'),
    ],
  ),
  Feature(
    'Text',
    'BCE',
    'erased and scrolled-in cells take the current background',
    _s,
    tests: [_em('editing scrolled rows take the background (BCE)')],
  ),
  Feature(
    'Text',
    'C1 as characters',
    'print nothing',
    _i,
    tests: [_em('printing C1 characters and lone controls print nothing')],
  ),
  Feature(
    'Text',
    'unknown sequences',
    'ignored, counted by `onUnsupported`, an error under `strict`',
    _s,
    tests: [
      _em('unknown sequences are ignored unless strict'),
      'unknown_census_test.dart :: onUnsupported a CSI by its marker, intermediates and final, with its params',
    ],
  ),
];
