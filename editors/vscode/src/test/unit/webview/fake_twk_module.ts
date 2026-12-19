// The widget's module (webview/twk_surface.ts's TwkModule) with no wasm
// behind it: a terminal whose screen is the FakeSurface's grid, which
// records what the surface asks of it. What TwkSurface's contract is held
// over, and what its own tests look at.
import { Answers } from '../../../core/capabilities';
import { TerminalFont } from '../../../core/font';
import { TerminalRequest } from '../../../core/emulation';
import { CellGeometry, ScreenSnapshot } from '../../../webview/surface';
import { TwkFindOptions, TwkModule, TwkTerminal, TwkTerminalOptions, TwkTheme } from '../../../webview/twk_surface';
import { CellInfo, ScreenCells } from '../../../core/screen_file';
import { FakeSurface } from './fake_surface';

export class FakeTwkTerminal implements TwkTerminal {
  readonly screen = new FakeSurface();
  readonly writes: Uint8Array[] = [];
  readonly themes: TwkTheme[] = [];
  readonly fonts: TerminalFont[] = [];
  readonly schemes: string[] = [];
  readonly configured: Answers[] = [];
  keyHandler: ((event: KeyboardEvent) => boolean) | null = null;
  geometry: CellGeometry | null = null;
  disposed = false;

  constructor(
    readonly host: unknown,
    readonly options: TwkTerminalOptions,
  ) {
    this.screen.resize(options.columns, options.rows);
  }

  get columns(): number {
    return this.screen.columns;
  }
  get lines(): number {
    return this.screen.lines;
  }

  write(data: Uint8Array, parsed: (() => void) | null): void {
    this.writes.push(data);
    this.screen.write(data, parsed ?? undefined);
  }
  reset(): void {
    this.screen.reset();
  }
  resize(columns: number, lines: number): void {
    this.screen.resize(columns, lines);
  }
  fit(): void {}
  focus(): void {
    this.screen.focus();
  }
  paste(text: string): void {
    this.screen.paste(text);
  }
  selection(): string {
    return this.screen.selection();
  }
  /** What the surface asked of the widget's selection and find, in order. */
  readonly selectionCalls: string[] = [];
  /** What each find finds: the number of matches, by query. */
  matches = new Map<string, number>();
  private readonly copies: ((text: string) => void)[] = [];
  private readonly menus: ((x: number, y: number, hasSelection: boolean) => void)[] = [];
  private readonly finds: ((index: number, count: number) => void)[] = [];
  selectAll(): void {
    this.selectionCalls.push('selectAll');
  }
  clearSelection(): void {
    this.selectionCalls.push('clearSelection');
  }
  findText(query: string, options?: TwkFindOptions): number {
    this.selectionCalls.push(`findText ${query} ${JSON.stringify(options ?? {})}`);
    const count = this.matches.get(query) ?? 0;
    this.finds.forEach((l) => l(count === 0 ? -1 : count - 1, count));
    return count;
  }
  findNext(): void {
    this.selectionCalls.push('findNext');
  }
  findPrevious(): void {
    this.selectionCalls.push('findPrevious');
  }
  clearFind(): void {
    this.selectionCalls.push('clearFind');
  }
  onCopy(listener: (text: string) => void): void {
    this.copies.push(listener);
  }
  onContextMenu(listener: (x: number, y: number, hasSelection: boolean) => void): void {
    this.menus.push(listener);
  }
  onFind(listener: (index: number, count: number) => void): void {
    this.finds.push(listener);
  }
  /** The widget says a selection was just made (copy on select). */
  copied(text: string): void {
    this.copies.forEach((l) => l(text));
  }
  /** The widget says a right click was left to the page. */
  rightClick(x: number, y: number, hasSelection: boolean): void {
    this.menus.forEach((l) => l(x, y, hasSelection));
  }
  /** What the widget says of each cell, by `x,y`: a blank cell for the others. */
  readonly cellInfos = new Map<string, CellInfo>();
  screenCellsOf: ScreenCells | undefined;
  readonly diffOn: boolean[] = [];
  private readonly diffs: ((cells: readonly number[]) => void)[] = [];
  cellAt(x: number, y: number): CellInfo | null {
    if (x < 0 || y < 0 || x >= this.columns || y >= this.lines) {
      return null;
    }
    return this.cellInfos.get(`${x},${y}`) ?? { text: ' ', width: 1, fg: 0, bg: 0, ul: 0, attrs: 0, link: null };
  }
  screenCells(): ScreenCells {
    return this.screenCellsOf ?? { columns: this.columns, lines: this.lines, cursor: null, cells: [] };
  }
  frameDiff(on: boolean): void {
    this.diffOn.push(on);
  }
  onFrameDiff(listener: (cells: readonly number[]) => void): void {
    this.diffs.push(listener);
  }
  /** The widget says a frame changed these cells. */
  framed(cells: readonly number[]): void {
    this.diffs.forEach((l) => l(cells));
  }
  setTheme(theme: TwkTheme): void {
    this.themes.push(theme);
  }
  setColorScheme(kind: 'dark' | 'light'): void {
    this.schemes.push(kind);
  }
  setFont(font: TerminalFont): void {
    this.fonts.push(font);
  }
  onInput(listener: (data: string, binary: boolean) => void): void {
    this.screen.onInput(listener);
  }
  onResize(listener: (columns: number, lines: number) => void): void {
    this.screen.onResize(listener);
  }
  onRequest(listener: (request: TerminalRequest) => void): void {
    this.screen.requests(listener);
  }
  /** The widget says a link was activated, which it does as a request. */
  activateLink(uri: string): void {
    this.screen.emit({ type: 'openLink', uri });
  }
  /** The widget says a file of the text was activated. */
  activateFile(path: string, line = 1, column = 1): void {
    this.screen.emit({ type: 'openFile', path, line, column });
  }
  beforeKey(handler: ((event: KeyboardEvent) => boolean) | null): void {
    this.keyHandler = handler;
  }
  snapshot(): ScreenSnapshot {
    return this.screen.snapshot();
  }
  cursorRow(): number {
    return this.screen.cursorRow();
  }
  cellGeometry(): CellGeometry | null {
    return this.geometry;
  }
  pointerShape(css: string | null): void {
    this.screen.pointerShape(css);
  }
  configure(answers: Answers): void {
    this.configured.push(answers);
    this.screen.configure(answers);
  }
  dispose(): void {
    this.disposed = true;
  }
}

export class FakeTwkModule implements TwkModule {
  readonly created: FakeTwkTerminal[] = [];

  create(host: HTMLElement, options: TwkTerminalOptions): FakeTwkTerminal {
    const terminal = new FakeTwkTerminal(host, options);
    this.created.push(terminal);
    return terminal;
  }
}
