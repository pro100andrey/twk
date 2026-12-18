// The probe of the loads that make the emulator's events: images told as
// `ImageCommand`s (`keepImages`), decoded after each chunk, and the widget's
// frame with images in view.
//
// Apart from `bin/probe.dart` because dart2wasm drops the events of a program
// that assigns no `onEvent` and the loads there are budgeted without them: a
// listener assigned here would charge them to every load (it raised
// `titles-links` from 5.47 to 8.10).
import 'package:twk_term/emulator.dart'
    show
        ImageCommand,
        ImageProtocol,
        KittyGraphics,
        TerminalEmulator,
        decodeKittyRaw,
        decodeSixel;
import 'package:twk_wasm_alloc/harness.dart';
import 'package:twk_wasm_alloc/loads.dart';
import 'package:twk_web/src/terminal/model/screen_view.dart';
import 'package:twk_web/src/terminal/render/image_layout.dart';

/// Decodes what the emulator tells and drops the pixels.
final class _Decode implements LoadHook {
  final _images = <ImageCommand>[];

  @override
  void attach(TerminalEmulator term) {
    term
      ..keepImages = true
      ..onEvent = (e) {
        if (e is ImageCommand) {
          _images.add(e);
        }
      };
  }

  @override
  int afterFeed(TerminalEmulator term, ScreenView? view) {
    var decoded = 0;
    for (final i in _images) {
      final img = i.protocol == ImageProtocol.sixel
          ? decodeSixel(i.payload, params: i.params)
          : decodeKittyRaw(KittyGraphics.parse(i.payload));
      decoded += img?.width ?? -1000000;
    }
    _images.clear();
    return decoded;
  }
}

/// The frame's images: the view's placements found after each chunk and each
/// laid out on the canvas, as a renderer does before drawing it.
final class _Frame implements LoadHook {
  @override
  void attach(TerminalEmulator term) {
    term
      ..cellPixelWidth = 8
      ..cellPixelHeight = 16
      ..keepImages = true
      ..onEvent = (_) {};
  }

  @override
  int afterFeed(TerminalEmulator term, ScreenView? view) {
    var sum = 0;
    for (final p in view!.images) {
      final q = layoutImage(
        p,
        imageWidth: 240,
        imageHeight: 120,
        cellWidth: 8,
        cellHeight: 16,
        columns: view.columns,
        rows: view.rows,
        top: view.imagesTop,
      );
      sum += q == null ? 0 : q.dw.toInt();
    }
    return sum;
  }
}

void main() => runHarness(
  hookFor: (name) => name.startsWith(decodePrefix) ? _Decode() : _Frame(),
);
