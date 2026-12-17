/// A check for each capability of the table: what sending it must do.
library;

import 'package:twk_core/twk_core.dart'
    show Attr, Color, KeyCode, KeyEvent, Mod, MouseEvent, MouseKind;
import 'package:twk_term/twk_term.dart';

import 'check.dart';
import 'scene.dart';
import 'terminfo.dart';
import 'terminfo_table.dart';
import 'tparm.dart';

/// The table by name.
final Map<String, Cap> terminfoByName = {
  for (final c in terminfoTable) c.name: c,
};

/// The check of every capability of the table, by name; one with none fails
/// the package's own test.
final Map<String, Entry> terminfoChecks = _build();

typedef _Add = void Function(String names, String what, Check check);
typedef _Na = void Function(String names, String reason);

Map<String, Entry> _build() {
  final m = <String, Entry>{};
  void add(String names, String what, Check check) {
    for (final n in names.split(' ')) {
      m[n] = Entry(what, check);
    }
  }

  void na(String names, String reason) {
    for (final n in names.split(' ')) {
      m[n] = Entry.notApplicable(reason);
    }
  }

  _flags(add, na);
  _cursor(add);
  _editing(add);
  _attributes(add);
  _colors(add);
  _screens(add);
  _modes(add);
  _queries(add);
  _keys(add, na);
  return m;
}

Cap _cap(String name) => terminfoByName[name]!;

/// Another capability of the table, expanded.
String _of(String name, [List<Object> params = const []]) =>
    tparm(_cap(name).value, params);

/// A regular expression for the reply a `scanf`-style string capability
/// (`u6`, `u8`) describes.
RegExp _replyPattern(String value) {
  final b = StringBuffer();
  var i = 0;
  while (i < value.length) {
    final ch = value[i];
    if (ch == '%' && i + 1 < value.length) {
      final n = value[i + 1];
      if (n == 'i') {
        i += 2;
      } else if (n == 'd') {
        b.write(r'(\d+)');
        i += 2;
      } else if (n == '[') {
        final end = value.indexOf(']', i);
        b.write('[${value.substring(i + 2, end)}]*');
        i = end + 1;
      } else {
        throw FormatException('reply pattern: %$n in $value');
      }
    } else {
      b.write(RegExp.escape(ch));
      i++;
    }
  }
  return RegExp('^$b\$');
}

// ---------------------------------------------------------------------------
// Booleans and numbers

void _flags(_Add add, _Na na) {
  add('am', 'a character written past the last column wraps to the next row', (
    c,
  ) {
    final w = c.s.width;
    c
      ..send('\x1b[H${'x' * (w + 1)}')
      ..eq(c.s.row(0), 'x' * w, 'row 0')
      ..eq(c.s.row(1), 'x', 'row 1');
  });
  add('xenl', 'a character in the last column leaves the wrap pending', (c) {
    final w = c.s.width;
    c
      ..send('\x1b[H${'x' * w}')
      ..eq(c.s.cursor, (w - 1, 0), 'cursor after the last column')
      ..check(c.s.t.wrapPending, 'the wrap is pending')
      ..send('\r\n')
      ..eq(c.s.cursor, (0, 1), 'CR LF at a pending wrap goes down one row');
  });
  add('bce', 'erasing takes the current background color', (c) {
    c
      ..send('\x1b[44m\x1b[2J\x1b[H')
      ..eq(c.s.bg(5, 5).value, Color.blue.value, 'ED background')
      ..send('\x1b[43m\x1b[2K')
      ..eq(c.s.bg(5, 0).value, Color.yellow.value, 'EL background')
      ..send('\x1b[42m\x1b[3X\x1b[5L')
      ..eq(c.s.bg(1, 0).value, Color.green.value, 'ECH background')
      ..eq(c.s.bg(30, 2).value, Color.green.value, 'IL background');
  });
  add('OTbs', 'the cursor moves left on ^H', (c) {
    c
      ..at(5, 3)
      ..send('\b')
      ..eq(c.s.cursor, (4, 3), 'cursor after BS');
  });
  add(
    'mir',
    'the cursor moves with insert mode on, and the mode stays on',
    (c) {
      c
        ..s.fill()
        ..send(_of('smir'))
        ..send('\x1b[1;3H\x1b[C\x1b[D\x1b[B\x1b[A')
        ..check(c.s.t.mode(TerminalMode.insert), 'IRM still on after moves')
        ..send('Z')
        ..eq(
          c.s.row(0),
          'aaZ${'a' * (c.s.width - 3)}',
          'Z inserted at column 2',
        );
    },
  );
  add('msgr', 'the cursor moves while reverse video is on, which stays on', (
    c,
  ) {
    c
      ..send(_of('smso'))
      ..send('\x1b[5;5H\x1b[3A\x1b[2C')
      ..send('x')
      ..check(c.s.attrs(6, 1) & Attr.reverse != 0, 'x written in reverse');
  });
  add('AX', 'SGR 39 and 49 return to the default colors', (c) {
    c
      ..send('\x1b[31;41m\x1b[39;49mx')
      ..eq(c.s.fg(0, 0).value, 0, 'foreground')
      ..eq(c.s.bg(0, 0).value, 0, 'background');
  });
  add('XF', 'focus events are a mode (1004) the host reads', (c) {
    c
      ..send('\x1b[?1004h')
      ..check(c.s.t.mode(TerminalMode.focus), 'mode 1004 on')
      ..send('\x1b[?1004l')
      ..check(!c.s.t.mode(TerminalMode.focus), 'mode 1004 off');
  });
  add('XT', 'OSC 0 and 2 set the title; XTWINOPS 22 and 23 push and pop it', (
    c,
  ) {
    c
      ..send('\x1b]0;one\x07')
      ..eq(c.s.t.title, 'one', 'title after OSC 0')
      ..send('\x1b]2;two\x1b\\')
      ..eq(c.s.t.title, 'two', 'title after OSC 2')
      ..send('\x1b[22;0;0t\x1b]2;three\x07\x1b[23;0;0t')
      ..eq(c.s.t.title, 'two', 'title after push, set, pop');
  });
  add('km', 'Alt sends ESC before the key (what terminfo calls a meta key)', (
    c,
  ) {
    c
      ..s.t.sendKey(const KeyEvent(KeyCode.char, char: 'a', modifiers: Mod.alt))
      ..eq(c.s.takeSent(), '\x1ba', 'Alt+a');
  });
  na(
    'mc5i',
    'printers: a program may not rely on a terminal passing text to one',
  );
  na('npc', 'no padding character: the emulator needs no padding');
  add('colors', 'the palette has 256 entries', (c) {
    c.eq(c.s.t.palette.length, _cap('colors').number, 'palette entries');
  });
  na('pairs', 'color pairs are an ncurses notion: the emulator has no pairs');
  add('cols', 'a new emulator is 80 columns wide', (c) {
    c.eq(TerminalEmulator().width, _cap('cols').number, 'default width');
  });
  add('lines', 'a new emulator is 24 rows high', (c) {
    c.eq(TerminalEmulator().height, _cap('lines').number, 'default height');
  });
  add('it', 'tab stops every 8 columns', (c) {
    final n = _cap('it').number;
    c.send('\r');
    for (var i = 1; i <= 3; i++) {
      c
        ..send('\t')
        ..eq(c.s.cursor.$1, n * i, 'column after $i tabs');
    }
  });
  add('ccc', 'the palette can be changed: see initc and oc', (c) {
    c
      ..send('\x1b]4;9;rgb:12/34/56\x07')
      ..eq(c.s.t.palette[9], 0x123456, 'palette[9] after OSC 4');
  });
}

// ---------------------------------------------------------------------------
// Moving the cursor

void _cursor(_Add add) {
  add('cr', 'carriage return: column 0 of the same row', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (0, 3), 'cursor');
  });
  add('cub1', 'one column left', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (4, 3), 'cursor')
      ..at(0, 3)
      ..sendCap()
      ..eq(c.s.cursor, (0, 3), 'cursor at column 0');
  });
  add('cub', 'n columns left', (c) {
    c
      ..at(5, 3)
      ..sendCap([3])
      ..eq(c.s.cursor, (2, 3), 'cursor')
      ..sendCap([9])
      ..eq(c.s.cursor, (0, 3), 'cursor past the edge');
  });
  add('cud1', 'one row down, the same column', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (5, 4), 'cursor');
  });
  add('cud', 'n rows down', (c) {
    c
      ..at(5, 3)
      ..sendCap([3])
      ..eq(c.s.cursor, (5, 6), 'cursor')
      ..sendCap([99])
      ..eq(c.s.cursor, (5, c.s.height - 1), 'cursor past the edge');
  });
  add('cuf1', 'one column right', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (6, 3), 'cursor');
  });
  add('cuf', 'n columns right', (c) {
    c
      ..at(5, 3)
      ..sendCap([4])
      ..eq(c.s.cursor, (9, 3), 'cursor')
      ..sendCap([99])
      ..eq(c.s.cursor, (c.s.width - 1, 3), 'cursor past the edge');
  });
  add('cuu1', 'one row up', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (5, 2), 'cursor');
  });
  add('cuu', 'n rows up', (c) {
    c
      ..at(5, 3)
      ..sendCap([2])
      ..eq(c.s.cursor, (5, 1), 'cursor')
      ..sendCap([99])
      ..eq(c.s.cursor, (5, 0), 'cursor past the edge');
  });
  add('cup', 'row and column, both counted from 0 by the capability', (c) {
    for (final (r, col) in [(0, 0), (5, 10), (c.s.height - 1, c.s.width - 1)]) {
      c
        ..sendCap([r, col])
        ..eq(c.s.cursor, (col, r), 'cup($r, $col)');
    }
  });
  add('home', 'cursor to the top left', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (0, 0), 'cursor');
  });
  add('hpa', 'column n of the same row', (c) {
    c
      ..at(5, 3)
      ..sendCap([17])
      ..eq(c.s.cursor, (17, 3), 'cursor');
  });
  add('vpa', 'row n of the same column', (c) {
    c
      ..at(5, 3)
      ..sendCap([8])
      ..eq(c.s.cursor, (5, 8), 'cursor');
  });
  add('ht', 'the next tab stop', (c) {
    c
      ..at(1, 0)
      ..sendCap()
      ..eq(c.s.cursor, (8, 0), 'first tab')
      ..sendCap()
      ..eq(c.s.cursor, (16, 0), 'second tab');
  });
  add('cbt', 'the previous tab stop', (c) {
    c
      ..at(20, 0)
      ..sendCap()
      ..eq(c.s.cursor, (16, 0), 'back tab')
      ..sendCap()
      ..eq(c.s.cursor, (8, 0), 'second back tab');
  });
  add('hts', 'a tab stop at the cursor', (c) {
    c
      ..at(5, 0)
      ..sendCap()
      ..send('\r\t')
      ..eq(c.s.cursor, (5, 0), 'tab from column 0');
  });
  add('tbc', 'all tab stops cleared', (c) {
    c
      ..sendCap()
      ..send('\r\t')
      ..eq(c.s.cursor, (c.s.width - 1, 0), 'tab with no stops');
  });
  add('ind', 'line feed: down, scrolling at the bottom', (c) {
    c
      ..s.fill()
      ..at(3, c.s.height - 1)
      ..sendCap()
      ..eq(c.s.cursor, (3, c.s.height - 1), 'cursor at the bottom')
      ..eq(c.s.row(0), c.s.letters(1), 'row 0 after the scroll')
      ..eq(c.s.row(c.s.height - 1), '', 'last row after the scroll');
  });
  add('indn', 'n rows scrolled up', (c) {
    c
      ..s.fill()
      ..at(3, 4)
      ..sendCap([2])
      ..eq(c.s.row(0), c.s.letters(2), 'row 0')
      ..eq(c.s.row(c.s.height - 3), c.s.letters(c.s.height - 1), 'row h-3')
      ..eq(c.s.row(c.s.height - 1), '', 'last row')
      ..eq(c.s.cursor, (3, 4), 'cursor');
  });
  add('ri', 'reverse index: up, scrolling at the top', (c) {
    c
      ..s.fill()
      ..at(3, 0)
      ..sendCap()
      ..eq(c.s.row(0), '', 'row 0 after the scroll')
      ..eq(c.s.row(1), c.s.letters(0), 'row 1 after the scroll')
      ..at(3, 5)
      ..sendCap()
      ..eq(c.s.cursor, (3, 4), 'cursor moved up elsewhere');
  });
  add('rin', 'n rows scrolled down', (c) {
    c
      ..s.fill()
      ..at(3, 4)
      ..sendCap([2])
      ..eq(c.s.row(0), '', 'row 0')
      ..eq(c.s.row(2), c.s.letters(0), 'row 2')
      ..eq(c.s.cursor, (3, 4), 'cursor');
  });
  add('nel', 'next line: column 0 of the next row', (c) {
    c
      ..at(5, 3)
      ..sendCap()
      ..eq(c.s.cursor, (0, 4), 'cursor');
  });
  add('sc', 'cursor and attributes saved', (c) {
    c
      ..send('\x1b[1m')
      ..at(5, 3)
      ..sendCap()
      ..send('\x1b[0m')
      ..at(0, 0)
      ..send(_of('rc'))
      ..eq(c.s.cursor, (5, 3), 'cursor restored')
      ..send('x')
      ..check(c.s.attrs(5, 3) & Attr.bold != 0, 'bold restored');
  });
  add('rc', 'cursor and attributes restored', (c) {
    c
      ..send('\x1b[3m')
      ..at(7, 2)
      ..send(_of('sc'))
      ..at(0, 0)
      ..send('\x1b[0m')
      ..sendCap()
      ..eq(c.s.cursor, (7, 2), 'cursor')
      ..send('x')
      ..check(c.s.attrs(7, 2) & Attr.italic != 0, 'italic restored');
  });
  add('csr', 'scroll region from row a to row b, cursor homed', (c) {
    c
      ..s.fill()
      ..at(4, 4)
      ..sendCap([2, 5])
      ..eq(c.s.cursor, (0, 0), 'cursor after DECSTBM')
      ..at(0, 5)
      ..send('\n')
      ..eq(c.s.row(1), c.s.letters(1), 'row above the region')
      ..eq(c.s.row(2), c.s.letters(3), 'region scrolled up')
      ..eq(c.s.row(5), '', 'region bottom blank')
      ..eq(c.s.row(6), c.s.letters(6), 'row below the region')
      ..eq(c.s.cursor, (0, 5), 'cursor stays at the region bottom');
  });
  add('cnorm', 'cursor visible and not blinking', (c) {
    c
      ..send('\x1b[?25l\x1b[?12h')
      ..sendCap()
      ..check(c.s.t.cursorVisible, 'visible')
      ..check(!c.s.t.mode(TerminalMode.cursorBlink), 'steady');
  });
  add('civis', 'cursor hidden', (c) {
    c
      ..sendCap()
      ..check(!c.s.t.cursorVisible, 'hidden');
  });
  add('cvvis', 'cursor visible and blinking', (c) {
    c
      ..send('\x1b[?25l\x1b[?12l')
      ..sendCap()
      ..check(c.s.t.cursorVisible, 'visible')
      ..check(c.s.t.mode(TerminalMode.cursorBlink), 'blinking');
  });
}

// ---------------------------------------------------------------------------
// Erasing and editing

void _editing(_Add add) {
  void filled(Ctx c, int x, int y) {
    c
      ..s.fill()
      ..at(x, y);
  }

  add('clear', 'screen cleared, cursor home', (c) {
    c
      ..s.fill()
      ..at(9, 9)
      ..sendCap()
      ..eq(c.s.rows.where((r) => r.isNotEmpty).length, 0, 'rows with text')
      ..eq(c.s.cursor, (0, 0), 'cursor');
  });
  add('ed', 'erased from the cursor to the end of the screen', (c) {
    filled(c, 5, 3);
    c
      ..sendCap()
      ..eq(c.s.row(3), 'd' * 5, 'cursor row')
      ..eq(c.s.row(4), '', 'row below')
      ..eq(c.s.row(2), c.s.letters(2), 'row above');
  });
  add('el', 'erased from the cursor to the end of the row', (c) {
    filled(c, 5, 3);
    c
      ..sendCap()
      ..eq(c.s.row(3), 'd' * 5, 'row')
      ..eq(c.s.row(4), c.s.letters(4), 'row below');
  });
  add('el1', 'erased from the start of the row to the cursor, inclusive', (c) {
    filled(c, 5, 3);
    c
      ..sendCap()
      ..eq(c.s.row(3), '${' ' * 6}${'d' * (c.s.width - 6)}', 'row');
  });
  add('E3', 'the scrollback erased', (c) {
    c
      ..send('\n' * (c.s.height + 3))
      ..check(c.s.t.scrollbackLength > 0, 'a scrollback to erase')
      ..sendCap()
      ..eq(c.s.t.scrollbackLength, 0, 'scrollback lines');
  });
  add('dch1', 'one character deleted, the rest moves left', (c) {
    c
      ..send('\x1b[3;1HABCDEFG\x1b[3;4H')
      ..sendCap()
      ..eq(c.s.row(2), 'ABCEFG', 'row');
  });
  add('dch', 'n characters deleted, the rest moves left', (c) {
    c
      ..send('\x1b[3;1HABCDEFG\x1b[3;4H')
      ..sendCap([3])
      ..eq(c.s.row(2), 'ABCG', 'row');
  });
  add('ich', 'n blank cells inserted, the rest moves right', (c) {
    c
      ..send('\x1b[3;1HABCDEFG\x1b[3;4H')
      ..sendCap([2])
      ..eq(c.s.row(2), 'ABC  DEFG', 'row')
      ..eq(c.s.cursor, (3, 2), 'cursor');
  });
  add('ech', 'n characters erased in place', (c) {
    c
      ..send('\x1b[3;1HABCDEFG\x1b[3;4H')
      ..sendCap([2])
      ..eq(c.s.row(2), 'ABC  FG', 'row')
      ..eq(c.s.cursor, (3, 2), 'cursor');
  });
  add('il1', 'one blank row inserted at the cursor row', (c) {
    filled(c, 4, 2);
    c
      ..sendCap()
      ..eq(c.s.row(1), c.s.letters(1), 'row above')
      ..eq(c.s.row(2), '', 'inserted row')
      ..eq(c.s.row(3), c.s.letters(2), 'row moved down')
      ..eq(c.s.row(c.s.height - 1), c.s.letters(c.s.height - 2), 'last row');
  });
  add('il', 'n blank rows inserted', (c) {
    filled(c, 4, 2);
    c
      ..sendCap([3])
      ..eq(c.s.row(2), '', 'inserted row')
      ..eq(c.s.row(4), '', 'inserted row')
      ..eq(c.s.row(5), c.s.letters(2), 'row moved down');
  });
  add('dl1', 'one row deleted, the rest moves up', (c) {
    filled(c, 4, 2);
    c
      ..sendCap()
      ..eq(c.s.row(2), c.s.letters(3), 'row moved up')
      ..eq(c.s.row(c.s.height - 1), '', 'last row blank');
  });
  add('dl', 'n rows deleted, the rest moves up', (c) {
    filled(c, 4, 2);
    c
      ..sendCap([3])
      ..eq(c.s.row(2), c.s.letters(5), 'row moved up')
      ..eq(c.s.row(c.s.height - 3), '', 'blank rows at the bottom');
  });
  add('rep', 'the character repeated n times (as a count minus 1 in CSI b)', (
    c,
  ) {
    c
      ..sendCap([0x78, 5])
      ..eq(c.s.row(0), 'xxxxx', 'row');
  });
  add('smir', 'insert mode on', (c) {
    c
      ..s.fill()
      ..at(0, 0)
      ..sendCap()
      ..check(c.s.t.mode(TerminalMode.insert), 'IRM on')
      ..send('Z')
      ..eq(
        c.s.row(0),
        'Z${'a' * (c.s.width - 1)}',
        'row, last cell pushed off',
      );
  });
  add('rmir', 'insert mode off', (c) {
    c
      ..send('\x1b[4h')
      ..sendCap()
      ..check(!c.s.t.mode(TerminalMode.insert), 'IRM off');
  });
  add('smam', 'automatic margins on', (c) {
    c
      ..send('\x1b[?7l')
      ..sendCap()
      ..check(c.s.t.mode(TerminalMode.autowrap), 'DECAWM on')
      ..send('\x1b[H${'x' * (c.s.width + 1)}')
      ..eq(c.s.row(1), 'x', 'row 1');
  });
  add('rmam', 'automatic margins off: the last column is overwritten', (c) {
    c
      ..sendCap()
      ..check(!c.s.t.mode(TerminalMode.autowrap), 'DECAWM off')
      ..send('\x1b[H${'x' * c.s.width}yz')
      ..eq(c.s.row(0), '${'x' * (c.s.width - 1)}z', 'row 0')
      ..eq(c.s.row(1), '', 'row 1');
  });
  add('bel', 'the bell rings', (c) {
    c
      ..sendCap()
      ..check(c.s.events.any((e) => e is BellRang), 'a BellRang event');
  });
  add('flash', 'screen reversed and back (DECSCNM on, then off)', (c) {
    c.sendCap();
    final changes = [
      for (final e in c.s.events)
        if (e is ModeChanged && e.mode == TerminalMode.reverseVideo) e.enabled,
    ];
    c
      ..eq('$changes', '[true, false]', 'reverse video changes')
      ..check(!c.s.t.mode(TerminalMode.reverseVideo), 'back to normal');
  });
}

// ---------------------------------------------------------------------------
// Attributes

void _attributes(_Add add) {
  /// [on] sent, an x written: its attribute bits.
  int written(Ctx c, String on) {
    c
      ..send('\x1b[H$on')
      ..send('x');
    return c.s.attrs(0, 0);
  }

  void sets(String name, String what, int bit) {
    add(name, what, (c) {
      c.eq(written(c, c.v) & bit, bit, 'attribute bits of $bit');
    });
  }

  void clears(String name, String what, String on, int bit) {
    add(name, what, (c) {
      c
        ..send(on)
        ..eq(written(c, c.v) & bit, 0, 'attribute bits of $bit');
    });
  }

  sets('bold', 'bold on', Attr.bold);
  sets('dim', 'dim on', Attr.dim);
  sets('sitm', 'italic on', Attr.italic);
  sets('blink', 'blink on', Attr.blink);
  sets('invis', 'hidden on', Attr.hidden);
  sets('rev', 'reverse video on', Attr.reverse);
  sets('smso', 'standout (reverse video) on', Attr.reverse);
  sets('smul', 'underline on', Attr.underline);
  sets('smxx', 'strike-through on', Attr.strike);
  clears('ritm', 'italic off', '\x1b[3m', Attr.italic);
  clears('rmso', 'standout off', '\x1b[7m', Attr.reverse);
  clears('rmul', 'underline off', '\x1b[4m', Attr.underlineMask);
  clears('rmxx', 'strike-through off', '\x1b[9m', Attr.strike);
  add('sgr0', 'all attributes, colors and the character set reset', (c) {
    c
      ..send('\x1b[1;2;3;4;5;7;8;9;31;42m\x1b(0')
      ..sendCap()
      ..send('\x1b[Hq')
      ..eq(c.s.attrs(0, 0), 0, 'attributes')
      ..eq(c.s.fg(0, 0).value, 0, 'foreground')
      ..eq(c.s.bg(0, 0).value, 0, 'background')
      ..eq(c.s.row(0), 'q', 'G0 is ASCII again');
  });
  add('sgr', 'every combination of the nine parameters', (c) {
    for (var mask = 0; mask < 512; mask++) {
      final p = [for (var i = 0; i < 9; i++) (mask >> i) & 1];
      c
        ..send('\x1b[2J\x1b[H')
        ..sendCap(p)
        ..send('q');
      var want = 0;
      if (p[0] == 1 || p[2] == 1) {
        want |= Attr.reverse;
      }
      if (p[1] == 1) {
        want |= Attr.underline;
      }
      if (p[3] == 1) {
        want |= Attr.blink;
      }
      if (p[4] == 1) {
        want |= Attr.dim;
      }
      if (p[5] == 1) {
        want |= Attr.bold;
      }
      if (p[6] == 1) {
        want |= Attr.hidden;
      }
      final got = c.s.attrs(0, 0);
      final glyph = c.s.row(0);
      if (got != want || glyph != (p[8] == 1 ? '─' : 'q')) {
        c.fail(
          'sgr(${p.join(',')}): attrs $got glyph ${show(glyph)}, '
          'expected $want ${p[8] == 1 ? "'─'" : "'q'"}',
        );
        if (c.failures.length > 3) {
          return;
        }
      }
    }
  });
  add('smacs', 'line drawing: G0 is the DEC special graphics set', (c) {
    c
      ..sendCap()
      ..send('q')
      ..eq(c.s.row(0), '─', 'q in the line drawing set');
  });
  add('rmacs', 'line drawing off', (c) {
    c
      ..send('\x1b(0')
      ..sendCap()
      ..send('q')
      ..eq(c.s.row(0), 'q', 'q after leaving the line drawing set');
  });
  add('acsc', 'every character of the pairs is a drawing glyph under smacs', (
    c,
  ) {
    final v = c.v;
    final seen = <String>[];
    for (var i = 0; i + 1 < v.length; i += 2) {
      c.send('\x1b[2J\x1b[H${_of('smacs')}${v[i]}${_of('rmacs')}');
      final got = c.s.row(0);
      seen.add(v[i]);
      if (got.isEmpty || got.runes.first < 0x80) {
        c.fail('acsc ${show(v[i])} draws ${show(got)}');
      }
    }
    c.check(seen.length > 20, 'a table of pairs');
  });
}

// ---------------------------------------------------------------------------
// Colors

void _colors(_Add add) {
  void color(String name, String what, Color Function(Scene, int, int) of) {
    add(name, what, (c) {
      for (var n = 0; n < 256; n++) {
        c
          ..send('\x1b[0m')
          ..sendCap([n])
          ..send('\x1b[Hx');
        final got = of(c.s, 0, 0).value;
        if (got != Color.indexed(n).value) {
          c.fail('color $n gives 0x${got.toRadixString(16)}');
          if (c.failures.length > 3) {
            return;
          }
        }
      }
    });
  }

  color(
    'setaf',
    'foreground color n of the 256, as the palette index',
    (s, x, y) => s.fg(x, y),
  );
  color(
    'setab',
    'background color n of the 256, as the palette index',
    (s, x, y) => s.bg(x, y),
  );
  add('op', 'default foreground and background', (c) {
    c
      ..send('\x1b[31;42m')
      ..sendCap()
      ..send('\x1b[Hx')
      ..eq(c.s.fg(0, 0).value, 0, 'foreground')
      ..eq(c.s.bg(0, 0).value, 0, 'background');
  });
  add('initc', 'palette entry n set to r, g, b (each 0 to 1000)', (c) {
    c
      ..sendCap([5, 1000, 0, 500])
      ..eq(c.s.t.palette[5], 0xFF007F, 'palette[5]')
      ..check(
        c.s.events.any((e) => e is ColorsChanged),
        'a ColorsChanged event',
      )
      ..sendCap([200, 0, 1000, 0])
      ..eq(c.s.t.palette[200], 0x00FF00, 'palette[200]');
  });
  add('oc', 'the palette restored to its original colors', (c) {
    final before = c.s.t.palette[5];
    c
      ..send('\x1b]4;5;rgb:12/34/56\x07')
      ..sendCap()
      ..eq(c.s.t.palette[5], before, 'palette[5]');
  });
}

// ---------------------------------------------------------------------------
// Screens, resets, keypad

void _screens(_Add add) {
  add('smcup', 'the alternate screen on, cleared, cursor and title kept', (c) {
    c
      ..send('\x1b]2;main\x07\x1b[3;1Hhello\x1b[5;7H')
      ..sendCap()
      ..check(c.s.t.alternateScreen, 'alternate screen')
      ..eq(c.s.rows.where((r) => r.isNotEmpty).length, 0, 'rows with text')
      ..send(_of('rmcup'))
      ..check(!c.s.t.alternateScreen, 'primary screen')
      ..eq(c.s.row(2), 'hello', 'the primary screen as it was')
      ..eq(c.s.cursor, (6, 4), 'cursor as it was')
      ..eq(c.s.t.title, 'main', 'title as it was');
  });
  add('rmcup', 'the alternate screen off, the title as before smcup', (c) {
    c
      ..send('\x1b]2;main\x07')
      ..send(_of('smcup'))
      ..send('\x1b]2;inside\x07zzz')
      ..sendCap()
      ..check(!c.s.t.alternateScreen, 'primary screen')
      ..eq(c.s.t.title, 'main', 'title')
      ..eq(c.s.row(0), '', 'nothing of the alternate screen left');
  });
  add('smkx', 'cursor keys and keypad in application mode', (c) {
    c
      ..sendCap()
      ..check(c.s.t.mode(TerminalMode.cursorKeys), 'DECCKM on')
      ..check(c.s.t.mode(TerminalMode.keypad), 'DECKPAM on');
  });
  add('rmkx', 'cursor keys and keypad in normal mode', (c) {
    c
      ..send(_of('smkx'))
      ..sendCap()
      ..check(!c.s.t.mode(TerminalMode.cursorKeys), 'DECCKM off')
      ..check(!c.s.t.mode(TerminalMode.keypad), 'DECKPAM off');
  });
  add('is2 rs2', 'soft reset: DECSTR, 80 columns, insert off, keypad normal', (
    c,
  ) {
    c
      ..send('\x1b[?6h\x1b[?7l\x1b[4h\x1b[3;8r\x1b=\x1b[1;4m\x1b[?25l')
      ..sendCap()
      ..check(!c.s.t.mode(TerminalMode.origin), 'origin mode off')
      ..check(c.s.t.mode(TerminalMode.autowrap), 'autowrap on')
      ..check(!c.s.t.mode(TerminalMode.insert), 'insert off')
      ..check(!c.s.t.mode(TerminalMode.keypad), 'keypad normal')
      ..check(c.s.t.cursorVisible, 'cursor visible')
      ..send('\x1b[Hx')
      ..eq(c.s.attrs(0, 0), 0, 'attributes')
      ..send('\x1b[12;1H\n')
      ..eq(c.s.cursor, (0, c.s.height - 1), 'scroll region is the screen');
  });
  add('rs1', 'full reset: screen, modes, title, palette', (c) {
    c.send(
      '\x1b[?1h\x1b[5m\x1b]2;t\x07zzz\x1b]4;5;rgb:00/00/00\x07\x1b[?1049h',
    );
    final fresh = Scene().t.palette[5];
    c
      ..sendCap()
      ..eq(c.s.rows.where((r) => r.isNotEmpty).length, 0, 'rows with text')
      ..check(!c.s.t.alternateScreen, 'primary screen')
      ..check(!c.s.t.mode(TerminalMode.cursorKeys), 'DECCKM off')
      ..eq(c.s.t.palette[5], fresh, 'palette[5]')
      ..eq(c.s.cursor, (0, 0), 'cursor');
  });
  add('smm rmm', 'mode 1034 (meta sends the eighth bit) is a known mode', (c) {
    c
      ..send('\x1b[?1034\$p')
      ..check(
        !c.s.takeSent().contains(r';0$y'),
        'DECRQM 1034 is answered as an unknown mode',
      );
  });
  add('smglp smglr smgrp mgc', 'left and right margins (DECLRMM, mode 69)', (
    c,
  ) {
    c
      ..send('\x1b[?69\$p')
      ..check(
        !c.s.takeSent().contains(r';0$y'),
        'DECRQM 69 is answered as an unknown mode',
      );
  });
}

// ---------------------------------------------------------------------------
// Modes the host acts on, and OSC

void _modes(_Add add) {
  add('Ms', 'OSC 52 sets the clipboard: a ClipboardWrite with the text', (c) {
    c.sendCap(['c', 'aGVsbG8=']);
    final writes = c.s.events.whereType<ClipboardWrite>().toList();
    c.eq(writes.length, 1, 'ClipboardWrite events');
    if (writes.isNotEmpty) {
      c
        ..eq(writes.first.text, 'hello', 'text')
        ..eq(writes.first.selection, 'c', 'selection');
    }
  });
  add('Cs', 'OSC 12 sets the cursor color', (c) {
    c
      ..sendCap(['#ff8000'])
      ..eq(c.s.t.cursorColor & 0xFFFFFF, 0xFF8000, 'cursor color');
  });
  add('Cr', 'OSC 112 resets the cursor color', (c) {
    final before = c.s.t.cursorColor;
    c
      ..send('\x1b]12;#ff8000\x07')
      ..sendCap()
      ..eq(c.s.t.cursorColor, before, 'cursor color');
  });
  add('Ss', 'cursor shape n (DECSCUSR 0 to 6)', (c) {
    for (var n = 0; n <= 6; n++) {
      c
        ..sendCap([n])
        ..eq(c.s.t.cursorShape.code, n, 'shape after Ss($n)');
    }
  });
  add('Se', 'the cursor shape back to the default (a steady block)', (c) {
    c
      ..send('\x1b[5 q')
      ..sendCap()
      ..eq(c.s.t.cursorShape.code, 2, 'shape');
  });
  add('BE', 'bracketed paste on', (c) {
    c
      ..sendCap()
      ..check(c.s.t.mode(TerminalMode.bracketedPaste), 'mode 2004 on');
  });
  add('BD', 'bracketed paste off', (c) {
    c
      ..send('\x1b[?2004h')
      ..sendCap()
      ..check(!c.s.t.mode(TerminalMode.bracketedPaste), 'mode 2004 off');
  });
  add('PS PE', 'a paste is sent between PS and PE once bracketed paste is on', (
    c,
  ) {
    c
      ..send(_of('BE'))
      ..s.t.sendPaste('hi')
      ..eq(c.s.takeSent(), '${_of('PS')}hi${_of('PE')}', 'paste');
  });
  add('fe', 'focus reporting on', (c) {
    c
      ..sendCap()
      ..check(c.s.t.mode(TerminalMode.focus), 'mode 1004 on');
  });
  add('fd', 'focus reporting off', (c) {
    c
      ..send(_of('fe'))
      ..sendCap()
      ..check(!c.s.t.mode(TerminalMode.focus), 'mode 1004 off');
  });
  add('kxIN kxOUT', 'focus in and out are sent as CSI I and CSI O', (c) {
    c
      ..send(_of('fe'))
      ..s.t.sendFocus(focused: true)
      ..eq(c.s.takeSent(), _of('kxIN'), 'focus in')
      ..s.t.sendFocus(focused: false)
      ..eq(c.s.takeSent(), _of('kxOUT'), 'focus out');
  });
  add('XM', 'mouse reporting on (1000) with SGR coordinates (1006), or off', (
    c,
  ) {
    c
      ..sendCap([1])
      ..eq(c.s.t.mouseProtocol, MouseProtocol.buttons, 'protocol')
      ..eq(c.s.t.mouseEncoding, MouseEncoding.sgr, 'encoding')
      ..sendCap([0])
      ..eq(c.s.t.mouseProtocol, MouseProtocol.off, 'protocol after off');
  });
  add('xm kmous', 'a mouse report is what xm describes, led by kmous', (c) {
    c.send(_of('XM', [1]));
    final lead = _of('kmous');
    for (final (kind, x, y, button, press) in [
      (MouseKind.down, 3, 4, 0, 1),
      (MouseKind.down, 0, 0, 2, 1),
      (MouseKind.up, 10, 7, 0, 0),
      (MouseKind.down, 39, 11, 1, 1),
    ]) {
      c.s.t.sendMouse(MouseEvent(kind, x, y, button: button));
      final got = c.s.takeSent();
      // the `;` before the final in xm's template is not xterm's
      final want = _of('xm', [
        x,
        y,
        button,
        press,
      ]).replaceFirstMapped(RegExp(r';([Mm])$'), (m) => m[1]!);
      c
        ..eq(got, want, '$kind at $x,$y button $button')
        ..check(got.startsWith(lead), 'report starts with kmous');
    }
    c.s.t.sendMouse(
      const MouseEvent(MouseKind.down, 2, 2, modifiers: Mod.shift),
    );
    c.eq(c.s.takeSent(), '\x1b[<4;3;3M', 'shift adds 4 to the button');
  });
}

// ---------------------------------------------------------------------------
// Queries and the replies terminfo describes

void _queries(_Add add) {
  add('u7 u6', 'the cursor position report is as u6 describes, 1-based', (c) {
    c
      ..at(4, 2)
      ..send(_of('u7'));
    final reply = c.s.takeSent();
    final m = _replyPattern(_cap('u6').value).firstMatch(reply);
    c.check(m != null, 'reply ${show(reply)} matches u6');
    if (m != null) {
      c.eq((m[1], m[2]), ('3', '5'), 'row and column');
    }
  });
  add('u9 u8', 'the primary device attributes reply is as u8 describes', (c) {
    c.send(_of('u9'));
    final reply = c.s.takeSent();
    c.check(
      _replyPattern(_cap('u8').value).hasMatch(reply),
      'reply ${show(reply)} matches u8',
    );
  });
  add('RV rv', 'the secondary device attributes reply is as rv describes', (c) {
    c.send(_of('RV'));
    final reply = c.s.takeSent();
    c.check(
      RegExp('^${_cap('rv').value}\$').hasMatch(reply),
      'reply ${show(reply)} matches rv',
    );
  });
  add('XR xr', 'the XTVERSION reply names XTerm, as xr describes', (c) {
    c.send(_of('XR'));
    final reply = c.s.takeSent();
    c.check(
      RegExp('^${_cap('xr').value}\$').hasMatch(reply),
      'reply ${show(reply)} matches xr',
    );
  });
  for (final (names, probe) in [
    ('mc0', 'print screen'),
    ('mc4', 'printer off'),
    ('meml', 'memory lock'),
    ('memu', 'memory unlock'),
  ]) {
    add(names, '$probe is accepted and does nothing', (c) {
      c
        ..s = Scene(strict: false)
        ..s.fill()
        ..at(4, 4);
      final before = c.s.rows.join('\n');
      c
        ..s.feed(c.v)
        ..eq(c.s.rows.join('\n'), before, 'screen')
        ..eq(c.s.cursor, (4, 4), 'cursor');
    });
  }
  add('mc5', 'printer on is accepted and does not swallow the output', (c) {
    c.s = Scene(strict: false);
    c
      ..s.feed(c.v)
      ..send('hello')
      ..eq(c.s.row(0), 'hello', 'text written after it');
  });
}

// ---------------------------------------------------------------------------
// Keys

void _keys(_Add add, _Na na) {
  void key(String name, KeyCode code, {int mods = 0, String char = ''}) {
    add(name, 'the key sends this string once smkx has been sent', (c) {
      c
        ..send(_of('smkx'))
        ..s.t.sendKey(KeyEvent(code, char: char, modifiers: mods))
        ..eq(c.s.takeSent(), c.v, 'key ${code.name} with modifiers $mods');
    });
  }

  key('kbs', KeyCode.backspace);
  key('kcub1', KeyCode.left);
  key('kcud1', KeyCode.down);
  key('kcuf1', KeyCode.right);
  key('kcuu1', KeyCode.up);
  key('kdch1', KeyCode.delete);
  key('kend', KeyCode.end);
  key('khome', KeyCode.home);
  key('kich1', KeyCode.insert);
  key('knp', KeyCode.pageDown);
  key('kpp', KeyCode.pageUp);
  key('kcbt', KeyCode.tab, mods: Mod.shift);
  key('kind', KeyCode.down, mods: Mod.shift);
  key('kri', KeyCode.up, mods: Mod.shift);

  // the shifted and other modified forms: kDC (Shift), kDC3 (Alt), kDC4
  // (Shift Alt), kDC5 (Ctrl) to kDC7 (Ctrl Alt)
  const bases = {
    'DC': KeyCode.delete,
    'IC': KeyCode.insert,
    'HOM': KeyCode.home,
    'END': KeyCode.end,
    'LFT': KeyCode.left,
    'RIT': KeyCode.right,
    'UP': KeyCode.up,
    'DN': KeyCode.down,
    'NXT': KeyCode.pageDown,
    'PRV': KeyCode.pageUp,
  };
  for (final MapEntry(key: base, value: code) in bases.entries) {
    key('k$base', code, mods: Mod.shift);
    for (var m = 3; m <= 7; m++) {
      key('k$base$m', code, mods: m - 1);
    }
  }

  // kf1 to kf12 plain; kf13 to kf24 Shift, kf25 to kf36 Ctrl, kf37 to kf48
  // Ctrl Shift, kf49 to kf60 Alt, kf61 to kf63 Shift Alt (F1 to F3)
  const fkeys = [
    KeyCode.f1,
    KeyCode.f2,
    KeyCode.f3,
    KeyCode.f4,
    KeyCode.f5,
    KeyCode.f6,
    KeyCode.f7,
    KeyCode.f8,
    KeyCode.f9,
    KeyCode.f10,
    KeyCode.f11,
    KeyCode.f12,
  ];
  const groups = [
    0,
    Mod.shift,
    Mod.ctrl,
    Mod.ctrl | Mod.shift,
    Mod.alt,
    Mod.shift | Mod.alt,
  ];
  for (var n = 1; n <= 63; n++) {
    key('kf$n', fkeys[(n - 1) % 12], mods: groups[(n - 1) ~/ 12]);
  }

  // keypad keys, sent once smkx has put the keypad in application mode
  // (the caps name the keys by their place on the keypad: ka1 the upper
  // left, 7, kb2 the middle, 5, kc3 the lower right, 3)
  void keypad(String name, KeyCode code, [String char = '']) {
    add(name, 'the keypad key (application keypad mode) sends this string', (
      c,
    ) {
      c
        ..send(_of('smkx'))
        ..s.t.sendKey(KeyEvent(code, char: char, keypad: true))
        ..eq(c.s.takeSent(), c.v, 'keypad key ${code.name} $char');
    });
  }

  keypad('ka1', KeyCode.char, '7');
  keypad('ka2', KeyCode.char, '8');
  keypad('ka3', KeyCode.char, '9');
  keypad('kb1', KeyCode.char, '4');
  keypad('kb2', KeyCode.char, '5');
  keypad('kb3', KeyCode.char, '6');
  keypad('kc1', KeyCode.char, '1');
  keypad('kc2', KeyCode.char, '2');
  keypad('kc3', KeyCode.char, '3');
  keypad('kbeg', KeyCode.begin);
  keypad('kp5', KeyCode.begin);
  keypad('kent', KeyCode.enter);
  keypad('kpADD', KeyCode.char, '+');
  keypad('kpCMA', KeyCode.char, ',');
  keypad('kpDIV', KeyCode.char, '/');
  keypad('kpDOT', KeyCode.char, '.');
  keypad('kpMUL', KeyCode.char, '*');
  keypad('kpSUB', KeyCode.char, '-');
  keypad('kpZRO', KeyCode.char, '0');
}
