// The widget's layers (packages/twk_web/DESIGN.md): each library of
// lib/src/terminal imports its own layer and the ones below it only, and the
// first four import neither dart:js_interop, package:web nor dart:io, so
// that they run on the VM. The emulator (layer 0, twk_term) is reached
// through package:twk_term/emulator.dart alone.
import 'dart:io';

import 'package:test/test.dart';

/// The layers, lowest first, by their paths under lib/src/terminal.
const _layers = <(String, List<String>)>[
  ('model', ['model/']),
  ('input', ['input/']),
  ('ports', ['ports.dart']),
  ('answers', ['answers.dart']),
  ('render', ['render/']),
  ('web', ['web/', 'dom/', 'web_input/']),
  ('facade', ['facade.dart', 'headless.dart']),
];

/// The layers that must run on the VM.
const _pure = {'model', 'input', 'ports', 'answers', 'render'};

/// The packages a library of the terminal may import, each by what it is
/// allowed to import of it.
const _packageUris = {
  'package:twk_term/emulator.dart',
  'package:twk_core/twk_core.dart',
};

const _allowedDart = {'dart:async', 'dart:typed_data', 'dart:math'};

int? _layerOf(String path) {
  for (var i = 0; i < _layers.length; i++) {
    for (final prefix in _layers[i].$2) {
      if (prefix.endsWith('/') ? path.startsWith(prefix) : path == prefix) {
        return i;
      }
    }
  }
  return null;
}

/// The libraries under lib/src/terminal, by path relative to it, and the
/// URIs each imports or exports.
Map<String, List<String>> _directives() {
  final root = Directory('lib/src/terminal');
  final directive = RegExp(
    r"^(?:import|export)\s+'([^']+)'",
    multiLine: true,
  );
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.dart'))
        file.uri.pathSegments
            .skipWhile((s) => s != 'terminal')
            .skip(1)
            .join('/'): [
          for (final m in directive.allMatches(file.readAsStringSync())) m[1]!,
        ],
  };
}

void main() {
  final all = _directives();

  test('every library of the terminal is in a layer', () {
    expect(
      [
        for (final path in all.keys)
          if (_layerOf(path) == null) path,
      ],
      isEmpty,
      reason: 'add it to a layer in test/terminal/layers_test.dart',
    );
  });

  test('a library imports its own layer and the ones below', () {
    final bad = <String>[];
    all.forEach((path, uris) {
      final layer = _layerOf(path);
      if (layer == null) {
        return;
      }
      final dir = Uri.parse(path);
      for (final uri in uris) {
        if (uri.contains(':')) {
          continue;
        }
        final target = dir.resolve(uri).path;
        final to = _layerOf(target);
        if (to == null) {
          bad.add('$path imports $uri, which is outside the terminal');
        } else if (to > layer) {
          bad.add(
            '$path (${_layers[layer].$1}) imports $target '
            '(${_layers[to].$1}), a layer above',
          );
        }
      }
    });
    expect(bad, isEmpty);
  });

  test('the model, the input and the ports are pure Dart', () {
    final bad = <String>[];
    all.forEach((path, uris) {
      final layer = _layerOf(path);
      if (layer == null || !_pure.contains(_layers[layer].$1)) {
        return;
      }
      for (final uri in uris) {
        if (uri.startsWith('dart:') && !_allowedDart.contains(uri)) {
          bad.add('$path imports $uri');
        } else if (uri.startsWith('package:') && !_packageUris.contains(uri)) {
          bad.add('$path imports $uri');
        }
      }
    });
    expect(bad, isEmpty, reason: 'no dart:js_interop, package:web or dart:io');
  });

  test('the emulator is reached through the emulator-only library', () {
    final bad = [
      for (final MapEntry(:key, :value) in all.entries)
        for (final uri in value)
          if (uri.startsWith('package:twk_term/') &&
              uri != 'package:twk_term/emulator.dart')
            '$key imports $uri',
    ];
    expect(bad, isEmpty);
  });
}
