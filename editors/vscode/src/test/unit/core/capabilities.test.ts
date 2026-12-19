// The twk terminal's capabilities (core/capabilities.ts): the settings
// checked, what they make of the welcome and of the webview's answers, the
// title, and the picks of the switch panel.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

import {
  Capabilities,
  answersOf,
  changesFrom,
  changesSetting,
  choiceOf,
  declarationOf,
  describeChoice,
  environmentOf,
  graphicsKinds,
  presetNamed,
  presets,
  toggleItems,
  toggles,
  togglesPicked,
} from '../../../core/capabilities';

const twk = presetNamed('twk');

describe('the capabilities', () => {
  it('of the settings: the preset named (twk for none or another), each switch of the right type over it', () => {
    assert.equal(choiceOf(undefined, undefined).preset.name, 'twk');
    assert.equal(choiceOf('no such', {}).preset.name, 'twk');
    assert.equal(choiceOf('twk', {}).preset.name, 'twk');
    assert.deepEqual(choiceOf('16 colors', undefined).capabilities, presetNamed('16 colors').capabilities);
    const c = choiceOf('twk', {
      colors: '256',
      graphics: 'iterm2',
      kittyKeyboard: true,
      clipboard: false,
      notifications: 'yes', // no boolean: left as the preset has it
      progress: 1,
      cellSize: null,
      colours: 'none', // no switch of that name
    }).capabilities;
    assert.deepEqual(c, { ...twk.capabilities, colors: '256', graphics: 'iterm2', kittyKeyboard: true, clipboard: false });
    assert.deepEqual(choiceOf('twk', { colors: 'many', graphics: 'kitty' }).capabilities, { ...twk.capabilities, graphics: 'kitty' }, 'kitty images are a switch');
    assert.deepEqual(choiceOf('twk', { graphics: 'regis' }).capabilities, twk.capabilities);
    for (const changes of [[true], 'kittyKeyboard', 7, null]) {
      assert.deepEqual(choiceOf('twk', changes).capabilities, twk.capabilities, JSON.stringify(changes));
    }
  });

  it('each switch changed from its preset kept in the settings, and read back to the same', () => {
    const changed: Capabilities = { ...twk.capabilities, colors: 'none', graphics: 'sixel', answers: false, links: false };
    const setting = changesSetting(changesFrom(twk, changed));
    assert.deepEqual(setting, { colors: 'none', graphics: 'sixel', answers: false, links: false });
    assert.deepEqual(choiceOf('twk', JSON.parse(JSON.stringify(setting))).capabilities, changed);
    assert.deepEqual(changesSetting(changesFrom(twk, twk.capabilities)), {}, 'none changed: none kept');
  });

  it('in the title: the preset, and each switch changed from it', () => {
    assert.equal(describeChoice({ preset: twk, capabilities: twk.capabilities }), 'twk');
    assert.equal(
      describeChoice({ preset: twk, capabilities: { ...twk.capabilities, colors: '16', graphics: 'sixel', clipboard: false } }),
      'twk, 16 colors, sixel images, no clipboard',
    );
  });

  it("the environment: TERM, COLORTERM and NO_COLOR by the colours, as twk's colorModeFor reads them", () => {
    const of = (colors: Capabilities['colors']) => environmentOf({ ...twk.capabilities, colors });
    assert.deepEqual(of('truecolor'), { TERM: 'xterm-256color', COLORTERM: 'truecolor', TERM_PROGRAM: 'twk-vscode' });
    assert.deepEqual(of('256'), { TERM: 'xterm-256color', TERM_PROGRAM: 'twk-vscode' });
    assert.deepEqual(of('16'), { TERM: 'xterm', TERM_PROGRAM: 'twk-vscode' });
    assert.equal(of('none').NO_COLOR, '1');
  });

  it('what the terminal declares: all of it, in the order of twk_core\'s TerminalDeclaration', () => {
    assert.deepEqual(Object.keys(declarationOf(twk.capabilities)), ['notifications', 'progressReports', 'pointerShapes', 'repeatChar', 'graphics', 'lineFeed']);
    assert.deepEqual(declarationOf(twk.capabilities), { notifications: 'osc777', progressReports: true, pointerShapes: true, repeatChar: true, graphics: 'kitty', lineFeed: 'keepsColumn' });
    assert.deepEqual(declarationOf(presetNamed('bare').capabilities), { notifications: 'none', progressReports: false, pointerShapes: false, repeatChar: false, graphics: 'none', lineFeed: 'keepsColumn' });
  });

  it('bare declares nothing it does: no images, no kitty keyboard; no answers is it too; a former preset name is the default', () => {
    for (const name of ['bare', 'no answers']) {
      const c = presetNamed(name).capabilities;
      assert.equal(c.graphics, 'none', name);
      assert.equal(c.kittyKeyboard, false, name);
    }
    assert.equal(choiceOf('everything', {}).preset.name, 'twk', 'a profile this version no longer has: the default');
    assert.equal(presets.some((p) => p.name === 'everything'), false);
  });

  it("the webview's answers: the queries denied, and what it emulates", () => {
    const a = answersOf(twk.capabilities);
    assert.deepEqual(a.deny, []);
    assert.equal(a.version, 'twk-vscode(0.1.0)');
    assert.equal(a.kittyKeyboard, true);
    assert.equal(a.cellSize, true);
    assert.deepEqual(answersOf(presetNamed('no synchronized output').capabilities).deny, ['synchronizedOutput']);
    const none = answersOf(presetNamed('no answers').capabilities);
    assert.deepEqual(none.deny, ['synchronizedOutput', 'graphemes', 'inBandResize', 'margins', 'colorSchemeReports', 'colors', 'deviceAttributes']);
    assert.equal(none.version, null);
    const off = answersOf({ ...presetNamed('sixel images').capabilities, answers: false });
    assert.equal(off.kittyKeyboard, false, 'no answers: not even kitty keyboard');
    assert.equal(off.cellSize, false);
    assert.equal(off.graphics, 'sixel', 'what it shows is no answer');
  });

  it('the twk widget is the only terminal: a profile or switch of the former xterm.js is ignored, with no error', () => {
    assert.equal(choiceOf('xterm.js', {}).preset.name, 'twk', 'a profile this version has not: the default');
    const over = choiceOf('xterm.js', { terminal: 'xterm' });
    assert.deepEqual(over.capabilities, presetNamed('twk').capabilities, 'a switch it has not: left out');
    assert.equal('terminal' in over.capabilities, false);
    assert.deepEqual(changesSetting(changesFrom(presetNamed('sixel images'), choiceOf('sixel images', { terminal: 'xterm' }).capabilities)), {});
    assert.equal(describeChoice(over), 'twk');
    assert.equal(presets.some((p) => p.name === 'xterm.js'), false);
  });

  it('answers the ambiguous width the settings say, and the images the widget draws', () => {
    assert.equal(answersOf(twk.capabilities).ambiguousWidth, 1);
    assert.equal(answersOf(presetNamed('twk').capabilities, 2).ambiguousWidth, 2);
    const sixel = { ...presetNamed('twk').capabilities, graphics: 'sixel' as const };
    assert.equal(answersOf(sixel).graphics, 'sixel', 'the widget draws what the switch says');
    assert.equal(declarationOf(sixel).graphics, 'sixel');
    const kitty = { ...sixel, graphics: 'kitty' as const };
    assert.equal(answersOf(kitty).graphics, 'kitty');
    assert.equal(declarationOf(kitty).graphics, 'kitty');
    assert.equal(presetNamed('twk').capabilities.graphics, 'kitty', 'the twk profile asks for the images the widget draws');
    assert.deepEqual(graphicsKinds.map((g) => g.graphics), ['none', 'sixel', 'iterm2', 'kitty']);
  });

  it("every preset of a name of its own, the first the default, as the settings' schema has them", () => {
    assert.equal(new Set(presets.map((p) => p.name)).size, presets.length);
    assert.equal(presetNamed(undefined), presets[0]);
    // from out/test/unit/core, where this runs compiled, to the extension's package.json
    const manifest = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../../../../package.json'), 'utf8')) as {
      contributes: { configuration: { properties: Record<string, { enum?: string[]; default?: unknown; properties?: Record<string, unknown> }> } };
    };
    const settings = manifest.contributes.configuration.properties;
    assert.deepEqual(settings['twk.terminal.profile'].enum, presets.map((p) => p.name));
    assert.equal(settings['twk.terminal.profile'].default, presets[0].name);
    assert.deepEqual(Object.keys(settings['twk.terminal.capabilities'].properties ?? {}).sort(), Object.keys(twk.capabilities).sort());
  });

  it('the toggles picked: those of the labels on, the others off', () => {
    const items = toggleItems(twk.capabilities);
    assert.deepEqual(
      items.filter((i) => i.picked).map((i) => i.label),
      toggles.filter((t) => twk.capabilities[t.toggle]).map((t) => t.label),
    );
    const picked = togglesPicked(twk.capabilities, ['kitty keyboard', 'answers']);
    assert.deepEqual(
      toggles.filter((t) => picked[t.toggle]).map((t) => t.toggle),
      ['answers', 'kittyKeyboard'],
    );
    assert.equal(picked.colors, 'truecolor', 'the rest as it was');
  });
});
