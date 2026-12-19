// What an app asks of the editor through its terminal: the requests the twk
// widget passes on (a notification, its progress, the clipboard, a link, a
// title, a working directory), and what the extension makes of their text.
// Nothing here imports anything.

/** What an app asks of the editor through its terminal. */
export type TerminalRequest =
  /** OSC 777 `notify;title;body`. */
  | { readonly type: 'notify'; readonly title: string; readonly body: string }
  /** OSC 9;4: [state] 0 none, 1 a percent, 2 an error, 3 busy with no percent, 4 paused. */
  | { readonly type: 'progress'; readonly state: number; readonly percent: number | null }
  /** OSC 52: text for the clipboard. */
  | { readonly type: 'clipboard'; readonly text: string }
  /** An OSC 8 link activated (clicked) in the terminal. */
  | { readonly type: 'openLink'; readonly uri: string }
  /** A file the output names with no absolute path (`lib/a.dart:3:5`, `package:app/a.dart:3`) activated: [path] as written, [line] and [column] from 1. The editor resolves it. */
  | { readonly type: 'openFile'; readonly path: string; readonly line: number; readonly column: number }
  /** OSC 0 or 2: the app's title, '' for none. */
  | { readonly type: 'title'; readonly title: string }
  /** OSC 7: the app's working directory, a `file:` URI. */
  | { readonly type: 'cwd'; readonly uri: string };

/** The longest title taken; a longer one is cut. */
const maxTitle = 200;

/** The data of an OSC 0 or 2 as the app's title: control characters dropped (the title ends up in a panel's tab), cut at 200 characters. */
export function titleOf(data: string): TerminalRequest {
  return { type: 'title', title: titleText(data) };
}

/** [title] as [titleOf] takes it: also for a title that came from the twk widget. */
export function titleText(title: string): string {
  // eslint-disable-next-line no-control-regex
  return [...title.replace(/[\u0000-\u001f\u007f-\u009f]/g, '')].slice(0, maxTitle).join('');
}

/** The data of an OSC 7 as the app's working directory, or undefined: not a `file:` URI, one with a control character, or a very long one. */
export function cwdOf(data: string): TerminalRequest | undefined {
  // eslint-disable-next-line no-control-regex
  return data.startsWith('file://') && data.length <= 4096 && !/[\u0000-\u001f\u007f-\u009f]/.test(data) ? { type: 'cwd', uri: data } : undefined;
}

/** The path a `file:` [uri] names, where it is of this machine (no host, `localhost`, or [hostname]); undefined for another host or an escape that is none. */
export function localPathOf(uri: string, hostname: string): string | undefined {
  const m = /^file:\/\/([^/]*)(\/.*)$/.exec(uri);
  if (!m || (m[1] !== '' && m[1].toLowerCase() !== 'localhost' && m[1].toLowerCase() !== hostname.toLowerCase())) {
    return undefined;
  }
  try {
    const path = decodeURIComponent(m[2]);
    return path.includes('\0') ? undefined : path;
  } catch {
    return undefined;
  }
}

/** The data of an OSC 777 (`notify;title;body`) as a notification, or undefined: another of its kind. */
export function notificationOf(data: string): TerminalRequest | undefined {
  const [kind, title = '', ...body] = data.split(';');
  return kind === 'notify' ? { type: 'notify', title, body: body.join(';') } : undefined;
}

/** Whether a link an app put on its screen may be opened: http, https and mailto, never `command:` or `file:`. */
export function isSafeLink(uri: string): boolean {
  return /^(https?:\/\/|mailto:)/i.test(uri);
}

/** A place in a file an OSC 8 `file:` link names, [line] and [column] from 1. */
export interface FileLink {
  readonly path: string;
  readonly line: number;
  readonly column: number;
}

/**
 * The file a `file:` link names, on this machine (no host, or `localhost`),
 * and its place from the fragment (`#L12`, `#L12C3`, `#12`, `#12:3`), line 1
 * where it names none; undefined for any other link, a path that is not
 * absolute or does not decode. Whether the file is one the editor may open
 * is the editor's to decide (app/terminal.ts: the workspace's folders).
 */
export function fileLinkOf(uri: string): FileLink | undefined {
  const m = /^file:\/\/(localhost)?(\/[^?#]*)(?:\?[^#]*)?(?:#(.*))?$/i.exec(uri);
  if (!m) {
    return undefined;
  }
  let path: string;
  try {
    path = decodeURIComponent(m[2]);
  } catch {
    return undefined;
  }
  if (path.includes('\0')) {
    return undefined;
  }
  if (/^\/[A-Za-z]:[\\/]/.test(path)) {
    path = path.slice(1);
  }
  const fragment = m[3] ?? '';
  const at = fragment === '' ? null : /^L?(\d+)(?:[:,C](\d+))?$/.exec(fragment);
  if (fragment !== '' && at === null) {
    return undefined;
  }
  return { path, line: at ? Math.max(1, Number(at[1])) : 1, column: at?.[2] ? Math.max(1, Number(at[2])) : 1 };
}

/** What the status bar says of an app's progress (OSC 9;4's [state] and [percent]) in the terminal of [source]; undefined for none (state 0). */
export function progressText(source: string, state: number, percent: number | null): string | undefined {
  const done = percent === null ? '' : ` ${percent}%`;
  switch (state) {
    case 1:
      return `$(loading~spin) ${source}${done}`;
    case 2:
      return `$(error) ${source}${done}`;
    case 3:
      return `$(loading~spin) ${source}`;
    case 4:
      return `$(debug-pause) ${source}${done}`;
    default:
      return undefined;
  }
}
