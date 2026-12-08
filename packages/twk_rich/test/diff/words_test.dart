// changedWords: the words two versions of a line differ in, as ranges of
// each; none between lines too different for them to help.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

/// [changedWords] as a list of its two lists, which compare by their items.
List<List<(int, int)>>? words(String before, String after) =>
    switch (changedWords(before, after)) {
      (final a, final b) => [a, b],
      null => null,
    };

void main() {
  test('finds the words a line replaced', () {
    expect(words('final x = 1;', 'final x = 22;'), [
      [(10, 11)],
      [(10, 12)],
    ]);
    expect(words("print('hello');", "print('hi');"), [
      [(7, 12)],
      [(7, 9)],
    ]);
  });

  test('finds the words a line added or removed', () {
    expect(words('run(a, b)', 'run(a, b, verbose)'), [
      <(int, int)>[],
      [(8, 17)],
    ]);
    expect(words('if (a && b) {', 'if (b) {'), [
      [(4, 9)],
      <(int, int)>[],
    ]);
  });

  test('takes a run of blanks as a word', () {
    expect(words('  x = y;', '    x = y;'), [
      [(0, 2)],
      [(0, 4)],
    ]);
  });

  test('takes letters outside ASCII as letters, except CJK and surrogates', () {
    expect(words('naïve café', 'naïve cafés'), [
      [(6, 10)],
      [(6, 11)],
    ]);
    expect(words('你好世界', '你好朋友'), [
      [(2, 4)],
      [(2, 4)],
    ]);
    expect(words('こんにちは', 'こんばんは'), [
      [(2, 4)],
      [(2, 4)],
    ]);
    expect(words('a 🙂 b', 'a 😎 b'), [
      [(2, 4)],
      [(2, 4)],
    ]);
  });

  test('finds none between lines that are equal', () {
    expect(words('a = b;', 'a = b;'), [<(int, int)>[], <(int, int)>[]]);
  });

  test('is null between lines with too little in common', () {
    expect(words('alpha beta', 'gamma delta'), isNull);
    expect(words('return a + b;', 'yield x;'), isNull);
    expect(words('', 'x'), isNull);
  });

  test('leaves out what the lines start and end with, whole words only', () {
    // the same long start and end, one word in the middle: found, though the
    // lines are far over what is diffed
    final start = 'w ' * 5000;
    expect(words('${start}a', '${start}b'), [
      [(10000, 10001)],
      [(10000, 10001)],
    ]);
    // a word is never cut: the letters it shares with the other are in it
    expect(words('foobar baz qux quux corge', 'foobaz baz qux quux corge'), [
      [(0, 6)],
      [(0, 6)],
    ]);
    expect(words('x = 1; // end', 'x = 2; // end'), [
      [(4, 5)],
      [(4, 5)],
    ]);
  });

  test('lines that differ at both ends by more than 4096 code units, or 512 '
      'words, between: none; up to it, their words', () {
    String middle(int words, String word) => List.filled(words, word).join(' ');
    final long = 'x' * 60;
    expect(
      words('a ${middle(60, long)} b', 'c ${middle(60, long)} d'),
      isNotNull,
    );
    expect(words('a ${middle(70, long)} b', 'c ${middle(70, long)} d'), isNull);
    // 405 words and blanks between, then 603
    expect(
      words('a ${middle(200, 'w')} b', 'c ${middle(200, 'w')} d'),
      isNotNull,
    );
    expect(words('a ${middle(300, 'w')} b', 'c ${middle(300, 'w')} d'), isNull);
  });

  test('gives up on lines that need more than 64 words changed', () {
    // every other word differs: 200 changes
    final a = [
      for (var i = 0; i < 100; i++)
        if (i.isEven) 'same$i' else 'old$i',
    ];
    final b = [
      for (var i = 0; i < 100; i++)
        if (i.isEven) 'same$i' else 'new$i',
    ];
    expect(words(a.join(' '), b.join(' ')), isNull);
    // 20 words changed
    final c = [
      for (var i = 0; i < 40; i++)
        if (i.isEven) 'same$i' else 'old$i',
    ];
    final d = [
      for (var i = 0; i < 40; i++)
        if (i.isEven) 'same$i' else 'new$i',
    ];
    expect(words(c.join(' '), d.join(' ')), hasLength(2));
  });

  test('a ZWJ emoji, a flag and a letter with a combining mark are each '
      'one word, never cut', () {
    const family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}';
    const other = '\u{1F468}\u200D\u{1F469}\u200D\u{1F466}';
    // the two families share all but the last code point
    expect(words('one two $family three four', 'one two $other three four'), [
      [(8, 8 + family.length)],
      [(8, 8 + other.length)],
    ]);
    // 'a' and 'á' (a with U+0301): the whole letter changes, not the mark
    expect(words('say a here', 'say a\u0301 here'), [
      [(4, 5)],
      [(4, 6)],
    ]);
    expect(
      words(
        'go to \u{1F1FA}\u{1F1E6} now',
        'go to \u{1F1FA}\u{1F1F8} now',
      ),
      [
        [(6, 10)],
        [(6, 10)],
      ],
    );
    expect(words('e', 'e\u0301'), isNull);
    expect(words('ab e cd', 'ab e\u0301 cd'), [
      [(3, 4)],
      [(3, 5)],
    ]);
  });

  test('keeps the last pairs asked for, and gives the same answer', () {
    final first = changedWords('final x = 1;', 'final x = 22;');
    expect(
      identical(changedWords('final x = 1;', 'final x = 22;')!.$1, first!.$1),
      isTrue,
    );
    for (var i = 0; i < 200; i++) {
      changedWords('v = $i;', 'v = ${i + 1000};');
    }
    final again = changedWords('final x = 1;', 'final x = 22;');
    expect(again!.$1, first.$1);
    expect(identical(again.$1, first.$1), isFalse);
  });
}
