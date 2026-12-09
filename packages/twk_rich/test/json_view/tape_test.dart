// The structural tape: nodes scanned from UTF-8 in one pass and made from
// Dart values, held to jsonDecode on seeded random documents; keys and
// strings decoded only as asked; the jump table; paths; and the errors of
// text that is no JSON, with where.
import 'dart:convert';
import 'dart:math';

import 'package:test/test.dart';
import 'package:twk_rich/src/json_view/tape.dart';

JsonTape scan(String text) => JsonTape.parse(text);

const _pool = [
  'a',
  'key',
  'é',
  '日本',
  '😀',
  'q"uote',
  r'back\slash',
  'n\nl',
];

/// A random JSON value [depth] levels deep at most; some containers have
/// [wide] entries or more, so that the jump table is used.
Object? randomValue(Random random, int depth, {int wide = 0}) {
  int size() => wide > 0 && random.nextInt(4) == 0
      ? wide + random.nextInt(wide)
      : random.nextInt(5);
  switch (random.nextInt(depth <= 0 ? 6 : 9)) {
    case 0:
      return null;
    case 1:
      return random.nextBool();
    case 2:
      return random.nextInt(2000) - 1000;
    case 3:
      return (random.nextInt(10000) - 5000) / 8;
    case 4 || 5:
      return _pool[random.nextInt(_pool.length)] * (1 + random.nextInt(3));
    case 6 || 7:
      return [
        for (var i = size(); i > 0; i--)
          randomValue(random, depth - 1, wide: wide ~/ 4),
      ];
    default:
      final n = size();
      return {
        for (var i = 0; i < n; i++)
          'k$i${random.nextInt(3) == 0 ? ' é"' : ''}': randomValue(
            random,
            depth - 1,
            wide: wide ~/ 4,
          ),
      };
  }
}

void main() {
  group('scanning', () {
    test('writes two words a node: kinds, depths, parents and skips', () {
      final tape = scan('{"a": [1, "x"], "b": null}');
      // { "a" [ 1 "x" "b" null
      expect(tape.nodeCount, 7);
      expect(tape.kind(0), JsonKind.object);
      expect(tape.isKey(1), isTrue);
      expect(tape.kind(2), JsonKind.array);
      expect(tape.depth(2), 1);
      expect(tape.depth(3), 2);
      expect(tape.parent(3), 2);
      expect(tape.parent(2), 0);
      expect(tape.parent(0), -1);
      expect(tape.end(2), 5);
      expect(tape.end(0), 7);
      expect(tape.childCount(0), 2);
      expect(tape.childCount(2), 2);
      expect(tape.keyText(2), 'a');
      expect(tape.keyText(6), 'b');
      expect(tape.keyText(3), isNull);
      expect(tape.isFlat(2), isTrue);
      expect(tape.isFlat(0), isFalse);
      expect(tape.isLast(6), isTrue);
      expect(tape.isLast(2), isFalse);
      // 8 bytes a node; a container 16 more (count, node, end, parent); 8
      // for each 32 nodes (which are containers, and how many are before)
      expect(tape.byteSize, 7 * 8 + 2 * 16 + 8);
    });

    test('parent, depth and last of every node follow from the subtrees', () {
      final random = Random(11);
      for (var i = 0; i < 100; i++) {
        final tape = scan(jsonEncode(randomValue(random, 5, wide: 300)));
        // the parent by the ranges of the containers, with a stack
        final open = <int>[];
        for (var n = 0; n < tape.nodeCount; n++) {
          while (open.isNotEmpty && tape.end(open.last) <= n) {
            open.removeLast();
          }
          expect(tape.parent(n), open.isEmpty ? -1 : open.last, reason: '$n');
          expect(tape.depth(n), open.length, reason: '$n');
          if (!tape.isKey(n) && n > 0) {
            final p = tape.parent(n);
            expect(tape.isLast(n), tape.end(n) == tape.end(p), reason: '$n');
            expect(tape.inObject(n), tape.isObject(p), reason: '$n');
          }
          if (tape.isContainer(n)) {
            open.add(n);
          }
        }
      }
    });

    test('a text longer than a node can say is still read whole', () {
      final long = 'x' * (1 << 24);
      final tape = scan('{"k":"$long","n":1}');
      expect(tape.textLength(2), 1 << 24);
      expect(tape.stringText(2, null).$1.length, 1 << 24);
      expect(tape.textLength(4), 1);
    });

    test('values come as jsonDecode gives them, on seeded documents', () {
      final random = Random(7);
      for (var i = 0; i < 300; i++) {
        final value = randomValue(random, 5, wide: 300);
        final text = jsonEncode(value);
        final tape = scan(text);
        expect(tape.valueOf(0), jsonDecode(text), reason: 'document $i');
        final again = JsonTape.fromObject(jsonDecode(text));
        expect(again.valueOf(0), jsonDecode(text));
        expect(again.nodeCount, tape.nodeCount);
        for (var n = 0; n < tape.nodeCount; n++) {
          expect(again.kind(n), tape.kind(n));
          expect(again.parent(n), tape.parent(n));
          expect(again.end(n), tape.end(n));
          expect(again.childCount(n), tape.childCount(n));
        }
      }
    });

    test('child(n, k) and indexInParent agree with a walk, with jumps', () {
      final random = Random(11);
      var jumped = 0;
      for (var i = 0; i < 60; i++) {
        final value = randomValue(random, 4, wide: 700);
        final tape = scan(jsonEncode(value));
        for (var n = 0; n < tape.nodeCount; n++) {
          if (!tape.isContainer(n)) {
            continue;
          }
          if (tape.jumpLength(n) > 0) {
            jumped++;
          }
          var c = tape.firstChild(n);
          for (var k = 0; k < tape.childCount(n); k++) {
            expect(tape.child(n, k), c);
            expect(tape.indexInParent(c), k);
            c = tape.nextSibling(c);
          }
          if (tape.childCount(n) > 0) {
            // an object's next entry would start with a key node
            expect(c, tape.end(n) + (tape.isObject(n) ? 1 : 0));
          }
        }
      }
      expect(jumped, greaterThan(0));
    });

    test('keys and strings are decoded as asked, unescaped when they '
        'have escapes, cut by characters', () {
      final tape = scan(
        r'{"k\u00e9\n": "a\"b\\\ud83d\ude00z", "é": "日本語😀x"}',
      );
      expect(tape.keyText(2), 'ké\n');
      expect(tape.hasEscapes(1), isTrue);
      expect(tape.stringText(2, null), (r'a"b\😀z', false));
      expect(tape.keyText(4), 'é');
      expect(tape.hasEscapes(3), isFalse);
      expect(tape.stringText(4, 2), ('日本', true));
      expect(tape.stringText(4, 4), ('日本語😀', true));
      expect(tape.stringText(4, 5), ('日本語😀x', false));
      final escaped = scan(r'"\ud83d\ude00\u00e9x"');
      expect(escaped.stringText(0, 1), ('😀', true));
      expect(escaped.stringText(0, 2), ('😀é', true));
    });

    test('paths are built on demand and resolve back', () {
      final value = {
        'a': [
          1,
          {
            'b c': null,
            'd': [true],
          },
        ],
        '0': 'zero',
      };
      for (final tape in [
        scan(jsonEncode(value)),
        JsonTape.fromObject(value),
      ]) {
        final paths = <String>[];
        for (var n = 0; n < tape.nodeCount; n++) {
          if (tape.isKey(n)) {
            continue;
          }
          final path = tape.pathOf(n);
          paths.add(path);
          expect(tape.resolve(path), n, reason: path);
        }
        expect(paths, [
          r'$',
          r'$.a',
          r'$.a[0]',
          r'$.a[1]',
          r'$.a[1]["b c"]',
          r'$.a[1].d',
          r'$.a[1].d[0]',
          r'$["0"]',
        ]);
        expect(tape.resolve(r'$.a[5]'), -1);
        expect(tape.resolve(r'$.zz'), -1);
        expect(tape.resolve('x.a'), -1);
      }
    });

    test('encode is the indented JSON of the value', () {
      final random = Random(3);
      for (var i = 0; i < 100; i++) {
        final text = jsonEncode(randomValue(random, 4));
        expect(
          scan(text).encode(0),
          const JsonEncoder.withIndent('  ').convert(jsonDecode(text)),
        );
      }
    });
  });

  group('values of Dart objects', () {
    test('a cycle shows as a marker, the value as it was given', () {
      final loop = <String, Object?>{};
      loop['me'] = loop;
      final tape = JsonTape.fromObject(loop);
      expect(tape.kind(2), JsonKind.marker);
      expect(tape.scalarText(2), '<cycle>');
      expect(identical(tape.valueOf(0), loop), isTrue);
    });

    test('keys are ordered with sortKeys, odd keys told apart', () {
      final sorted = JsonTape.fromObject({
        'b': 1,
        'a': 2,
        3: 3,
      }, sortKeys: true);
      expect(
        [
          for (var n = 0; n < sorted.nodeCount; n++)
            if (sorted.isKey(n)) sorted.keyText(n + 1),
        ],
        ['3', 'a', 'b'],
      );
      expect(sorted.pathOf(2), r'$[3]');
      final odd = JsonTape.fromObject({'x': 1, Uri.parse('x'): 2});
      expect(
        [
          for (var n = 0; n < odd.nodeCount; n++)
            if (odd.isKey(n)) odd.keyText(n + 1),
        ],
        ['x', 'x (2)'],
      );
    });
  });

  group('errors', () {
    void fails(String text, String message, int offset) {
      try {
        scan(text);
        fail('$text is JSON');
      } on FormatException catch (error) {
        expect(error.message, message, reason: text);
        expect(error.offset, offset, reason: text);
      }
    }

    test('say what and where, in bytes', () {
      fails('', 'Unexpected end of input', 0);
      fails('{"a": }', 'Unexpected character', 6);
      fails('{\n  "name": twk\n}', 'Unexpected character', 12);
      fails('[1, 2', 'Unexpected end of input', 5);
      fails('[1 2]', 'Unexpected character', 3);
      fails('{"a" 1}', 'Unexpected character', 5);
      fails('{a: 1}', 'Unexpected character', 1);
      fails('"abc', 'Unterminated string', 4);
      fails('"a\nb"', 'Control character in string', 2);
      fails(r'"\x"', 'Invalid escape', 2);
      fails(r'"\u12g4"', 'Invalid unicode escape', 5);
      fails('01', 'Unexpected character', 1);
      fails('-', 'Unexpected end of input', 1);
      fails('1.', 'Unexpected end of input', 2);
      fails('tru', 'Unexpected end of input', 3);
      fails('nul1', 'Unexpected character', 0);
      fails('[1] x', 'Unexpected character', 4);
      fails('[1,]', 'Unexpected character', 3);
    });

    test('a document nested past the cap is refused, at the cap it is '
        'scanned', () {
      final ok = '[' * jsonMaxDepth + ']' * jsonMaxDepth;
      expect(scan(ok).depth(jsonMaxDepth - 1), jsonMaxDepth - 1);
      fails('[' * (jsonMaxDepth + 1), 'Nesting too deep', jsonMaxDepth);
    });
  });
}
