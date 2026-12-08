/// HTML and XML.
library;

import '../lexer.dart';
import '../state_table.dart';
import '../token.dart';
import 'css.dart';
import 'javascript.dart';
import 'json.dart';

/// HTML, and XML and SVG, which are markup of the same shape: tag names,
/// attribute names, values (quoted or not, across lines), comments,
/// `<!DOCTYPE>` and `<?xml?>`, CDATA, and character references
/// (`&amp;`, `&#x1F600;`).
///
/// What a `<script>` holds is lexed as JavaScript when its `type` names
/// none or a script, as JSON for a JSON type, and left plain for any
/// other; what a `<style>` holds, and the value of a `style` attribute,
/// as CSS. A `<textarea>` and a `<title>` hold text whose tags are not
/// tags. Such an element ends at its end tag even where the end tag is in
/// a string of the code it holds, as HTML does. All of it goes on across
/// lines.
const htmlLanguage = Language(
  name: 'html',
  aliases: ['htm', 'xhtml', 'xml', 'svg', 'plist'],
  extensions: [
    'html',
    'htm',
    'xhtml',
    'xml',
    'svg',
    'plist',
    'xib',
    'storyboard',
    'xsl',
    'xslt',
    'xsd',
    'csproj',
    'entitlements',
  ],
  lexer: _HtmlLexer(),
);

// The modes of the frames of the state: a comment, a CDATA section, a
// declaration or processing instruction; a tag, with its flags below; the
// value of an attribute in quotes (its flags the quote) or, for `style`,
// CSS embedded (the same flags); the content of a raw-text element: a guest
// (its flags the `_kind` of the guest, its text the element's name).
const _comment = 0;
const _cdata = 1;
const _declaration = 2;
const _tag = 3;
const _quoted = 4;
const _style = 5;
const _content = 6;

// The flags of a tag.
const _closing = 1;
const _pendingValue = 2;
const _elementShift = 4; // 3 bits: which element the tag opens
const _attributeShift = 7; // 2 bits: which attribute is being written
const _scriptShift = 9; // 2 bits: what a script is of, by its `type`

const _script = 1;
const _styleElement = 2;
const _textarea = 3;
const _title = 4;

const _typeAttribute = 1;
const _styleAttribute = 2;

const _javascript = 0;
const _json = 1;
const _otherScript = 2;

const _endScript = _EndTag();
const _endQuote = _EndQuote();

final class _HtmlLexer extends Lexer {
  const _HtmlLexer();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    var frame = s.states[state];
    while (!s.atEnd) {
      frame = switch (frame?.mode) {
        _comment => _until(s, frame!, '-->', TokenKind.comment),
        _cdata => _until(s, frame!, ']]>', TokenKind.string),
        _declaration => _until(s, frame!, '>', TokenKind.annotation),
        _tag => _inTag(s, frame!),
        _quoted => _quotedValue(s, frame!),
        _style => _styleValue(s, frame!),
        _content => _rawText(s, frame!),
        _ => _text(s),
      };
    }
    return s.states.idOf(frame);
  }

  /// Emits what [frame] holds up to [close], which it ends at, or the end
  /// of the line.
  LexStateNode? _until(
    TokenScanner s,
    LexStateNode frame,
    String close,
    TokenKind kind,
  ) {
    final at = s.indexOf(close);
    s.emit(kind, at < 0 ? s.line.length : at + close.length);
    return at < 0 ? frame : frame.parent;
  }

  /// Lexes text, outside a tag, up to where a tag, a comment or another
  /// markup opens, and returns the frame lexing goes on in.
  LexStateNode? _text(TokenScanner s) {
    while (!s.atEnd) {
      final c = s.current;
      final next = s.peek(1);
      if (c == _lt) {
        if (s.startsWith('<!--')) {
          s.emitLength(TokenKind.comment, 4);
          final at = s.indexOf('-->');
          s.emit(TokenKind.comment, at < 0 ? s.line.length : at + 3);
          if (at < 0) {
            return s.states.node(_comment);
          }
        } else if (s.startsWith('<![CDATA[')) {
          s.emitLength(TokenKind.string, 9);
          final at = s.indexOf(']]>');
          s.emit(TokenKind.string, at < 0 ? s.line.length : at + 3);
          if (at < 0) {
            return s.states.node(_cdata);
          }
        } else if (next == _bang || next == _question) {
          s.emitLength(TokenKind.annotation, 2);
          final at = s.indexOf('>');
          s.emit(TokenKind.annotation, at < 0 ? s.line.length : at + 1);
          if (at < 0) {
            return s.states.node(_declaration);
          }
        } else if (_isNameStart(next) ||
            next == _slash && _isNameStart(s.peek(2))) {
          return _openTag(s);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else if (c == _amp) {
        final end = _referenceEnd(s.line, s.pos);
        if (end > 0) {
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.plain, 1);
        }
      } else {
        s.emit(TokenKind.plain, s.endWhile((u) => u != _lt && u != _amp));
      }
    }
    return null;
  }

  /// Emits the start of the tag at [s]'s position, `<` or `</` and the
  /// name, and returns its frame.
  LexStateNode _openTag(TokenScanner s) {
    final closing = s.peek(1) == _slash;
    s.emitLength(TokenKind.punctuation, closing ? 2 : 1);
    final start = s.pos;
    final end = s.endWhile(_isNamePart);
    s.emit(TokenKind.tag, end);
    var flags = closing ? _closing : 0;
    if (!closing) {
      final line = s.line;
      final element = _is(line, start, end, 'script')
          ? _script
          : _is(line, start, end, 'style')
          ? _styleElement
          : _is(line, start, end, 'textarea')
          ? _textarea
          : _is(line, start, end, 'title')
          ? _title
          : 0;
      flags |= element << _elementShift;
    }
    return s.states.node(_tag, flags: flags);
  }

  /// Lexes the attributes of the tag of [frame] up to its end, and returns
  /// the frame lexing goes on in.
  LexStateNode? _inTag(TokenScanner s, LexStateNode frame) {
    var flags = frame.flags;
    final line = s.line;
    while (!s.atEnd) {
      final c = s.current;
      if (_isBlank(c)) {
        s.emit(TokenKind.plain, s.endWhile(_isBlank));
      } else if (c == _gt) {
        s.emitLength(TokenKind.punctuation, 1);
        final element = (flags >> _elementShift) & 7;
        if (flags & _closing != 0 || element == 0) {
          return null;
        }
        return s.states.node(
          _content,
          flags: element == _script ? (flags >> _scriptShift) & 3 : 0,
          text: switch (element) {
            _script => 'script',
            _styleElement => 'style',
            _textarea => 'textarea',
            _ => 'title',
          },
        );
      } else if (c == _slash && s.peek(1) == _gt) {
        s.emitLength(TokenKind.punctuation, 2);
        return null;
      } else if (c == _lt) {
        // a tag that was never closed: the next one begins here
        return null;
      } else if (c == _eq) {
        s.emitLength(TokenKind.punctuation, 1);
        flags |= _pendingValue;
      } else if (flags & _pendingValue != 0 &&
          (c == _quote || c == _doubleQuote)) {
        flags &= ~_pendingValue;
        final attribute = (flags >> _attributeShift) & 3;
        if (attribute == _typeAttribute) {
          final close = line.indexOf(String.fromCharCode(c), s.pos + 1);
          final kind = _scriptType(
            line,
            s.pos + 1,
            close < 0 ? line.length : close,
          );
          flags = flags & ~(3 << _scriptShift) | kind << _scriptShift;
        }
        s.emitLength(TokenKind.string, 1);
        final tag = s.states.node(_tag, flags: flags);
        return s.states.node(
          attribute == _styleAttribute ? _style : _quoted,
          flags: c,
          parent: tag,
        );
      } else if (flags & _pendingValue != 0 && _isUnquoted(c)) {
        // a value with no quotes
        final end = s.endWhile(_isUnquoted);
        if (((flags >> _attributeShift) & 3) == _typeAttribute) {
          flags =
              flags & ~(3 << _scriptShift) |
              _scriptType(line, s.pos, end) << _scriptShift;
        }
        s.emit(TokenKind.string, end);
        flags &= ~_pendingValue;
      } else if (_isNameStart(c)) {
        final end = s.endWhile(_isNamePart);
        final attribute = _is(line, s.pos, end, 'type')
            ? _typeAttribute
            : _is(line, s.pos, end, 'style')
            ? _styleAttribute
            : 0;
        flags =
            flags & ~((3 << _attributeShift) | _pendingValue) |
            attribute << _attributeShift;
        s.emit(TokenKind.attribute, end);
      } else {
        s.emitLength(TokenKind.plain, 1);
      }
    }
    return flags == frame.flags ? frame : frame.withFlags(flags);
  }

  /// Lexes the value of an attribute in quotes ([frame]) up to its closing
  /// quote or the end of the line.
  LexStateNode? _quotedValue(TokenScanner s, LexStateNode frame) {
    final quote = frame.flags;
    while (!s.atEnd) {
      final c = s.current;
      if (c == quote) {
        s.emitLength(TokenKind.string, 1);
        return frame.parent;
      } else if (c == _amp) {
        final end = _referenceEnd(s.line, s.pos);
        if (end > 0) {
          s.emit(TokenKind.escape, end);
        } else {
          s.emitLength(TokenKind.string, 1);
        }
      } else {
        s.emit(
          TokenKind.string,
          s.endWhile((u) => u != quote && u != _amp, s.pos + 1),
        );
      }
    }
    return frame;
  }

  /// Lexes the value of a `style` attribute ([frame]), as CSS, up to its
  /// closing quote or the end of the line.
  LexStateNode? _styleValue(TokenScanner s, LexStateNode frame) {
    final next = s.embed(const CssLexer(declarations: true), frame, _endQuote);
    if (identical(next, frame.parent)) {
      s.emitLength(TokenKind.string, 1);
    }
    return next;
  }

  /// Lexes what a `<script>`, `<style>`, `<textarea>` or `<title>` ([frame])
  /// holds, up to its end tag or the end of the line.
  LexStateNode? _rawText(TokenScanner s, LexStateNode frame) {
    final lexer = switch (frame.text) {
      'script' => switch (frame.flags) {
        _javascript => javascriptLanguage.lexer,
        _json => jsonLanguage.lexer,
        _ => const _Verbatim(),
      },
      'style' => cssLanguage.lexer,
      _ => const _Text(),
    };
    return s.embed(lexer, frame, _endScript);
  }
}

/// The end tag of a raw-text element, `</script`, in any case, which ends
/// what the element holds wherever the text of it is.
final class _EndTag extends RawEmbedExit {
  const _EndTag();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) {
    final name = hostFrame.text;
    var i = from;
    while (true) {
      i = line.indexOf('</', i);
      if (i < 0 || i >= limit) {
        return limit;
      }
      final end = i + 2 + name.length;
      if (end <= limit && _is(line, i + 2, end, name)) {
        if (end == line.length || !_isNamePart(line.codeUnitAt(end))) {
          return i;
        }
      }
      i += 2;
    }
  }
}

/// The quote that ends the value of an attribute, in any code it holds.
final class _EndQuote extends RawEmbedExit {
  const _EndQuote();

  @override
  int findExit(String line, int from, int limit, LexStateNode hostFrame) {
    final at = line.indexOf(String.fromCharCode(hostFrame.flags), from);
    return at < 0 || at >= limit ? limit : at;
  }
}

/// The text of a `<textarea>` or `<title>`: plain but for the character
/// references.
final class _Text extends Lexer {
  const _Text();

  @override
  StateId lexLine(TokenScanner s, StateId state) {
    while (!s.atEnd) {
      if (s.current == _amp) {
        final end = _referenceEnd(s.line, s.pos);
        s.emit(
          end > 0 ? TokenKind.escape : TokenKind.plain,
          end > 0 ? end : s.pos + 1,
        );
      } else {
        s.emit(TokenKind.plain, s.endWhile((u) => u != _amp, s.pos + 1));
      }
    }
    return StateId.root;
  }
}

/// A script of a type that is not code: no tokens.
final class _Verbatim extends Lexer {
  const _Verbatim();

  @override
  StateId lexLine(TokenScanner s, StateId state) => StateId.root;
}

/// What a script of the `type` in `[from, to)` of [line] is: JavaScript
/// for no type or a script's, JSON for a data type, else another.
int _scriptType(String line, int from, int to) {
  var start = from;
  var end = to;
  while (start < end && _isBlank(line.codeUnitAt(start))) {
    start++;
  }
  while (end > start && _isBlank(line.codeUnitAt(end - 1))) {
    end--;
  }
  for (final name in const [
    '',
    'module',
    'text/javascript',
    'application/javascript',
    'text/ecmascript',
    'application/ecmascript',
  ]) {
    if (_is(line, start, end, name)) {
      return _javascript;
    }
  }
  for (final name in const [
    'application/json',
    'application/ld+json',
    'importmap',
    'speculationrules',
  ]) {
    if (_is(line, start, end, name)) {
      return _json;
    }
  }
  return _otherScript;
}

/// Whether `[from, to)` of [line] is [lower], in any case, which is in
/// lower case.
bool _is(String line, int from, int to, String lower) {
  if (to - from != lower.length) {
    return false;
  }
  for (var i = 0; i < lower.length; i++) {
    if (line.codeUnitAt(from + i) | 0x20 != lower.codeUnitAt(i) | 0x20) {
      return false;
    }
  }
  return true;
}

/// The end of the character reference that starts at [at], with its `&`:
/// `&amp;`, `&#38;`, `&#x26;`; 0 when none does. A numeric one is read
/// without its `;` too, as browsers read it.
int _referenceEnd(String line, int at) {
  int unit(int i) => i < line.length ? line.codeUnitAt(i) : -1;
  var i = at + 1;
  if (unit(i) == _hash) {
    i++;
    final hex = (unit(i) | 0x20) == 0x78;
    if (hex) {
      i++;
    }
    final digits = i;
    while (hex
        ? TokenScanner.isHexDigit(unit(i))
        : TokenScanner.isDigit(unit(i))) {
      i++;
    }
    if (i == digits) {
      return 0;
    }
    return unit(i) == _semicolon ? i + 1 : i;
  }
  final name = i;
  while (_isAlphanumeric(unit(i))) {
    i++;
  }
  return i > name && unit(i) == _semicolon ? i + 1 : 0;
}

bool _isAlphanumeric(int unit) =>
    (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A ||
    TokenScanner.isDigit(unit);

bool _isBlank(int unit) =>
    unit == 0x20 ||
    unit == 0x09 ||
    unit == 0x0A ||
    unit == 0x0D ||
    unit == 0x0C;

/// Whether [unit] may start the name of a tag or an attribute.
bool _isNameStart(int unit) =>
    (unit | 0x20) >= 0x61 && (unit | 0x20) <= 0x7A ||
    unit == 0x5F ||
    unit >= 0x80;

/// A name may hold `-`, `.` and `:` too: `data-x`, `xml:lang`.
bool _isNamePart(int unit) =>
    _isNameStart(unit) ||
    TokenScanner.isDigit(unit) ||
    unit == 0x2D ||
    unit == 0x2E ||
    unit == 0x3A;

/// Whether [unit] is in a value with no quotes.
bool _isUnquoted(int unit) =>
    !_isBlank(unit) &&
    unit != _gt &&
    unit != _lt &&
    unit != _quote &&
    unit != _doubleQuote &&
    unit != _eq &&
    unit != 0x60;

const _lt = 0x3C;
const _gt = 0x3E;
const _eq = 0x3D;
const _slash = 0x2F;
const _bang = 0x21;
const _question = 0x3F;
const _amp = 0x26;
const _hash = 0x23;
const _semicolon = 0x3B;
const _quote = 0x27;
const _doubleQuote = 0x22;
