// The RFC 9535 compliance test suite, as vendored in jsonpath_cts/: every
// case is run on a tape scanned from bytes and on one made from the Dart
// value, and held to what the suite says. What is not run is listed in
// [unsupported], with the reason.
// The keys of the cases not run are the suite's own names and selectors.
// ignore_for_file: lines_longer_than_80_chars
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_rich/src/json_view/json_path.dart';
import 'package:twk_rich/src/json_view/tape.dart';

/// The cases not run: their name and selector, and why.
const unsupported = <String, String>{
  r'functions, match, regex from the document | $.values[?match(@, $.regex)]':
      _dynamicPattern,
  r"functions, match, arg is a function expression | $.values[?match(@.a, value($..['regex']))]":
      _dynamicPattern,
  r'functions, search, regex from the document | $.values[?search(@, $.regex)]':
      _dynamicPattern,
  r"functions, search, arg is a function expression | $.values[?search(@, value($..['regex']))]":
      _dynamicPattern,
};

const _dynamicPattern =
    'the pattern is read from the document: a regular expression runs in '
    'the guarded worker over the strings of the document, found before the '
    'evaluation, so only a literal pattern can be sent there';

bool _same(Object? a, Object? b) {
  if (a is num && b is num) {
    return a == b;
  }
  if (a is List && b is List) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) {
      return false;
    }
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_same(a[k], b[k])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

void main() {
  final file = File('test/json_view/jsonpath_cts/cts.json');
  final suite = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final cases = (suite['tests']! as List).cast<Map<String, Object?>>();

  test('the suite is the vendored one', () {
    expect(cases, hasLength(738));
  });

  final skipped = <String>[];

  for (final c in cases) {
    final name = c['name']! as String;
    final selector = c['selector']! as String;
    final key = '$name | $selector';
    if (unsupported.containsKey(key)) {
      skipped.add(key);
      continue;
    }
    test(key, () {
      if (c['invalid_selector'] == true) {
        expect(
          () => JsonPath.parse(selector),
          throwsA(isA<JsonPathException>()),
          reason: 'an invalid selector',
        );
        return;
      }
      final JsonPath path;
      try {
        path = JsonPath.parse(selector);
      } on JsonPathException catch (e) {
        fail('refused: $e');
      }
      final document = c['document'];
      final text = jsonEncode(document);
      final tapes = [
        JsonTape.parse(Uint8List.fromList(utf8.encode(text))),
        JsonTape.fromObject(document),
      ];
      for (final tape in tapes) {
        final nodes = path.select(tape);
        final got = [for (final n in nodes) tape.valueOf(n)];
        final alternatives = c.containsKey('result')
            ? [c['result']! as List<Object?>]
            : (c['results']! as List).cast<List<Object?>>();
        expect(
          alternatives.any((r) => _same(r, got)),
          isTrue,
          reason: 'got $got, wanted $alternatives',
        );
      }
    });
  }

  test('what is not run is in the suite, and is all there is', () {
    expect(skipped.toSet(), unsupported.keys.toSet());
    expect(cases.length - skipped.length, 734);
  });
}
