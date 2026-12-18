// The WebGL2 renderer in Chrome, where the browser has WebGL2 (a skip with
// a reason where not):
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/gl_test.dart
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:twk_web/src/terminal/web/gl_renderer.dart';
import 'package:web/web.dart' as web;

import 'render_cases.dart';
import 'render_rig.dart';

void main() {
  renderCases(Kind.webgl2);

  test('disposing is not a context loss', () async {
    final canvas = web.HTMLCanvasElement();
    final renderer = GlRenderer.tryCreate(canvas);
    if (renderer == null) {
      markTestSkipped('webgl2 is not available in this browser');
      return;
    }
    var lost = 0;
    renderer.onContextLost = () => lost++;
    // the browser reports a loss in a task of its own, to the canvas
    final done = Completer<void>();
    canvas.addEventListener(
      'webglcontextlost',
      ((web.Event _) => done.complete()).toJS,
    );
    renderer.dispose();
    await done.future;
    expect(lost, 0);
  });
}
