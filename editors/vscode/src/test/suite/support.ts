// What the cases of the suite share: waiting for the app's frames, which come
// when they come, and finding the terminal of the run just started.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

import * as vscode from 'vscode';

import type { Api } from '../../vscode/extension';
import type { HotStatus } from '../../core/hot';
import type { Snapshot } from '../../app/ports';
import type { TwkTerminal } from '../../app/terminal';

/** Polls [f] until it gives a value, for at most [ms]: the app's frames come when they come. */
export async function until<T>(what: string, f: () => Promise<T | undefined>, ms = 90000): Promise<T> {
  const end = Date.now() + ms;
  for (;;) {
    const v = await f();
    if (v !== undefined) {
      return v;
    }
    if (Date.now() > end) {
      throw new Error(`no ${what} in ${ms} ms`);
    }
    await new Promise((r) => setTimeout(r, 100));
  }
}

/** Waits until [terminal] shows [text], on the [buffer] screen if given. */
export async function shows(terminal: TwkTerminal, text: string, buffer?: Snapshot['buffer']): Promise<Snapshot> {
  let last: Snapshot | undefined;
  try {
    return await until(`"${text}" on the ${buffer ?? 'any'} screen`, async () => {
      const s = (last = await terminal.snapshot());
      return s.rows.some((r) => r.includes(text)) && (!buffer || s.buffer === buffer) ? s : undefined;
    });
  } catch (e) {
    throw new Error(`${String(e)}; the ${last?.buffer} screen:\n${last?.rows.join('\n')}`);
  }
}

/** The terminal opened last: the one of the run or session just started. */
export function newest(api: Api): TwkTerminal {
  const terminal = api.terminals().at(-1);
  assert.ok(terminal, 'a twk terminal');
  return terminal;
}


const project = path.resolve(__dirname, '../../../../../packages/twk');

let scratches = 0;

/** The number of the next scratch directory of the tests. */
export function nextScratch(): number {
  return scratches++;
}

/**
 * A copy of the counter the tests edit, in the project's .dart_tool (which
 * git ignores): example/counter.dart stays as it is, whatever a test does.
 * A file of its own each time: VS Code keeps the text of one it opened.
 */
export function scratchCounter(): vscode.Uri {
  const tests = path.join(project, '.dart_tool', 'twk_vscode_test');
  if (scratches === 0) {
    fs.rmSync(tests, { recursive: true, force: true });
  }
  const dir = path.join(tests, String(nextScratch()));
  fs.mkdirSync(dir, { recursive: true });
  const file = path.join(dir, 'counter.dart');
  fs.copyFileSync(path.join(project, 'example', 'counter.dart'), file);
  return vscode.Uri.file(file);
}

/** Replaces [from] with [to] in [file] as typed in its editor, and saves it as Ctrl+S does. */
export async function edit(file: vscode.Uri, from: string, to: string): Promise<void> {
  const doc = await vscode.workspace.openTextDocument(file);
  const at = doc.getText().indexOf(from);
  assert.ok(at >= 0, `"${from}" in ${file.fsPath}`);
  const change = new vscode.WorkspaceEdit();
  change.replace(file, new vscode.Range(doc.positionAt(at), doc.positionAt(at + from.length)), to);
  assert.ok(await vscode.workspace.applyEdit(change));
  assert.ok(await doc.save());
}

/** Waits for the status bar's hot reload status to be [state], or one [f] accepts. */
export function status(api: Api, state: HotStatus['state'], f: (s: HotStatus) => boolean = () => true): Promise<HotStatus> {
  return until(`the status "${state}" (now "${api.status().text}")`, async () => {
    const s = api.status().status;
    return s?.state === state && f(s) ? s : undefined;
  });
}

