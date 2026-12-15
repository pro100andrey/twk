// Markup is written in pieces: it is no prose, so that a piece need not end
// in a space.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:twk_rich/image.dart';
import 'package:twk_rich/svg.dart';

import 'fixtures.dart';
import 'goldens.dart';

String pixelsOf(Bitmap b) {
  String hex(int x, int y) => b.pixel(x, y).toRadixString(16).padLeft(8, '0');
  return [
    for (var y = 0; y < b.height; y++)
      '${[for (var x = 0; x < b.width; x++) hex(x, y)].join(' ')}\n',
  ].join();
}

Bitmap render(String svg, [int width = 10, int height = 10]) =>
    parseSvg(svg).render(width, height);

String wrap(String body, [String attrs = 'width="10" height="10"']) =>
    '<svg xmlns="http://www.w3.org/2000/svg" $attrs>$body</svg>';

void main() {
  group('pictures', () {
    for (final name in fixtures.keys) {
      test('$name is drawn as its golden pixels', () {
        expect(
          pixelsOf(render(fixtures[name]!)),
          '${goldens[name]!.trimLeft()}\n'.replaceAll('\n\n', '\n'),
        );
      });
    }

    test('the size is the width and height, the viewBox where they are not '
        'given, one side following the other by the aspect', () {
      expect(
        parseSvg('<svg width="30" height="20"/>').width,
        30,
      );
      final vb = parseSvg('<svg viewBox="0 0 8 4"/>');
      expect((vb.width, vb.height), (8, 4));
      final one = parseSvg('<svg width="16" viewBox="0 0 8 4"/>');
      expect((one.width, one.height), (16, 8));
      final units = parseSvg('<svg width="1in" height="12pt"/>');
      expect((units.width, units.height), (96, 16));
    });

    test('a viewBox is fitted as preserveAspectRatio says', () {
      const rect = '<rect width="2" height="2" fill="#fff"/>';
      // a 2 × 2 box in 8 × 4 pixels: meet keeps it whole, centred
      var b = render(
        wrap(rect, 'width="8" height="4" viewBox="0 0 2 2"'),
        8,
        4,
      );
      expect(b.pixel(0, 1) >> 24, 0);
      expect(b.pixel(3, 1), 0xFFFFFFFF);
      expect(b.pixel(7, 1) >> 24, 0);
      b = render(
        wrap(
          rect,
          'width="8" height="4" viewBox="0 0 2 2" '
          'preserveAspectRatio="xMinYMin meet"',
        ),
        8,
        4,
      );
      expect(b.pixel(0, 0), 0xFFFFFFFF);
      expect(b.pixel(4, 0) >> 24, 0);
      b = render(
        wrap(
          rect,
          'width="8" height="4" viewBox="0 0 1 1" '
          'preserveAspectRatio="none"',
        ),
        8,
        4,
      );
      expect(b.pixel(7, 3), 0xFFFFFFFF);
      b = render(
        wrap(
          rect,
          'width="8" height="4" viewBox="0 0 4 4" '
          'preserveAspectRatio="xMidYMid slice"',
        ),
        8,
        4,
      );
      // slice: scale 2, 8 × 8 of it, the middle 4 rows showing: the rect
      // that is its top left quarter is seen in the top half, 4 across
      expect(b.pixel(0, 0), 0xFFFFFFFF);
      expect(b.pixel(3, 1), 0xFFFFFFFF);
      expect(b.pixel(0, 2) >> 24, 0);
      expect(b.pixel(5, 0) >> 24, 0);
    });

    test('is drawn again, crisp, at any size', () {
      final svg = parseSvg(
        '<svg viewBox="0 0 10 10"><circle cx="5" cy="5" r="4"/></svg>',
      );
      for (final size in [10, 40, 160]) {
        final b = svg.render(size, size);
        var area = 0.0;
        for (var y = 0; y < size; y++) {
          for (var x = 0; x < size; x++) {
            area += (b.pixel(x, y) >> 24) / 255;
          }
        }
        final exact = math.pi * 16 * size * size / 100;
        expect(area, closeTo(exact, exact * 0.004), reason: '$size');
      }
    });
  });

  group('what is read', () {
    test('properties are inherited, set in style, and weighed by opacity', () {
      final b = render(
        wrap(
          '<g fill="#00f" opacity="0.5">'
          '<rect width="5" height="10"/>'
          '<rect x="5" width="5" height="10" style="fill:red;opacity:0.5"/>'
          '</g>',
        ),
      );
      expect(b.pixel(2, 5), 0x800000FF);
      // opacity of the group, and of the rect
      expect(b.pixel(7, 5) >> 24, closeTo(64, 1));
      expect((b.pixel(7, 5) >> 16) & 0xFF, 255);
    });

    test('currentColor takes the colour property', () {
      final b = render(
        wrap(
          '<g color="#0f0"><rect width="10" height="10" fill="currentColor"/></g>',
        ),
      );
      expect(b.pixel(5, 5), 0xFF00FF00);
    });

    test('use draws an element by its id, shifted, and display none draws '
        'nothing', () {
      final b = render(
        wrap(
          '<defs><rect id="r" width="3" height="3" fill="#f00"/></defs>'
          '<use href="#r" x="5" y="5"/>'
          '<use xlink:href="#r" xmlns:xlink="http://www.w3.org/1999/xlink"/>'
          '<rect width="10" height="10" display="none"/>',
        ),
      );
      expect(b.pixel(6, 6), 0xFFFF0000);
      expect(b.pixel(1, 1), 0xFFFF0000);
      expect(b.pixel(4, 4) >> 24, 0);
    });

    test('a use of an element within itself ends', () {
      final b = render(
        wrap(
          '<g id="a"><use href="#a"/><rect width="2" '
          'height="2"/></g>',
        ),
      );
      expect(b.pixel(0, 0), 0xFF000000);
    });

    test('path commands: relative, implicit lineto, smooth curves, flags '
        'without separators', () {
      // all of these draw the 4 × 4 square at (3, 3)
      for (final d in [
        'M3 3 h4 v4 h-4 z',
        'M3,3 L7,3 7,7 3,7 Z',
        'm3 3 4 0 0 4 -4 0 z',
        'M3 3 H7 V7 H3 Z',
        'M3 3 C 3 3 7 3 7 3 S 7 7 7 7 L3 7 Z',
      ]) {
        final b = render(wrap('<path d="$d"/>'));
        expect(b.pixel(5, 5), 0xFF000000, reason: d);
        expect(b.pixel(1, 1) >> 24, 0, reason: d);
      }
      final arcs = render(wrap('<path d="M2 5a3 3 0 1 1 6 0a3 3 0 1 1-6 0"/>'));
      expect(arcs.pixel(5, 5), 0xFF000000);
      final packed = render(wrap('<path d="M2 5a3 3 0 116 0a3 3 0 11-6 0"/>'));
      expect(packed.pixels, arcs.pixels, reason: 'flags run into the numbers');
      final quad = render(wrap('<path d="M1 9Q5 1 9 9T17 9z" fill="#000"/>'));
      expect(quad.pixel(5, 7), 0xFF000000);
    });

    test('a transform list is applied in order', () {
      final b = render(
        wrap(
          '<rect width="2" height="2" '
          'transform="translate(4 4) scale(2) rotate(0) skewX(0)"/>',
        ),
      );
      expect(b.pixel(5, 5), 0xFF000000);
      expect(b.pixel(8, 8) >> 24, 0);
      final turned = render(
        wrap(
          '<rect width="4" height="2" transform="rotate(90 5 5)" x="3" y="4"/>',
        ),
      );
      expect(turned.pixel(4, 3), 0xFF000000);
      expect(turned.pixel(4, 6), 0xFF000000);
    });

    test('a stroke of a rect has joins, and none where there is none', () {
      final b = render(
        wrap(
          '<rect x="3" y="3" width="4" height="4" fill="none" stroke="#f00" '
          'stroke-width="2" stroke-linejoin="bevel"/>',
        ),
      );
      expect(
        b.pixel(2, 2) >> 24,
        closeTo(128, 2),
        reason: 'bevel cuts the corner: half the pixel, a miter fills it',
      );
      expect(b.pixel(3, 2), 0xFFFF0000);
      expect(b.pixel(5, 5) >> 24, 0);
    });

    test('what is not known is left out, not an error', () {
      final b = render(
        wrap(
          '<style>rect{fill:red}</style><text x="1" y="5">x</text>'
          '<filter id="f"/><rect width="4" height="4" filter="url(#f)" '
          'stroke-dasharray="1 1" fill="#00f"/>',
        ),
      );
      expect(b.pixel(1, 1), 0xFF0000FF);
    });
  });

  group('malformed', () {
    for (final (name, text) in [
      ('empty', ''),
      ('no element', 'text only'),
      ('a tag not closed', '<svg'),
      ('an end tag that closes nothing', '<svg></g>'),
      ('an element not closed', '<svg><g></svg>'),
      ('an attribute with no quotes', '<svg width=5/>'),
      ('an attribute with no value', '<svg width/>'),
      ('an attribute value not closed', '<svg width="5/>'),
      ('a comment not closed', '<svg><!-- </svg>'),
      ('a cdata not closed', '<svg><![CDATA[ </svg>'),
      ('a declaration not closed', '<!DOCTYPE svg [ <svg/>'),
      ('a root that is not svg', '<html/>'),
      ('path data that starts with a line', '<svg><path d="L 1 1"/></svg>'),
      (
        'path data with a command that is none',
        '<svg><path d="M0 0 X"/></svg>',
      ),
      ('path data with a number missing', '<svg><path d="M0 0 L 5"/></svg>'),
      (
        'path data with a flag that is no flag',
        '<svg><path d="M0 0 A1 1 0 2 0 5 5"/></svg>',
      ),
      (
        'path data with numbers after a close',
        '<svg><path d="M0 0 L1 1 z 3 3"/></svg>',
      ),
      ('a transform that is none', '<svg><g transform="spin(3)"/></svg>'),
      ('a transform not closed', '<svg><g transform="scale(2"/></svg>'),
      ('a viewBox of 3 numbers', '<svg viewBox="0 0 5"/>'),
      ('a viewBox with no area', '<svg viewBox="0 0 0 5"/>'),
      ('points that are no numbers', '<svg><polygon points="1,2 x"/></svg>'),
      ('a picture of no size', '<svg width="0" height="5"/>'),
    ]) {
      test('$name is an SvgException', () {
        expect(() => parseSvg(text), throwsA(isA<SvgException>()));
      });
    }

    test('an SvgException is a FormatException with where it is', () {
      try {
        parseSvg('<svg><path d="M0 0 L 5"/></svg>');
        fail('read');
      } on FormatException catch (e) {
        expect(e, isA<SvgException>());
        expect(e.message, contains('number'));
      }
    });
  });

  group('limits', () {
    test('radii whose squares overflow are drawn, never an error of another '
        'type', () {
      for (final body in [
        '<circle cx="5" cy="5" r="1e300"/>',
        '<path d="M0 0A1e300 1e300 0 0 1 5 5"/>',
        '<ellipse cx="5" cy="5" rx="1e200" ry="1e300"/>',
        '<path d="M0 0A1e308 1e308 30 1 0 5 5"/>',
      ]) {
        final svg = '<svg viewBox="0 0 10 10">$body</svg>';
        try {
          parseSvg(svg).render(8, 8);
        } on SvgException {
          // refusing is as good as drawing
        }
      }
    });

    test('use copies count against the segments drawn', () {
      final svg =
          '<svg><defs><path id="p" d="M0 0${' L1 1' * 10}"/></defs>'
          '${'<use href="#p"/>' * 10}</svg>';
      expect(() => parseSvg(svg), returnsNormally);
      expect(
        () => parseSvg(svg, limits: const SvgLimits(segments: 50)),
        throwsA(isA<SvgException>()),
      );
      expect(
        () => parseSvg(svg, limits: const SvgLimits(segments: 200)),
        returnsNormally,
      );
    });

    test('a document past the length is refused before it is read', () {
      expect(
        () => parseSvg(
          '<svg>${' ' * 100}</svg>',
          limits: const SvgLimits(textLength: 50),
        ),
        throwsA(isA<SvgException>()),
      );
    });

    test('elements nested past the depth', () {
      final deep = '${'<g>' * 80}${'</g>' * 80}';
      expect(
        () => parseSvg('<svg>$deep</svg>'),
        throwsA(isA<SvgException>()),
      );
      expect(
        () => parseSvg(
          '<svg>${'<g>' * 10}${'</g>' * 10}</svg>',
          limits: const SvgLimits(depth: 5),
        ),
        throwsA(isA<SvgException>()),
      );
    });

    test('more elements than the limit', () {
      expect(
        () => parseSvg(
          '<svg>${'<g/>' * 50}</svg>',
          limits: const SvgLimits(elements: 20),
        ),
        throwsA(isA<SvgException>()),
      );
    });

    test('path data past its length or its segments is refused, without '
        'being read to the end', () {
      expect(
        () => parseSvg(
          '<svg><path d="M0 0${' L1 1' * 100}"/></svg>',
          limits: const SvgLimits(pathLength: 100),
        ),
        throwsA(isA<SvgException>()),
      );
      expect(
        () => parseSvg(
          '<svg><path d="M0 0${' L1 1' * 100}"/></svg>',
          limits: const SvgLimits(pathSegments: 10),
        ),
        throwsA(isA<SvgException>()),
      );
      final huge = 'M0 0${' L1 1' * (2 << 20)}';
      expect(
        () => parseSvg('<svg><path d="$huge"/></svg>'),
        throwsA(isA<SvgException>()),
      );
    });

    test('copies of copies end at the limit of what is drawn', () {
      // 2^30 rects, if it were drawn
      final b = StringBuffer('<svg><defs><rect id="u0" width="1" height="1"/>');
      for (var i = 1; i <= 30; i++) {
        b.write(
          '<g id="u$i"><use href="#u${i - 1}"/><use href="#u${i - 1}"/></g>',
        );
      }
      b.write('</defs><use href="#u30"/></svg>');
      expect(() => parseSvg(b.toString()), throwsA(isA<SvgException>()));
    });

    test('an entity is not expanded into more than it is', () {
      final b = parseSvg(
        '<!DOCTYPE svg [<!ENTITY a "&b;&b;">]>'
        '<svg width="4" height="4"><rect width="&a;" height="4"/></svg>',
      );
      expect(b.width, 4);
    });
  });

  test('mutated documents read or fail with an SvgException, none other, '
      'and end', () {
    final random = math.Random(99);
    final seeds = [...fixtures.values];
    var failed = 0;
    var read = 0;
    for (var i = 0; i < 3000; i++) {
      var text = seeds[random.nextInt(seeds.length)];
      for (var k = 1 + random.nextInt(4); k > 0 && text.isNotEmpty; k--) {
        final at = random.nextInt(text.length);
        switch (random.nextInt(3)) {
          case 0:
            text = text.replaceRange(
              at,
              math.min(text.length, at + 1 + random.nextInt(6)),
              '',
            );
          case 1:
            text = text.replaceRange(
              at,
              at,
              [
                '<',
                '>',
                '"',
                '/',
                ' ',
                '-',
                '.',
                'e',
                'M',
                'z',
                '(',
                ')',
                '#',
                '9',
              ][random.nextInt(14)],
            );
          case 2:
            text = text.substring(0, at);
        }
      }
      try {
        parseSvg(text).render(8, 8);
        read++;
      } on SvgException {
        failed++;
      }
    }
    expect(read, greaterThan(0));
    expect(failed, greaterThan(0));
  });
}
