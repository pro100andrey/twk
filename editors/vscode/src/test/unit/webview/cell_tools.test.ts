// The cell tools (webview/cell_tools.ts) over a fake of the widget and a fake
// of what draws: the inspector's lines, the menu and what each entry does,
// the frame diff's outlines, the find bar, and the screen as a golden. The
// DOM that draws is run in Chrome by tool/webview_check.cjs.
import * as assert from 'node:assert/strict';

import { CellInfo } from '../../../core/screen_file';
import { CellTools, FindBar, MenuEntry, MenuId, ToolsPost, ToolsUi, cellRuns, copyScreenAsGolden, codePoints, describeCell, menuEntries } from '../../../webview/cell_tools';
import { TwkSurface } from '../../../webview/twk_surface';
import { FakeTwkModule, FakeTwkTerminal } from './fake_twk_module';

const cell = (text: string, more: Partial<CellInfo> = {}): CellInfo => ({ text, width: 1, fg: 0, bg: 0, ul: 0, attrs: 0, link: null, ...more });

class FakeUi implements ToolsUi {
  readonly events: string[] = [];
  tips: { x: number; y: number; lines: readonly string[]; pinned: boolean }[] = [];
  menus: { x: number; y: number; entries: readonly MenuEntry[]; choose: (id: MenuId) => void }[] = [];
  outlines: { x: number; y: number }[][] = [];
  bar: FindBar | undefined;
  counts: [number, number][] = [];
  tip(c: { x: number; y: number }, lines: readonly string[], pinned: boolean): void {
    this.tips.push({ ...c, lines, pinned });
    this.events.push('tip');
  }
  hideTip(): void {
    this.events.push('hideTip');
  }
  menu(x: number, y: number, entries: readonly MenuEntry[], choose: (id: MenuId) => void): void {
    this.menus.push({ x, y, entries, choose });
  }
  outline(cells: readonly { x: number; y: number }[]): void {
    this.outlines.push([...cells]);
  }
  clearOutline(): void {
    this.events.push('clearOutline');
  }
  showFind(bar: FindBar): void {
    this.bar = bar;
    this.events.push('showFind');
  }
  hideFind(): void {
    this.bar = undefined;
    this.events.push('hideFind');
  }
  findCount(index: number, count: number): void {
    this.counts.push([index, count]);
  }
}

describe('the cell tools', () => {
  let term: FakeTwkTerminal;
  let ui: FakeUi;
  let posted: Parameters<ToolsPost>[0][];
  let tools: CellTools;
  const choose = (id: MenuId) => {
    term.rightClick(10, 20, false);
    ui.menus.at(-1)!.choose(id);
  };

  beforeEach(() => {
    // the surface over the fake widget, as the page has it
    const module = new FakeTwkModule();
    const surface = new TwkSurface({ fontFamily: 'm', fontSize: 14, theme: {} }, module);
    surface.open({} as HTMLElement);
    term = module.created[0];
    term.screen.resize(10, 4);
    // 100 by 40 pixels: 10 by 10 each cell
    term.geometry = { left: 5, top: 5, width: 100, height: 40, columns: 10, lines: 4 };
    ui = new FakeUi();
    posted = [];
    tools = new CellTools(surface, ui, (m) => posted.push(m));
  });

  describe('the cell inspector', () => {
    it('says the code points, width, colours, attributes and link of a cell', () => {
      assert.equal(codePoints('é'), 'U+0065 U+0301');
      assert.deepEqual(describeCell(3, 1, cell('é', { fg: 0x2000000 | 1, bg: 0x1000000 | 0x010203, attrs: 1 | 4, link: 'http://x' })), [
        'cell 3,1',
        'text "é" U+0065 U+0301',
        'width 1',
        'fg red, bg #010203',
        'attributes bold italic',
        'link http://x',
      ]);
      assert.deepEqual(describeCell(0, 0, { ...cell('界'), width: 2, ul: 0x2000000 | 9 }).slice(2), ['width 2', 'fg default, bg default, underline brightRed', 'attributes none']);
      assert.equal(describeCell(1, 0, { ...cell(''), width: 0 })[1], 'the second half of a wide glyph');
    });

    it('is off until the menu turns it on; then the pointer over a cell shows its tip, and off the screen none', () => {
      tools.hover(25, 15);
      assert.equal(ui.tips.length, 0);
      choose('inspector');
      assert.equal(tools.inspectorOn, true);
      term.cellInfos.set('2,1', cell('x', { attrs: 1 }));
      tools.hover(5 + 25, 5 + 15);
      assert.equal(ui.tips.length, 1);
      assert.deepEqual([ui.tips[0].x, ui.tips[0].y, ui.tips[0].pinned], [2, 1, false]);
      assert.equal(ui.tips[0].lines[1], 'text "x" U+0078');
      ui.events.length = 0;
      tools.hover(500, 500);
      assert.deepEqual(ui.events, ['hideTip']);
      tools.hover(5 + 25, 5 + 15);
      tools.leave();
      assert.equal(ui.events.at(-1), 'hideTip');
      choose('inspector');
      assert.equal(tools.inspectorOn, false);
      assert.equal(ui.events.at(-1), 'hideTip');
    });

    it("shows a picked cell's tip, pinned, even with the inspector off, until the pick ends", () => {
      tools.picked(4, 2);
      assert.deepEqual([ui.tips[0].x, ui.tips[0].y, ui.tips[0].pinned], [4, 2, true]);
      choose('inspector');
      tools.hover(5 + 25, 5 + 15);
      assert.equal(ui.tips.length, 1, 'the pointer does not move a pinned tip');
      tools.leave();
      assert.notEqual(ui.events.at(-1), 'hideTip');
      tools.pickEnded();
      assert.equal(ui.events.at(-1), 'hideTip');
      tools.picked(40, 40);
      assert.equal(ui.tips.length, 1, 'a cell off the screen shows nothing');
    });
  });

  describe('the right-click menu', () => {
    it('lists copy only where something is selected, and the switches as they are', () => {
      assert.deepEqual(
        menuEntries({ hasSelection: false, inspector: false, diff: true }).map((e) => [e.id, e.enabled, e.checked]),
        [['copy', false, undefined], ['paste', true, undefined], ['selectAll', true, undefined], ['find', true, undefined], ['golden', true, undefined], ['inspector', true, false], ['diff', true, true]],
      );
      term.rightClick(7, 9, true);
      assert.deepEqual([ui.menus[0].x, ui.menus[0].y, ui.menus[0].entries[0].enabled], [7, 9, true]);
    });

    it("copy sends the selection to the editor's clipboard, nothing where there is none", () => {
      term.screen.selectionText = 'picked text';
      choose('copy');
      assert.deepEqual(posted, [{ type: 'request', request: { type: 'clipboard', text: 'picked text' } }]);
      posted.length = 0;
      term.screen.selectionText = '';
      choose('copy');
      assert.deepEqual(posted, []);
    });

    it('paste asks the extension for the clipboard; select all selects all', () => {
      choose('paste');
      assert.deepEqual(posted, [{ type: 'paste' }]);
      choose('selectAll');
      assert.deepEqual(term.selectionCalls, ['selectAll']);
    });

    it('copy as golden sends the screen as twk_test writes it: text, styles, legend and the cursor', () => {
      term.screenCellsOf = {
        columns: 2,
        lines: 1,
        cursor: [1, 0],
        cells: [[cell('a', { attrs: 1 }), cell('b')]],
      };
      choose('golden');
      const text = 'screen 2×1, cursor at 1,0\ntext\n│ab│\nstyles\n│a │\nlegend\na bold\n';
      assert.deepEqual(posted, [{ type: 'request', request: { type: 'clipboard', text } }]);
      assert.equal(tools.lastGolden, text);
    });
  });

  describe('the tools run without the menu (the palette commands)', () => {
    it('golden puts the screen on the clipboard as the menu entry does, and keeps it', () => {
      term.screenCellsOf = { columns: 2, lines: 1, cursor: null, cells: [[cell('a'), cell('b')]] };
      tools.run('golden');
      const text = 'screen 2×1, cursor hidden\ntext\n│ab│\nstyles\n│  │\nlegend\n';
      assert.deepEqual(posted, [{ type: 'request', request: { type: 'clipboard', text } }]);
      assert.equal(tools.lastGolden, text);
    });

    it('inspector and diff switch as the menu entries do, and the menu shows it', () => {
      tools.run('inspector');
      assert.equal(tools.inspectorOn, true);
      tools.run('diff');
      assert.deepEqual(term.diffOn, [true]);
      assert.equal(tools.diffOn, true);
      term.rightClick(1, 1, false);
      assert.deepEqual(ui.menus.at(-1)!.entries.filter((e) => e.checked !== undefined).map((e) => [e.id, e.checked]), [['inspector', true], ['diff', true]]);
      tools.run('inspector');
      tools.run('diff');
      assert.deepEqual([tools.inspectorOn, tools.diffOn, term.diffOn], [false, false, [true, false]]);
    });

    it('the golden is made of the cells of any terminal that has them, with no tools made (the xterm.js page)', () => {
      const sent: unknown[] = [];
      copyScreenAsGolden({ screenCells: () => ({ columns: 1, lines: 1, cursor: [0, 0], cells: [[cell('x')]] }) }, (m) => sent.push(m));
      assert.deepEqual(sent, [{ type: 'request', request: { type: 'clipboard', text: 'screen 1×1, cursor at 0,0\ntext\n│x│\nstyles\n│ │\nlegend\n' } }]);
    });
  });

  describe('the frame diff', () => {
    it('draws each row of changed cells as runs: neighbours in one rectangle', () => {
      assert.deepEqual(cellRuns([{ x: 3, y: 1 }, { x: 0, y: 0 }, { x: 1, y: 0 }, { x: 2, y: 0 }, { x: 5, y: 0 }, { x: 4, y: 1 }]), [
        { x: 0, y: 0, width: 3 },
        { x: 5, y: 0, width: 1 },
        { x: 3, y: 1, width: 2 },
      ]);
      assert.deepEqual(cellRuns([]), []);
    });

    it('is told to the widget on and off, outlines what a frame changed while on, clears when off', () => {
      term.framed([0, 0]);
      assert.deepEqual(ui.outlines, [], 'off: nothing drawn');
      choose('diff');
      assert.deepEqual(term.diffOn, [true]);
      term.framed([1, 2, 3, 0]);
      assert.deepEqual(ui.outlines, [[{ x: 1, y: 2 }, { x: 3, y: 0 }]]);
      choose('diff');
      assert.deepEqual(term.diffOn, [true, false]);
      assert.equal(ui.events.at(-1), 'clearOutline');
      term.framed([1, 1]);
      assert.equal(ui.outlines.length, 1);
    });
  });

  describe('the find bar', () => {
    it('opens from the menu; a query searches with its options, an empty one clears, close ends the find', () => {
      choose('find');
      assert.ok(ui.bar);
      term.matches.set('abc', 3);
      ui.bar.search('abc', { caseSensitive: true, regex: false, wholeWord: false });
      assert.deepEqual(term.selectionCalls, ['findText abc {"caseSensitive":true,"regex":false,"wholeWord":false}']);
      assert.deepEqual(ui.counts, [[2, 3]], "the widget's count reaches the bar");
      ui.bar.next();
      ui.bar.previous();
      ui.bar.search('', { caseSensitive: false, regex: false, wholeWord: false });
      assert.deepEqual(ui.counts.at(-1), [-1, 0]);
      ui.bar.close();
      assert.deepEqual(term.selectionCalls.slice(1), ['findNext', 'findPrevious', 'clearFind', 'clearFind']);
      assert.equal(ui.bar, undefined);
    });
  });
});
