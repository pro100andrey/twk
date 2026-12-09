/// Every lexer on every file of its language in this repository, and on
/// what no repository holds: noise, and files cut off in the middle.
/// Ported from bloom's `code_highlight`.
///
/// A source is lexed a line at a time; what must hold of it, whatever it is:
/// the tokens of a line are in order, apart, inside it, give its text back,
/// and are none empty nor two of a kind in a row; lexing is deterministic,
/// resuming from the state a line starts in gives what lexing straight
/// through gave, and an edit through a `Highlighter` gives what a fresh one
/// over the edited text gives. That every lexer terminates is a test that
/// ends.
@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'adapter.dart';

/// The files of each language, by what their path ends with.
const _suffixes = <String, List<String>>{
  'dart': ['.dart'],
  'json': ['.json', '.arb'],
  'yaml': ['.yaml', '.yml'],
  'bash': ['.sh'],
  'python': ['.py'],
  'rust': ['.rs'],
  'toml': ['.toml'],
  'sql': ['.sql'],
  'gomod': ['go.mod', 'go.work', 'go.sum'],
  'ld': ['.ld', '.lds'],
  'cmake': ['.cmake', 'CMakeLists.txt'],
  'dockerfile': ['Dockerfile', '.dockerfile'],
  'makefile': ['.mk', 'Makefile'],
  'ini': ['.ini', '.cfg', '.editorconfig', '.gitignore'],
  'dotenv': ['.env'],
  'javascript': ['.js', '.mjs', '.cjs', '.jsx'],
  'typescript': ['.ts', '.mts', '.cts', '.tsx'],
  'go': ['.go'],
  'diff': ['.diff', '.patch'],
  'css': ['.css'],
  'html': ['.html', '.htm', '.xml', '.svg'],
  'markdown': ['.md'],
  'c': ['.c'],
  'cpp': ['.cpp', '.cc', '.hpp', '.h'],
  'csharp': ['.cs'],
  'java': ['.java'],
  'kotlin': ['.kt', '.kts'],
  'groovy': ['.groovy', '.gradle'],
  'swift': ['.swift'],
  'ruby': ['.rb', '.rake', '.gemspec', 'Gemfile', 'Rakefile'],
  'php': ['.php'],
  'lua': ['.lua'],
  'assembly': ['.s', '.asm'],
};

/// Characters every language gives a meaning to, and some it does not,
/// weighted towards the ones that open and close things.
const _alphabet =
    'aZ_09 \t\n\r\n\'"`\$\\{}[]()#:-*/<>|&;=@!?.,~%^+rfbu#!---``` '
    '<<EOF\n\${"""\'\'\'/*//**/<!--';

/// What is wrong with [source] lexed as [language], or null; the edits
/// through a highlighter are tried too unless [edits] is false.
String? brokenInvariant(
  Language language,
  String source, {
  bool edits = true,
}) {
  final lines = splitSource(source);
  final lexed = lexLines(language, lines);
  for (var i = 0; i < lexed.length; i++) {
    final line = lexed[i];
    var at = 0;
    TokenKind? last;
    for (final run in line.runs) {
      if (run.start < at) {
        return 'line ${i + 1}: runs overlap or go backwards at ${run.start}';
      }
      if (run.start > at) {
        return 'line ${i + 1}: a gap before ${run.start}';
      }
      if (run.end <= run.start) {
        return 'line ${i + 1}: an empty run at ${run.start}';
      }
      if (run.end > line.text.length) {
        return "line ${i + 1}: a run ends at ${run.end}, past the line's "
            '${line.text.length}';
      }
      if (run.kind == last) {
        return 'line ${i + 1}: two runs of ${run.kind.name} in a row at '
            '${run.start}';
      }
      last = run.kind;
      at = run.end;
    }
    if (at != line.text.length) {
      return 'line ${i + 1}: the runs end at $at, the line at '
          '${line.text.length}';
    }
    // pure: the same line from the same state again
    final (again, state) = lexOne(language, line.text, line.startState);
    if (state != line.endState || '$again' != '${line.runs}') {
      return 'line ${i + 1}: lexed twice from the same state, two answers';
    }
  }
  return _resumeDiffers(language, lines, lexed) ??
      (edits ? _editDiffers(language, source) : null);
}

/// Lexing from the middle, in the state the straight pass had there, must
/// give the straight pass's lines.
String? _resumeDiffers(
  Language language,
  List<(String, int)> lines,
  List<LexedLine> straight,
) {
  if (lines.length < 2) {
    return null;
  }
  final random = Random(lines.length * 31 + lines.first.$1.length);
  for (var n = 0; n < 3; n++) {
    final from = random.nextInt(lines.length);
    final resumed = lexLines(
      language,
      lines,
      from: from,
      state: straight[from].startState,
    );
    for (var i = 0; i < resumed.length; i++) {
      final a = resumed[i];
      final b = straight[from + i];
      if (a.endState != b.endState || '${a.runs}' != '${b.runs}') {
        return 'resumed at line ${from + 1}, line ${from + i + 1} differs';
      }
    }
  }
  return null;
}

/// An edit through a `Highlighter` — a few lines replaced by themselves
/// reversed, or dropped — must give what a fresh `Highlighter` over the
/// edited text gives.
String? _editDiffers(Language language, String source) {
  final text = sourceLines(source);
  if (text.length < 3) {
    return null;
  }
  final random = Random(text.length * 17 + text.first.length);
  for (var n = 0; n < 2; n++) {
    final start = random.nextInt(text.length);
    final end = min(text.length, start + random.nextInt(4));
    final replacement = n == 0
        ? text.sublist(start, end).reversed.toList()
        : <String>[];
    final edited = [
      ...text.sublist(0, start),
      ...replacement,
      ...text.sublist(end),
    ];
    final got = incrementalTokens(language, source, start, end, replacement);
    final want = freshTokens(language, edited);
    if ('$got' != '$want') {
      return 'lines $start..$end replaced: the edited highlighter differs '
          'from a fresh one';
    }
  }
  return null;
}

/// The files of [language]: those of the repository with one of [suffixes],
/// and the package's own sample of it, which holds the languages the
/// repository has no file of.
List<String> _files(Language language, List<String> suffixes) => [
  for (final e in suffixes) ...repoFiles(e),
  p.join(
    repoRoot,
    'packages/twk_rich/test/highlight/samples/${language.name}.txt',
  ),
];

void main() {
  test('every language is held to them', () {
    expect(
      {for (final l in oracleLanguages) l.name},
      _suffixes.keys.toSet(),
      reason: 'a language added to the package is added to _suffixes',
    );
  });

  for (final language in oracleLanguages) {
    final suffixes = _suffixes[language.name] ?? const [];
    group(language.name, () {
      test('every file of the repository keeps the invariants', () {
        final files = _files(language, suffixes);
        expect(files, isNotEmpty, reason: language.name);
        final wrong = <String>[];
        for (final file in files) {
          final w = brokenInvariant(
            language,
            File(file).readAsStringSync(),
            edits: false,
          );
          if (w != null) {
            wrong.add('${p.relative(file, from: repoRoot)}: $w');
          }
        }
        expect(wrong, isEmpty, reason: wrong.take(10).join('\n'));
      });

      test('noise keeps them too, and ends', () {
        final random = Random(language.name.hashCode & 0xFFFF);
        for (var n = 0; n < 3000; n++) {
          final length = random.nextInt(160);
          final source = String.fromCharCodes([
            for (var k = 0; k < length; k++)
              _alphabet.codeUnitAt(random.nextInt(_alphabet.length)),
          ]);
          final w = brokenInvariant(language, source);
          expect(w, isNull, reason: '${w ?? ''}\nsource: ${source.codeUnits}');
        }
      });

      test('a file cut off anywhere keeps them too', () {
        final files = _files(language, suffixes)..sort();
        final random = Random((language.name.hashCode & 0xFFFF) + 100);
        for (final file in files.take(40)) {
          final source = File(file).readAsStringSync();
          for (var n = 0; n < 25 && source.isNotEmpty; n++) {
            final cut = source.substring(0, random.nextInt(source.length));
            final w = brokenInvariant(language, cut);
            expect(
              w,
              isNull,
              reason:
                  '${p.relative(file, from: repoRoot)} cut at '
                  '${cut.length}: $w',
            );
          }
        }
      });
    });
  }
}
