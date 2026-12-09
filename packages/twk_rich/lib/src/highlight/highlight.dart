/// Syntax highlighting of source code by lexers of this package's own, one
/// per language, that tokenize line by line.
///
/// A [Language] ([languages], [languageNamed]) has a [Lexer] that splits a
/// line into tokens of a [TokenKind], starting in the state the line
/// before ended in. A [Highlighter] keeps source and lexes the lines asked
/// for, packed ([LineTokens]), from a checkpoint every few lines, so that an
/// edit costs the lines looked at again. [CodeView] shows source in
/// the styles of the [SyntaxTheme] at its place, with line numbers or
/// without; [dartSourceLines] the source a traceback shows, as Dart.
library;

import 'code_view.dart';
import 'highlighter.dart';
import 'languages.dart';
import 'lexer.dart';
import 'source_lines.dart';
import 'syntax_theme.dart';
import 'token.dart';

export '../source/source.dart';
export 'code_view.dart';
export 'highlighter.dart';
export 'languages.dart';
export 'lexer.dart';
export 'registry.dart';
export 'source_lines.dart';
export 'state_table.dart';
export 'syntax_theme.dart';
export 'token.dart';
export 'word_set.dart' show WordSet;
