@Tags(['process'])
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:twk_wasm_alloc/budgets.dart';
import 'package:twk_wasm_alloc/host.dart';

void main() {
  test(
    'the probe compiles and runs under node, a load within its budget',
    () async {
      final why = await unavailable();
      if (why != null) {
        markTestSkipped(why);
        return;
      }
      // tests run in the package's directory; the probe resolves by the root's
      final root = Directory.current.parent.parent.path;
      final out = Directory.systemTemp.createTempSync('wasm_alloc_test');
      addTearDown(() => out.deleteSync(recursive: true));

      expect(await compileProbe(root, out.path), isNull);

      final loads = await runProbe(root, out.path, 'loads', ['scroll-short']);
      expect(loads.problems, isEmpty);
      expect(loads.measures.single.name, 'scroll-short');
      expect(loads.measures.single.bytes, greaterThan(300 * 1024));
      expect(loads.measures.single.perByte, lessThan(budgets['scroll-short']!));

      // the loads that make events run in their own program
      expect(probeOf('decode-kitty'), 'images');
      expect(probeOf('scroll-short'), 'probe');
      expect(await compileProbe(root, out.path, probe: 'images'), isNull);
      final images = await runProbe(
        root,
        out.path,
        'loads',
        ['frame-images'],
        probe: 'images',
      );
      expect(images.problems, isEmpty);
      expect(images.measures.single.name, 'frame-images');

      final kinds = await runProbe(root, out.path, 'kinds', [
        'print-ascii',
        'sgr-rgb',
      ]);
      expect(kinds.problems, isEmpty);
      expect(
        [for (final m in kinds.measures) m.name],
        ['print-ascii', 'sgr-rgb'],
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
