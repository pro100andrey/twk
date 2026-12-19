// The tools on the cells of the twk terminal (DESIGN.md 2i.8, F13 to F16):
// the cell inspector, the frame diff, the right-click menu with its find
// bar, and the screen copied as a golden. What they do is here, over the
// widget's cells (`CellTerminal`, which TwkSurface is) and a `ToolsUi` that
// draws; the DOM that draws is dom_tools.ts. Neither imports the other's
// kind: the unit tests give this a fake of both.
import { CellInfo, ScreenCells, attrNames, colorName, screenFileOf, writeScreenFile } from '../core/screen_file.js';
import { cellAt } from './pick.js';
import type { CellToolName } from './protocol.js';
import type { CellGeometry } from './surface.js';

/** What the tools take of the widget: a twk terminal's members, not the port's. */
export interface CellTerminal {
  cellAt(x: number, y: number): CellInfo | null;
  screenCells(): ScreenCells;
  frameDiff(on: boolean): void;
  onFrameDiff(listener: (cells: readonly number[]) => void): void;
  selection(): string;
  selectAll(): void;
  findText(query: string, options?: { caseSensitive?: boolean; regex?: boolean; wholeWord?: boolean }): number;
  findNext(): void;
  findPrevious(): void;
  clearFind(): void;
  onContextMenu(listener: (x: number, y: number, hasSelection: boolean) => void): void;
  onFind(listener: (index: number, count: number) => void): void;
  cellGeometry(): CellGeometry | undefined;
}

/** What a menu entry does. */
export type MenuId = 'copy' | 'paste' | 'selectAll' | 'find' | 'golden' | 'inspector' | 'diff';

/** One entry of the right-click menu. */
export interface MenuEntry {
  readonly id: MenuId;
  readonly label: string;
  readonly enabled: boolean;
  /** Set for a switch: whether it is on. */
  readonly checked?: boolean;
  /** A line is drawn above it. */
  readonly separator?: boolean;
}

/** The find bar's callbacks, given to the UI when it opens it. */
export interface FindBar {
  /** The query or an option changed. */
  search(query: string, options: { caseSensitive: boolean; regex: boolean; wholeWord: boolean }): void;
  next(): void;
  previous(): void;
  /** The bar was closed. */
  close(): void;
}

/** What draws for the tools: the DOM in the page (dom_tools.ts). Cells are from 0, as twk's. */
export interface ToolsUi {
  /** A tooltip of [lines] at [cell]; [pinned] stays until [hideTip] (a pick's), else it follows the pointer. */
  tip(cell: { readonly x: number; readonly y: number }, lines: readonly string[], pinned: boolean): void;
  hideTip(): void;
  /** The menu at [x], [y] pixels from the screen's top left; [choose] is called with the entry the person took. */
  menu(x: number, y: number, entries: readonly MenuEntry[], choose: (id: MenuId) => void): void;
  /** The cells the last frame changed outlined, those of an earlier frame fading. */
  outline(cells: readonly { readonly x: number; readonly y: number }[]): void;
  clearOutline(): void;
  showFind(bar: FindBar): void;
  hideFind(): void;
  /** The matches of the find: the current one's index (-1 for none) and how many. */
  findCount(index: number, count: number): void;
}

/** The cells as runs along their rows: the neighbours of a row in one rectangle, rows from the top, runs from the left. */
export function cellRuns(cells: readonly { readonly x: number; readonly y: number }[]): { x: number; y: number; width: number }[] {
  const sorted = [...cells].sort((a, b) => a.y - b.y || a.x - b.x);
  const runs: { x: number; y: number; width: number }[] = [];
  for (const { x, y } of sorted) {
    const last = runs.at(-1);
    if (last && last.y === y && last.x + last.width === x) {
      last.width++;
    } else if (!last || last.y !== y || last.x + last.width < x) {
      runs.push({ x, y, width: 1 });
    }
  }
  return runs;
}

const hex = (cp: number) => `U+${cp.toString(16).toUpperCase().padStart(4, '0')}`;

/** The code points of [text], as `U+0065 U+0301`. */
export function codePoints(text: string): string {
  return [...text].map((c) => hex(c.codePointAt(0)!)).join(' ');
}

/** The colour as the inspector says it: `default`, `red`, `#102030`, `indexed(33)`. */
const colorLine = (color: number) => colorName(color);

/** What the inspector says of the cell at column [x], row [y]: one line each. */
export function describeCell(x: number, y: number, cell: CellInfo): string[] {
  const lines = [`cell ${x},${y}`];
  if (cell.width === 0) {
    lines.push('the second half of a wide glyph');
  } else {
    lines.push(`text ${JSON.stringify(cell.text)} ${codePoints(cell.text)}`);
    lines.push(`width ${cell.width}`);
  }
  lines.push(`fg ${colorLine(cell.fg)}, bg ${colorLine(cell.bg)}${cell.ul !== 0 ? `, underline ${colorLine(cell.ul)}` : ''}`);
  const attrs = attrNames(cell.attrs);
  lines.push(`attributes ${attrs.length === 0 ? 'none' : attrs.join(' ')}`);
  if (cell.link) {
    lines.push(`link ${cell.link}`);
  }
  return lines;
}

/** The entries of the menu, for a screen with or without a selection and the switches as they are. */
export function menuEntries(state: { readonly hasSelection: boolean; readonly inspector: boolean; readonly diff: boolean }): MenuEntry[] {
  return [
    { id: 'copy', label: 'Copy', enabled: state.hasSelection },
    { id: 'paste', label: 'Paste', enabled: true },
    { id: 'selectAll', label: 'Select All', enabled: true },
    { id: 'find', label: 'Find…', enabled: true, separator: true },
    { id: 'golden', label: 'Copy Screen as Golden', enabled: true, separator: true },
    { id: 'inspector', label: 'Cell Inspector', enabled: true, checked: state.inspector },
    { id: 'diff', label: 'Frame Diff', enabled: true, checked: state.diff },
  ];
}

/** What the tools tell the extension. */
export type ToolsPost = (message: { readonly type: 'request'; readonly request: { readonly type: 'clipboard'; readonly text: string } } | { readonly type: 'paste' }) => void;

/** The screen of [term] as a golden screen file, put on the editor's clipboard through [post]; the text, for a test to read. */
export function copyScreenAsGolden(term: { screenCells(): ScreenCells }, post: ToolsPost): string {
  const text = writeScreenFile(screenFileOf(term.screenCells()));
  post({ type: 'request', request: { type: 'clipboard', text } });
  return text;
}

export class CellTools {
  private inspecting = false;
  private diffing = false;
  private pinned = false;
  private golden: string | undefined;

  constructor(
    private readonly term: CellTerminal,
    private readonly ui: ToolsUi,
    private readonly post: ToolsPost,
  ) {
    term.onContextMenu((x, y, hasSelection) => this.ui.menu(x, y, menuEntries({ hasSelection, inspector: this.inspecting, diff: this.diffing }), (id) => this.choose(id)));
    term.onFrameDiff((cells) => {
      if (this.diffing) {
        const changed: { x: number; y: number }[] = [];
        for (let i = 0; i + 1 < cells.length; i += 2) {
          changed.push({ x: cells[i], y: cells[i + 1] });
        }
        this.ui.outline(changed);
      }
    });
    term.onFind((index, count) => this.ui.findCount(index, count));
  }

  /** The text of the last screen copied as a golden, for a test to read. */
  get lastGolden(): string | undefined {
    return this.golden;
  }

  /** The cell under the pointer at [clientX], [clientY], and its tooltip where the inspector is on. A pick's tip stays. */
  hover(clientX: number, clientY: number): void {
    if (!this.inspecting || this.pinned) {
      return;
    }
    const at = this.cellUnder(clientX, clientY);
    if (at === undefined) {
      this.ui.hideTip();
      return;
    }
    const cell = this.term.cellAt(at.x, at.y);
    if (cell === null) {
      this.ui.hideTip();
    } else {
      this.ui.tip(at, describeCell(at.x, at.y, cell), false);
    }
  }

  /** The pointer left the screen. */
  leave(): void {
    if (!this.pinned) {
      this.ui.hideTip();
    }
  }

  /** A click in the pick mode picked the cell [x], [y]: its tip stays until the pick ends or another cell is picked. */
  picked(x: number, y: number): void {
    const cell = this.term.cellAt(x, y);
    if (cell === null) {
      return;
    }
    this.pinned = true;
    this.ui.tip({ x, y }, describeCell(x, y, cell), true);
  }

  /** The pick mode ended. */
  pickEnded(): void {
    this.pinned = false;
    this.ui.hideTip();
  }

  private cellUnder(clientX: number, clientY: number): { x: number; y: number } | undefined {
    const box = this.term.cellGeometry();
    return box ? cellAt(clientX - box.left, clientY - box.top, box.width, box.height, box.columns, box.lines) : undefined;
  }

  private choose(id: MenuId): void {
    switch (id) {
      case 'copy': {
        const text = this.term.selection();
        if (text) {
          this.post({ type: 'request', request: { type: 'clipboard', text } });
        }
        break;
      }
      case 'paste':
        this.post({ type: 'paste' });
        break;
      case 'selectAll':
        this.term.selectAll();
        break;
      case 'find':
        this.openFind();
        break;
      case 'golden':
      case 'inspector':
      case 'diff':
        this.run(id);
        break;
    }
  }

  /** Runs [tool] as its menu entry does, for the palette's commands: the golden is copied, the inspector and the frame diff switched. */
  run(tool: CellToolName): void {
    switch (tool) {
      case 'golden':
        this.golden = copyScreenAsGolden(this.term, this.post);
        break;
      case 'inspector':
        this.inspecting = !this.inspecting;
        if (!this.inspecting) {
          this.ui.hideTip();
        }
        break;
      case 'diff':
        this.diffing = !this.diffing;
        this.term.frameDiff(this.diffing);
        if (!this.diffing) {
          this.ui.clearOutline();
        }
        break;
    }
  }

  /** Opens the find bar (Ctrl+F's, too, where the page binds it). */
  openFind(): void {
    this.ui.showFind({
      search: (query, options) => {
        if (query === '') {
          this.term.clearFind();
          this.ui.findCount(-1, 0);
        } else {
          this.term.findText(query, options);
        }
      },
      next: () => this.term.findNext(),
      previous: () => this.term.findPrevious(),
      close: () => {
        this.term.clearFind();
        this.ui.hideFind();
      },
    });
  }

  /** Whether the inspector is on, for the page to show. */
  get inspectorOn(): boolean {
    return this.inspecting;
  }

  /** Whether the frame diff is on. */
  get diffOn(): boolean {
    return this.diffing;
  }
}
