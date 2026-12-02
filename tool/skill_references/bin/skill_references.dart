// Writes skills/twk/references/ from doc/widgets/ and doc/guides/.
//
//   dart run tool/skill_references/bin/skill_references.dart
//   dart run tool/xtask.dart skill-references
//
// Files of the references that the catalog no longer gives are deleted, the
// others written only where they changed. The
// xtask task fails where this changed a file.
import 'dart:io';

import 'package:twk_doc_snippets/packages.dart' show findRoot;
import 'package:twk_skill_references/skill_references.dart';
import 'package:twk_skill_references/sync_tree.dart';

void main() {
  final root = findRoot();
  final Map<String, String> files;
  try {
    files = buildReferences(
      docWidgets: _read(Directory('$root/doc/widgets')),
      docGuides: _read(Directory('$root/doc/guides')),
    );
  } on ReferenceError catch (e) {
    stderr.writeln(e);
    exitCode = 1;
    return;
  }
  final out = Directory('$root/skills/twk/references');
  // in place: the suites that read these run beside this under `-j`
  syncTree(out, files);
  var total = 0;
  for (final key in files.keys) {
    final size = File('${out.path}/$key').lengthSync();
    total += size;
    stdout.writeln('${(size / 1024).toStringAsFixed(1).padLeft(6)} KB  $key');
  }
  stdout.writeln(
    '${(total / 1024).toStringAsFixed(1).padLeft(6)} KB  ${files.length} files',
  );
}

/// The Markdown files under [dir] by their path under it.
Map<String, String> _read(Directory dir) => {
  for (final e in dir.listSync(recursive: true).whereType<File>())
    if (e.path.endsWith('.md'))
      e.path.substring(dir.path.length + 1): e.readAsStringSync(),
};
