// Imports the oracles of Alacritty and libvterm into tool/term_conformance/ref
// from checkouts of their repositories:
//
//     git clone https://github.com/alacritty/alacritty.git /tmp/a
//     git clone https://github.com/neovim/libvterm.git /tmp/v
//     dart run tool/term_conformance/bin/ref_refresh.dart /tmp/a /tmp/v
//
// Alacritty's cases (`alacritty_terminal/tests/ref/<name>/`) are kept as the
// recording and a compact grid (lib/src/ref/alacritty_convert.dart); libvterm's
// `t/*.test` are copied as they are. The licence texts and the commits are
// recorded in ref/upstream.json; THIRD_PARTY.md names them and a test holds the
// two together.
import 'dart:convert';
import 'dart:io';

import 'package:twk_term_conformance/src/ref/alacritty_convert.dart';
import 'package:twk_term_conformance/src/ref/ref_paths.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
      'usage: ref_refresh.dart <alacritty checkout> <libvterm checkout>',
    );
    exit(64);
  }
  final root = Directory(refRoot());
  final ala = Directory('${root.path}/alacritty');
  final vt = Directory('${root.path}/libvterm');
  for (final d in [ala, vt]) {
    if (d.existsSync()) {
      d.deleteSync(recursive: true);
    }
    d.createSync(recursive: true);
  }

  final cases = Directory('${args[0]}/alacritty_terminal/tests/ref');
  var n = 0;
  for (final d
      in cases.listSync().whereType<Directory>().toList()
        ..sort((a, b) => a.path.compareTo(b.path))) {
    final name = d.path.split('/').last;
    final size = jsonDecode(
      File('${d.path}/size.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final cfg = jsonDecode(
      File('${d.path}/config.json').readAsStringSync(),
    ) as Map<String, Object?>;
    File('${d.path}/alacritty.recording').copySync('${ala.path}/$name.rec');
    File('${ala.path}/$name.grid').writeAsStringSync(
      encodeGrid(
        File('${d.path}/grid.json').readAsStringSync(),
        cols: size['columns']! as int,
        lines: size['screen_lines']! as int,
        limit: cfg['history_size']! as int,
      ),
    );
    n++;
  }
  File('${args[0]}/LICENSE-APACHE').copySync('${ala.path}/LICENSE-APACHE');

  var t = 0;
  for (final f in Directory('${args[1]}/t').listSync().whereType<File>()) {
    if (f.path.endsWith('.test')) {
      f.copySync('${vt.path}/${f.path.split('/').last}');
      t++;
    }
  }
  File('${args[1]}/LICENSE').copySync('${vt.path}/LICENSE');

  Future<Map<String, String>> origin(String dir, String repo) async {
    Future<String> git(List<String> a) async =>
        ((await Process.run('git', ['-C', dir, ...a])).stdout as String).trim();
    return {
      'repo': repo,
      'commit': await git(['rev-parse', 'HEAD']),
      'date': await git(['log', '-1', '--format=%cs']),
    };
  }

  File('${root.path}/upstream.json').writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({
      'alacritty': await origin(
        args[0],
        'https://github.com/alacritty/alacritty',
      ),
      'libvterm': await origin(args[1], 'https://github.com/neovim/libvterm'),
    })}\n',
  );
  stdout.writeln('$n Alacritty cases, $t libvterm test files');
}
