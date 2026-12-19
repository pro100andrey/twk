// Images drawn by both renderers: a PNG, a sixel and kitty's raw pixels
// read back from the canvas, in z order with the text, cropped, following
// the scroll, and gone when erased.
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm \
//       test/browser/images/image_draw_test.dart
//
// WebGL2 needs a browser that has it (headless Chrome with
// `--enable-unsafe-swiftshader`); a skip with a reason where not.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:twk_web/src/terminal/web/gl_renderer.dart';
import 'package:twk_web/src/terminal/web/image_decoder.dart';

import '../render_rig.dart';
import 'fixtures.dart';

String _kitty(String controls, List<int> data) =>
    '\x1b_G$controls;${base64.encode(data)}\x1b\\';

// A sixel of 8 by 6 pixels, all of colour 0 (green).
const _sixelGreen = '\x1bPq"1;1;8;6#0;2;0;100;0#0!8~\x1b\\';

String _at(int row, int col) => '\x1b[${row + 1};${col + 1}H';

/// A rig of [kind] drawing images, or null (skipped).
Rig? _rig(Kind kind, {int rows = 8}) {
  final rig = Rig.create(kind, columns: 20, rows: rows);
  if (rig == null) {
    markTestSkipped('${kind.name} is not available in this browser');
    return null;
  }
  rig.em
    ..cellPixelWidth = rig.metrics.cellWidth
    ..cellPixelHeight = rig.metrics.cellHeight
    ..keepImages = true;
  rig.renderer.imageSettings.decoder = browserImageDecoder();
  rig.em.feedText('\x1b[?25l');
  return rig;
}

// Feeds [text], draws, waits for the decoder and draws again.
Future<void> _show(Rig rig, String text) async {
  final ready = Completer<void>();
  rig.renderer.imageSettings.onReady = () {
    if (!ready.isCompleted) {
      ready.complete();
    }
  };
  rig.show(text);
  await ready.future;
  rig.draw();
}

bool _near(int rgb, int expected, [int tolerance = 3]) {
  for (final shift in [16, 8, 0]) {
    final a = (rgb >> shift) & 255;
    final b = (expected >> shift) & 255;
    if ((a - b).abs() > tolerance) {
      return false;
    }
  }
  return true;
}

void main() {
  for (final kind in Kind.values) {
    group(kind.name, () {
      test(
        'a PNG stretched over its cells: its colours, left and right',
        () async {
          final rig = _rig(kind);
          if (rig == null) {
            return;
          }
          final m = rig.metrics;
          // 2 x 1 pixels, red then blue, over 4 by 2 cells
          await _show(rig, _kitty('a=T,f=100,c=4,r=2', png2x1));
          final px = rig.pixels();
          final y = m.cellHeight; // the middle of the two rows
          // a texel's centre is a half pixel off the one asked: filtered
          expect(
            _near(px.at(m.cellWidth, y), 0xFF0000, 16),
            isTrue,
            reason: 'red',
          );
          expect(
            _near(px.at(3 * m.cellWidth, y), 0x0000FF, 16),
            isTrue,
            reason: 'blue',
          );
          // outside the cells it is the background
          final bg = px.at(5 * m.cellWidth, y);
          expect(_near(bg, 0xFF0000), isFalse);
          expect(_near(bg, 0x0000FF), isFalse);
          expect(px.at(m.cellWidth, 2 * m.cellHeight + 2), bg);
        },
      );

      test('a sixel at its own size, where the cursor was', () async {
        final rig = _rig(kind);
        if (rig == null) {
          return;
        }
        final m = rig.metrics;
        await _show(rig, '${_at(1, 2)}$_sixelGreen');
        final px = rig.pixels();
        final x0 = 2 * m.cellWidth;
        final y0 = m.cellHeight;
        expect(_near(px.at(x0 + 4, y0 + 3), 0x00FF00), isTrue);
        expect(_near(px.at(x0, y0), 0x00FF00), isTrue, reason: 'its corner');
        expect(_near(px.at(x0 + 7, y0 + 5), 0x00FF00), isTrue);
        // 8 by 6 pixels, no more
        expect(_near(px.at(x0 + 8, y0 + 3), 0x00FF00), isFalse);
        expect(_near(px.at(x0 + 4, y0 + 6), 0x00FF00), isFalse);
        expect(_near(px.at(x0 - 1, y0 + 3), 0x00FF00), isFalse);
      });

      test('kitty raw pixels, by z: under the text the text shows, over it '
          'it does not', () async {
        for (final z in [-1, 1]) {
          final rig = _rig(kind);
          if (rig == null) {
            return;
          }
          final m = rig.metrics;
          rig.em.feedText('${_at(1, 1)}MMMMMM');
          await _show(
            rig,
            _at(1, 1) +
                _kitty('a=T,f=32,s=1,v=1,c=6,r=1,z=$z', [255, 0, 0, 255]),
          );
          final px = rig.pixels();
          var other = 0;
          var red = 0;
          for (var y = m.cellHeight; y < 2 * m.cellHeight; y++) {
            for (var x = m.cellWidth; x < 7 * m.cellWidth; x++) {
              _near(px.at(x, y), 0xFF0000) ? red++ : other++;
            }
          }
          expect(red, greaterThan(0), reason: 'z $z: the image is there');
          if (z < 0) {
            expect(other, greaterThan(20), reason: 'the text over the image');
          } else {
            expect(other, 0, reason: 'the image over the text');
          }
        }
      });

      test('the cursor over an image above the text', () async {
        final rig = _rig(kind);
        if (rig == null) {
          return;
        }
        final m = rig.metrics;
        final red = _kitty('a=T,f=32,s=1,v=1,c=3,r=1,z=1', [255, 0, 0, 255]);
        await _show(rig, '${_at(1, 1)}$red');
        // the cursor on the middle of the image's cells, a block
        rig.em.feedText('\x1b[?25h${_at(1, 2)}');
        rig.draw();
        final px = rig.pixels();
        final cursor = rig.view.cursorColor;
        final inCursor = px.at(2 * m.cellWidth + 2, m.cellHeight + 2);
        expect(
          _near(inCursor, cursor),
          isTrue,
          reason: 'the cursor, not the image',
        );
        expect(
          _near(px.at(m.cellWidth + 2, m.cellHeight + 2), 0xFF0000),
          isTrue,
          reason: 'the image beside it',
        );
      });

      test('under the backgrounds: a coloured cell hides it, a default one '
          'does not', () async {
        final rig = _rig(kind);
        if (rig == null) {
          return;
        }
        final m = rig.metrics;
        rig.em.feedText('${_at(0, 0)}\x1b[44m \x1b[0m');
        await _show(
          rig,
          _kitty('a=T,f=32,s=1,v=1,c=3,r=1,z=-1073741825', [255, 0, 0, 255]),
        );
        final px = rig.pixels();
        expect(
          _near(px.at(m.cellWidth ~/ 2, m.cellHeight ~/ 2), 0xFF0000),
          isFalse,
        );
        expect(
          _near(px.at(m.cellWidth + 2, m.cellHeight ~/ 2), 0xFF0000),
          isTrue,
        );
      });

      test('cropped at the top as the text scrolls, and gone with its '
          'lines', () async {
        final rig = _rig(kind, rows: 4);
        if (rig == null) {
          return;
        }
        final m = rig.metrics;
        await _show(rig, '${_at(1, 0)}$_sixelGreen');
        var px = rig.pixels();
        expect(_near(px.at(2, m.cellHeight + 2), 0x00FF00), isTrue);
        // one line up: the image is on the first row
        rig.show('${_at(3, 0)}\n');
        px = rig.pixels();
        expect(_near(px.at(2, 2), 0x00FF00), isTrue);
        expect(_near(px.at(2, m.cellHeight + 2), 0x00FF00), isFalse);
        // three more: it is in the scrollback
        rig.show('\n\n\n');
        px = rig.pixels();
        expect(_near(px.at(2, 2), 0x00FF00), isFalse);
        // and the viewport back there finds it again
        rig.view.scrollBy(5);
        rig.draw();
        px = rig.pixels();
        var green = 0;
        for (var y = 0; y < px.height; y++) {
          if (_near(px.at(2, y), 0x00FF00)) {
            green++;
          }
        }
        expect(green, greaterThan(0));
      });

      test('erased with the screen it is gone', () async {
        final rig = _rig(kind);
        if (rig == null) {
          return;
        }
        await _show(rig, _sixelGreen);
        expect(_near(rig.pixels().at(2, 2), 0x00FF00), isTrue);
        rig.show('\x1b[2J');
        expect(_near(rig.pixels().at(2, 2), 0x00FF00), isFalse);
      });

      test('no decoder, no image, and the cells as they were', () {
        final rig = _rig(kind);
        if (rig == null) {
          return;
        }
        rig.renderer.imageSettings.decoder = null;
        rig.show('${_at(0, 0)}$_sixelGreen');
        expect(_near(rig.pixels().at(2, 2), 0x00FF00), isFalse);
        expect(rig.pixels().same(rig.freshPixels()), isTrue);
      });

      test('a graphic the decoder cannot make is not drawn', () async {
        final rig = _rig(kind);
        if (rig == null) {
          return;
        }
        rig.renderer.imageSettings.decoder = browserImageDecoder(maxPixels: 4);
        rig.show(_sixelGreen); // 48 pixels
        await pumpEventQueue();
        rig.draw();
        expect(_near(rig.pixels().at(2, 2), 0x00FF00), isFalse);
      });
    });
  }
  test(
    'a GL image program that does not build is tried once, not every frame',
    () async {
      final rig = _rig(Kind.webgl2);
      if (rig == null) {
        return;
      }
      final gl = rig.renderer as GlRenderer
        ..imageFragmentSource = 'not a shader';
      await _show(
        rig,
        _kitty('a=T,f=32,s=1,v=1,c=3,r=1,z=1', [255, 0, 0, 255]),
      );
      rig
        ..draw()
        ..draw();
      expect(gl.imageProgramAttempts, 1);
      expect(_near(rig.pixels().at(2, 2), 0xFF0000), isFalse);
    },
  );
}
