/// The programs the census runs and the keys that drive each: a script of
/// waits for what the screen shows and writes of fixed bytes. Programs are
/// found on the `PATH`; a missing one is reported, never installed.
library;

import 'dart:io';
import 'dart:typed_data';

import 'census.dart';

const _esc = '\x1b';

/// Every program of the census; [corpus] is the directory of its own
/// scripts (`curses_demo.py`).
List<Program> programs(String corpus) => [
  Program(
    'bash',
    'bash',
    const ['--norc', '--noprofile', '-i'],
    [
      Expect('READY>'),
      const Send('echo hi\r'),
      Expect('^hi'),
      const Send('ls --color=always\r'),
      Expect('notes.txt'),
      const Send('printf "\\033[1;31mred\\033[0m\\n"\r'),
      const Send('exit\r'),
    ],
    setup: _notes,
    env: const {'PS1': 'READY> '},
    note: 'readline prompt: a command, colored ls, SGR',
  ),
  Program(
    'zsh',
    'zsh',
    const ['-i'],
    [
      Expect('READY>'),
      const Send('echo hi\r'),
      Expect('^hi'),
      const Send('ls --color=auto\r'),
      Expect('notes.txt'),
      const Send('exit\r'),
    ],
    setup: (d) {
      _notes(d);
      File('${d.path}/.zshrc').writeAsStringSync(
        "PS1='READY> '\nunsetopt beep\n",
      );
    },
    env: const {'ZDOTDIR': '{scratch}'},
    note: 'zle prompt: a command, colored ls',
  ),
  Program(
    'nvim',
    'nvim',
    const ['--clean', 'notes.txt'],
    [
      Expect('notes.txt'),
      const Send('ihello world$_esc'),
      Expect('hello world'),
      const Send(':set number cursorline termguicolors mouse=a\r'),
      const Send(':hi SpellBad gui=undercurl guisp=#ff0000\r'),
      const Send(':set spell\r'),
      const Send(':set list\r'),
      const Send(':vsplit\r'),
      const Send(':q!\r'),
      const Send(':q!\r'),
    ],
    setup: _notes,
    env: const {'COLORTERM': 'truecolor'},
    note: 'edit, numbers, mouse, undercurl, split',
  ),
  Program(
    'less',
    'less',
    const ['-R', 'long.txt'],
    [
      Expect('line 1'),
      const Send(' '),
      Expect('line 3[0-9]'),
      const Send('/line 7\r'),
      Expect('line 7'),
      const Send('q'),
    ],
    setup: _long,
    env: const {'LESSHISTFILE': '-', 'LESS': ''},
    note: 'a pager: page, search, quit',
  ),
  Program(
    'git-log-pager',
    'git',
    const ['log', '-p', '--color=always'],
    [
      Expect('commit '),
      const Send(' '),
      const Send('/census\r'),
      const Send('q'),
    ],
    setup: _repo,
    env: const {
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_CONFIG_SYSTEM': '/dev/null',
      'GIT_PAGER': 'less',
      'LESS': 'FRX',
      'LESSHISTFILE': '-',
    },
    note: 'git through less -R on a repository of fixed content',
  ),
  Program(
    'fzf',
    'fzf',
    const [],
    [
      Expect('alpha'),
      const Send('be'),
      Expect('> be'),
      const Send('\r'),
    ],
    env: const {
      'FZF_DEFAULT_COMMAND': r"printf 'alpha\nbeta\ngamma\ndelta\n'",
    },
    note: 'fullscreen: filter and accept',
  ),
  Program(
    'fzf-inline',
    'fzf',
    const ['--height=40%', '--border', '--preview', 'echo preview {}'],
    [
      Expect('alpha'),
      const Send('ga'),
      Expect('> ga'),
      const Send('\x03'),
    ],
    env: const {
      'FZF_DEFAULT_COMMAND': r"printf 'alpha\nbeta\ngamma\ndelta\n'",
    },
    note: 'inline (--height): the cursor position query, border, preview',
  ),
  Program(
    'tmux',
    'tmux',
    const [
      '-f', '/dev/null', 'new-session', 'env', 'PS1=READY> ', 'bash', //
      '--norc', '--noprofile', '-i',
    ],
    [
      Expect('READY>'),
      const Send('echo hi\r'),
      Expect('^hi'),
      const Send('\x02:set -g mouse on\r'),
      const Send('\x02%'),
      Expect('READY>.*READY>'),
      const Send('exit\r'),
      Expect(r'^(?![\s\S]*│)[\s\S]*READY>'),
      const Send('exit\r'),
    ],
    env: const {
      'PS1': 'READY> ',
      'TMUX_TMPDIR': '{scratch}',
      'SHELL': '/usr/bin/bash',
    },
    versionArgs: const ['-V'],
    note: 'the outer terminal tmux speaks to: a status line, a split, mouse',
  ),
  Program(
    'nano',
    'nano',
    const ['notes.txt'],
    [
      Expect('GNU nano'),
      const Send('hello'),
      const Send('\x18'),
      Expect('Save modified buffer'),
      const Send('n'),
    ],
    setup: _notes,
    note: 'an editor with a title bar and a key help',
  ),
  Program(
    'curses-python',
    'python3',
    ['$corpus/curses_demo.py'],
    [
      Expect('READY: press q'),
      const Send('q'),
    ],
    note:
        'ncurses by Python: every attribute, colors, a scrolling window, mouse',
  ),
  Program(
    'python-repl',
    'python3',
    const ['-i'],
    [
      Expect('>>>'),
      const Send('print(1+1)\r'),
      Expect('^2'),
      const Send('exit()\r'),
    ],
    env: const {'PYTHON_BASIC_REPL': ''},
    note: 'the REPL: bracketed paste, colors, history',
  ),
  Program(
    'node-repl',
    'node',
    const ['-i'],
    [
      Expect('^>'),
      const Send('1+1\r'),
      Expect('^2'),
      const Send('.exit\r'),
    ],
    note: 'node readline',
  ),
  Program(
    'whiptail',
    'whiptail',
    const [
      '--title', 'census', '--menu', 'pick one', '15', '50', '4', //
      'a', 'one', 'b', 'two', 'c', 'three',
    ],
    [Expect('three'), const Send('\r')],
    note: 'ncurses dialog: a menu with a box and a shadow',
  ),
  Program(
    'watch',
    'watch',
    const ['-d', '-n', '1', 'echo census'],
    [Expect('Every'), const Send('\x03')],
    note: 'watch: header and a full-screen refresh',
  ),
  Program(
    'ncdu',
    'ncdu',
    const ['.'],
    [Expect('ncdu'), const Send('q')],
    setup: _long,
    note: 'a disk usage browser, on the scratch directory',
  ),
  Program(
    'bat',
    'bat',
    const ['--paging=always', '--color=always', '--style=full', 'long.txt'],
    [Expect('line 1'), const Send('q')],
    setup: _long,
    env: const {'PAGER': 'less', 'LESSHISTFILE': '-'},
    note: 'bat: colored, decorated output into less',
  ),
  const Program(
    'reset',
    'reset',
    [],
    [],
    note: 'ncurses reset: the terminal initialisation strings of terminfo',
    versionArgs: ['-V'],
  ),
  const Program(
    'clear',
    'clear',
    [],
    [],
    note: 'ncurses clear: its clear and the scrollback erase (E3)',
    versionArgs: ['-V'],
  ),
  const Program(
    'fastfetch',
    'fastfetch',
    [],
    [],
    keepBytes: false,
    note: 'system information with a logo; counts only, it prints the host',
  ),
  const Program(
    'fastfetch-kitty',
    'fastfetch',
    [
      '--logo',
      'logo.png',
      '--logo-type',
      'kitty-direct',
      '--pipe',
      'false',
    ],
    [],
    setup: _png,
    keepBytes: false,
    note: 'a logo as a kitty-graphics APC; counts only, it prints the host',
  ),
  const Program(
    'fastfetch-sixel',
    'fastfetch',
    ['--logo', 'logo.png', '--logo-type', 'sixel', '--pipe', 'false'],
    [],
    setup: _png,
    keepBytes: false,
    note: 'a logo as sixel; counts only, it prints the host',
  ),
  const Program(
    'mpv-kitty',
    'mpv',
    [
      '--no-config', '--vo=kitty', '--ao=null', '--end=1', //
      'av://lavfi:testsrc=size=160x90:rate=5',
    ],
    [],
    note: 'mpv drawing a generated test pattern through kitty graphics',
  ),
  const Program(
    'mpv-tct',
    'mpv',
    [
      '--no-config', '--vo=tct', '--ao=null', '--end=1', //
      'av://lavfi:testsrc=size=160x90:rate=5',
    ],
    [],
    note: 'mpv drawing a generated test pattern as colored half blocks',
  ),
  const Program(
    'kitten-icat',
    'kitten',
    ['icat', '--transfer-mode=stream', 'logo.png'],
    [],
    setup: _png,
    note:
        'the kitty graphics client, which asks first (a=q) and is not answered',
  ),
  Program(
    'htop',
    'htop',
    const [],
    [Expect('PID'), const Send('q')],
    keepBytes: false,
    note: 'a process monitor; counts only, its screen is the machine',
  ),
  Program(
    'btop',
    'btop',
    const [],
    [Expect('[Cc][Pp][Uu]'), const Send('q')],
    keepBytes: false,
    note: 'a process monitor with braille graphs; counts only',
  ),
  Program(
    'top',
    'top',
    const [],
    [Expect('PID'), const Send('q')],
    keepBytes: false,
    note: 'procps top; counts only',
  ),
];

void _notes(Directory d) =>
    File('${d.path}/notes.txt').writeAsStringSync('first line\nsecond line\n');

void _long(Directory d) => File('${d.path}/long.txt').writeAsStringSync(
  [for (var i = 1; i <= 200; i++) 'line $i of the census file'].join('\n'),
);

void _repo(Directory d) {
  _notes(d);
  void run(List<String> args) {
    final r = Process.runSync(
      'git',
      args,
      workingDirectory: d.path,
      environment: const {
        'GIT_CONFIG_GLOBAL': '/dev/null',
        'GIT_CONFIG_SYSTEM': '/dev/null',
        'GIT_AUTHOR_NAME': 'census',
        'GIT_AUTHOR_EMAIL': 'census@example.invalid',
        'GIT_COMMITTER_NAME': 'census',
        'GIT_COMMITTER_EMAIL': 'census@example.invalid',
        'GIT_AUTHOR_DATE': '2020-01-01T00:00:00Z',
        'GIT_COMMITTER_DATE': '2020-01-01T00:00:00Z',
      },
    );
    if (r.exitCode != 0) {
      throw StateError('git ${args.join(' ')}: ${r.stderr}');
    }
  }

  run(['init', '-q', '-b', 'main']);
  for (var i = 1; i <= 12; i++) {
    File('${d.path}/notes.txt').writeAsStringSync(
      [for (var j = 0; j < i * 3; j++) 'census line $j'].join('\n'),
    );
    run(['add', 'notes.txt']);
    run(['commit', '-q', '-m', 'census commit $i']);
  }
}

// A 16 x 16 PNG of two colors, written by hand: a logo for the programs that
// draw an image.
void _png(Directory d) {
  final raw = BytesBuilder();
  for (var y = 0; y < 16; y++) {
    raw.addByte(0);
    for (var x = 0; x < 16; x++) {
      final on = (x ~/ 4 + y ~/ 4).isEven;
      raw.add(on ? const [200, 40, 40] : const [40, 40, 200]);
    }
  }
  Uint8List chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    var crc = 0xFFFFFFFF;
    for (final b in body) {
      crc ^= b;
      for (var k = 0; k < 8; k++) {
        crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
      }
    }
    crc ^= 0xFFFFFFFF;
    return Uint8List.fromList([
      ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
      ...body,
      ...(ByteData(4)..setUint32(0, crc)).buffer.asUint8List(),
    ]);
  }

  final header = ByteData(13)
    ..setUint32(0, 16)
    ..setUint32(4, 16)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  File('${d.path}/logo.png').writeAsBytesSync([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', header.buffer.asUint8List()),
    ...chunk('IDAT', zlib.encode(raw.takeBytes())),
    ...chunk('IEND', const []),
  ]);
}
