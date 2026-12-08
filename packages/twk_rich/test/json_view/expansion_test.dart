// The ExpansionIndex: row to node and node to row held to a naive
// flattening of the tape under seeded random folds, bulk expansions,
// snapshots and restores, on documents wide enough for the jump tables.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/src/json_view/expansion.dart';
import 'package:twk_rich/src/json_view/tape.dart';

import 'tape_test.dart' show randomValue;

/// The keys of the rows with [expanded] containers open, by walking the
/// tape: the naive flattening.
List<int> flatten(JsonTape tape, Set<int> expanded) {
  final out = <int>[];
  void walk(int n) {
    out.add(n);
    if (tape.isContainer(n) && expanded.contains(n) && tape.hasEntries(n)) {
      var c = tape.firstChild(n);
      for (var k = tape.childCount(n); k > 0; k--) {
        walk(c);
        c = tape.nextSibling(c);
      }
      out.add(~n);
    }
  }

  walk(0);
  return out;
}

void check(JsonTape tape, ExpansionIndex index, Set<int> expanded) {
  final rows = flatten(tape, expanded);
  expect(index.rowCount, rows.length);
  for (var r = 0; r < rows.length; r++) {
    expect(index.keyAt(r), rows[r], reason: 'row $r');
    expect(index.rowOf(rows[r]), r, reason: 'key ${rows[r]}');
  }
  final shown = rows.toSet();
  for (var n = 0; n < tape.nodeCount; n++) {
    if (tape.isKey(n)) {
      continue;
    }
    if (!shown.contains(n)) {
      expect(index.rowOf(n), isNull, reason: 'hidden node $n');
    }
    if (tape.isContainer(n) && !shown.contains(~n)) {
      expect(index.rowOf(~n), isNull, reason: 'hidden close of $n');
    }
  }
}

void main() {
  group('rows of a tape', () {
    test('a collapsed document is one row, the top expanded is its entries '
        'between two', () {
      final tape = JsonTape.fromObject({
        'a': [1, 2],
        'b': 3,
      });
      final index = ExpansionIndex(tape);
      expect(index.rowCount, 1);
      expect(index.toggle(0), isTrue);
      expect(index.rowCount, 4);
      expect([for (var r = 0; r < 4; r++) index.keyAt(r)], [0, 2, 6, ~0]);
      expect(index.toggle(2), isTrue);
      expect(
        [for (var r = 0; r < 7; r++) index.keyAt(r)],
        [
          0,
          2,
          3,
          4,
          ~2,
          6,
          ~0,
        ],
      );
      expect(index.toggle(6), isFalse);
      expect(index.expandedNodes(), [0, 2]);
    });

    test('match the naive flattening under seeded random folds', () {
      final random = Random(2024);
      for (var doc = 0; doc < 8; doc++) {
        // a root with entries enough for jump tables, some of them
        // containers that are wide themselves
        final value = [
          for (var i = 600 + random.nextInt(900); i > 0; i--)
            randomValue(random, 3, wide: i % 97 == 0 ? 700 : 0),
        ];
        final tape = JsonTape.parse(
          Uint8List.fromList(utf8.encode(jsonEncode(value))),
        );
        final containers = [
          for (var n = 0; n < tape.nodeCount; n++)
            if (tape.isContainer(n) && tape.hasEntries(n)) n,
        ];
        if (containers.isEmpty) {
          continue;
        }
        final index = ExpansionIndex(tape)..toggle(0);
        var expanded = <int>{0};
        ExpansionSnapshot? snapshot;
        var snapshotSet = <int>{};
        for (var step = 0; step < 40; step++) {
          // mostly what shows, which is what a user folds
          var c = containers[random.nextInt(containers.length)];
          if (random.nextInt(4) > 0) {
            final key = index.keyAt(random.nextInt(index.rowCount));
            if (key >= 0 && tape.hasEntries(key)) {
              c = key;
            }
          }
          switch (random.nextInt(10)) {
            case 0:
              index.expandWhere(c, (n) => random.nextBool());
              // the same choice can not be replayed: read it back
              expanded = index.expandedNodes().toSet();
            case 1:
              final depth = tape.depth(c) + 1 + random.nextInt(3);
              index.expandWhere(c, (n) => tape.depth(n) < depth);
              expanded = {
                ...expanded,
                for (var n = c; n < tape.end(c); n++)
                  if (tape.isContainer(n) &&
                      tape.hasEntries(n) &&
                      tape.depth(n) < depth)
                    n,
              };
            case 2:
              index.collapseAll();
              expanded = {};
            case 3:
              snapshot = index.snapshot();
              snapshotSet = {...expanded};
            case 4:
              if (snapshot != null) {
                index.restore(snapshot);
                expanded = {...snapshotSet};
              }
            default:
              index.toggle(c);
              if (!expanded.remove(c)) {
                expanded.add(c);
              }
          }
          if (step.isOdd) {
            check(tape, index, expanded);
          }
        }
        check(tape, index, expanded);
        index.expandAll();
        check(tape, index, {...containers});
      }
    });

    test('a flat array of 100000 scalars opens in constant space and '
        'finds a row at once', () {
      final tape = JsonTape.fromObject([for (var i = 0; i < 100000; i++) i]);
      final index = ExpansionIndex(tape)..toggle(0);
      expect(index.rowCount, 100002);
      expect(index.keyAt(50001), 50001);
      expect(index.keyAt(100001), ~0);
      expect(index.rowOf(77777), 77777);
      expect(index.byteSize, 4);
    });

    test('an array of 100000 objects: a row in a block, folds keep the '
        'jump counts', () {
      final tape = JsonTape.fromObject([
        for (var i = 0; i < 100000; i++)
          {
            'a': i,
            'b': [i],
          },
      ]);
      final index = ExpansionIndex(tape)..toggle(0);
      expect(index.rowCount, 100002);
      // the object at entry 50000
      final node = tape.child(0, 50000);
      expect(index.rowOf(node), 50001);
      expect(index.keyAt(50001), node);
      index.toggle(node);
      expect(index.rowCount, 100002 + 3);
      expect(index.keyAt(50001 + 4), tape.child(0, 50001));
      expect(index.rowOf(tape.child(0, 99999)), 100000 + 3);
      // its list, too
      final list = node + 4;
      expect(tape.kind(list), JsonKind.array);
      index.toggle(list);
      expect(index.rowOf(list + 1), 50004);
      expect(index.rowCount, 100002 + 5);
      index.toggle(node);
      expect(index.rowCount, 100002);
      expect(index.rowOf(list + 1), isNull);
      index.toggle(node);
      expect(index.rowCount, 100002 + 5);
    });
  });
}
