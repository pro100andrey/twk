// What a CodeDocument's update tells its listeners of the lines lit and the
// signs: a change, whether the caller's map is a new one or its own changed
// in place, and nothing where they hold what they held.
import 'package:test/test.dart';
import 'package:twk/twk.dart';
import 'package:twk_rich/src/highlight/code_document.dart';
import 'package:twk_rich/twk_rich.dart';

final _paint = CodePaint(
  syntax: SyntaxTheme.from(const ThemeData.terminal(Brightness.dark)),
  numbers: null,
  first: 1,
  signs: true,
  tabWidth: 4,
  wrap: TextWrap.none,
  segmenter: TextSegmenter(),
);

const _red = Style(fg: Color.red);
const _blue = Style(fg: Color.blue);
const _sign = CodeSign('E');

void main() {
  test('tells a change of the lit lines and signs, and nothing where they '
      'are the same', () {
    final document = CodeDocument();
    var told = 0;
    void update(Map<int, Style> lit, Map<int, CodeSign> signs) =>
        document.update(
          code: 'a\nb\nc',
          language: Language.plain,
          paint: _paint,
          madeWith: 0,
          lit: lit,
          signs: signs,
        );
    final lit = {0: _red};
    final signs = {1: _sign};
    update(lit, signs);
    document.addListener(() => told++);
    update({0: _red}, {1: _sign});
    expect(told, 0, reason: 'equal maps');
    update({0: _blue}, {1: _sign});
    expect(told, 1, reason: 'a value changed');
    update({1: _blue}, {1: _sign});
    expect(told, 2, reason: 'a key changed');
    lit[1] = _red;
    update(lit, signs);
    expect(told, 3, reason: 'the map given before, changed in place');
    lit[1] = _blue;
    update(lit, signs);
    expect(told, 4, reason: 'the same map changed again');
    signs[2] = _sign;
    update(lit, signs);
    expect(told, 5, reason: 'a sign added in place');
    update(lit, signs);
    expect(told, 5, reason: 'nothing changed');
  });
}
