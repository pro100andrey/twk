/// A directory made to hold given files, written in place.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// Makes [out] hold [files], by their paths under it, and nothing else:
/// each file is written only where it differs, and only the files no
/// entry of [files] names are removed after, with the directories they
/// leave empty. Other checks read [out] while the gates run this beside
/// them under `-j`, so none may be missing meanwhile, as they were when
/// the directory was deleted first. Returns the paths it wrote or removed.
List<String> syncTree(Directory out, Map<String, String> files) {
  final changed = <String>[];
  final kept = <String>{};
  for (final MapEntry(key: path, value: text) in files.entries) {
    final file = File(p.join(out.path, path));
    kept.add(p.normalize(file.absolute.path));
    if (file.existsSync() && file.readAsStringSync() == text) {
      continue;
    }
    file
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    changed.add(path);
  }
  final all = out.existsSync()
      ? out.listSync(recursive: true)
      : const <FileSystemEntity>[];
  for (final file in all.whereType<File>()) {
    if (!kept.contains(p.normalize(file.absolute.path))) {
      file.deleteSync();
      changed.add(p.relative(file.path, from: out.path));
    }
  }
  // the deepest first, so that a directory emptied by its own is too
  for (final dir in all.whereType<Directory>().toList().reversed) {
    if (dir.existsSync() && dir.listSync().isEmpty) {
      dir.deleteSync();
    }
  }
  return changed;
}
