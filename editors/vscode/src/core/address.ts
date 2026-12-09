// The address of a twk shell on one line, as the environment variable
// TWK_SHELL holds it: what twk_core's `LocalAddress.toVariable` writes and
// `LocalAddress.fromVariable` reads (packages/twk_core/lib/src/terminal/
// address.dart). This file must say what that one says.

/** The variable an app with no terminal of its own finds its shell by. */
export const shellVariable = 'TWK_SHELL';

/** Where a shell listens, and the token an app opens with. */
export interface ShellAddress {
  /** `unix:<path>` or `tcp:<host>:<port>`. */
  readonly where: string;
  readonly token: string;
}

/** [address] as TWK_SHELL holds it: `<where>#<token>`. */
export function toVariable(address: ShellAddress): string {
  return `${address.where}#${address.token}`;
}

/** What [toVariable] made; undefined for anything else. */
export function fromVariable(value: string): ShellAddress | undefined {
  const hash = value.lastIndexOf('#');
  if (hash < 0 || /[\r\n]/.test(value)) {
    return undefined;
  }
  const where = value.substring(0, hash);
  const token = value.substring(hash + 1);
  if (!token) {
    return undefined;
  }
  if (where.startsWith('unix:') && where.length > 5) {
    return { where, token };
  }
  const colon = where.lastIndexOf(':');
  if (where.startsWith('tcp:') && colon > 4 && isPort(where.substring(colon + 1)) && isLoopback(where.substring(4, colon))) {
    return { where, token };
  }
  return undefined;
}

/** What `net.connect` takes for [where] ([ShellAddress.where]): the path of `unix:<path>`, the host and port of `tcp:<host>:<port>`. */
export function connectionOf(where: string): { path: string } | { host: string; port: number } {
  if (where.startsWith('tcp:')) {
    const colon = where.lastIndexOf(':');
    return { host: where.substring(4, colon), port: Number(where.substring(colon + 1)) };
  }
  return { path: where.substring('unix:'.length) };
}

/** A TCP port: 1..65535, digits only. */
function isPort(text: string): boolean {
  return /^\d{1,5}$/.test(text) && Number(text) >= 1 && Number(text) <= 65535;
}

/**
 * Whether [host] is on the loopback interface, in the spellings twk_core's
 * `LocalAddress.decode` takes (one list of them, loopback_hosts.golden.json,
 * holds both sides): a dotted IPv4 address of 127.0.0.0/8 whose parts are
 * decimal with no leading zero, or exactly `::1`. The file an address is
 * read from may have been planted, so no other host is connected to.
 */
function isLoopback(host: string): boolean {
  if (host === '::1') {
    return true;
  }
  const v4 = /^(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})$/.exec(host);
  return v4 !== null && v4.slice(1).every((o) => Number(o) <= 255) && Number(v4[1]) === 127;
}
