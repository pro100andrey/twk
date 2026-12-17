/// Capabilities programs use that `infocmp -x xterm-256color` does not list:
/// the extended names of tmux's and ghostty's terminfo (and of ncurses'
/// xterm-direct), which a program takes from its own terminfo or knows by
/// name.
library;

import 'package:twk_core/twk_core.dart' show Attr, Color;
import 'package:twk_term/twk_term.dart';

import 'check.dart';
import 'terminfo.dart';

/// The extended capabilities and their values, as terminfo writes them.
const terminfoExtras = <Cap>[
  Cap('Smulx', CapKind.string, r'\E[4:%p1%dm'),
  Cap(
    'Setulc',
    CapKind.string,
    r'\E[58:2::%p1%{65536}%/%d:%p1%{256}%/%{255}%&%d:%p1%{255}%&%dm',
  ),
  Cap('Sync', CapKind.string, r'\E[?2026%?%p1%{1}%-%tl%eh%;'),
  Cap('setrgbf', CapKind.string, r'\E[38;2;%p1%d;%p2%d;%p3%dm'),
  Cap('setrgbb', CapKind.string, r'\E[48;2;%p1%d;%p2%d;%p3%dm'),
  Cap('Smol', CapKind.string, r'\E[53m'),
  Cap('Rmol', CapKind.string, r'\E[55m'),
];

/// The check of each of [terminfoExtras].
final terminfoExtraChecks = <String, Entry>{
  'Smulx': Entry(
    'underline style n: 0 none, 1 single, 2 double, 3 curly, 4 dotted, '
    '5 dashed',
    (
      c,
    ) {
      const styles = [
        0,
        Attr.underline,
        Attr.doubleUnderline,
        Attr.curlyUnderline,
        Attr.dottedUnderline,
        Attr.dashedUnderline,
      ];
      for (var n = 0; n < styles.length; n++) {
        c
          ..send('\x1b[0m')
          ..sendCap([n])
          ..send('\x1b[Hx');
        c.eq(c.s.attrs(0, 0) & Attr.underlineMask, styles[n], 'style $n');
      }
    },
  ),
  'Setulc': Entry('underline color from 0xRRGGBB', (c) {
    c
      ..sendCap([0xFF8000])
      ..send('\x1b[Hx');
    c.eq(c.s.ul(0, 0).value, const Color.rgb(255, 128, 0).value, 'color');
  }),
  'Sync': Entry('synchronized output: 1 begins an update, 2 ends it', (c) {
    c.sendCap([1]);
    c.check(c.s.t.mode(TerminalMode.synchronizedOutput), 'on after Sync(1)');
    c.sendCap([2]);
    c.check(!c.s.t.mode(TerminalMode.synchronizedOutput), 'off after Sync(2)');
  }),
  'setrgbf': Entry('foreground 24-bit color', (c) {
    c
      ..sendCap([10, 20, 30])
      ..send('\x1b[Hx');
    c.eq(c.s.fg(0, 0).value, const Color.rgb(10, 20, 30).value, 'foreground');
  }),
  'setrgbb': Entry('background 24-bit color', (c) {
    c
      ..sendCap([10, 20, 30])
      ..send('\x1b[Hx');
    c.eq(c.s.bg(0, 0).value, const Color.rgb(10, 20, 30).value, 'background');
  }),
  'Smol': Entry('overline on', (c) {
    c
      ..sendCap()
      ..send('\x1b[Hx');
    c.check(c.s.attrs(0, 0) & Attr.overline != 0, 'overline');
  }),
  'Rmol': Entry('overline off', (c) {
    c
      ..send('\x1b[53m')
      ..sendCap()
      ..send('\x1b[Hx');
    c.check(c.s.attrs(0, 0) & Attr.overline == 0, 'overline');
  }),
};
