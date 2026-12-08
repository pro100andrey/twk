// What a JsonView asks of its tape, as slices of a budget: a text found on
// the bytes of the source, the keys of a fuzzy filter rejected on them, a
// JSONPath run without a map or list of the document, each step held to the
// units it was given by the counts of what it did, not by a clock; and the
// view's filter and search going on a slice a frame, a catastrophic regular
// expression of a JSONPath ended at the timeout.
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/json_view/json_path.dart';
import 'package:twk_rich/src/json_view/json_query.dart';
import 'package:twk_rich/src/json_view/tape.dart';
import 'package:twk_rich/twk_rich.dart';

import 'big_json.dart';

JsonTape tapeOf(String text) =>
    JsonTape.parse(Uint8List.fromList(utf8.encode(text)));

/// How many steps [scan] took in slices of [units], the most one spent and
/// what they spent in all.
({int steps, int most, int total}) run(JsonStage scan, int units) {
  var steps = 0;
  var most = 0;
  var total = 0;
  while (!scan.isDone) {
    final spent = scan.step(units);
    steps++;
    total += spent;
    if (spent > most) {
      most = spent;
    }
  }
  return (steps: steps, most: most, total: total);
}

void main() {
  group('a text scan', () {
    const text =
        r'{"name":"Alpha","t\u0061g":"beta","n":12,"list":["alpha beta", '
        r'null,true],"caf\u00e9":"Caf\u00e9 \u00c9clair"}';

    List<int> find(
      String pattern, {
      bool keys = true,
      bool values = true,
      SearchMode mode = SearchMode.smartcase,
      JsonTape? on,
    }) {
      final doc = on ?? tapeOf(text);
      final hits = <int>[];
      final scan = JsonTextScan(
        doc,
        DocSearchQuery(pattern, mode: mode),
        keys: keys,
        values: values,
        hit: hits.add,
      );
      while (!scan.isDone) {
        scan.step(1 << 20);
      }
      return hits;
    }

    test('compares on the bytes: nothing is decoded for text with no '
        'escapes', () {
      final doc = tapeOf('{"name":"Alpha","list":["alpha beta"],"n":12}');
      final hits = <int>[];
      final scan = JsonTextScan(
        doc,
        const DocSearchQuery('alpha'),
        keys: true,
        values: true,
        hit: hits.add,
      );
      while (!scan.isDone) {
        scan.step(1 << 20);
      }
      // "Alpha" and "alpha beta", smart case: no capital in the text
      expect([for (final n in hits) doc.valueOf(n)], ['Alpha', 'alpha beta']);
      expect(scan.decoded, 0);
      // a text with escapes: the two keys and the string that have them,
      // and the two literals, are decoded
      final escaped = JsonTextScan(
        tapeOf(text),
        const DocSearchQuery('alpha'),
        keys: true,
        values: true,
        hit: (_) {},
      );
      while (!escaped.isDone) {
        escaped.step(1 << 20);
      }
      expect(escaped.decoded, 5);
    });

    test('unescapes a node that has escapes, and only that one', () {
      final doc = tapeOf(text);
      final hits = find('tag', on: doc);
      expect([for (final n in hits) doc.keyText(n)], ['tag']);
      expect(find('beta').length, 2);
    });

    test('numbers and literals are values, scope keys or values', () {
      final doc = tapeOf(text);
      expect([for (final n in find('12', on: doc)) doc.valueOf(n)], [12]);
      expect(find('true', on: doc), hasLength(1));
      expect(find('name', values: false), hasLength(1));
      expect(find('name', keys: false), isEmpty);
      expect(find('alpha', keys: false), hasLength(2));
    });

    test('a case that counts, and text that is not ASCII', () {
      final doc = tapeOf(text);
      expect(find('Alpha', on: doc), hasLength(1));
      expect(find('ALPHA', on: doc), isEmpty);
      // a capital is a case that counts: compared on the bytes, a text
      // of the escapes decoded
      expect(
        [for (final n in find('Éclair', on: doc)) doc.valueOf(n)],
        [
          'Café Éclair',
        ],
      );
      expect(find('café', on: doc), hasLength(2));
    });

    test('a tape made from a value gives the same hits', () {
      final value = jsonDecode(text);
      final a = tapeOf(text);
      final b = JsonTape.fromObject(value);
      for (final q in ['alpha', 'tag', '12', 'Éclair', 'zzz']) {
        expect(
          find(q, on: b),
          find(q, on: a),
          reason: q,
        );
      }
    });

    test('2000000 nodes, each step within its units and the work the same '
        'for any slice', () {
      final out = StringBuffer('[');
      for (var i = 0; i < 2000000; i++) {
        if (i > 0) {
          out.write(',');
        }
        out.write(i);
      }
      out.write(']');
      final doc = tapeOf('$out');
      expect(doc.nodeCount, 2000001);
      (List<int>, ({int steps, int most, int total})) scanWith(int units) {
        final hits = <int>[];
        final scan = JsonTextScan(
          doc,
          const DocSearchQuery('99999'),
          keys: true,
          values: true,
          hit: hits.add,
        );
        return (hits, run(scan, units));
      }

      final want = [
        for (var i = 0; i < 2000000; i++)
          if ('$i'.contains('99999')) i,
      ].length;
      const frameUnits = FrameWorkScheduler.defaultUnitsPerFrame;
      final (a, frame) = scanWith(frameUnits);
      final (b, whole) = scanWith(1 << 40);
      expect(a, b);
      expect(a, hasLength(want));
      // what a number costs at most: the node, its bytes
      const most = jsonNodeCost + 7;
      expect(
        frame.most,
        lessThanOrEqualTo(FrameWorkScheduler.defaultUnitsPerFrame + most),
      );
      expect(frame.total, whole.total);
      // as many slices as the budget says, not one pass
      expect(
        frame.steps,
        frame.total ~/ FrameWorkScheduler.defaultUnitsPerFrame + 1,
      );
      expect(frame.steps, greaterThan(10));
      expect(whole.steps, 1);
    });
  });

  group('a key scan', () {
    test(
      'rejects the keys on the bytes and scores the ones that may match',
      () {
        final doc = JsonTape.parse(bigJson(300 * 1024));
        var keys = 0;
        for (var n = 0; n < doc.nodeCount; n++) {
          if (doc.isKey(n)) {
            keys++;
          }
        }
        final got = <int, int>{};
        final scan = JsonKeyScan(doc, 'bio', (v, s) => got[v] = s);
        const units = 1 << 14;
        final r = run(scan, units);
        final want = <int, int>{};
        for (var n = 0; n < doc.nodeCount; n++) {
          if (doc.isKey(n)) {
            final m = fuzzyMatch('bio', doc.keyText(n + 1)!);
            if (m != null) {
              want[n + 1] = m.score;
            }
          }
        }
        expect(got, want);
        expect(got, isNotEmpty);
        // decoded for the ones that have the letters in order, of 30000
        expect(scan.decoded, lessThan(keys ~/ 5));
        expect(scan.decoded, greaterThanOrEqualTo(got.length));
        expect(r.steps, greaterThan(1));
        expect(
          r.most,
          lessThanOrEqualTo(FrameWorkScheduler.defaultUnitsPerFrame + 200),
        );
      },
    );

    test('a key that is not ASCII is decoded and scored', () {
      final doc = tapeOf(r'{"caf\u00e9":1,"cafe":2,"x":3}');
      List<int> hits(String query) {
        final got = <int>[];
        final scan = JsonKeyScan(doc, query, (v, s) => got.add(v));
        while (!scan.isDone) {
          scan.step(100);
        }
        return got;
      }

      expect(hits('caf'), [2, 4]);
      expect(hits('café'), [2]);
      expect(hits('x'), [6]);
    });
  });

  group('a JSONPath', () {
    const text =
        '[{"a":1,"t":["x","y","z"]},{"a":1.0,"t":[]},{"a":1e0,"t":["q"]}, '
        r'{"a":2,"s":"b"},{"s":"\u0061"},{"s":"a"},{"s":"b"}]';

    List<Object?> select(String query, {String doc = text}) {
      final tape = tapeOf(doc);
      final path = JsonPath.parse(query);
      return [for (final n in path.select(tape)) tape.valueOf(n)];
    }

    test('compares numbers by value on the slice: 1 == 1.0 == 1e0', () {
      expect(select(r'$[?@.a == 1].a'), [1, 1.0, 1]);
      expect(select(r'$[?@.a == 1.0].a'), hasLength(3));
      expect(select(r'$[?@.a == 1e0].a'), hasLength(3));
      expect(select(r'$[?@.a < 2].a'), hasLength(3));
    });

    test('unescapes a string only where it has escapes: u0061 == a', () {
      expect(select(r"$[?@.s == 'a'].s"), ['a', 'a']);
      expect(select(r"$[?@.s > 'a'].s"), ['b', 'b']);
    });

    test('length, count and value in a filter', () {
      expect(select(r'$[?length(@.t) > 1].t'), [
        ['x', 'y', 'z'],
      ]);
      expect(select(r'$[?count(@.t[*]) == 0].a'), [1.0, 2]);
      expect(select(r'$[?value(@.t[0]) == "q"].a'), [1]);
    });

    test('=~ matches a part of a string, through the oracle', () {
      expect(select(r'$[?@.s =~ /^a/].s'), ['a', 'a']);
      expect(select(r'$[?@.s =~ /a|b/].s'), ['b', 'a', 'a', 'b']);
      final path = JsonPath.parse(r'$[?@.s =~ /a|b/]');
      expect(path.regexes, hasLength(1));
      expect(path.regexes.single.full, isFalse);
      // a regular expression that does not parse is no error of the query,
      // it matches nothing
      expect(select(r'$[?@.s =~ /(/]'), isEmpty);
      expect(
        () => JsonPath.parse(r'$[?@.s =~ 1]'),
        throwsA(isA<JsonPathException>()),
      );
      expect(
        () => JsonPath.parse(r'$[?@.a == /x/]'),
        throwsA(isA<JsonPathException>()),
      );
    });

    test('is compiled once and run in slices of operations, no matter '
        'how many, over a document of 2000 records', () {
      final records = StringBuffer('[');
      for (var i = 0; i < 2000; i++) {
        if (i > 0) {
          records.write(',');
        }
        records.write('{"id":$i,"a":{"b":[$i,{"a":$i}]},"c":"n$i"}');
      }
      records.write(']');
      final doc = tapeOf('$records');
      final path = JsonPath.parse(r'$..a');
      final all = path.select(doc);
      expect(all, hasLength(4000));
      for (final units in [100, 1000, 7777]) {
        final got = <int>[];
        final run = JsonPathRun(path, doc);
        var steps = 0;
        var most = 0;
        while (!run.isDone) {
          final before = run.ops;
          run.step(units, got.add);
          most = most > run.ops - before ? most : run.ops - before;
          steps++;
        }
        expect(got, all, reason: 'units $units');
        // a step ends once its units are spent: at most a node more
        expect(most, lessThanOrEqualTo(units + 4), reason: 'units $units');
        expect(steps, greaterThanOrEqualTo(run.ops ~/ (units + 4)));
        expect(steps, lessThanOrEqualTo(run.ops ~/ units + 2));
      }
      // as a stage of a run, an operation costs jsonPathOpCost units: no
      // step spends more than its units and an operation or so
      const units = 1 << 12;
      final scan = JsonPathScan(path, doc, (_) {});
      final r = run(scan, units);
      expect(r.most, lessThanOrEqualTo(units + 4 * jsonPathOpCost));
      expect(r.total, scan.run.ops * jsonPathOpCost + r.steps);
      expect(
        r.steps,
        greaterThan(
          scan.run.ops * jsonPathOpCost ~/ (units + 4 * jsonPathOpCost),
        ),
      );
      // the same work whatever the slice
      final a = JsonPathRun(path, doc)..step(1 << 40, (_) {});
      final b = JsonPathRun(path, doc);
      while (!b.isDone) {
        b.step(50, (_) {});
      }
      expect(b.ops, a.ops);
      expect(a.ops, lessThan(doc.nodeCount * 2));
    });
  });
}
