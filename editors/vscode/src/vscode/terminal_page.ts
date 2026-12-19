// The HTML of a twk terminal's webview page, pure: panel.ts gives it the
// webview's resource paths. Nothing here imports vscode, so the unit tests
// read the page it makes.
import { escapeHtml } from '../core/html';

/** Where the widget's compiled files are, as the `data-` attributes of the page's body that webview/main.ts and webview/trace.ts read them from. */
export function twkFilesAttributes(uri: (...path: string[]) => string): string {
  return `data-twk-loader="${escapeHtml(uri('out', 'media', 'terminal', 'terminal.mjs'))}" data-twk-wasm="${escapeHtml(uri('out', 'media', 'terminal', 'terminal.wasm'))}"`;
}

/** What the page is made of: the webview's CSP source, how it names a file of the extension, the nonce of its scripts and what draws the terminal. */
export interface TerminalPage {
  readonly cspSource: string;
  /** The webview URI of a file of the extension, by its path segments. */
  readonly uri: (...path: string[]) => string;
  readonly nonce: string;
  /** What an ambiguous-width character takes in the widget; the widget takes it at its construction, so it is the page's. */
  readonly ambiguousWidth: 1 | 2;
  /** Whether the widget keeps the mirror of its rows for a screen reader (VS Code's editor.accessibilitySupport is on); fixed at its construction too. */
  readonly screenReader?: boolean;
}

/**
 * The page: the webview's module alone, told where the widget's files are
 * (out/media/terminal/, compiled by dart2wasm); `connect-src` is what the
 * fetch of the wasm, which the module compiles as it streams, needs.
 */
export function terminalPage({ cspSource, uri, nonce, ambiguousWidth, screenReader = false }: TerminalPage): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src ${cspSource} 'unsafe-inline'; script-src 'nonce-${nonce}' 'wasm-unsafe-eval' ${cspSource}; img-src ${cspSource} blob: data:; font-src ${cspSource}; connect-src ${cspSource};">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<style>html, body { height: 100%; margin: 0; padding: 0; overflow: hidden; } #terminal { height: 100%; padding: 4px; box-sizing: border-box; }</style>
</head>
<body data-ambiguous-width="${ambiguousWidth}" data-screen-reader="${screenReader}" ${twkFilesAttributes(uri)}>
<div id="terminal"></div>
<script nonce="${nonce}" type="module" src="${uri('out', 'media', 'webview', 'main.js')}"></script>
</body>
</html>`;
}
