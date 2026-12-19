// The terminal widget on a page: a stream drawn by the renderer of our own,
// no xterm.js. Built with dart2wasm next to terminal_demo.html:
//
//   dart compile wasm web/terminal_demo.dart -o web/terminal_demo.wasm
//   python3 -m http.server -d web 8080
//   # then http://localhost:8080/terminal_demo.html?renderer=gl
//
// ?renderer=auto|gl|2d picks the renderer (auto: WebGL2 where there is).
//
// ?bench=NAME,NAME times the frames of recorded workloads (NAME.bin, the
// bytes, and NAME.idx, a little-endian uint32 of where each frame ends, in
// ?workloads=URL, default `workloads/`) on a 120 by 50 screen: per
// workload, the median over ?rounds=3 of the milliseconds a frame takes the
// widget to feed, compare and draw (`flush`), and the same with a one-pixel
// read of the canvas after each frame, which waits for the browser to have
// rastered it. The text is put in `window.twkResult`.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:twk_core/twk_core.dart' show SystemClock;
import 'package:twk_term/emulator.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/web/terminal_widget.dart';
import 'package:web/web.dart' as web;

Future<void> main() async {
  final params = web.URLSearchParams(web.window.location.search.toJS);
  final choice = switch (params.get('renderer')) {
    'gl' => RendererChoice.webgl2,
    '2d' => RendererChoice.canvas2d,
    _ => RendererChoice.auto,
  };
  final host = web.document.querySelector('#terminal')! as web.HTMLElement;
  final bench = params.get('bench');
  if (bench != null) {
    try {
      await _bench(
        host,
        choice,
        bench.split(','),
        params.get('workloads') ?? 'workloads/',
        int.parse(params.get('rounds') ?? '3'),
        int.parse(params.get('frames') ?? '1000000'),
      );
    } on Object catch (e, s) {
      _result('ERROR $e\n$s');
    }
    return;
  }
  _showcase(host, choice);
}

void _result(String text) =>
    web.window.setProperty('twkResult'.toJS, text.toJS);

// ------------------------------------------------------------ the showcase --

void _showcase(web.HTMLElement host, RendererChoice choice) {
  final clock = SystemClock();
  final widget = TwkTerminalWidget(
    host: host,
    clock: clock,
    font: const TerminalFont(
      family: 'ui-monospace, Menlo, Consolas, "DejaVu Sans Mono", monospace',
      size: 15,
    ),
    renderer: choice,
    columns: 100,
    rows: 32,
  );
  final status = web.document.querySelector('#status');
  void say() {
    status?.textContent =
        '${widget.rendererKind.name}, ${widget.columns} x ${widget.rows}, '
        'cell ${widget.metrics.cellWidth} x ${widget.metrics.cellHeight}, '
        'dpr ${widget.metrics.dpr}';
  }

  widget
    ..fit()
    ..writeText(_script);
  say();
  web.ResizeObserver(
    ((JSAny _, JSAny _) {
      widget.fit();
      say();
    }).toJS,
  ).observe(host);
  var i = 0;
  clock.periodic(const Duration(milliseconds: 100), (_) {
    i++;
    final bar = '#' * (i % 41);
    widget.writeText(
      '\x1b7\x1b[2;60H${r'|/-\'[i % 4]} '
      '\x1b[48;5;${17 + i % 200}m  \x1b[0m '
      '[$bar${' ' * (40 - bar.length)}]\x1b8',
    );
  });
}

final String _ramp = [for (var i = 16; i < 52; i++) '\x1b[48;5;${i}m '].join();

final _script =
    '\x1b[2J\x1b[H'
    '\x1b[1;38;5;81mtwk terminal widget\x1b[0m: the emulator of twk_term, '
    'drawn by a renderer of our own\r\n\r\n'
    '\x1b[31mred\x1b[0m \x1b[32mgreen\x1b[0m \x1b[33myellow\x1b[0m '
    '\x1b[34mblue\x1b[0m \x1b[35mmagenta\x1b[0m \x1b[36mcyan\x1b[0m   '
    '\x1b[1mbold\x1b[0m \x1b[2mdim\x1b[0m \x1b[3mitalic\x1b[0m '
    '\x1b[7mreverse\x1b[0m \x1b[9mstrike\x1b[0m \x1b[53moverline\x1b[0m '
    '\x1b[5mblink\x1b[0m\r\n'
    '\x1b[4munderline\x1b[0m \x1b[4:2mdouble\x1b[0m \x1b[4:3mcurly\x1b[0m '
    '\x1b[4:4mdotted\x1b[0m \x1b[4:5mdashed\x1b[0m '
    '\x1b[4;58;2;255;128;0mcolored underline\x1b[0m\r\n\r\n'
    '24-bit: \x1b[38;2;255;100;0mr\x1b[38;2;230;120;20mg'
    '\x1b[38;2;200;140;40mb\x1b[0m   256: '
    '$_ramp\x1b[0m\r\n\r\n'
    '\x1b[?2027h'
    '日本語のテキスト 全角ＡＢＣ  \u{1F600} \u{1F44D} '
    '\u{1F468}\u200D\u{1F469}'
    '\u200D\u{1F467}  \u{1F1EF}\u{1F1F5}  e\u0301 n\u0303\r\n\r\n'
    '┌───────┬───────┐ ╔═══════╦═══════╗ ┏━━━━━━━┳━━━━━━━┓ █▀▄▌▐░▒▓ ⠿⣿\r\n'
    '│ light │ cell  │ ║ double║ cells ║ ┃ heavy ┃ cells ┃ ▁▂▃▄▅▆▇█\r\n'
    '├───────┼───────┤ ╠═══════╬═══════╣ ┣━━━━━━━╋━━━━━━━┫ ▖▗▘▙▚▛▜▝▞▟\r\n'
    '└───────┴───────┘ ╚═══════╩═══════╝ ┗━━━━━━━┻━━━━━━━┛ \r\n\r\n'
    'cursor: \x1b[2 q\x1b[?25h';

// --------------------------------------------------------------- the bench --

Future<Uint8List> _fetch(String url) async {
  final response = await web.window.fetch(url.toJS).toDart;
  if (!response.ok) {
    throw StateError('$url: ${response.status}');
  }
  final buffer = await response.arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

Future<void> _bench(
  web.HTMLElement host,
  RendererChoice choice,
  List<String> names,
  String base,
  int rounds,
  int maxFrames,
) async {
  final out = StringBuffer();
  final ratio = web.window.devicePixelRatio;
  for (final name in names) {
    final bytes = await _fetch('$base$name.bin');
    final index = (await _fetch('$base$name.idx')).buffer.asUint32List();
    final frames = (index.length - 1) < maxFrames
        ? index.length - 1
        : maxFrames;
    final chunks = [
      for (var i = 0; i < frames; i++)
        Uint8List.sublistView(bytes, index[i], index[i + 1]),
    ];
    var kind = '';
    // one widget for the rounds: the first fills the atlas, the median is of
    // the steady state, a program writing the same screens again
    final (submit, synced) = _time(
      host,
      choice,
      chunks,
      rounds,
      (k) => kind = k,
    );
    final fed = _feedOnly(chunks, rounds);
    double median(List<double> v) => (v..sort())[v.length ~/ 2];
    out.writeln(
      'dpr${ratio.toStringAsFixed(0)} $kind $name: '
      'frame ${median(submit).toStringAsFixed(3)} ms, '
      'with a pixel read ${median(synced).toStringAsFixed(3)} ms (8 frames), '
      'of which feeding and comparing ${median(fed).toStringAsFixed(3)} ms '
      '(${chunks.length} frames)',
    );
  }
  _result(out.toString());
}

/// Milliseconds a frame of [chunks] takes, feed to draw, in each of
/// [rounds] passes over them; then, with a one-pixel read after each frame
/// (the first 30 of them), in each of [rounds] more.
(List<double>, List<double>) _time(
  web.HTMLElement host,
  RendererChoice choice,
  List<Uint8List> chunks,
  int rounds,
  void Function(String kind) kindOut,
) {
  final pending = <void Function()>[];
  final widget = TwkTerminalWidget(
    host: host,
    clock: SystemClock(),
    renderer: choice,
    columns: 120,
    rows: 50,
    requestFrame: pending.add,
  );
  kindOut(widget.rendererKind.name);
  widget.flush();
  final canvas = widget.canvas;
  List<double> pass(List<Uint8List> frames, {required bool sync}) {
    final times = <double>[];
    for (var round = 0; round < rounds; round++) {
      final watch = Stopwatch();
      for (final chunk in frames) {
        widget.write(chunk);
        pending.clear();
        watch.start();
        widget.flush();
        // the queue feeds within a budget and asks for another frame while
        // bytes are left: flush until it asks for none, so a big chunk is
        // timed whole
        while (pending.isNotEmpty) {
          pending.clear();
          widget.flush();
        }
        if (sync) {
          _readOnePixel(canvas, widget.rendererKind == RendererKind.webgl2);
        }
        watch.stop();
      }
      times.add(watch.elapsedMicroseconds / 1000 / frames.length);
    }
    return times;
  }

  final submit = pass(chunks, sync: false);
  final synced = pass(chunks.take(8).toList(), sync: true);
  widget.dispose();
  return (submit, synced);
}

void _readOnePixel(web.HTMLCanvasElement canvas, bool gl) {
  if (gl) {
    (canvas.getContext('webgl2')! as web.WebGL2RenderingContext).readPixels(
      0,
      0,
      1,
      1,
      web.WebGLRenderingContext.RGBA,
      web.WebGLRenderingContext.UNSIGNED_BYTE,
      Uint8List(4).toJS,
    );
  } else {
    (canvas.getContext('2d')! as web.CanvasRenderingContext2D).getImageData(
      0,
      0,
      1,
      1,
    );
  }
}

/// Milliseconds a frame takes to feed and compare alone, no drawing.
List<double> _feedOnly(List<Uint8List> chunks, int rounds) {
  final emulator = TerminalEmulator(width: 120, height: 50);
  final view = ScreenView(emulator)..update();
  final times = <double>[];
  for (var round = 0; round < rounds; round++) {
    final watch = Stopwatch();
    for (final chunk in chunks) {
      watch.start();
      emulator.feed(chunk);
      view.update();
      watch.stop();
    }
    times.add(watch.elapsedMicroseconds / 1000 / chunks.length);
  }
  return times;
}
