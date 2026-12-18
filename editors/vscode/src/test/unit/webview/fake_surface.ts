// A terminal surface (webview/surface.ts) with no emulator behind it: a grid
// of text, the few sequences the contract test writes to it, the replies and
// requests they ask for. What a page's code (the shell's, the trace
// viewer's) is tested against, and what the contract of the port is held to
// beside the real adapter.
import { Answers } from '../../../core/capabilities';
import { TerminalRequest, cwdOf, notificationOf, titleOf } from '../../../core/emulation';
import { ScreenCells } from '../../../core/screen_file';
import { CellGeometry, ScreenSnapshot, TerminalSurface } from '../../../webview/surface';
import { TerminalTheme } from '../../../webview/theme';

export class FakeSurface implements TerminalSurface {
  columns = 80;
  lines = 24;
  theme: TerminalTheme = {};
  colorScheme: 'dark' | 'light' | undefined;
  font: { readonly family: string; readonly size: number } | undefined;
  focused = 0;
  shape: string | null = null;
  geometry: CellGeometry | undefined;
  opened: unknown;
  disposed = false;
  private grid: string[] = [];
  private marks = new Set<string>();
  private x = 0;
  private y = 0;
  private background = false;
  private bracketed = false;
  private answers: Answers | undefined;
  private readonly inputs: ((data: string, binary: boolean) => void)[] = [];
  private readonly resizes: ((columns: number, lines: number) => void)[] = [];
  private readonly asked: ((request: TerminalRequest) => void)[] = [];
  private keyHandler: ((event: KeyboardEvent) => boolean) | undefined;

  open(host: unknown): void {
    this.opened = host;
  }
  dispose(): void {
    this.disposed = true;
  }

  write(data: string | Uint8Array, parsed?: () => void): void {
    const text = typeof data === 'string' ? data : new TextDecoder().decode(data);
    const token = /\x1b\[([?]?[\d;]*)(\$?[a-zA-Z])|\x1b\]([^\x07\x1b]*)(?:\x07|\x1b\\)|\r|\n|[^\x1b\r\n]+/g;
    for (const m of text.matchAll(token)) {
      if (m[2] !== undefined) {
        this.csi(m[1], m[2]);
      } else if (m[3] !== undefined) {
        const code = /^(\d+);/.exec(m[3])?.[1];
        const own = code === '0' || code === '2' ? titleOf(m[3].slice(2)) : code === '7' ? cwdOf(m[3].slice(2)) : undefined;
        if (own) {
          this.asked.forEach((l) => l(own));
        }
        const request = m[3].startsWith('777;') ? notificationOf(m[3].slice(4)) : undefined;
        if (request && this.answers?.notifications) {
          this.asked.forEach((l) => l(request));
        }
      } else if (m[0] === '\r') {
        this.x = 0;
      } else if (m[0] === '\n') {
        this.y = Math.min(this.lines - 1, this.y + 1);
      } else {
        for (const ch of m[0]) {
          const row = (this.grid[this.y] ?? '').padEnd(this.x, ' ');
          this.grid[this.y] = row.slice(0, this.x) + ch + row.slice(this.x + 1);
          if (this.background) {
            this.marks.add(`${this.y},${this.x}`);
          }
          this.x++;
        }
      }
    }
    queueMicrotask(() => parsed?.());
  }

  private csi(params: string, final: string): void {
    if (final === 'm') {
      this.background = params.split(';').includes('44');
    } else if (params === '?2004' && (final === 'h' || final === 'l')) {
      this.bracketed = final === 'h';
    } else if (params === '5' && final === 'n') {
      this.inputs.forEach((l) => l('\x1b[0n', false));
    }
  }

  reset(): void {
    this.grid = [];
    this.marks.clear();
    this.x = this.y = 0;
    this.background = this.bracketed = false;
  }

  resize(columns: number, lines: number): void {
    if (columns !== this.columns || lines !== this.lines) {
      this.columns = columns;
      this.lines = lines;
      this.resizes.forEach((l) => l(columns, lines));
    }
  }

  fit(): void {}
  focus(): void {
    this.focused++;
  }
  paste(text: string): void {
    const lined = text.replace(/\r?\n/g, '\r');
    this.inputs.forEach((l) => l(this.bracketed ? `\x1b[200~${lined}\x1b[201~` : lined, false));
  }
  /** What the fake says is selected. */
  selectionText = '';
  selection(): string {
    return this.selectionText;
  }
  setTheme(theme: TerminalTheme): void {
    this.theme = theme;
  }
  setColorScheme(kind: 'dark' | 'light'): void {
    this.colorScheme = kind;
  }
  setFont(family: string, size: number): void {
    this.font = { family, size };
  }
  onInput(listener: (data: string, binary: boolean) => void): void {
    this.inputs.push(listener);
  }
  onResize(listener: (columns: number, lines: number) => void): void {
    this.resizes.push(listener);
  }
  beforeKey(handler: (event: KeyboardEvent) => boolean): void {
    this.keyHandler = handler;
  }
  /** A key event given to the page's handler; whether the page took it. */
  key(event: KeyboardEvent): boolean {
    return this.keyHandler?.(event) ?? false;
  }
  cursorRow(): number {
    return this.y;
  }
  snapshot(): ScreenSnapshot {
    const rows = Array.from({ length: this.lines }, (_, y) => (this.grid[y] ?? '').trimEnd());
    const backgrounds = rows.map((_, y) => {
      let bg = '';
      for (let x = 0; x < this.columns; x++) {
        bg += this.marks.has(`${y},${x}`) ? '#' : ' ';
      }
      return bg.trimEnd();
    });
    return { buffer: 'normal', rows, backgrounds, cursorRow: this.y };
  }
  screenCells(): ScreenCells {
    const rows = this.snapshot().rows;
    const cells = rows.map((r) => Array.from({ length: this.columns }, (_, x) => ({ text: r[x] ?? ' ', width: 1 as const, fg: 0, bg: 0, ul: 0, attrs: 0, link: null })));
    return { columns: this.columns, lines: this.lines, cursor: [Math.min(this.x, this.columns - 1), this.y], cells };
  }
  cellGeometry(): CellGeometry | undefined {
    return this.geometry;
  }
  pointerShape(css: string | null): void {
    this.shape = css;
  }
  configure(answers: Answers): void {
    this.answers = answers;
  }
  requests(listener: (request: TerminalRequest) => void): void {
    this.asked.push(listener);
  }
  /** A request the app made, as the terminal would pass it on. */
  emit(request: TerminalRequest): void {
    this.asked.forEach((l) => l(request));
  }
}
