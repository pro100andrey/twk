// twk's own emulator for the unit tests, without a page: packages/twk_web's
// web/headless_terminal.dart compiled by dart2wasm (xtask's `vscode-terminal`,
// or `npm run build:terminal`; tool/copy_terminal.js puts the files in
// out/test/headless/) and run under node. What a real twk app is run over,
// and a recording played into, where a test reads the screen as text.
import * as fs from 'node:fs';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';

import { Answers } from '../../core/capabilities';
import { TerminalRequest } from '../../core/emulation';

/** What of the screen a snapshot says: as webview/surface.ts's. */
export interface HeadlessSnapshot {
  readonly buffer: 'normal' | 'alternate';
  readonly rows: string[];
  readonly backgrounds: string[];
  readonly cursorRow: number;
}

/** One terminal of the emulator: the object `HeadlessTerminal` (lib/src/terminal/headless.dart) is to JavaScript. */
export interface HeadlessTerm {
  /** Parses [data], the app's output, now. */
  write(data: Uint8Array): void;
  /** [listener] gets what the app is to receive: the terminal's answers to its queries. */
  onInput(listener: (data: string, binary: boolean) => void): void;
  onRequest(listener: (request: TerminalRequest) => void): void;
  /** What it answers and passes on from now on. */
  configure(answers: Answers): void;
  setColorScheme(kind: 'dark' | 'light'): void;
  /** Types a key as the widget's input does, encoded as the app asked; [code] is a twk `KeyCode`'s name, [modifiers] its `Mod` bits (shift 1, alt 2, ctrl 4, super 8), [kind] a `KeyKind`'s name, [kittyCode] the code of a modifier key (57441, the left Shift) or 0. Whether it was sent. */
  sendKey(code: string, char: string, modifiers: number, kind: 'press' | 'repeat' | 'release', kittyCode: number): boolean;
  /** The kitty keyboard flags the app has pushed now. */
  keyboardFlags(): number;
  resize(columns: number, lines: number): void;
  reset(): void;
  readonly columns: number;
  readonly lines: number;
  /** The screen, a string a row, each without its trailing spaces. */
  rows(): string[];
  bufferType(): 'normal' | 'alternate';
  cursorRow(): number;
  snapshot(): HeadlessSnapshot;
}

interface Headless {
  create(options: { columns?: number; rows?: number; ambiguousWidth?: 1 | 2 }): HeadlessTerm;
}

interface Dart2WasmLoader {
  compileStreaming(source: Promise<Response>): Promise<{ instantiate(imports: object): Promise<{ invokeMain(): Promise<unknown> | unknown }> }>;
}

// the compiled module is ES; this file is not, and tsc leaves `import()` of a variable to node
const importModule = new Function('url', 'return import(url)') as (url: string) => Promise<unknown>;

const directory = path.resolve(__dirname, '..', 'headless');
let loaded: Promise<Headless> | undefined;
let ready: Headless | undefined;

/** Compiles and runs the emulator once; the terminals are made after it with [headlessTerminal]. */
export function loadHeadless(): Promise<void> {
  loaded ??= (async () => {
    const loader = (await importModule(pathToFileURL(path.join(directory, 'headless.mjs')).href)) as Dart2WasmLoader;
    const wasm = new Response(fs.readFileSync(path.join(directory, 'headless.wasm')), { headers: { 'content-type': 'application/wasm' } });
    const instance = await (await loader.compileStreaming(Promise.resolve(wasm))).instantiate({});
    await instance.invokeMain();
    const made = (globalThis as { twkHeadless?: Headless }).twkHeadless;
    if (!made) {
      throw new Error('the headless module made no twkHeadless');
    }
    ready = made;
    return made;
  })();
  return loaded.then(() => undefined);
}

/** [term] as what the trace replay writes to (webview/trace_replay.ts): its writes are parsed at once, so the callback comes at once. */
export function replayTerminal(term: HeadlessTerm): { reset(): void; resize(columns: number, rows: number): void; write(data: string, callback?: () => void): void } {
  const encoder = new TextEncoder();
  return {
    reset: () => term.reset(),
    resize: (columns, rows) => term.resize(columns, rows),
    write: (data, callback) => {
      term.write(encoder.encode(data));
      callback?.();
    },
  };
}

/** A terminal of [columns] by [rows]; [loadHeadless] came first (a `before` hook). */
export function headlessTerminal(columns: number, rows: number): HeadlessTerm {
  if (!ready) {
    throw new Error('the headless emulator is not loaded: call loadHeadless() in a before hook');
  }
  return ready.create({ columns, rows });
}
