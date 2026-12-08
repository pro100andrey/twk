/// Finding a language: [LanguageRegistry].
library;

import 'languages.dart';
import 'lexer.dart';

/// Languages by what names them: found in one step by name or alias, by
/// the extension or name of a file, or by the program of a shebang line.
///
/// [standard] holds the languages of this package and never changes. To
/// add or replace one, [fork] it and [register] on the fork. A name,
/// extension, file name or interpreter a later registration claims is its
/// own from then on.
///
/// Every language has a number, [idOf], that a lexer's state can carry to
/// name the language it is in; [at] gives the language back.
///
/// Finding the language of a file by its name and then, failing that, its
/// first line:
///
/// ```dart
/// final registry = LanguageRegistry.standard;
/// registry.forFile('lib/main.dart'); // dartLanguage
/// registry.forFile('index.d.ts'); // typescriptLanguage
/// registry.forFile('run', firstLine: '#!/usr/bin/env python3');
/// registry.named('JS'); // javascriptLanguage
/// ```
final class LanguageRegistry {
  LanguageRegistry._(this._mutable);

  /// The languages of this package ([languages]) and [Language.plain]. It
  /// cannot be changed: [register] on it throws.
  static final standard = LanguageRegistry._(true)
    .._register(Language.plain)
    ..registerAll(languages)
    .._mutable = false;

  bool _mutable;

  final _list = <Language>[];
  final _ids = <Language, int>{};
  final _byName = <String, Language>{};
  final _byExtension = <String, Language>{};
  final _byFileName = <String, Language>{};
  final _byInterpreter = <String, Language>{};

  /// A registry of the same languages that can be changed ([register]).
  LanguageRegistry fork() {
    final copy = LanguageRegistry._(true);
    for (final language in _list) {
      copy._register(language);
    }
    return copy;
  }

  /// Every language registered, [Language.plain] first, in order of
  /// registration.
  List<Language> get all => List.unmodifiable(_list);

  /// Adds [language], or replaces the one that has its name; what it is
  /// named, and its extensions, file names and interpreters, are its from
  /// then on. Throws a [StateError] on a registry that cannot be changed.
  void register(Language language) {
    if (!_mutable) {
      throw StateError('this registry cannot be changed: fork() it first');
    }
    _register(language);
  }

  /// Adds every one of [languages] ([register]).
  void registerAll(Iterable<Language> languages) {
    languages.forEach(register);
  }

  void _register(Language language) {
    final existing = _byName[language.name];
    if (existing != null) {
      // the same name is the same language, in the same place
      _ids[language] = _ids.remove(existing)!;
      _list[_ids[language]!] = language;
      _byName.removeWhere((_, l) => identical(l, existing));
      _byExtension.removeWhere((_, l) => identical(l, existing));
      _byFileName.removeWhere((_, l) => identical(l, existing));
      _byInterpreter.removeWhere((_, l) => identical(l, existing));
    } else {
      _ids[language] = _list.length;
      _list.add(language);
    }
    _byName[language.name] = language;
    for (final alias in language.aliases) {
      _byName[alias] = language;
    }
    for (final extension in language.extensions) {
      _byExtension[extension] = language;
    }
    for (final fileName in language.fileNames) {
      _byFileName[fileName] = language;
    }
    for (final interpreter in language.interpreters) {
      _byInterpreter[interpreter] = language;
    }
  }

  /// The number of [language] in this registry, which is what a lexer
  /// state can carry for it; -1 when it is not registered.
  int idOf(Language language) => _ids[language] ?? -1;

  /// The language numbered [id].
  Language at(int id) => _list[id];

  /// The language that is [name] or goes by it, in any case; null when
  /// none does.
  Language? byName(String name) => _byName[_lower(name)];

  /// The language [byName] finds, [Language.plain] when none.
  Language named(String name) => byName(name) ?? Language.plain;

  /// The language of the file [path] (a name, or a path with `/` or `\`),
  /// by its whole name when a language claims it (`Makefile`), else by its
  /// longest extension a language claims (`a.blade.php` is `blade.php`
  /// when there is such a language, else `php`); null when none does.
  Language? byFile(String path) {
    var start = 0;
    for (var i = path.length - 1; i >= 0; i--) {
      final c = path.codeUnitAt(i);
      if (c == 0x2F || c == 0x5C) {
        start = i + 1;
        break;
      }
    }
    final name = _lower(start == 0 ? path : path.substring(start));
    final whole = _byFileName[name];
    if (whole != null) {
      return whole;
    }
    // each extension from the longest: after the first dot (not the one a
    // hidden file starts with), then after the next
    for (
      var dot = name.length > 1 ? name.indexOf('.', 1) : -1;
      dot >= 0;
      dot = name.indexOf('.', dot + 1)
    ) {
      final found = _byExtension[name.substring(dot + 1)];
      if (found != null) {
        return found;
      }
    }
    return null;
  }

  /// The language of a file whose first line is [firstLine], when it is a
  /// shebang line (`#!/bin/sh`, `#!/usr/bin/env -S python3 -u`) naming a
  /// program a language claims, with a version such as `python3.11` read as
  /// `python3` and then `python`; null when it is not.
  Language? byShebang(String firstLine) {
    if (!firstLine.startsWith('#!')) {
      return null;
    }
    final words = firstLine.substring(2).trim().split(RegExp(r'\s+'));
    var i = 0;
    var program = _base(words[i]);
    if (program == 'env') {
      // env's options and assignments come before the program
      for (i = 1; i < words.length; i++) {
        final word = words[i];
        if (!word.startsWith('-') && !word.contains('=')) {
          break;
        }
      }
      if (i >= words.length) {
        return null;
      }
      program = _base(words[i]);
    }
    for (String? name = program; name != null; name = _shorter(name)) {
      final found = _byInterpreter[name];
      if (found != null) {
        return found;
      }
    }
    return null;
  }

  /// The language of the file [path] when given, else of the [firstLine]
  /// when given; [Language.plain] when neither tells.
  Language forFile(String path, {String? firstLine}) =>
      byFile(path) ??
      (firstLine == null ? null : byShebang(firstLine)) ??
      Language.plain;

  static String _base(String path) {
    final slash = path.lastIndexOf('/');
    return _lower(slash < 0 ? path : path.substring(slash + 1));
  }

  // a program name without its last version: `python3.11` is `python3`,
  // `python3` is `python`; null when it has none
  static String? _shorter(String name) {
    var end = name.length;
    while (end > 0 && _isDigit(name.codeUnitAt(end - 1))) {
      end--;
    }
    if (end == name.length || end == 0) {
      return null;
    }
    if (name.codeUnitAt(end - 1) == 0x2E) {
      end--;
    }
    return name.substring(0, end);
  }

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static String _lower(String s) {
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c >= 0x41 && c <= 0x5A) {
        return s.toLowerCase();
      }
    }
    return s;
  }
}
