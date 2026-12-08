/// The one place the oracle and invariants tests meet the lexers: what a
/// language is, how a source is lexed, and what a token is. When the lexer
/// API changes, this file changes and the tests do not.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:twk_rich/twk_rich.dart';

export 'package:twk_rich/twk_rich.dart' show Language, StateId, TokenKind;

// the states of everything lexed here are made in one table, so they
// compare across calls
final _states = StateTable();

/// Every language the package highlights, as the tests hold them to the
/// invariants.
List<Language> get oracleLanguages => languages;

/// The Dart language, which the oracle holds to the SDK's scanner.
Language get dartOracleLanguage => dartLanguage;

/// A token of a lexed line: its kind over start to end of the line.
typedef Run = ({TokenKind kind, int start, int end});

/// One lexed line: its [text], where it starts in the source ([offset]), the
/// state it started and ended in, and its tokens as [runs].
final class LexedLine {
  /// A lexed line.
  LexedLine(this.text, this.offset, this.startState, this.endState, this.runs);

  /// The line, without its line break.
  final String text;

  /// Where the line starts in the source.
  final int offset;

  /// The state the line was lexed from.
  final StateId startState;

  /// The state the line ended in.
  final StateId endState;

  /// The line's tokens, in order, with positions inside the line.
  final List<Run> runs;
}

/// The lines of [source], as the highlighter splits them, with their
/// offsets.
List<(String, int)> splitSource(String source) {
  final lines = <(String, int)>[];
  var offset = 0;
  for (final raw in source.split('\n')) {
    final text = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    lines.add((text, offset));
    offset += raw.length + 1;
  }
  return lines;
}

/// Lexes one [line] of [language] from [state]: the line's runs and the
/// state it ends in.
(List<Run>, StateId) lexOne(Language language, String line, StateId state) {
  final scanner = TokenScanner(line, _states);
  final end = language.lexer.lexLine(scanner, state);
  final runs = <Run>[];
  var at = 0;
  for (final token in scanner.tokens()) {
    runs.add((kind: token.kind, start: at, end: at + token.text.length));
    at += token.text.length;
  }
  // what is past maxTokenizedLineLength is not lexed: plain
  if (at < line.length) {
    if (runs.isNotEmpty && runs.last.kind == TokenKind.plain) {
      runs.last = (
        kind: TokenKind.plain,
        start: runs.last.start,
        end: line.length,
      );
    } else {
      runs.add((kind: TokenKind.plain, start: at, end: line.length));
    }
  }
  return (runs, end);
}

/// Lexes [lines] of [language], each from the state the line before ended
/// in, starting at [from] in [state] (the start of the source by default).
List<LexedLine> lexLines(
  Language language,
  List<(String, int)> lines, {
  int from = 0,
  StateId state = StateId.root,
}) {
  final out = <LexedLine>[];
  var current = state;
  for (var i = from; i < lines.length; i++) {
    final (text, offset) = lines[i];
    final (runs, end) = lexOne(language, text, current);
    out.add(LexedLine(text, offset, current, end, runs));
    current = end;
  }
  return out;
}

/// [source] lexed straight through.
List<LexedLine> lexSource(Language language, String source) =>
    lexLines(language, splitSource(source));

/// What [language] gives a [Highlighter] over [source] after the lines
/// [start] to [end] were replaced by [replacement], as texts and token
/// kinds per line.
List<String> incrementalTokens(
  Language language,
  String source,
  int start,
  int end,
  List<String> replacement,
) {
  final h = Highlighter(language, source)
    ..replaceLines(start, end, replacement);
  return renderTokens(h);
}

/// What a [Highlighter] of [language] gives over [lines], as texts and token
/// kinds per line.
List<String> freshTokens(Language language, List<String> lines) =>
    renderTokens(Highlighter(language)..replaceLines(0, 1, lines));

/// Every line of [h] written as its tokens, after its checkpoints are all
/// known: a line far past them is lexed from a guess until they are.
List<String> renderTokens(Highlighter h) {
  h.catchUp(1 << 40);
  return [for (var i = 0; i < h.lineCount; i++) h.tokens(i).join(' ')];
}

/// The lines of [source] a [Highlighter] splits.
List<String> sourceLines(String source) => Highlighter.splitLines(source);

/// The repository's root: the directory above `packages/`, found from the
/// package's own library, not from the working directory.
final String repoRoot = p.normalize(
  p.join(
    p.dirname(
      p.dirname(
        Isolate.resolvePackageUriSync(
          Uri.parse('package:twk_rich/twk_rich.dart'),
        )!.toFilePath(),
      ),
    ),
    '../..',
  ),
);

/// Every file git tracks whose path ends with [suffix], absolute.
List<String> repoFiles(String suffix) {
  final result = Process.runSync('git', [
    'ls-files',
    '-z',
    '*$suffix',
  ], workingDirectory: repoRoot);
  if (result.exitCode != 0) {
    throw StateError('git ls-files: ${result.stderr}');
  }
  return [
    for (final f in '${result.stdout}'.split('\x00'))
      if (f.isNotEmpty && File(p.join(repoRoot, f)).existsSync())
        p.join(repoRoot, f),
  ];
}
