/// The languages this package highlights, and finding one by name.
library;

import 'lang/assembly.dart';
import 'lang/bash.dart';
import 'lang/c.dart';
import 'lang/cmake.dart';
import 'lang/csharp.dart';
import 'lang/css.dart';
import 'lang/dart.dart';
import 'lang/diff.dart';
import 'lang/dockerfile.dart';
import 'lang/go.dart';
import 'lang/gomod.dart';
import 'lang/html.dart';
import 'lang/ini.dart';
import 'lang/javascript.dart';
import 'lang/json.dart';
import 'lang/jvm.dart';
import 'lang/linker_script.dart';
import 'lang/lua.dart';
import 'lang/makefile.dart';
import 'lang/markdown.dart';
import 'lang/php.dart';
import 'lang/python.dart';
import 'lang/ruby.dart';
import 'lang/rust.dart';
import 'lang/sql.dart';
import 'lang/swift.dart';
import 'lang/toml.dart';
import 'lang/yaml.dart';
import 'lexer.dart';
import 'registry.dart';

export 'lang/assembly.dart';
export 'lang/bash.dart';
export 'lang/c.dart';
export 'lang/cmake.dart';
export 'lang/csharp.dart';
export 'lang/css.dart' show cssLanguage;
export 'lang/dart.dart';
export 'lang/diff.dart';
export 'lang/dockerfile.dart';
export 'lang/go.dart';
export 'lang/gomod.dart';
export 'lang/html.dart';
export 'lang/ini.dart';
export 'lang/javascript.dart';
export 'lang/json.dart';
export 'lang/jvm.dart';
export 'lang/linker_script.dart';
export 'lang/lua.dart';
export 'lang/makefile.dart';
export 'lang/markdown.dart';
export 'lang/php.dart';
export 'lang/python.dart';
export 'lang/ruby.dart';
export 'lang/rust.dart';
export 'lang/sql.dart';
export 'lang/swift.dart';
export 'lang/toml.dart';
export 'lang/yaml.dart';

/// The languages this package highlights, by name: a language is added
/// here, its file imported and exported above.
const List<Language> languages = [
  assemblyLanguage,
  cLanguage,
  cppLanguage,
  csharpLanguage,
  groovyLanguage,
  javaLanguage,
  kotlinLanguage,
  luaLanguage,
  phpLanguage,
  rubyLanguage,
  swiftLanguage,
  bashLanguage,
  cmakeLanguage,
  cssLanguage,
  dartLanguage,
  diffLanguage,
  dockerfileLanguage,
  goLanguage,
  gomodLanguage,
  htmlLanguage,
  iniLanguage,
  dotenvLanguage,
  javascriptLanguage,
  jsonLanguage,
  linkerScriptLanguage,
  makefileLanguage,
  markdownLanguage,
  pythonLanguage,
  rustLanguage,
  sqlLanguage,
  tomlLanguage,
  typescriptLanguage,
  yamlLanguage,
];

/// The language that is [name] or goes by it, in any case, such as the
/// language of a Markdown code fence; [Language.plain] when none does.
/// Looked up in one step in [LanguageRegistry.standard], or in [among] when
/// given, a list searched in turn.
Language languageNamed(String name, {List<Language>? among}) {
  if (among == null) {
    return LanguageRegistry.standard.named(name);
  }
  for (final language in among) {
    if (language.isNamed(name)) {
      return language;
    }
  }
  return Language.plain;
}
