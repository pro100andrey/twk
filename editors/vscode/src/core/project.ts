// The Dart project a file is in, as twk finds it.
import * as fs from 'node:fs';
import * as path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

/** The nearest directory from [file]'s up holding a pubspec.yaml: what twk's LocalAddress.projectOf finds. */
export function projectOf(file: string): string | undefined {
  for (let dir = path.dirname(file); ; dir = path.dirname(dir)) {
    if (fs.existsSync(path.join(dir, 'pubspec.yaml'))) {
      return dir;
    }
    if (path.dirname(dir) === dir) {
      return undefined;
    }
  }
}

/** Whether [file] is [root] or below it (a name that merely starts with `..` is below). */
export function isInside(root: string, file: string): boolean {
  const rel = path.relative(root, file);
  return !(rel === '..' || rel.startsWith('..' + path.sep) || path.isAbsolute(rel));
}

/**
 * The file a `package:name/path` names, by the package configuration
 * ([config], the text of `.dart_tool/package_config.json`, which lies in
 * [configDir]): the package's `packageUri` (`lib/` where it names none) under
 * its `rootUri` (relative to [configDir], or a `file:` URI), then the path;
 * undefined for any other text, a package the configuration does not list or
 * a configuration that is not one.
 */
export function packageFileOf(spec: string, config: string, configDir: string): string | undefined {
  const m = /^package:([^/]+)\/(.+)$/.exec(spec);
  if (!m) {
    return undefined;
  }
  let packages: unknown;
  try {
    packages = (JSON.parse(config) as { packages?: unknown }).packages;
  } catch {
    return undefined;
  }
  if (!Array.isArray(packages)) {
    return undefined;
  }
  const found = packages.find((p): p is { rootUri: string; packageUri?: unknown } => typeof p === 'object' && p !== null && (p as { name?: unknown }).name === m[1] && typeof (p as { rootUri?: unknown }).rootUri === 'string');
  if (!found) {
    return undefined;
  }
  try {
    const dir = pathToFileURL(configDir.endsWith(path.sep) ? configDir : configDir + path.sep);
    const root = new URL(found.rootUri.endsWith('/') ? found.rootUri : found.rootUri + '/', dir);
    const lib = new URL(typeof found.packageUri === 'string' ? found.packageUri : 'lib/', root);
    return path.resolve(fileURLToPath(lib), ...m[2].split('/'));
  } catch {
    return undefined;
  }
}
