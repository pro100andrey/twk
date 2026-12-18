// A real pointer for the suite: the Chrome DevTools protocol of the VS Code
// that runs it (runTest.ts starts it with --remote-debugging-port=0, which
// writes the port to DevToolsActivePort in its user-data directory), so that
// a right click is the browser's own input event, routed to the webview's
// frame as a person's would be, not a message the page was told. Node 22's
// WebSocket, nothing else. Only the suite uses it.
import * as fs from 'node:fs';
import * as path from 'node:path';

interface Socket {
  onopen: (() => void) | null;
  onmessage: ((event: { data: unknown }) => void) | null;
  onerror: ((event: unknown) => void) | null;
  send(data: string): void;
  close(): void;
}

type Pending = { resolve: (value: Record<string, unknown>) => void; reject: (error: Error) => void };

/** A connection to the browser's DevTools endpoint; commands to it or, with a session, to a target attached. */
export class Cdp {
  private nextId = 1;
  private readonly pending = new Map<number, Pending>();

  private constructor(private readonly socket: Socket) {
    socket.onmessage = (event) => {
      const m = JSON.parse(String(event.data)) as { id?: number; result?: Record<string, unknown>; error?: { message: string } };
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

  close(): void {
    this.socket.close();
  }
}
