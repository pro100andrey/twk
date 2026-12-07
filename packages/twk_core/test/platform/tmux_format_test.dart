// tmuxFormat queries a tmux pane via `tmux display-message`; tagged process
// because it spawns an external process.
@TestOn('linux || mac-os')
@Tags(['process'])
library;

import 'package:test/test.dart';
import 'package:twk_core/src/platform/platform.dart' show tmuxFormat;

void main() {
  test(
    'returns null cleanly when asking a nonexistent pane or timing out',
    () async {
      expect(
        await tmuxFormat(
          '#{allow-passthrough}',
          pane: '%99999999',
          within: const Duration(milliseconds: 500),
        ),
        isNull,
      );
    },
  );
}
