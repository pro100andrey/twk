// The WebGL2 renderer in Chrome, where the browser has WebGL2 (a skip with
// a reason where not):
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/gl_test.dart
@TestOn('browser')
library;

import 'package:test/test.dart';

import 'render_cases.dart';
import 'render_rig.dart';

void main() => renderCases(Kind.webgl2);
