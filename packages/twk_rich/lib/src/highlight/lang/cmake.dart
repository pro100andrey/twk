/// CMake.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';
import 'put.dart';

/// CMake: commands (keywords where they are CMake's, in any case), the name
/// the defining ones (`set`, `function`, `add_library` …) take first as a
/// key, quoted arguments with their escapes and references, bracket
/// arguments (`[==[ … ]==]`), unquoted ones (the upper case words of the
/// language keywords, `ON` and `OFF` constants, digits and dots numbers),
/// `${VAR}`, `$ENV{VAR}`, `$CACHE{VAR}`, `@VAR@` and generator expressions
/// (`$<…>`) as variables, and comments, `#` to the end of the line or
/// `#[==[ … ]==]`. A command's arguments, a quoted argument, and a bracket
/// argument or comment go on across lines.
const cmakeLanguage = Language(
  name: 'cmake',
  extensions: ['cmake'],
  fileNames: ['cmakelists.txt'],
  lexer: _CMakeLexer(),
);

// The modes of the frames of the state: the arguments of a command, its
// flags how many parentheses are open and the bits below; a quoted
// argument, a bracket argument and a bracket comment, the last two with the
// `=`s of their brackets as the flags, each above the arguments they are
// in, if any.
const _arguments = 0;
const _quotedArgument = 1;
const _bracketString = 2;
const _bracketComment = 3;

/// Flag of the arguments: the command's first argument is a name it defines.
const int _defines = 1 << 16;

/// Flag of the arguments: an argument has been read.
const int _started = 1 << 17;

const _depthMask = 0xFFFF;

/// The most `=` a bracket has to be taken as one: its end is searched for
/// by its length.
const _maxLevel = 256;

/// How far a reference is looked for the end of: a longer one is not
/// taken, so that unclosed ones are not read to the end of a line each.
const _reach = 1024;

const _hash = 0x23;
const _dollar = 0x24;
const _at = 0x40;
const _backslash = 0x5C;
const _openBracket = 0x5B;
const _equals = 0x3D;
const _openParen = 0x28;
const _closeParen = 0x29;
const _openBrace = 0x7B;
const _closeBrace = 0x7D;
const _less = 0x3C;
const _greater = 0x3E;
const _doubleQuote = 0x22;
const _dot = 0x2E;

final _commands = WordSet(
  [
    'if',
    'elseif',
    'else',
    'endif',
    'foreach',
    'endforeach',
    'while',
    'endwhile',
    'function',
    'endfunction',
    'macro',
    'endmacro',
    'block',
    'endblock',
    'return',
    'break',
    'continue',
    'add_compile_definitions',
    'add_compile_options',
    'add_custom_command',
    'add_custom_target',
    'add_definitions',
    'add_dependencies',
    'add_executable',
    'add_library',
    'add_link_options',
    'add_subdirectory',
    'add_test',
    'aux_source_directory',
    'build_command',
    'cmake_dependent_option',
    'cmake_language',
    'cmake_minimum_required',
    'cmake_parse_arguments',
    'cmake_path',
    'cmake_policy',
    'configure_file',
    'define_property',
    'enable_language',
    'enable_testing',
    'execute_process',
    'export',
    'file',
    'find_dependency',
    'find_file',
    'find_library',
    'find_package',
    'find_path',
    'find_program',
    'get_cmake_property',
    'get_directory_property',
    'get_filename_component',
    'get_property',
    'get_source_file_property',
    'get_target_property',
    'get_test_property',
    'include',
    'include_directories',
    'include_guard',
    'install',
    'link_directories',
    'link_libraries',
    'list',
    'mark_as_advanced',
    'math',
    'message',
    'option',
    'project',
    'separate_arguments',
    'set',
    'set_directory_properties',
    'set_property',
    'set_source_files_properties',
    'set_target_properties',
    'set_tests_properties',
    'site_name',
    'source_group',
    'string',
    'target_compile_definitions',
    'target_compile_features',
    'target_compile_options',
    'target_include_directories',
    'target_link_directories',
    'target_link_libraries',
    'target_link_options',
    'target_precompile_headers',
    'target_sources',
    'try_compile',
    'try_run',
    'unset',
    'variable_watch',
  ],
  caseless: true,
);

final _definers = WordSet(
  [
    'set',
    'unset',
    'option',
    'cmake_dependent_option',
    'project',
    'function',
    'macro',
    'foreach',
    'add_library',
    'add_executable',
    'add_custom_target',
    'find_library',
    'find_path',
    'find_program',
    'find_file',
    'get_filename_component',
    'get_target_property',
    'try_compile',
  ],
  caseless: true,
);

final _words = WordSet(
  [
    'AND',
    'OR',
    'NOT',
    'EQUAL',
    'LESS',
    'GREATER',
    'LESS_EQUAL',
    'GREATER_EQUAL',
    'STREQUAL',
    'STRLESS',
    'STRGREATER',
    'VERSION_LESS',
    'VERSION_GREATER',
    'VERSION_EQUAL',
    'VERSION_LESS_EQUAL',
    'VERSION_GREATER_EQUAL',
    'MATCHES',
    'DEFINED',
    'EXISTS',
    'IS_DIRECTORY',
    'IS_ABSOLUTE',
    'IN_LIST',
    'COMMAND',
    'TARGET',
    'POLICY',
    'TEST',
    'PUBLIC',
    'PRIVATE',
    'INTERFACE',
    'STATIC',
    'SHARED',
    'MODULE',
    'OBJECT',
    'ALIAS',
    'IMPORTED',
    'GLOBAL',
    'EXCLUDE_FROM_ALL',
    'REQUIRED',
    'QUIET',
    'COMPONENTS',
    'OPTIONAL_COMPONENTS',
    'CONFIG',
    'NO_MODULE',
    'EXACT',
    'PATHS',
    'HINTS',
    'NAMES',
    'PATH_SUFFIXES',
    'DEPENDS',
    'COMMENT',
    'WORKING_DIRECTORY',
    'VERBATIM',
    'BYPRODUCTS',
    'OUTPUT',
    'PRE_BUILD',
    'PRE_LINK',
    'POST_BUILD',
    'APPEND',
    'PROPERTIES',
    'PROPERTY',
    'CACHE',
    'INTERNAL',
    'FORCE',
    'PARENT_SCOPE',
    'BOOL',
    'STRING',
    'FILEPATH',
    'PATH',
    'VERSION',
    'LANGUAGES',
    'DESCRIPTION',
    'HOMEPAGE_URL',
    'RANGE',
    'IN',
    'ITEMS',
    'LISTS',
    'DIRECTORY',
    'FILES',
    'TARGETS',
    'DESTINATION',
    'RUNTIME',
    'LIBRARY',
    'ARCHIVE',
    'PERMISSIONS',
    'NAMESPACE',
    'REGEX',
    'REPLACE',
    'GLOB',
    'GLOB_RECURSE',
    'RELATIVE',
    'CONFIGURE_DEPENDS',
    'READ',
    'WRITE',
    'STATUS',
    'FATAL_ERROR',
    'SEND_ERROR',
    'WARNING',
    'AUTHOR_WARNING',
    'DEPRECATION',
    'NOTICE',
    'VERBOSE',
    'DEBUG',
    'TRACE',
    'CHECK_START',
    'CHECK_PASS',
    'CHECK_FAIL',
    'FATAL',
    'WIN32',
    'APPLE',
    'UNIX',
    'MSVC',
    'ENV',
    'REMOVE_ITEM',
    'REMOVE_DUPLICATES',
    'APPEND_STRING',
    'SOURCES',
    'COMPILE_DEFINITIONS',
    'COMPILE_OPTIONS',
    'LINK_LIBRARIES',
    'INCLUDE_DIRECTORIES',
    'TOUPPER',
    'TOLOWER',
    'LENGTH',
    'SUBSTRING',
    'STRIP',
    'FIND',
    'JOIN',
    'TRANSFORM',
    'SORT',
    'GET',
    'INSERT',
  ],
);

/// `ON`, `OFF`, `TRUE`, `FALSE`, `YES` and `NO`, in any case.
final _constants = WordSet.split('on off true false yes no', caseless: true);

final class _CMakeLexer extends Lexer {
  const _CMakeLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    final line = _Line(s);
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _arguments => line.arguments(frame!),
        _quotedArgument => line.quotedRest(frame!),
        _bracketString || _bracketComment => line.bracketRest(frame!),
        _ => line.top(),
      };
    }
    return s.states.idOf(frame);
  }
}

final class _Line {
  _Line(this.s);

  final TokenScanner s;

  /// The frame of arguments with [depth] parentheses open.
  LexStateNode _args(int depth, bool defines, bool started) => s.states.node(
    _arguments,
    flags:
        (depth > _depthMask ? _depthMask : depth) |
        (defines ? _defines : 0) |
        (started ? _started : 0),
  );

  /// The number of `=` of the bracket that opens at [at], `[[` being 0 and
  /// `[==[` 2; -1 where none opens there.
  int _bracketLevel(int at) {
    final line = s.line;
    if (at >= line.length || line.codeUnitAt(at) != _openBracket) {
      return -1;
    }
    final j = s.endWhile((c) => c == _equals, at + 1);
    return j < line.length &&
            line.codeUnitAt(j) == _openBracket &&
            j - at - 1 <= _maxLevel
        ? j - at - 1
        : -1;
  }

  /// The position past the close of a bracket of [level], found from
  /// [from]; -1 where the line holds none.
  int _bracketClose(int from, int level) {
    final close = ']${'=' * level}]';
    final found = s.line.indexOf(close, from);
    return found < 0 ? -1 : found + close.length;
  }

  /// Between commands: a comment, or a name that may open a command.
  LexStateNode? top() {
    final c = s.current;
    if (c == _hash) {
      final open = _comment();
      return open < 0 ? null : s.states.node(_bracketComment, flags: open);
    }
    if (TokenScanner.isIdentifierStart(c)) {
      return _command();
    }
    s.emitLength(TokenKind.plain, 1);
    return null;
  }

  /// The `#` comment at the position, a bracket one or to the line's end;
  /// -1 when it ends on the line, else the level of the bracket comment
  /// that goes on.
  int _comment() {
    final level = _bracketLevel(s.pos + 1);
    if (level < 0) {
      s.emitRest(TokenKind.comment);
      return -1;
    }
    final close = _bracketClose(s.pos + level + 3, level);
    s.emit(TokenKind.comment, close < 0 ? s.line.length : close);
    return close < 0 ? level : -1;
  }

  /// A command at the position: its name and, where `(` follows, the frame
  /// of its arguments.
  LexStateNode? _command() {
    final line = s.line;
    final start = s.pos;
    final nameEnd = s.endWhile(TokenScanner.isIdentifierPart);
    final j = s.endWhile(TokenScanner.isBlank, nameEnd);
    if (j >= line.length || line.codeUnitAt(j) != _openParen) {
      s.emit(TokenKind.plain, nameEnd);
      return null;
    }
    if (_commands.has(line, start, nameEnd)) {
      s.emit(TokenKind.keyword, nameEnd);
    }
    s.emit(TokenKind.plain, j + 1);
    return _args(1, _definers.has(line, start, nameEnd), false);
  }

  /// The arguments of [frame], to the `)` that closes the command, a
  /// multi-line argument, or the end of the line; the frame it leaves.
  LexStateNode? arguments(LexStateNode frame) {
    var depth = frame.flags & _depthMask;
    final defines = frame.flags & _defines != 0;
    var started = frame.flags & _started != 0;
    while (!s.atEnd) {
      final c = s.current;
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (c == _hash) {
        final open = _comment();
        if (open >= 0) {
          return s.states.node(
            _bracketComment,
            flags: open,
            parent: _args(depth, defines, started),
          );
        }
      } else if (c == _openParen) {
        depth++;
        s.emitLength(TokenKind.plain, 1);
      } else if (c == _closeParen) {
        s.emitLength(TokenKind.plain, 1);
        if (--depth == 0) {
          return null;
        }
      } else if (c == _doubleQuote) {
        started = true;
        if (!_quoted(continuing: false)) {
          return s.states.node(
            _quotedArgument,
            parent: _args(depth, defines, started),
          );
        }
      } else if (_bracketLevel(s.pos) >= 0) {
        final level = _bracketLevel(s.pos);
        started = true;
        final close = _bracketClose(s.pos + level + 2, level);
        s.emit(TokenKind.string, close < 0 ? s.line.length : close);
        if (close < 0) {
          return s.states.node(
            _bracketString,
            flags: level,
            parent: _args(depth, defines, started),
          );
        }
      } else {
        _unquoted(defines && !started);
        started = true;
      }
    }
    return _args(depth, defines, started);
  }

  /// The rest of the quoted argument of [frame], that went on over lines.
  LexStateNode? quotedRest(LexStateNode frame) =>
      _quoted(continuing: true) ? frame.parent : frame;

  /// The rest of the bracket argument or comment of [frame].
  LexStateNode? bracketRest(LexStateNode frame) {
    final close = _bracketClose(s.pos, frame.flags);
    s.emit(
      frame.mode == _bracketComment ? TokenKind.comment : TokenKind.string,
      close < 0 ? s.line.length : close,
    );
    return close < 0 ? frame : frame.parent;
  }

  /// A quoted argument at the position, or its rest when [continuing]: to
  /// the closing quote, with its escapes and references; whether it closed
  /// on the line.
  bool _quoted({required bool continuing}) {
    final line = s.line;
    var j = continuing ? s.pos : s.pos + 1;
    while (j < line.length) {
      final c = line.codeUnitAt(j);
      if (c == _doubleQuote) {
        s.emit(TokenKind.string, j + 1);
        return true;
      }
      if (c == _backslash) {
        s.emit(TokenKind.string, j);
        j = s.characterEnd(j + 1);
        s.emit(TokenKind.escape, j);
        continue;
      }
      final stop = c == _dollar || c == _at ? _referenceEnd(j) : j + 1;
      if (stop > j + 1) {
        s
          ..emit(TokenKind.string, j)
          ..emit(TokenKind.variable, stop);
      }
      j = stop;
    }
    s.emit(TokenKind.string, line.length);
    return false;
  }

  /// An unquoted argument at the position. A word with no reference in it is
  /// classified whole; of one that has any, the references are drawn.
  void _unquoted(bool defines) {
    final line = s.line;
    final start = s.pos;
    var references = false;
    var j = start;
    while (j < line.length) {
      final c = line.codeUnitAt(j);
      if (TokenScanner.isBlank(c) ||
          c == _openParen ||
          c == _closeParen ||
          c == _hash ||
          c == _doubleQuote) {
        break;
      }
      if (c == _backslash) {
        j = s.characterEnd(j + 1);
        continue;
      }
      final stop = c == _dollar || c == _at ? _referenceEnd(j) : j + 1;
      if (stop > j + 1) {
        s.put(TokenKind.variable, j, stop);
        references = true;
      }
      j = stop;
    }
    if (j == start) {
      s.emitLength(TokenKind.plain, 1);
      return;
    }
    if (!references) {
      s.put(_wordKind(start, j, defines), start, j);
    }
    s.emit(TokenKind.plain, j);
  }

  TokenKind _wordKind(int from, int to, bool defines) {
    if (defines) {
      return TokenKind.key;
    }
    final line = s.line;
    if (_words.has(line, from, to)) {
      return TokenKind.keyword;
    }
    if (to - from <= 5 && _constants.has(line, from, to)) {
      return TokenKind.constant;
    }
    var digits = false;
    for (var j = from; j < to; j++) {
      final c = line.codeUnitAt(j);
      if (TokenScanner.isDigit(c)) {
        digits = true;
      } else if (c != _dot) {
        return TokenKind.plain;
      }
    }
    return digits ? TokenKind.number : TokenKind.plain;
  }

  /// Where the reference that begins at [at] ends, or `at + 1` where none
  /// does: `${…}` and `$ENV{…}`, braces nested counted, `$<…>` and
  /// `@NAME@`; looked for no further than [_reach] units on.
  int _referenceEnd(int at) {
    final line = s.line;
    final limit = at + _reach < line.length ? at + _reach : line.length;
    final next = at + 1 < line.length ? line.codeUnitAt(at + 1) : -1;
    if (line.codeUnitAt(at) == _at) {
      if (!TokenScanner.isIdentifierStart(next)) {
        return at + 1;
      }
      final j = s.endWhile(TokenScanner.isIdentifierPart, at + 2);
      return j < line.length && line.codeUnitAt(j) == _at ? j + 1 : at + 1;
    }
    if (next == _less) {
      var depth = 1;
      var j = at + 2;
      while (j < limit && depth > 0) {
        final c = line.codeUnitAt(j);
        if (c == _dollar && j + 1 < limit && line.codeUnitAt(j + 1) == _less) {
          depth++;
          j++;
        } else if (c == _greater) {
          depth--;
        }
        j++;
      }
      return j;
    }
    var open = at + 1;
    while (open < limit &&
        line.codeUnitAt(open) >= 0x41 &&
        line.codeUnitAt(open) <= 0x5A) {
      open++;
    }
    if (open >= limit || line.codeUnitAt(open) != _openBrace) {
      return at + 1;
    }
    var depth = 1;
    var j = open + 1;
    while (j < limit && depth > 0) {
      final c = line.codeUnitAt(j);
      if (c == _openBrace) {
        depth++;
      } else if (c == _closeBrace) {
        depth--;
      }
      j++;
    }
    return j;
  }
}
