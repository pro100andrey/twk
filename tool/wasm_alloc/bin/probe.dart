// The program the gate compiles with dart2wasm and runs under node
// (js/run.mjs): the emulator fed the loads, the bytes it allocates in
// between marks the host reads off V8's GC log. Not a VM program: it takes
// its work from the globals the host sets.
//
//   waMode   'loads' or 'kinds'
//   waNames  the loads' or kinds' names, a JS array of strings
//   waOut    the function marks and lines go to
//   gc       node's, under --expose-gc
//
// Each unit of work: the emulator fed the load twice (warm: the scrollback
// full, the tables grown), then [gatePasses] times a forced collection,
// `#BEGIN name bytes`, the load fed again, `#FORCED`, a collection,
// `#END name`. What V8 allocated from BEGIN to END is the steady state's,
// per input byte; the host takes the least of the passes.
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:twk_term/emulator.dart'
    show KittyGraphics, decodeKittyRaw, decodeSixel;
import 'package:twk_term/twk_term.dart';
import 'package:twk_wasm_alloc/kinds.dart';
import 'package:twk_wasm_alloc/loads.dart';
import 'package:twk_web/src/terminal/model/metrics.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/model/theme.dart';
import 'package:twk_web/src/terminal/render/frame_builder.dart';
import 'package:twk_web/src/terminal/render/shapes.dart';

/// A painter that draws nothing: the atlas's picture is the browser's.
final class _NoPaint implements GlyphPainter {
  @override
  void text(
    int x,
    int y,
    int width,
    int height,
    String text, {
    required bool bold,
    required bool italic,
    required bool color,
  }) {}

  @override
  void shape(int x, int y, int width, int height, GlyphShape shape) {}
}

void main() {
  final g = globalContext;
  final mode = (g['waMode']! as JSString).toDart;
  final names = [
    for (final n in (g['waNames']! as JSArray<JSString>).toDart) n.toDart,
  ];
  final out = g['waOut']! as JSFunction;
  void say(String s) => out.callAsFunction(null, s.toJS);
  void gc() => (g['gc']! as JSFunction).callAsFunction();

  // The first span of a run counts 0.25 MB the others do not (the host's
  // first marks and collections: lazy setup the console and the GC do once),
  // which would be charged to the first load. Cycle once, unmarked.
  say('#WARM');
  gc();
  say('#WARM');
  gc();

  void measure(String name, List<Uint8List> chunks, int bytes) {
    final term = TerminalEmulator(
      width: gateWidth,
      height: gateHeight,
      scrollbackLimit: gateScrollback,
    );
    // a frame load: after each chunk the widget's frame, as the renderer
    // builds it
    final view = name.startsWith(framePrefix) ? ScreenView(term) : null;
    final builder = FrameBuilder(_NoPaint())
      ..configure(Metrics(advance: 8, lineHeight: 16), 2048, 2048);
    final out = Uint32List(gateWidth * gateHeight * kInstanceWords);
    // a decode load: the emulator keeps the images it is fed, and after
    // each chunk they are decoded and dropped
    final images = <ImageCommand>[];
    var decoded = 0;
    if (name.startsWith(decodePrefix)) {
      term
        ..keepImages = true
        ..onEvent = (e) {
          if (e is ImageCommand) {
            images.add(e);
          }
        };
    }
    final themes = [TerminalTheme(), TerminalTheme(background: 0x202020)];
    var frame = 0;
    void feed(Uint8List c) {
      term.feed(c);
      if (images.isNotEmpty) {
        for (final i in images) {
          final img = i.protocol == ImageProtocol.sixel
              ? decodeSixel(i.payload, params: i.params)
              : decodeKittyRaw(KittyGraphics.parse(i.payload));
          decoded += img?.width ?? -1000000;
        }
        images.clear();
      }
      if (view == null) {
        return;
      }
      if (++frame % 4 == 0) {
        view.theme = themes[(frame >> 2) & 1];
      }
      view.update();
      for (var y = 0; y < view.rows; y++) {
        builder.buildRow(view, y, out, y * gateWidth * kInstanceWords);
      }
      if (builder.overflowed) {
        builder.resetAtlas();
      }
    }

    // twice: a table's power-of-two growth (a load that makes a style a cell
    // grows the style tables by 400 KB) falls in the first pass or the
    // second by where the live count happens to cross it, and is not what
    // a steady state allocates
    for (final c in chunks) {
      feed(c);
    }
    for (final c in chunks) {
      feed(c);
    }
    for (var pass = 0; pass < gatePasses; pass++) {
      gc();
      say('#BEGIN $name $bytes ${chunks.length}');
      for (final c in chunks) {
        feed(c);
      }
      say('#FORCED');
      gc();
      say('#END $name ${(term.cellAt(0, 0) & 1) + (decoded & 0)}');
    }
  }

  if (mode == 'kinds') {
    for (final n in names) {
      final bytes = repeatUnit(kindUnits[n]!);
      measure(n, [bytes], bytes.length);
    }
    return;
  }
  for (final load in buildLoads(names)) {
    measure(load.name, load.chunks, load.bytes.length);
  }
}
