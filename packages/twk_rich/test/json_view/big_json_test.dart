// A big document: the tape's bytes for it counted, rows found in it
// without a list of them, and a broken one shown as an error. The size is
// 3 MB; TWK_JSON_BYTES says another, such as 52428800 for the 50 MB the
// design is measured at (on a machine with the room: the tape is about
// 16 bytes for each 14 of the text).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/src/json_view/expansion.dart';
import 'package:twk_rich/src/json_view/tape.dart';
import 'package:twk_rich/twk_rich.dart';
import 'package:twk_test/twk_test.dart';

import 'big_json.dart';

final int _size =
    int.tryParse(Platform.environment['TWK_JSON_BYTES'] ?? '') ?? 3 << 20;

String _mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(1);

void main() {
  late Uint8List bytes;
  setUpAll(() => bytes = bigJson(_size));

  group('a big document', () {
    test('is scanned into 8 bytes a node, and all of it opened and found '
        'row by row', () {
      final text = utf8.decode(bytes);
      final clock = Stopwatch()..start();
      final tape = JsonTape.parse(text);
      final scanned = clock.elapsedMilliseconds;
      expect(tape.valueOf(0), isA<List<Object?>>());
      expect(tape.childCount(0), greaterThan(1000));
      final index = ExpansionIndex(tape);
      clock
        ..reset()
        ..start();
      index.expandAll();
      final expanded = clock.elapsedMilliseconds;
      final rows = index.rowCount;
      // a row for each value, and one that closes each container with
      // entries
      var values = 0;
      for (var n = 0; n < tape.nodeCount; n++) {
        if (!tape.isKey(n)) {
          values++;
        }
      }
      var closes = 0;
      for (var n = 0; n < tape.nodeCount; n++) {
        if (tape.hasEntries(n)) {
          closes++;
        }
      }
      expect(rows, values + closes);
      clock
        ..reset()
        ..start();
      var probes = 0;
      for (var r = 0; r < rows; r += rows ~/ 4000 + 1) {
        final key = index.keyAt(r);
        expect(index.rowOf(key), r);
        probes++;
      }
      final probed = clock.elapsedMicroseconds / probes;
      final expandedCount = index.expandedCount;
      // the numbers this test is run for
      // ignore: avoid_print
      print(
        'json ${_mb(bytes.length)} MB: ${tape.nodeCount} nodes, tape '
        '${_mb(tape.byteSize)} MB '
        '(${(tape.byteSize / tape.nodeCount).toStringAsFixed(1)} B/node), '
        'index ${_mb(index.byteSize)} MB, $expandedCount containers; '
        'scan $scanned ms, expandAll $expanded ms, $rows rows, '
        'row<->key ${probed.toStringAsFixed(1)} us; '
        'rss ${_mb(ProcessInfo.currentRss)} MB, '
        'max ${_mb(ProcessInfo.maxRss)} MB',
      );
      expect(
        tape.byteSize,
        tape.nodeCount * 8 +
            tape.containerCount * 16 +
            tape.jumpTotal * 4 +
            ((tape.nodeCount >> 5) + 1) * 8,
      );
    });

    testTwk('is opened by a view with its top expanded', (t) async {
      final text = utf8.decode(bytes);
      await t.pumpWidget(JsonView.parse(text), size: (60, 8));
      expect(t.lines.first, startsWith('▾ ['));
      expect(t.lines[1], contains('{ 10 keys }'));
    });

    testTwk('a broken one shows the error with the line, the column and a '
        'window round the place, not the text', (t) async {
      final at = bytes.length * 9 ~/ 10;
      final text = utf8.decode(broken(bytes, at));
      await t.pumpWidget(JsonView.parse(text), size: (60, 6));
      final shown = t.lines.where((l) => l.isNotEmpty).toList();
      expect(shown[0], startsWith('Unexpected character at line 1, column '));
      expect(shown[1], contains('@'));
      expect(shown[1].length, lessThanOrEqualTo(60));
      expect(shown[2].trimRight(), endsWith('^'));
      expect(shown[1][shown[2].indexOf('^')], '@');
    });
  });
}
