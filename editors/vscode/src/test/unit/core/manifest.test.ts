// The extension's package.json: what activates it.
import * as assert from 'node:assert/strict';
import * as fs from 'node:fs';
import * as path from 'node:path';

describe('the manifest', () => {
  // from out/test/unit/core, where this runs compiled, to the extension's package.json
  const manifest = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../../../../package.json'), 'utf8')) as { activationEvents: string[] };

  it('activates in a Dart workspace whose pubspec is not at its root, and for a Dart file or launch', () => {
    for (const event of ['workspaceContains:**/pubspec.yaml', 'onLanguage:dart', 'onDebugResolve:dart', 'onDebugResolve:twk']) {
      assert.ok(manifest.activationEvents.includes(event), event);
    }
    assert.ok(!manifest.activationEvents.includes('workspaceContains:pubspec.yaml'), 'a root pubspec only');
  });
});
