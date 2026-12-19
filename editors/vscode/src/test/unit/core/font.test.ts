// The terminal's font as the settings give it (core/font.ts).
import * as assert from 'node:assert/strict';

import { terminalFontOf, weightOf } from '../../../core/font';

const section = (values: Record<string, unknown>) => ({ get: (key: string) => values[key] });

describe('terminalFontOf', () => {
  it("is the terminal's family and size, with the line height, letter spacing and weights as the settings say", () => {
    const font = terminalFontOf(
      section({ fontFamily: "'Fira Code', monospace", fontSize: 13, lineHeight: 1.4, letterSpacing: 2, fontWeight: '300', fontWeightBold: 800 }),
      section({ fontFamily: 'Hack', fontSize: 16 }),
    );
    assert.deepEqual(font, { family: "'Fira Code', monospace", size: 13, lineHeight: 1.4, letterSpacing: 2, weight: 300, boldWeight: 800 });
  });

  it("takes the editor's family and size where the terminal's are unset, and the defaults of a terminal for the rest", () => {
    assert.deepEqual(terminalFontOf(section({ fontFamily: '  ' }), section({ fontFamily: 'Hack', fontSize: 16 })), {
      family: 'Hack',
      size: 16,
      lineHeight: 1,
      letterSpacing: 0,
      weight: 400,
      boldWeight: 700,
    });
    assert.deepEqual(terminalFontOf(section({}), section({})), { family: 'monospace', size: 14, lineHeight: 1, letterSpacing: 0, weight: 400, boldWeight: 700 });
  });

  it('takes a line height or letter spacing that is none (text, zero, negative, infinite) as the default', () => {
    for (const wrong of ['2', 0, -1, Infinity, null]) {
      const font = terminalFontOf(section({ lineHeight: wrong, letterSpacing: wrong === 0 ? 0 : wrong }), section({}));
      assert.equal(font.lineHeight, 1, `line height ${String(wrong)}`);
      assert.equal(font.letterSpacing, 0, `letter spacing ${String(wrong)}`);
    }
  });
});

describe('weightOf', () => {
  it('reads normal and bold, numbers and numbers in text, in any case and with spaces', () => {
    assert.deepEqual([weightOf('normal', 1), weightOf(' Bold ', 1), weightOf(500, 1), weightOf('900', 1), weightOf(1000, 1)], [400, 700, 500, 900, 1000]);
  });

  it('gives the fallback for what is no weight', () => {
    for (const wrong of ['heavy', '', 0, 1001, 450.5, -3, '1e3', null, undefined, {}]) {
      assert.equal(weightOf(wrong, 123), 123, JSON.stringify(wrong));
    }
  });
});
