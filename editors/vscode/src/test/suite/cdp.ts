// A real pointer for the suite: the Chrome DevTools protocol of the VS Code
// that runs it (runTest.ts starts it with --remote-debugging-port=0, which
// writes the port to DevToolsActivePort in its user-data directory), so that
// a right click is the browser's own input event, routed to the webview's
// frame as a person's would be, not a message the page was told. Node 22's
// WebSocket, nothing else. Only the suite uses it.
import * as fs from 'node:fs';
import * as path from 'node:path';
import * as zlib from 'node:zlib';

interface Socket {
  onopen: (() => void) | null;
  onmessage: ((event: { data: unknown }) => void) | null;
  onerror: ((event: unknown) => void) | null;
  send(data: string): void;
  close(): void;
}

type Pending = { resolve: (value: Record<string, unknown>) => void; reject: (error: Error) => void };

/** Modifier bits of the DevTools input events. */
export const Modifier = { alt: 1, ctrl: 2, meta: 4, shift: 8 } as const;

/** A key to press: `key` and `code` as the DOM has them, `text` what it types, `keyCode` the legacy number. */
export interface KeySpec {
  key: string;
  code: string;
  text?: string;
  keyCode?: number;
  modifiers?: number;
}

/** What a mouse event may carry besides its place. */
export interface MouseSpec {
  button?: 'left' | 'right' | 'middle';
  buttons?: number;
  clickCount?: number;
  modifiers?: number;
}

/** A connection to the browser's DevTools endpoint; commands to it or, with a session, to a target attached. */
export class Cdp {
  private nextId = 1;
  private readonly pending = new Map<number, Pending>();
  private readonly listeners = new Map<string, ((params: Record<string, unknown>, sessionId?: string) => void)[]>();

  private constructor(private readonly socket: Socket) {
    socket.onmessage = (event) => {
      const m = JSON.parse(String(event.data)) as {
        id?: number;
        result?: Record<string, unknown>;
        error?: { message: string };
        method?: string;
        params?: Record<string, unknown>;
        sessionId?: string;
      };
      if (m.method !== undefined) {
        for (const l of this.listeners.get(m.method) ?? []) {
          l(m.params ?? {}, m.sessionId);
        }
      }
      const p = m.id === undefined ? undefined : this.pending.get(m.id);
      if (m.id !== undefined && p) {
        this.pending.delete(m.id);
        if (m.error) {
          p.reject(new Error(m.error.message));
        } else {
          p.resolve(m.result ?? {});
        }
      }
    };
  }

  /** Calls [listener] for each event of [method] (`Tracing.dataCollected`) the browser or an attached target sends. */
  on(method: string, listener: (params: Record<string, unknown>, sessionId?: string) => void): void {
    this.listeners.set(method, [...(this.listeners.get(method) ?? []), listener]);
  }

  /** Connects to the VS Code whose user-data directory is [userData]. */
  static async connect(userData: string): Promise<Cdp> {
    const [port, endpoint] = fs.readFileSync(path.join(userData, 'DevToolsActivePort'), 'utf8').split('\n');
    const WebSocketClass = (globalThis as unknown as { WebSocket: new (url: string) => Socket }).WebSocket;
    const socket = new WebSocketClass(`ws://127.0.0.1:${port}${endpoint}`);
    await new Promise<void>((resolve, reject) => {
      socket.onopen = () => resolve();
      socket.onerror = () => reject(new Error('the DevTools endpoint of VS Code did not open'));
    });
    return new Cdp(socket);
  }

  send(method: string, params: Record<string, unknown> = {}, sessionId?: string): Promise<Record<string, unknown>> {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.socket.send(JSON.stringify({ id, method, params, ...(sessionId ? { sessionId } : {}) }));
    });
  }

  /** The value of the expression [expression] in the target of [session], the page's own (awaited). */
  async evaluate<T>(session: string, expression: string): Promise<T> {
    const r = (await this.send('Runtime.evaluate', { expression, returnByValue: true, awaitPromise: true }, session)) as {
      result: { value: T };
      exceptionDetails?: { text: string; exception?: { description?: string } };
    };
    if (r.exceptionDetails) {
      throw new Error(`${r.exceptionDetails.text}: ${r.exceptionDetails.exception?.description ?? ''}`);
    }
    return r.result.value;
  }

  /** The targets of the browser: the windows and the frames of other processes. */
  async targets(): Promise<{ targetId: string; type: string; url: string }[]> {
    const r = (await this.send('Target.getTargets')) as { targetInfos: { targetId: string; type: string; url: string }[] };
    return r.targetInfos;
  }

  /** Attaches to [targetId]: its session. */
  async attach(targetId: string): Promise<string> {
    const r = (await this.send('Target.attachToTarget', { targetId, flatten: true })) as { sessionId: string };
    return r.sessionId;
  }

  /** A click of [button] at [x], [y] of the target's viewport, as the browser's input. */
  async click(session: string, x: number, y: number, button: 'left' | 'right'): Promise<void> {
    await this.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y }, session);
    await this.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button, buttons: button === 'right' ? 2 : 1, clickCount: 1 }, session);
    await this.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button, buttons: 0, clickCount: 1 }, session);
  }

  /** A key of [spec] pressed and released as the browser's input: `text` makes the press type it (a character key without Ctrl or Alt). */
  async key(session: string, spec: KeySpec): Promise<void> {
    const base = {
      key: spec.key,
      code: spec.code,
      windowsVirtualKeyCode: spec.keyCode ?? 0,
      nativeVirtualKeyCode: spec.keyCode ?? 0,
      modifiers: spec.modifiers ?? 0,
    };
    await this.send('Input.dispatchKeyEvent', { type: spec.text ? 'keyDown' : 'rawKeyDown', ...base, ...(spec.text ? { text: spec.text } : {}) }, session);
    await this.send('Input.dispatchKeyEvent', { type: 'keyUp', ...base }, session);
  }

  /** [text] inserted at the focus as one input, as a layout or an input method's commit gives it, with no key. */
  async insertText(session: string, text: string): Promise<void> {
    await this.send('Input.insertText', { text }, session);
  }

  /** An input method's composition in progress: [text] underlined at the focus, the caret [start] to [end] in it. */
  async compose(session: string, text: string, start = text.length, end = text.length): Promise<void> {
    await this.send('Input.imeSetComposition', { text, selectionStart: start, selectionEnd: end }, session);
  }

  /** A mouse event of [type] at [x], [y] (`mouseMoved`, `mousePressed`, `mouseReleased`). */
  async mouse(session: string, type: 'mouseMoved' | 'mousePressed' | 'mouseReleased', x: number, y: number, extra: MouseSpec = {}): Promise<void> {
    const button = extra.button ?? 'left';
    const buttons = type === 'mouseReleased' ? 0 : (extra.buttons ?? (button === 'left' ? 1 : button === 'right' ? 2 : 4));
    await this.send('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' && !extra.buttons ? 'none' : button, buttons, clickCount: extra.clickCount ?? 1, modifiers: extra.modifiers ?? 0 }, session);
  }

  /** A drag of the left button from [from] to [to], through [steps] moves. */
  async drag(session: string, from: { x: number; y: number }, to: { x: number; y: number }, modifiers = 0, steps = 4): Promise<void> {
    await this.mouse(session, 'mouseMoved', from.x, from.y, { modifiers });
    await this.mouse(session, 'mousePressed', from.x, from.y, { modifiers });
    for (let i = 1; i <= steps; i++) {
      await this.mouse(session, 'mouseMoved', from.x + ((to.x - from.x) * i) / steps, from.y + ((to.y - from.y) * i) / steps, { buttons: 1, modifiers });
    }
    await this.mouse(session, 'mouseReleased', to.x, to.y, { modifiers });
  }

  /** The wheel turned by [deltaY] (positive: down) at [x], [y]. */
  async wheel(session: string, x: number, y: number, deltaY: number, modifiers = 0): Promise<void> {
    await this.send('Input.dispatchMouseEvent', { type: 'mouseWheel', x, y, deltaX: 0, deltaY, modifiers }, session);
  }

  /** The colour drawn at [x], [y] of the target's viewport, as composited (a WebGL canvas included, which its own pixels cannot say). */
  async pixel(session: string, x: number, y: number): Promise<[number, number, number]> {
    const r = (await this.send('Page.captureScreenshot', { format: 'png', clip: { x: Math.floor(x), y: Math.floor(y), width: 1, height: 1, scale: 1 } }, session)) as { data: string };
    const png = Buffer.from(r.data, 'base64');
    // one pixel: the chunks up to IDAT's end, its row's filter byte then R, G, B, (A)
    let at = 8;
    const parts: Buffer[] = [];
    let channels = 4;
    while (at < png.length) {
      const length = png.readUInt32BE(at);
      const type = png.toString('latin1', at + 4, at + 8);
      if (type === 'IHDR') {
        channels = png[at + 8 + 9] === 2 ? 3 : 4;
      } else if (type === 'IDAT') {
        parts.push(png.subarray(at + 8, at + 8 + length));
      }
      at += 12 + length;
    }
    const raw = zlib.inflateSync(Buffer.concat(parts));
    return [raw[1], raw[2], raw[3]].slice(0, channels === 3 ? 3 : 3) as [number, number, number];
  }

  close(): void {
    this.socket.close();
  }
}
