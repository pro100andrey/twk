// The extension's reading of a screen file (core/screen_file.ts), held to
// the file twk_test's own test matches,
// packages/twk_test/test/screen_file.golden.txt (screen_file_test.dart
// holds matchesScreenFile to write exactly it): what it reads, the message
// of a file that is none, the cells of a wide glyph, the difference of two
// screens and a style as CSS fields.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

import { CellInfo, ScreenCells, ScreenFileError, attrNames, cellsOf, colorCss, colorName, diffScreens, isSame, parseScreenFile, parseStyle, screenFileOf, styleAt, styleName, writeScreenFile } from '../../../core/screen_file';

/** From out/test/unit/core, where this runs compiled, to the repository's root. */
const goldenPath = path.resolve(__dirname, '../../../../../../packages/twk_test/test/screen_file.golden.txt');
const golden = fs.readFileSync(goldenPath, 'utf8');

describe('a screen file', () => {
  it('reads a golden checked out with CRLF line ends, as it reads the LF one', () => {
    assert.deepEqual(parseScreenFile(golden.replace(/\r?\n/g, '\r\n')), parseScreenFile(golden));
  });

  it("reads the shared golden: size, cursor, rows, styles, legend", () => {
    const f = parseScreenFile(golden);
    assert.equal(f.width, 14);
    assert.equal(f.height, 3);
    assert.equal(f.cursor, null);
    assert.deepEqual(f.text, ['sent: привет  ', '[x] 界        ', '              ']);
    assert.deepEqual(f.styles, ['aaaaa         ', 'bbbcbb        ', '              ']);
    assert.deepEqual(f.legend, { a: 'bold', b: 'red on #010203', c: 'on #010203' });
    assert.equal(styleAt(f, 0, 0), 'bold');
    assert.equal(styleAt(f, 6, 0), '');
    assert.equal(styleAt(f, 3, 1), 'on #010203');
  });

  it('reads a cursor', () => {
    const f = parseScreenFile(golden.replace('cursor hidden', 'cursor at 5,2'));
    assert.deepEqual(f.cursor, [5, 2]);
  });

  it('says what is wrong with a file that is none, as twk_test does', () => {
    const bad = (s: string) => assert.throws(() => parseScreenFile(s), ScreenFileError);
    bad('');
    bad(golden.replace('screen 14×3', 'screen 14x3'));
    assert.throws(() => parseScreenFile(golden.replace('│[x] 界        │', '[x] 界')), /line 4 is not a row in │…│/);
    assert.throws(() => parseScreenFile(golden.replace('│bbbcbb        │', '│bbbcbb       │')), /row 1 of the styles has 13 characters, not 14/);
    assert.throws(() => parseScreenFile(golden.replace('legend', 'legends')), /is not "legend"/);
    assert.throws(() => parseScreenFile(golden.replace('a bold', 'abold')), /is not "<character> <style>"/);
  });

  it('puts a wide glyph in the cell it begins, the cell after it covered', () => {
    assert.deepEqual(cellsOf('[x] 界  ', 8), ['[', 'x', ']', ' ', '界', '', ' ', ' ']);
    // a row that does not add up to its width: a glyph a cell
    assert.deepEqual(cellsOf('界', 3), ['界', ' ', ' ']);
  });

  it('tells the cells whose text or style differs, and the cursor and size', () => {
    const a = parseScreenFile(golden);
    assert.ok(isSame(diffScreens(a, a)));
    const b = parseScreenFile(golden.replace('привет', 'привед').replace('b red on', 'b green on'));
    const d = diffScreens(a, b);
    const text = d.cells.find((c) => c.y === 0);
    assert.deepEqual(text, { x: 11, y: 0, text: ['т', 'д'], style: ['', ''] });
    const style = d.cells.filter((c) => c.y === 1);
    assert.deepEqual(style.map((c) => c.x), [0, 1, 2, 4, 5]);
    assert.deepEqual(style[0].style, ['red on #010203', 'green on #010203']);
    assert.equal(d.cursor, null);
    assert.deepEqual(diffScreens(a, parseScreenFile(golden.replace('cursor hidden', 'cursor at 1,1'))).cursor, [null, [1, 1]]);
    assert.deepEqual(diffScreens(a, parseScreenFile(golden.replace('screen 14×3', 'screen 14×2').replace('│              │\nstyles', 'styles').replace('│              │\nlegend', 'legend'))).size, [[14, 3], [14, 2]]);
  });

  it('names a style as CSS fields', () => {
    const s = parseStyle('bold italic doubleUnderline brightRed on #010203 ul=indexed(33) link=https://x.dev/a b');
    assert.equal(s.bold, true);
    assert.equal(s.italic, true);
    assert.equal(s.underline, 'double');
    assert.equal(s.fg, '#ff0000');
    assert.equal(s.bg, '#010203');
    assert.equal(s.underlineColor, 'rgb(0, 135, 255)');
    assert.equal(s.link, 'https://x.dev/a b');
    assert.equal(parseStyle('').fg, null);
    assert.equal(parseStyle('reverse').reverse, true);
    assert.equal(parseStyle('on default').bg, null);
    assert.equal(colorCss('indexed(244)'), 'rgb(128, 128, 128)');
    assert.equal(colorCss('red'), '#cd0000');
  });
});

describe('a screen file written from the cells of a screen', () => {
  const cell = (text: string, more: Partial<CellInfo> = {}): CellInfo => ({ text, width: text === '' ? 0 : 1, fg: 0, bg: 0, ul: 0, attrs: 0, link: null, ...more });
  const red = 0x2000000 | 1;
  const rgb = 0x1000000 | 0x010203;
  /** The screen of the shared golden, as the widget would tell it. */
  const goldenScreen = (): ScreenCells => {
    const row0: CellInfo[] = [...'sent: привет  '].map((c, i) => cell(c, i < 5 ? { attrs: 1 } : {}));
    const row1: CellInfo[] = [
      cell('[', { fg: red, bg: rgb }),
      cell('x', { fg: red, bg: rgb }),
      cell(']', { fg: red, bg: rgb }),
      cell(' ', { bg: rgb }),
      { ...cell('界', { fg: red, bg: rgb }), width: 2 },
      cell('', { fg: red, bg: rgb }),
      ...Array.from({ length: 8 }, () => cell(' ')),
    ];
    return { columns: 14, lines: 3, cursor: null, cells: [row0, row1, Array.from({ length: 14 }, () => cell(' '))] };
  };

  it("writes exactly the file twk_test's own test matches", () => {
    assert.equal(writeScreenFile(screenFileOf(goldenScreen())), golden);
  });

  it('writes a file parseScreenFile reads back, the cursor too', () => {
    const screen = { ...goldenScreen(), cursor: [5, 2] as const };
    const file = screenFileOf(screen);
    assert.deepEqual(parseScreenFile(writeScreenFile(file)), file);
    assert.match(writeScreenFile(file), /^screen 14×3, cursor at 5,2\n/);
  });

  it('keeps the characters a previous file gave the styles, and takes new ones that are free', () => {
    const previous = parseScreenFile('screen 2×1, cursor hidden\ntext\n│ab│\nstyles\n│zz│\nlegend\nz bold\n');
    const screen: ScreenCells = { columns: 2, lines: 1, cursor: null, cells: [[cell('a', { attrs: 1 }), cell('b', { attrs: 2 })]] };
    const file = screenFileOf(screen, previous);
    assert.deepEqual(file.legend, { z: 'bold', a: 'dim' });
    assert.deepEqual(file.styles, ['za']);
  });

  it('names colours, attributes and a cell as twk_test does', () => {
    assert.equal(colorName(0), 'default');
    assert.equal(colorName(0x2000000 | 9), 'brightRed');
    assert.equal(colorName(0x2000000 | 33), 'indexed(33)');
    assert.equal(colorName(0x1000000 | 0x102030), '#102030');
    assert.deepEqual(attrNames(1 | 4 | (3 << 3) | (1 << 7)), ['bold', 'italic', 'curlyUnderline', 'reverse']);
    assert.equal(styleName(cell('x', { attrs: 1, fg: red, bg: rgb, ul: 0x2000000 | 9, link: 'http://x' })), 'bold red on #010203 ul=brightRed link=http://x');
    assert.equal(styleName(cell(' ', { fg: red, attrs: 1 })), '', 'a blank shows no text colour or bold');
    assert.equal(styleName(cell(' ', { bg: rgb, fg: red })), 'on #010203');
    assert.equal(styleName(cell(' ', { attrs: 1 << 7 })), 'reverse', 'a reversed blank shows');
  });

  it('refuses a screen of more styles than characters', () => {
    const many: CellInfo[] = Array.from({ length: 5000 }, (_, i) => cell('x', { fg: 0x1000000 | i }));
    assert.throws(() => screenFileOf({ columns: 5000, lines: 1, cursor: null, cells: [many] }), ScreenFileError);
  });
});
