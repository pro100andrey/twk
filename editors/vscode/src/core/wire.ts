// The frames of twk's socket terminal (packages/twk_core/lib/src/terminal/
// socket.dart, `Wire`, `AppFrame`, `ShellFrame`): a type byte, the payload's length (4 bytes, big
// endian) and the payload. This file must say what that one says:
// packages/twk_core/test/terminal/shell_wire.golden.json holds both to the
// same bytes (test/unit/core/wire_golden.test.ts here).

export const Wire = {
  protocol: 1,
  maxPayload: 1 << 26,
  /**
   * The longest payload a shell takes before the hello of a connection is
   * in: the hello holds a token and a protocol number.
   */
  maxHello: 1 << 12,
} as const;

/** The frames from the app to the shell, by name: the type byte of each. */
export const AppFrame = {
  hello: 1,
  output: 2,
  flush: 3,
  lost: 4,
  raw: 5,
} as const;
export type AppFrame = (typeof AppFrame)[keyof typeof AppFrame];

/** The frames from the shell to the app, by name: the type byte of each. */
export const ShellFrame = {
  welcome: 16,
  refused: 17,
  input: 18,
  size: 19,
  flushed: 20,
} as const;
export type ShellFrame = (typeof ShellFrame)[keyof typeof ShellFrame];

const appFrames: ReadonlySet<number> = new Set(Object.values(AppFrame));

/** The frame [byte] is where the app sends it, or undefined for a byte this version does not know. */
export function appFrameOf(byte: number): AppFrame | undefined {
  return appFrames.has(byte) ? (byte as AppFrame) : undefined;
}

/** A frame of [type] with [payload]. */
export function frame(type: number, payload: Uint8Array = new Uint8Array()): Buffer {
  const b = Buffer.alloc(5 + payload.length);
  b[0] = type;
  b.writeUInt32BE(payload.length, 1);
  b.set(payload, 5);
  return b;
}

/** A frame of [type] whose payload is [json], UTF-8 encoded. */
export function jsonFrame(type: number, json: unknown): Buffer {
  return frame(type, Buffer.from(JSON.stringify(json), 'utf8'));
}

/**
 * Cuts a socket's bytes into frames, however the reads split them. The
 * reads are kept as they came and joined once a frame is whole: a large
 * frame in many reads is copied once, not once a read.
 */
export class FrameReader {
  private chunks: Buffer[] = [];
  private length = 0;

  /**
   * The longest payload taken, Wire.maxPayload unless lowered: a shell holds
   * a connection to Wire.maxHello until it has said hello, so one that has
   * not proved its token buffers no more than that.
   */
  limit: number = Wire.maxPayload;

  constructor(private readonly onFrame: (type: number, payload: Buffer) => void) {}

  /** Throws for a payload longer than [limit]. */
  add(bytes: Buffer): void {
    if (bytes.length === 0) {
      return;
    }
    this.chunks.push(bytes);
    this.length += bytes.length;
    while (this.length >= 5) {
      const head = this.peek(5);
      const length = head.readUInt32BE(1);
      if (length > this.limit) {
        throw new Error(`a frame of ${length} bytes`);
      }
      if (this.length - 5 < length) {
        break;
      }
      const whole = this.take(5 + length);
      this.onFrame(whole[0], Buffer.from(whole.subarray(5)));
    }
  }

  /** The first [n] bytes kept, left kept. */
  private peek(n: number): Buffer {
    const first = this.chunks[0];
    if (first.length >= n) {
      return first;
    }
    const joined = Buffer.concat(this.chunks);
    this.chunks = [joined];
    return joined;
  }

  /** The first [n] bytes kept, no more kept. */
  private take(n: number): Buffer {
    let first = this.chunks[0];
    if (first.length < n) {
      let k = 0;
      let got = 0;
      while (got < n) {
        got += this.chunks[k++].length;
      }
      first = Buffer.concat(this.chunks.splice(0, k), got);
      this.chunks.unshift(first);
    }
    this.length -= n;
    if (first.length === n) {
      this.chunks.shift();
    } else {
      this.chunks[0] = first.subarray(n);
    }
    return first.subarray(0, n);
  }
}
