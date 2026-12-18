// The 2D canvas renderer in Chrome:
//
//   CHROME_EXECUTABLE=google-chrome-stable \
//       dart test -p chrome --compiler dart2wasm test/browser/render_test.dart
@TestOn('browser')
library;

import 'package:test/test.dart';

import 'render_cases.dart';
import 'render_rig.dart';

void main() => renderCases(Kind.canvas2d);
