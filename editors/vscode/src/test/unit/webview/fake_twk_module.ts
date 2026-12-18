// The widget's module (webview/twk_surface.ts's TwkModule) with no wasm
// behind it: a terminal whose screen is the FakeSurface's grid, which
// records what the surface asks of it. What TwkSurface's contract is held
// over, and what its own tests look at.
import { Answers } from '../../../core/capabilities';
import { TerminalRequest } from '../../../core/emulation';
import { CellGeometry, ScreenSnapshot } from '../../../webview/surface';
import { TwkModule, TwkTerminal, TwkTerminalOptions, TwkTheme } from '../../../webview/twk_surface';
import { FakeSurface } from './fake_surface';

export class FakeTwkTerminal implements TwkTerminal {
  readonly screen = new FakeSurface();
  readonly writes: Uint8Array[] = [];
  readonly themes: TwkTheme[] = [];
  readonly fonts: [string, number][] = [];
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
  setTheme(theme: TwkTheme): void {
    this.themes.push(theme);
  }
  setFont(fontFamily: string, fontSize: number): void {
    this.fonts.push([fontFamily, fontSize]);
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
