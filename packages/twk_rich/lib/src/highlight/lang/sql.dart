/// SQL.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import '../word_set.dart';

/// SQL: one lexer for the dialects' common ground, with PostgreSQL's
/// dollar quoting and nested comments and the quoting MySQL and SQL Server
/// add to it. Keywords, types and the literals `true`, `false` and `null`
/// are told apart in any case; strings (`''` in one is a quote, an escape;
/// `E'…'` takes backslash escapes, `N'…'`, `B'…'`, `X'…'` and `U&'…'`
/// none), quoted names (`"col"`, `` `col` ``, `[col]`), numbers, comments,
/// placeholders (`$1`, `:name`, `?`, `@p`) and `::` casts. A name after a
/// `.` is a column or table, not a keyword.
///
/// Strings, dollar-quoted strings (`$$…$$`, `$tag$…$tag$`, drawn whole) and
/// block comments, which nest, go on across lines, and where one is not
/// closed it goes on to the end of the source.
///
/// This is the language a Bash heredoc with a quoted delimiter `SQL`
/// (`<<'SQL'`) holds, by its name.
const sqlLanguage = Language(
  name: 'sql',
  aliases: [
    'psql',
    'pgsql',
    'postgresql',
    'postgres',
    'mysql',
    'sqlite',
    'tsql',
    'plsql',
  ],
  extensions: ['sql', 'psql', 'pgsql'],
  lexer: _SqlLexer(),
);

// The modes of the frames of the state: a block comment, its flags how
// deep they nest; a string that goes on, its flags 1 where backslash
// escapes in it; a dollar-quoted string, its text the tag that closes it.
const _comment = 0;
const _string = 1;
const _dollarQuoted = 2;

const _squote = 0x27;
const _dquote = 0x22;
const _backtick = 0x60;
const _slash = 0x2F;
const _star = 0x2A;
const _minus = 0x2D;
const _plus = 0x2B;
const _dot = 0x2E;
const _dollar = 0x24;
const _colon = 0x3A;
const _at = 0x40;
const _question = 0x3F;
const _pipe = 0x7C;
const _amp = 0x26;
const _backslash = 0x5C;
const _openBracket = 0x5B;
const _closeBracket = 0x5D;
const _closeParen = 0x29;
const _openParen = 0x28;
const _underscore = 0x5F;

final _keywords = WordSet(
  [
    'add',
    'alter',
    'analyze',
    'and',
    'any',
    'as',
    'asc',
    'auto_increment',
    'autoincrement',
    'begin',
    'between',
    'by',
    'cascade',
    'case',
    'cast',
    'check',
    'collate',
    'column',
    'commit',
    'conflict',
    'constraint',
    'copy',
    'create',
    'cross',
    'cube',
    'current_date',
    'current_time',
    'current_timestamp',
    'current_user',
    'database',
    'declare',
    'default',
    'delete',
    'desc',
    'distinct',
    'do',
    'drop',
    'else',
    'elseif',
    'elsif',
    'end',
    'escape',
    'except',
    'exception',
    'exec',
    'execute',
    'exists',
    'explain',
    'fetch',
    'filter',
    'first',
    'following',
    'for',
    'foreign',
    'from',
    'full',
    'function',
    'generated',
    'grant',
    'group',
    'grouping',
    'having',
    'identity',
    'if',
    'ilike',
    'in',
    'index',
    'inner',
    'insert',
    'intersect',
    'into',
    'is',
    'isnull',
    'join',
    'key',
    'language',
    'last',
    'lateral',
    'left',
    'like',
    'limit',
    'lock',
    'loop',
    'materialized',
    'matched',
    'merge',
    'natural',
    'next',
    'not',
    'nothing',
    'notnull',
    'nulls',
    'of',
    'offset',
    'on',
    'only',
    'or',
    'order',
    'outer',
    'over',
    'partition',
    'pragma',
    'precision',
    'preceding',
    'primary',
    'procedure',
    'raise',
    'range',
    'recursive',
    'references',
    'release',
    'rename',
    'replace',
    'restrict',
    'return',
    'returning',
    'returns',
    'revoke',
    'right',
    'rollback',
    'row',
    'rows',
    'savepoint',
    'schema',
    'select',
    'sequence',
    'set',
    'show',
    'some',
    'stored',
    'table',
    'tablesample',
    'temp',
    'temporary',
    'then',
    'to',
    'top',
    'transaction',
    'trigger',
    'truncate',
    'unbounded',
    'union',
    'unique',
    'unsigned',
    'update',
    'use',
    'using',
    'vacuum',
    'values',
    'varying',
    'view',
    'virtual',
    'when',
    'where',
    'while',
    'window',
    'with',
    'without',
    'work',
    'zone',
  ],
  caseless: true,
);

/// The types, which `CREATE TABLE` columns are declared as.
final _types = WordSet(
  [
    'array',
    'bigint',
    'bigserial',
    'binary',
    'bit',
    'blob',
    'bool',
    'boolean',
    'bytea',
    'char',
    'character',
    'cidr',
    'citext',
    'clob',
    'date',
    'datetime',
    'datetime2',
    'decimal',
    'double',
    'enum',
    'float',
    'float4',
    'float8',
    'geometry',
    'inet',
    'int',
    'int2',
    'int4',
    'int8',
    'integer',
    'interval',
    'json',
    'jsonb',
    'longtext',
    'macaddr',
    'mediumint',
    'mediumtext',
    'money',
    'nchar',
    'number',
    'numeric',
    'nvarchar',
    'nvarchar2',
    'oid',
    'real',
    'serial',
    'smalldatetime',
    'smallint',
    'smallserial',
    'text',
    'time',
    'timestamp',
    'timestamptz',
    'timetz',
    'tinyint',
    'tsvector',
    'uuid',
    'varbinary',
    'varchar',
    'varchar2',
    'xml',
  ],
  caseless: true,
);

final _literals = WordSet.split('true false null', caseless: true);

final _functionNames = WordSet.split('left replace right', caseless: true);

final _keyWord = WordSet.split('key', caseless: true);

final class _SqlLexer extends Lexer {
  const _SqlLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    final frame = s.states[state];
    final line = _Line(s);
    if (frame != null) {
      // what went on from the line before, and whether it goes on still
      final open = switch (frame.mode) {
        _comment => line.commentRest(frame),
        _string => line.stringRest(frame),
        _ => line.dollarRest(frame),
      };
      if (open != null) {
        return s.states.idOf(open);
      }
    }
    return s.states.idOf(line.code());
  }
}

final class _Line {
  _Line(this.s);

  final TokenScanner s;

  /// Whether the last token ends an operand: a name, a number, a string, a
  /// closing bracket. A `[` after one is a subscript, not a quoted name,
  /// and a `:` after one is a slice's.
  var value = false;

  /// Whether the line was found to hold no `]` that closes a `[col]` name,
  /// so that none that starts later is looked for the end of.
  var _noBracketClose = false;

  /// The rest of the block comment of [frame]; the frame it leaves, null
  /// where it ended.
  LexStateNode? commentRest(LexStateNode frame) {
    final depth = _commentFrom(s.pos, frame.flags);
    return depth == 0 ? null : frame.withFlags(depth);
  }

  /// Emits a comment's text from [from] to where its nesting, [depth] deep,
  /// ends or the line does; the depth it ends in.
  int _commentFrom(int from, int depth) {
    final line = s.line;
    var d = depth;
    var i = from;
    while (i < line.length && d > 0) {
      final c = line.codeUnitAt(i);
      if (c == _star &&
          i + 1 < line.length &&
          line.codeUnitAt(i + 1) == _slash) {
        d--;
        i += 2;
      } else if (c == _slash &&
          i + 1 < line.length &&
          line.codeUnitAt(i + 1) == _star) {
        d++;
        i += 2;
      } else {
        i++;
      }
    }
    s.emit(TokenKind.comment, i);
    return d;
  }

  /// The rest of the string of [frame]; the frame it leaves, null where it
  /// closed.
  LexStateNode? stringRest(LexStateNode frame) {
    if (_stringFrom(s.pos, escapes: frame.flags == 1)) {
      value = true;
      return null;
    }
    return frame;
  }

  /// The rest of the dollar-quoted string of [frame].
  LexStateNode? dollarRest(LexStateNode frame) {
    final close = s.indexOf(frame.text);
    s.emit(
      TokenKind.string,
      close < 0 ? s.line.length : close + frame.text.length,
    );
    if (close < 0) {
      return frame;
    }
    value = true;
    return null;
  }

  /// The line's code from the position, to its end or to a construct that
  /// goes on; the frame it leaves.
  LexStateNode? code() {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (TokenScanner.isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(TokenScanner.isBlank));
      } else if (TokenScanner.isIdentifierStart(c)) {
        final frame = _name();
        if (frame != null) {
          return frame;
        }
      } else if (TokenScanner.isDigit(c) ||
          c == _dot && TokenScanner.isDigit(next) && !value) {
        _number();
        value = true;
      } else if (c == _squote) {
        if (!_stringFrom(s.pos + 1, escapes: false)) {
          return s.states.node(_string);
        }
        value = true;
      } else if (c == _dquote || c == _backtick) {
        _quotedName(c);
      } else if (c == _openBracket) {
        _bracket();
      } else if (c == _minus && next == _minus) {
        s.emitRest(TokenKind.comment);
      } else if (c == _slash && next == _star) {
        final depth = _commentFrom(s.pos + 2, 1);
        if (depth > 0) {
          return s.states.node(_comment, flags: depth);
        }
      } else if (c == _dollar) {
        final frame = _dollarAt();
        if (frame != null) {
          return frame;
        }
      } else if (c == _colon) {
        _colonAt();
      } else if (c == _at) {
        _atSign();
      } else if (c == _question) {
        if (next == _pipe || next == _amp) {
          // PostgreSQL's jsonb `?|` and `?&`
          s.emitLength(TokenKind.punctuation, 1);
          value = false;
        } else {
          s.emitLength(TokenKind.variable, 1);
          value = true;
        }
      } else if (c == _closeParen || c == _closeBracket) {
        s.emitLength(TokenKind.plain, 1);
        value = true;
      } else if (_isOperator(c)) {
        s.emitLength(TokenKind.punctuation, 1);
        value = false;
      } else {
        s.emitLength(TokenKind.plain, 1);
        value = false;
      }
    }
    return null;
  }

  static bool _isOperator(int c) => switch (c) {
    0x3D || 0x2B || 0x2D || 0x2A || 0x2F || 0x25 || 0x3C || 0x3E => true,
    0x21 || 0x26 || 0x7C || 0x5E || 0x7E || 0x3F || 0x3A => true,
    _ => false,
  };

  /// A name, a keyword or a type or a prefixed string at the position; the
  /// frame of a string that goes on.
  LexStateNode? _name() {
    final line = s.line;
    final start = s.pos;
    final end = s.endWhile(
      (c) => TokenScanner.isIdentifierPart(c) || c == _dollar,
    );
    // `$` goes on a name but does not start one: `$` at the start was not
    // taken, so a name that starts here is made of its first letter on
    final length = end - start;
    final after = end < line.length ? line.codeUnitAt(end) : -1;
    if (after == _squote && length == 1) {
      // a prefixed string: `E'…'` takes backslash escapes, `N'…'`, `B'…'`
      // and `X'…'` take none
      final p = line.codeUnitAt(start) | 0x20;
      if (p == 0x65 || p == 0x6E || p == 0x62 || p == 0x78) {
        s.emit(TokenKind.string, end + 1);
        return _prefixed(p == 0x65);
      }
    }
    if (length == 1 &&
        (line.codeUnitAt(start) | 0x20) == 0x75 &&
        after == _amp &&
        end + 1 < line.length &&
        line.codeUnitAt(end + 1) == _squote) {
      // `U&'\0441'`
      s.emit(TokenKind.string, end + 2);
      return _prefixed(false);
    }
    value = true;
    if (start > 0 && line.codeUnitAt(start - 1) == _dot) {
      // a column or a table after its qualifier: `t.order`, `public.user`
      s.emit(TokenKind.plain, end);
      return null;
    }
    if (length < 2 || length > 17) {
      s.emit(TokenKind.plain, end);
      return null;
    }
    if (_keywords.has(line, start, end)) {
      if (_isFunctionName(start, end, after) || !_keyIsKeyword(start, end)) {
        s.emit(TokenKind.plain, end);
        return null;
      }
      s.emit(TokenKind.keyword, end);
      value = false;
    } else if (_types.has(line, start, end)) {
      s.emit(TokenKind.type, end);
    } else if (_literals.has(line, start, end)) {
      s.emit(TokenKind.constant, end);
    } else {
      s.emit(TokenKind.plain, end);
    }
    return null;
  }

  /// Lexes the rest of the prefixed string whose opening is emitted;
  /// the frame where it goes on.
  LexStateNode? _prefixed(bool escapes) {
    if (_stringFrom(s.pos, escapes: escapes)) {
      value = true;
      return null;
    }
    return s.states.node(_string, flags: escapes ? 1 : 0);
  }

  /// Whether the keyword at `[start, end)` is `left`, `replace` or `right`
  /// called as a function.
  bool _isFunctionName(int start, int end, int after) =>
      after == _openParen && _functionNames.has(s.line, start, end);

  /// Whether the word at `[start, end)` is a keyword where it is: `key` is
  /// one after `primary`, `foreign` or `unique`, and a column's name
  /// anywhere else.
  bool _keyIsKeyword(int start, int end) {
    final line = s.line;
    if (!_keyWord.has(line, start, end)) {
      return true;
    }
    var j = start - 1;
    if (j < 0 || !TokenScanner.isBlank(line.codeUnitAt(j))) {
      return false;
    }
    while (j >= 0 && TokenScanner.isBlank(line.codeUnitAt(j))) {
      j--;
    }
    final last = j;
    while (j >= 0 &&
        (line.codeUnitAt(j) | 0x20) >= 0x61 &&
        (line.codeUnitAt(j) | 0x20) <= 0x7A) {
      j--;
    }
    final before = line.substring(j + 1, last + 1).toLowerCase();
    return before == 'primary' || before == 'foreign' || before == 'unique';
  }

  /// A number: `42`, `1e10`, `.5`, `1.5E-3`, `1_000`, `0xFF`, `0b101`.
  void _number() {
    final line = s.line;
    final start = s.pos;
    int at(int j) => j < line.length ? line.codeUnitAt(j) : -1;
    var i = start;
    final radix = at(i) == 0x30 ? at(i + 1) | 0x20 : 0;
    if ((radix == 0x78 || radix == 0x62) &&
        TokenScanner.isHexDigit(at(i + 2))) {
      i = s.endWhile(
        (c) => TokenScanner.isHexDigit(c) || c == _underscore,
        i + 2,
      );
    } else {
      i = _digits(i);
      if (at(i) == _dot) {
        final next = at(i + 1);
        if (TokenScanner.isDigit(next) ||
            !TokenScanner.isIdentifierPart(next) && next != _dot) {
          i = _digits(i + 1);
        }
      }
      if ((at(i) | 0x20) == 0x65) {
        final sign = at(i + 1) == _plus || at(i + 1) == _minus ? 1 : 0;
        if (TokenScanner.isDigit(at(i + 1 + sign))) {
          i = _digits(i + 1 + sign);
        }
      }
    }
    s.emit(TokenKind.number, i);
  }

  int _digits(int from) {
    final line = s.line;
    var i = from;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (!TokenScanner.isDigit(c) &&
          !(c == _underscore &&
              i + 1 < line.length &&
              TokenScanner.isDigit(line.codeUnitAt(i + 1)))) {
        return i;
      }
      i++;
    }
    return i;
  }

  /// A string's text from [from] (after its opening quote, or on a line it
  /// goes on from), up to its closing quote or the line's end: `''` in it
  /// is a quote, drawn as an escape. Whether it closed.
  bool _stringFrom(int from, {required bool escapes}) {
    final line = s.line;
    var i = from;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      if (c == _squote) {
        if (i + 1 < line.length && line.codeUnitAt(i + 1) == _squote) {
          s
            ..emit(TokenKind.string, i)
            ..emit(TokenKind.escape, i + 2);
          i += 2;
          continue;
        }
        s.emit(TokenKind.string, i + 1);
        return true;
      }
      if (c == _backslash && escapes) {
        s.emit(TokenKind.string, i);
        i = _escapeEnd(i + 1);
        s.emit(TokenKind.escape, i);
      } else {
        i++;
      }
    }
    s.emit(TokenKind.string, line.length);
    return false;
  }

  /// The end of what follows the `\` of an `E'…'` escape, at [at]: `n`,
  /// `x41`, `u00e9`, `U0001F600`, `101`.
  int _escapeEnd(int at) {
    final line = s.line;
    final c = at < line.length ? line.codeUnitAt(at) : -1;
    final digits = c == 0x78
        ? 2
        : c == 0x75
        ? 4
        : c == 0x55
        ? 8
        : 0;
    if (digits > 0) {
      var i = at + 1;
      for (
        var n = 0;
        n < digits &&
            i < line.length &&
            TokenScanner.isHexDigit(line.codeUnitAt(i));
        n++
      ) {
        i++;
      }
      return i;
    }
    if (c >= 0x30 && c <= 0x37) {
      var i = at;
      for (var n = 0; n < 3 && i < line.length; n++) {
        final d = line.codeUnitAt(i);
        if (d < 0x30 || d > 0x37) {
          break;
        }
        i++;
      }
      return i;
    }
    return c == -1 ? at : s.characterEnd(at);
  }

  /// `"col"` and `` `col` ``, where the quote doubled is the quote: a name,
  /// which is not what it spells, and is left plain. It ends with its line
  /// when it is not closed.
  void _quotedName(int quote) {
    final line = s.line;
    var i = s.pos + 1;
    while (i < line.length) {
      final c = line.codeUnitAt(i);
      i++;
      if (c == quote) {
        if (i >= line.length || line.codeUnitAt(i) != quote) {
          break;
        }
        i++;
      }
    }
    s.emit(TokenKind.plain, i);
    value = true;
  }

  /// `[col name]`, SQL Server's quoted name, where a name could begin and
  /// not after an operand, where `[` is a subscript: `a[1]`, `int[]`.
  void _bracket() {
    final line = s.line;
    if (!value &&
        !_noBracketClose &&
        s.pos + 1 < line.length &&
        TokenScanner.isIdentifierStart(line.codeUnitAt(s.pos + 1))) {
      var j = s.pos + 1;
      while (j < line.length) {
        if (line.codeUnitAt(j) == _closeBracket) {
          if (j + 1 < line.length && line.codeUnitAt(j + 1) == _closeBracket) {
            j += 2;
            continue;
          }
          s.emit(TokenKind.plain, j + 1);
          value = true;
          return;
        }
        j++;
      }
      // no `]` closes any name that opens later either
      _noBracketClose = true;
    }
    s.emitLength(TokenKind.plain, 1);
    value = false;
  }

  /// `$1`, a placeholder, and `$$ … $$` and `$tag$ … $tag$`, PostgreSQL's
  /// dollar-quoted string, which is drawn whole: what is inside is as often
  /// another language as it is SQL. The frame where it goes on.
  LexStateNode? _dollarAt() {
    final line = s.line;
    final start = s.pos;
    if (TokenScanner.isDigit(s.peek(1))) {
      s.emit(TokenKind.variable, s.endWhile(TokenScanner.isDigit, start + 1));
      value = true;
      return null;
    }
    var j = start + 1;
    if (j < line.length && TokenScanner.isIdentifierStart(line.codeUnitAt(j))) {
      j = s.endWhile(TokenScanner.isIdentifierPart, j);
    }
    if (j < line.length && line.codeUnitAt(j) == _dollar) {
      final tag = line.substring(start, j + 1);
      final close = line.indexOf(tag, j + 1);
      value = true;
      if (close < 0) {
        s.emitRest(TokenKind.string);
        return s.states.node(_dollarQuoted, text: tag);
      }
      s.emit(TokenKind.string, close + tag.length);
      return null;
    }
    s.emitLength(TokenKind.plain, 1);
    value = false;
    return null;
  }

  /// `::`, a cast; `:name`, a placeholder, where no operand comes before
  /// it, as one does in a slice, `a[lo:hi]`.
  void _colonAt() {
    if (s.peek(1) == _colon) {
      s.emitLength(TokenKind.punctuation, 2);
      value = false;
      return;
    }
    final before = s.peek(-1);
    if (TokenScanner.isIdentifierStart(s.peek(1)) &&
        !TokenScanner.isIdentifierPart(before) &&
        before != _closeParen &&
        before != _closeBracket &&
        before != _colon) {
      s.emit(
        TokenKind.variable,
        s.endWhile(TokenScanner.isIdentifierPart, s.pos + 1),
      );
      value = true;
      return;
    }
    s.emitLength(TokenKind.punctuation, 1);
    value = false;
  }

  /// `@p`, `@@rowcount`: a parameter, or a variable.
  void _atSign() {
    var j = s.pos + 1;
    if (s.peek(1) == _at) {
      j++;
    }
    if (j < s.line.length &&
        TokenScanner.isIdentifierStart(s.line.codeUnitAt(j))) {
      s.emit(TokenKind.variable, s.endWhile(TokenScanner.isIdentifierPart, j));
      value = true;
      return;
    }
    s.emitLength(TokenKind.plain, 1);
    value = false;
  }
}
