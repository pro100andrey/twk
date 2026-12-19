// What an app set on the terminal that a view which comes back empty (a
// reloaded webview) has to be told again before the app draws: the alternate
// screen, the mouse, bracketed paste and the like, the kitty keyboard flags.
// It reads the app's output for them as it passes, cheaply: only at an ESC,
// and only a CSI that begins `?`, `>`, `<` or `=` is looked into. Pure: no
// node, no DOM.

const ESC = 0x1b;

/** The private modes (DECSET numbers) kept, with what a terminal starts with. */
const kept: ReadonlyMap<number, boolean> = new Map([
  [1, false], // cursor keys
  [7, true], // wrap
  [25, true], // cursor shown
  [66, false], // application keypad
  [1000, false],
  [1002, false],
  [1003, false],
  [1004, false], // focus reports
  [1005, false],
  [1006, false],
  [1015, false],
  [1016, false],
  [2004, false], // bracketed paste
  [2031, false], // color scheme reports
]);

/** The modes DECSTR puts back to what a terminal starts with. */
const softReset: readonly number[] = [1, 7, 25, 66];

/** The modes that put the alternate screen up. */
const alternateModes: ReadonlySet<number> = new Set([47, 1047, 1049]);

/** The longest CSI waited for across two reads; a longer one is none of ours. */
const longest = 64;

/** The kitty keyboard flags of one screen: the stack the app pushed. */
type Flags = number[];

/** The modes an app has set, and what tells a new view of them ([replay]). */
export class ScreenModes {
  private readonly modes = new Map<number, boolean>();
  private alternate = false;
  private readonly stacks: [Flags, Flags] = [[], []];
  /** The start of a CSI cut at the end of the last read. */
  private tail: Uint8Array = new Uint8Array(0);

  /** Takes what the app wrote. */
  feed(bytes: Uint8Array): void {
    let data = bytes;
    if (this.tail.length > 0) {
      const joined = new Uint8Array(this.tail.length + bytes.length);
      joined.set(this.tail);
      joined.set(bytes, this.tail.length);
      data = joined;
      this.tail = new Uint8Array(0);
    }
    let at = 0;
    while (at < data.length) {
      const esc = data.indexOf(ESC, at);
      if (esc < 0) {
        return;
      }
      at = this.sequence(data, esc);
      if (at < 0) {
        return;
      }
    }
  }

  /** Reads what begins at the ESC at [esc]; where it ends, or -1 where it is cut off and kept. */
  private sequence(data: Uint8Array, esc: number): number {
    const next = esc + 1;
    if (next >= data.length) {
      this.tail = data.slice(esc);
      return -1;
    }
    if (data[next] === 0x63) {
      this.reset();
      return next + 1;
    }
    if (data[next] !== 0x5b) {
      return next;
    }
    const prefixAt = next + 1;
    if (prefixAt >= data.length) {
      this.tail = data.slice(esc);
      return -1;
    }
    const prefix = data[prefixAt];
    if (prefix === 0x21 || (prefix >= 0x30 && prefix <= 0x39)) {
      return this.softReset(data, esc, prefixAt);
    }
    if (prefix !== 0x3f && prefix !== 0x3e && prefix !== 0x3c && prefix !== 0x3d) {
      return prefixAt;
    }
    let i = prefixAt + 1;
    let params = '';
    while (i < data.length && i - esc <= longest) {
      const b = data[i];
      if ((b >= 0x30 && b <= 0x3b) || b === 0x3a) {
        params += String.fromCharCode(b);
        i++;
        continue;
      }
      if (b >= 0x40 && b <= 0x7e) {
        this.csi(String.fromCharCode(prefix), params, String.fromCharCode(b));
        return i + 1;
      }
      return i; // an intermediate or a control: not one of ours
    }
    if (i >= data.length && i - esc <= longest) {
      this.tail = data.slice(esc);
      return -1;
    }
    return i;
  }

  /** DECSTR, `CSI ! p` (parameters ignored, as twk's emulator does), where it begins at the ESC at [esc]; where it ends, or -1 where it is cut off and kept. */
  private softReset(data: Uint8Array, esc: number, from: number): number {
    let i = from;
    while (i < data.length && i - esc <= longest && ((data[i] >= 0x30 && data[i] <= 0x39) || data[i] === 0x3b)) {
      i++;
    }
    if (i + 1 >= data.length && i - esc <= longest && (i >= data.length || data[i] === 0x21)) {
      this.tail = data.slice(esc);
      return -1;
    }
    if (data[i] === 0x21 && data[i + 1] === 0x70) {
      // what twk's emulator puts back (DECSTR in twk_term's emulator.dart): the cursor shown, wrap on, cursor keys and keypad normal; the screen, mouse, paste and kitty flags stay
      for (const mode of softReset) {
        this.modes.delete(mode);
      }
      return i + 2;
    }
    return from;
  }

  private csi(prefix: string, params: string, final: string): void {
    if (prefix === '?' && (final === 'h' || final === 'l')) {
      const on = final === 'h';
      for (const p of params.split(';')) {
        this.mode(Number(p), on);
      }
    } else if (final === 'u' && prefix !== '?') {
      const flags = this.stacks[this.alternate ? 1 : 0];
      const [first, second] = params.split(';');
      if (prefix === '>') {
        flags.push(first === '' ? 0 : Number(first));
        if (flags.length > 64) {
          flags.shift();
        }
      } else if (prefix === '<') {
        flags.length = Math.max(0, flags.length - (first === '' ? 1 : Math.max(1, Number(first))));
      } else if (flags.length > 0 || Number(first) !== 0) {
        const value = first === '' ? 0 : Number(first);
        const how = second === undefined || second === '' ? 1 : Number(second);
        const was = flags.length > 0 ? flags[flags.length - 1] : 0;
        const now = how === 2 ? was | value : how === 3 ? was & ~value : value;
        if (flags.length > 0) {
          flags[flags.length - 1] = now;
        } else {
          flags.push(now);
        }
      }
    }
  }

  private mode(n: number, on: boolean): void {
    if (alternateModes.has(n)) {
      this.alternate = on;
    } else if (kept.has(n)) {
      this.modes.set(n, on);
    }
  }

  /** A hard reset: the modes of a terminal just started. */
  private reset(): void {
    this.modes.clear();
    this.alternate = false;
    this.stacks[0].length = 0;
    this.stacks[1].length = 0;
  }

  /** The bytes that give an empty view what the app set: nothing where it set nothing. */
  replay(): string {
    let out = '';
    const push = (flags: Flags): string => flags.map((f) => `\x1b[>${f}u`).join('');
    out += push(this.stacks[0]);
    if (this.alternate) {
      out += '\x1b[?1049h';
      out += push(this.stacks[1]);
    }
    for (const [mode, on] of this.modes) {
      if (on !== kept.get(mode)) {
        out += `\x1b[?${mode}${on ? 'h' : 'l'}`;
      }
    }
    return out;
  }
}
