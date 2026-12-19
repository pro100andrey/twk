// The extension's package.json: what activates it.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

describe('the manifest', () => {
  // from out/test/unit/core, where this runs compiled, to the extension's package.json
  const manifest = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../../../../package.json'), 'utf8')) as {
    activationEvents: string[];
    engines: { vscode: string };
    devDependencies: Record<string, string>;
  };

  it("needs the first VS Code whose Chromium runs the twk widget (dart2wasm's output: WasmGC, JS string builtins, exception handling; Chromium 137): 1.103, Electron 37, Chromium 138", () => {
    // DESIGN.md, 2i.5 ("The version of engines.vscode") says where the number is from
    assert.equal(manifest.engines.vscode, '^1.103.0');
    assert.equal(manifest.devDependencies['@types/vscode'], '~1.103.0', 'the API the extension is typed against is its engine\'s');
  });

  it('activates in a Dart workspace whose pubspec is not at its root, and for a Dart file or launch', () => {
    for (const event of ['workspaceContains:**/pubspec.yaml', 'onLanguage:dart', 'onDebugResolve:dart', 'onDebugResolve:twk']) {
      assert.ok(manifest.activationEvents.includes(event), event);
    }
    assert.ok(!manifest.activationEvents.includes('workspaceContains:pubspec.yaml'), 'a root pubspec only');
  });
});
