// Where a file is, in relation to a directory (core/project.ts).
import * as assert from 'node:assert/strict';
import * as path from 'node:path';
import { pathToFileURL } from 'node:url';

import { isInside, packageFileOf } from '../../../core/project';

describe('isInside', () => {
  const root = path.resolve('/p/app');

  it('the directory, a file below it, and a name that merely starts with ..', () => {
    assert.ok(isInside(root, root));
    assert.ok(isInside(root, path.join(root, 'out', 'a.svg')));
    assert.ok(isInside(root, path.join(root, '..shot.svg')));
    assert.ok(isInside(root, path.join(root, '..', 'app', 'a.svg')));
  });

  it('the parent, a sibling and another place are outside', () => {
    assert.ok(!isInside(root, path.resolve('/p')));
    assert.ok(!isInside(root, path.resolve('/p/other/a.svg')));
    assert.ok(!isInside(root, path.join(root, '..', 'a.svg')));
    assert.ok(!isInside(root, path.resolve('/etc/passwd')));
  });
});

describe('packageFileOf', () => {
  const dir = path.resolve('/p/app/.dart_tool');
  // an absolute rootUri as the platform writes it: file:///cache/… on POSIX, file:///C:/cache/… on Windows
  // (node refuses the first on Windows, as it names no drive)
  const absRoot = pathToFileURL(path.resolve('/cache/abs-1.0.0') + path.sep).href;
  const config = JSON.stringify({
    configVersion: 2,
    packages: [
      { name: 'app', rootUri: '../', packageUri: 'lib/' },
      { name: 'dep', rootUri: '../../dep', packageUri: 'src/' },
      { name: 'bare', rootUri: '../vendor/bare' },
      { name: 'abs', rootUri: absRoot, packageUri: 'lib/' },
    ],
  });

  it('is the package\'s packageUri under its rootUri, relative to the configuration or absolute', () => {
    assert.equal(packageFileOf('package:app/src/a.dart', config, dir), path.resolve('/p/app/lib/src/a.dart'));
    assert.equal(packageFileOf('package:dep/x.dart', config, dir), path.resolve('/p/dep/src/x.dart'));
    assert.equal(packageFileOf('package:bare/b.dart', config, dir), path.resolve('/p/app/vendor/bare/lib/b.dart'), 'lib/ where it names none');
    assert.equal(packageFileOf('package:abs/c.dart', config, dir), path.resolve('/cache/abs-1.0.0/lib/c.dart'));
  });

  it('is nothing for a package the configuration lacks, a spec that is not one, or a configuration that is not', () => {
    assert.equal(packageFileOf('package:other/a.dart', config, dir), undefined);
    assert.equal(packageFileOf('package:app', config, dir), undefined);
    assert.equal(packageFileOf('lib/a.dart', config, dir), undefined);
    assert.equal(packageFileOf('package:app/a.dart', 'not json', dir), undefined);
    assert.equal(packageFileOf('package:app/a.dart', '{"packages":3}', dir), undefined);
  });
});
