// What the presenter makes for the styles it writes once: nothing that lives.
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/src/byte_sink.dart';
import 'package:twk_core/src/style.dart';

import 'support/harness.dart';

void main() {
  test('a frame of fresh styles builds no SGR sequence of its own', () {
    final hs = Harness(120, 40);
    final before = StyleTable.sgrBuilt;
    for (var y = 0; y < 40; y++) {
      for (var x = 0; x < 120; x++) {
        final pen = hs.styles.pen(
          Pen(fg: Color.rgb(x, y, 7), bg: Color.rgb(y, x, 200)),
        );
        hs.canvas.text(x, y, 'a', pen);
      }
    }
    hs.frame();
    expect(hs.mismatches(), isEmpty);
    expect(StyleTable.sgrBuilt - before, 0);
  });

  test('the bytes written are the cached ones, first time and after', () {
    final t = StyleTable();
    final a = t.style(fg: const Color.rgb(1, 2, 3), attrs: Attr.bold);
    final b = t.style(
      fg: const Color.rgb(9, 2, 3),
      bg: Color.red,
      attrs: Attr.underline,
    );
    Uint8List written(void Function(ByteSink) f) {
      final s = ByteSink(8);
      f(s);
      return s.takeCopy();
    }

    final fresh = [
      written((s) => t.writeFromReset(s, b)),
      written((s) => t.writeTransition(s, a, b)),
    ];
    for (var i = 0; i < 3; i++) {
      // the second time the pair is kept, the third it is read back
      expect(written((s) => t.writeFromReset(s, b)), fresh[0]);
      expect(written((s) => t.writeTransition(s, a, b)), fresh[1]);
    }
    expect(t.sgrFromReset(b), fresh[0]);
    expect(t.transition(a, b), fresh[1]);
    expect(written((s) => t.writeTransition(s, a, a)), isEmpty);
  });

  test('a long run of one-off styles keeps a bounded cache', () {
    final t = StyleTable();
    final base = t.style(fg: Color.red);
    final before = StyleTable.sgrBuilt;
    final sink = ByteSink();
    for (var i = 0; i < 100000; i++) {
      final s = t.style(fg: Color.rgb(i & 255, (i >> 8) & 255, i >> 16));
      sink.reset();
      t.writeTransition(sink, base, s);
    }
    expect(StyleTable.sgrBuilt - before, 0);
  });
}
