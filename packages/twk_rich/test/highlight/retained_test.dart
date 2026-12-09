// What a Highlighter keeps live for the window of a view against the 100 KB
// the lexer's arena may take (doc `twk-rich-vnext` section 10.2), in the
// shapes of the alloc scenarios `highlight-100k-jump-end`,
// `highlight-1mb-line`, `highlight-html-js-css-embed` and
// `highlight-jsx-escaped-braces`. Counts bytes, not time.
import 'package:test/test.dart';
import 'package:twk_rich/twk_rich.dart';

const int _budget = 100 * 1024;
const _window = 50;

String _dart(int n) {
  final b = StringBuffer();
  for (var i = 0; i < n; i++) {
    b.writeln(
      'final value$i = compute($i, "text $i", [1, 2, 3]); // line $i of the '
      'file, long enough to wrap in a window of 80 columns or so, ok',
    );
  }
  return b.toString();
}

String _json1mb() {
  final b = StringBuffer('[');
  for (var i = 0; b.length < 1 << 20; i++) {
    b.write('{"id":$i,"name":"item $i","tags":["a","b"],"ok":true},');
  }
  b.write('0]');
  return b.toString();
}

String _html() {
  final b = StringBuffer();
  for (var i = 0; i < 2500; i++) {
    b.writeln(
      '<div class="c$i" data-n="$i">\n'
      '<style>.c$i > a:hover { color: #${(i * 977 % 0xFFFFFF).toRadixString(16).padLeft(6, '0')}; margin: ${i}px }</style>\n'
      '<script>const f$i = (a, b) => `v\${a + b}` + "str $i"; // $i</script>\n'
      '<p onclick="go($i)">text $i &amp; more</p>\n'
      '<!-- comment $i -->\n'
      '<a href="/p/$i">link $i</a>\n'
      '<script type="module">import x$i from "./m$i.js"; x$i(/re$i/g);</script>\n'
      '</div>',
    );
  }
  return b.toString();
}

String _jsx() {
  final b = StringBuffer();
  for (var i = 0; i < 2500; i++) {
    b.writeln(
      'const C$i = ({ a, b }) => (\n'
      '  <div className="c$i" onClick={() => go({ id: $i })}>\n'
      '    {"}"} text $i {`}\${a}{`} {\'{\'}\n'
      '    <Item key={$i} style={{ color: "red", w: { x: 1 } }}>{b ? "}" : "{"}</Item>\n'
      '    {/* } */}\n'
      '    {list.map((x) => <i>{x}</i>)}\n'
      '  </div>\n'
      ');',
    );
  }
  return b.toString();
}

void _show(String shape, Highlighter h) {
  // The number is the report of the test; a failing run shows it too.
  // ignore: avoid_print
  print('retained $shape: ${h.retainedBytes} bytes of $_budget');
}

void main() {
  test('a 100k-line source jumped to its end and back, caught up', () {
    final h = Highlighter(languageNamed('dart'), _dart(100000));
    final last = h.lineCount - 1;
    for (var i = last - _window; i <= last; i++) {
      h.lineTokens(i);
    }
    final jumped = h.retainedBytes;
    for (var i = 0; i <= _window; i++) {
      h.lineTokens(i);
    }
    while (!h.isCaughtUp) {
      h.catchUp(1 << 20);
    }
    for (var i = last - _window; i <= last; i++) {
      h.lineTokens(i);
    }
    _show('100k-jump-end', h);
    expect(jumped, lessThanOrEqualTo(_budget));
    expect(h.retainedBytes, lessThanOrEqualTo(_budget));
  });

  test('one line of 1 MB, cut at the longest line a lexer is given', () {
    final h = Highlighter(languageNamed('json'), _json1mb());
    expect(h.lineCount, 1);
    final tokens = h.lineTokens(0);
    expect(tokens.lastEnd, lessThanOrEqualTo(maxTokenizedLineLength));
    _show('1mb-line', h);
    expect(h.retainedBytes, lessThanOrEqualTo(_budget));
  });

  test('HTML with embedded CSS and JavaScript, scrolled down a window at a '
      'time', () {
    final h = Highlighter(languageNamed('html'), _html());
    for (var i = 0; i < 3000; i++) {
      h.lineTokens(i);
    }
    _show('html-js-css-embed', h);
    expect(h.retainedBytes, lessThanOrEqualTo(_budget));
  });

  test('JSX with escaped braces, scrolled down a window at a time', () {
    final h = Highlighter(languageNamed('jsx'), _jsx());
    for (var i = 0; i < 3000; i++) {
      h.lineTokens(i);
    }
    _show('jsx-escaped-braces', h);
    expect(h.retainedBytes, lessThanOrEqualTo(_budget));
  });
}
