/// The scenarios of twk_rich's example chat (`example/chat.dart`), which is
/// no library of a package: they live here, outside lib/, and bin/alloc.dart
/// adds them to the others.
library;

import 'package:twk_alloc/app_run.dart';
import 'package:twk_alloc/app_scenarios.dart' show AppScenario;

import '../../../packages/twk_rich/example/chat.dart' as chat;

final chatScenarios = <AppScenario>[
  AppScenario(
    'chat-idle',
    "twk_rich's example chat (fullscreen here, where it runs inline), at its "
        'greeting: the prompt waits, its cursor blinks',
    (w, h) async {
      final r = await AppRun.start(const chat.Chat(), width: w, height: h);
      return (r, (int _) => r.pump());
    },
  ),
  AppScenario(
    'chat-typing',
    'the example chat: a letter typed in its prompt a frame, then taken '
        'back with Backspace, 16 and 16',
    (w, h) async {
      final r = await AppRun.start(const chat.Chat(), width: w, height: h);
      return (
        r,
        (int i) {
          if ((i - 1) % 32 < 16) {
            r.type('abcdefghijklmnop'[(i - 1) % 16]);
          } else {
            r.input(keyBackspace);
          }
          return r.pump();
        },
      );
    },
    steps: 320,
  ),
  AppScenario(
    'chat-stream',
    'the example chat answering: a question sent whenever none is being '
        "answered (tried every 40 frames), the answer's Markdown streamed in "
        'pieces every 20 ms (a frame of 20 ms)',
    (w, h) async {
      final r = await AppRun.start(const chat.Chat(), width: w, height: h);
      return (
        r,
        (int i) {
          if (i % 40 == 1) {
            r.type('question $i\r');
          }
          return r.pump(chat.pieceInterval);
        },
      );
    },
    steps: 400,
  ),
];
