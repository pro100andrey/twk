/// Asking whether a stretch of a line is one of a fixed set of words:
/// [WordSet].
library;

import 'dart:typed_data';

/// A set of words asked about by position in a line, without taking the
/// word out of it: a lexer that made a substring of every name it meets
/// would spend most of its time doing that.
///
/// Open addressing over a hash of the code units, verified by comparing the
/// line in place. Built once, as a `final` of the language's file.
final class WordSet {
  /// The set of [words]. With [caseless] it holds them in lower case and
  /// [has] finds a word in any case of ASCII letters, as SQL's keywords are.
  factory WordSet(Iterable<String> words, {bool caseless = false}) {
    final list = <String>{
      for (final word in words)
        if (caseless) word.toLowerCase() else word,
    }.toList();
    var size = 32;
    while (size < list.length * 4) {
      size *= 2;
    }
    final slots = Int32List(size)..fillRange(0, size, -1);
    for (final (index, word) in list.indexed) {
      var slot = _hash(word, 0, word.length, false) & (size - 1);
      while (slots[slot] != -1) {
        slot = (slot + 1) & (size - 1);
      }
      slots[slot] = index;
    }
    return WordSet._(list, slots, size - 1, caseless);
  }

  WordSet._(this._words, this._slots, this._mask, this._caseless);

  /// The set of the words of [text], apart by blanks; [caseless] as for
  /// [WordSet.new].
  factory WordSet.split(String text, {bool caseless = false}) =>
      WordSet(text.split(' '), caseless: caseless);

  final List<String> _words;
  final Int32List _slots;
  final int _mask;
  final bool _caseless;

  /// Whether `[from, to)` of [s] is one of the words. Makes no string and
  /// takes time in proportion to `to - from`.
  bool has(String s, int from, int to) {
    final length = to - from;
    var slot = _hash(s, from, to, _caseless) & _mask;
    while (true) {
      final index = _slots[slot];
      if (index == -1) {
        return false;
      }
      final word = _words[index];
      if (word.length == length &&
          (_caseless ? _sameFolded(s, from, word) : s.startsWith(word, from))) {
        return true;
      }
      slot = (slot + 1) & _mask;
    }
  }

  /// Whether [word] is one of the words.
  bool contains(String word) => has(word, 0, word.length);

  static int _hash(String s, int from, int to, bool fold) {
    var h = 0;
    for (var i = from; i < to; i++) {
      final c = s.codeUnitAt(i);
      h =
          (h * 31 + (fold && c >= 0x41 && c <= 0x5A ? c | 0x20 : c)) &
          0x3FFFFFFF;
    }
    return h;
  }

  // whether the text at [from] is [word] (in lower case) in any case
  static bool _sameFolded(String s, int from, String word) {
    for (var i = 0; i < word.length; i++) {
      final c = s.codeUnitAt(from + i);
      if ((c >= 0x41 && c <= 0x5A ? c | 0x20 : c) != word.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }
}

/// Whether `[from, to)` of [s] is [word], without making the substring.
bool wordIs(String s, int from, int to, String word) =>
    to - from == word.length && s.startsWith(word, from);

/// Whether `[from, to)` of [s] starts with a capital letter, after any `_`
/// and `$` it starts with: how most languages tell a type from another
/// name.
bool startsWithCapital(String s, int from, int to) {
  for (var i = from; i < to; i++) {
    final unit = s.codeUnitAt(i);
    if (unit != 0x5F && unit != 0x24) {
      return unit >= 0x41 && unit <= 0x5A;
    }
  }
  return false;
}
