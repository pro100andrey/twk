// Words asked about by position in a line, without a substring.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

void main() {
  final words = WordSet.split('if else for while a ab abc');

  test('tells a word at a position from a part of a longer one', () {
    const line = 'x if(y) elsewhere else for';
    expect(words.has(line, 2, 4), isTrue);
    expect(words.has(line, 8, 17), isFalse);
    expect(words.has(line, 18, 22), isTrue);
    expect(words.has(line, 23, 26), isTrue);
    expect(words.has(line, 23, 25), isFalse, reason: 'fo');
    expect(words.has(line, 0, 1), isFalse, reason: 'x');
    expect(words.has(line, 3, 3), isFalse, reason: 'empty');
  });

  test('tells every word of the set, and none that is not', () {
    for (final w in ['if', 'else', 'for', 'while', 'a', 'ab', 'abc']) {
      expect(words.contains(w), isTrue, reason: w);
      expect(words.contains('${w}x'), isFalse, reason: '${w}x');
      expect(words.contains(w.toUpperCase()), isFalse);
    }
    expect(words.contains(''), isFalse);
  });

  test('a large set keeps all its words', () {
    final many = [for (var i = 0; i < 5000; i++) 'w$i'];
    final set = WordSet(many);
    expect(many.every(set.contains), isTrue);
    expect(set.contains('w5000'), isFalse);
  });

  test('a caseless set tells a word in any case of its letters', () {
    final sql = WordSet.split('select FROM Where', caseless: true);
    const line = 'SeLeCt from WHERE selectx';
    expect(sql.has(line, 0, 6), isTrue);
    expect(sql.has(line, 7, 11), isTrue);
    expect(sql.has(line, 12, 17), isTrue);
    expect(sql.has(line, 18, 25), isFalse);
    expect(sql.has(line, 18, 24), isTrue);
    expect(sql.contains('FROM'), isTrue);
    expect(WordSet.split('a').contains('A'), isFalse);
  });
}
