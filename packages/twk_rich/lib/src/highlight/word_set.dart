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
  /// The set of [words].
  factory WordSet(Iterable<String> words) {
    final list = words.toSet().toList();
    var size = 32;
    while (size < list.length * 4) {
      size *= 2;
    }
    final slots = Int32List(size)..fillRange(0, size, -1);
    for (final (index, word) in list.indexed) {
      var slot = _hash(word, 0, word.length) & (size - 1);
      while (slots[slot] != -1) {
        slot = (slot + 1) & (size - 1);
      }
      slots[slot] = index;
    }
    return WordSet._(list, slots, size - 1);
  }

  WordSet._(this._words, this._slots, this._mask);

  /// The set of the words of [text], apart by blanks.
  factory WordSet.split(String text) => WordSet(text.split(' '));

  final List<String> _words;
  final Int32List _slots;
  final int _mask;

  /// Whether `[from, to)` of [s] is one of the words. Makes no string and
  /// takes time in proportion to `to - from`.
  bool has(String s, int from, int to) {
    final length = to - from;
    var slot = _hash(s, from, to) & _mask;
    while (true) {
      final index = _slots[slot];
      if (index == -1) {
        return false;
      }
      final word = _words[index];
      if (word.length == length && s.startsWith(word, from)) {
        return true;
      }
      slot = (slot + 1) & _mask;
    }
  }

  /// Whether [word] is one of the words.
  bool contains(String word) => has(word, 0, word.length);

  static int _hash(String s, int from, int to) {
    var h = 0;
    for (var i = from; i < to; i++) {
      h = (h * 31 + s.codeUnitAt(i)) & 0x3FFFFFFF;
    }
    return h;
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
