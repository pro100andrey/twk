// Which terminal the page makes (webview/make_surface.ts): the one the page
// says, and xterm.js, told why, where the twk widget cannot be made.
import * as assert from 'node:assert/strict';

import { fontChanged, makeSurface } from '../../../webview/make_surface';
import type { TerminalSurface } from '../../../webview/surface';

const surface = (name: string) => ({ name }) as unknown as TerminalSurface;
const nameOf = (s: TerminalSurface) => (s as unknown as { name: string }).name;

describe('makeSurface', () => {
  const rig = (terminal: 'xterm' | 'twk', twk: () => Promise<TerminalSurface>) => {
    const told: string[] = [];
    const calls: string[] = [];
    return {
      told,
      calls,
      making: {
        terminal,
        twk: async () => {
          calls.push('twk');
          return twk();
        },
        xterm: async () => {
          calls.push('xterm');
          return surface('xterm');
        },
        fellBack: (reason: string) => told.push(reason),
      },
    };
  };

  it('makes xterm.js for a page of xterm.js, and never loads the widget', async () => {
    const r = rig('xterm', async () => surface('twk'));
    assert.equal(nameOf(await makeSurface(r.making)), 'xterm');
    assert.deepEqual(r.calls, ['xterm']);
    assert.deepEqual(r.told, []);
  });

  it('makes the widget for a page of the twk terminal, and loads no xterm.js', async () => {
    const r = rig('twk', async () => surface('twk'));
    assert.equal(nameOf(await makeSurface(r.making)), 'twk');
    assert.deepEqual(r.calls, ['twk']);
    assert.deepEqual(r.told, []);
  });

  it('falls back to xterm.js where the widget cannot load, saying why once', async () => {
    const r = rig('twk', async () => {
      throw new Error('WebAssembly.compileStreaming(): expected magic word 00 61 73 6d');
    });
    assert.equal(nameOf(await makeSurface(r.making)), 'xterm');
    assert.deepEqual(r.calls, ['twk', 'xterm']);
    assert.deepEqual(r.told, ['WebAssembly.compileStreaming(): expected magic word 00 61 73 6d']);
  });

  it('says the reason of what was thrown that is no Error as its text', async () => {
    const r = rig('twk', () => Promise.reject('no WasmGC'));
    await makeSurface(r.making);
    assert.deepEqual(r.told, ['no WasmGC']);
  });
});

describe('fontChanged', () => {
  it('sets the font and then lays the grid out again: a new size is new columns and lines, and no resize event says so', () => {
    const calls: string[] = [];
    fontChanged({ setFont: (family, size) => calls.push(`font ${family} ${size}`) }, "'Fira Code'", 15, () => calls.push('layout'));
    assert.deepEqual(calls, ["font 'Fira Code' 15", 'layout']);
  });
});
