// The gate's host: the dart2wasm program of bin/probe.dart under node.
//   WA_PROBE=probe|images node --expose-gc --trace-gc-nvp js/run.mjs OUTDIR MODE NAME...
// OUTDIR holds PROBE.wasm and PROBE.mjs (dart compile wasm's). The probe's
// marks go to stdout among V8's GC log lines, which the gate's parser reads.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const [out, mode, ...names] = process.argv.slice(2);
const probe = process.env.WA_PROBE ?? 'probe';
globalThis.waMode = mode;
globalThis.waNames = names;
globalThis.waOut = (s) => console.log(s);
const m = await import(pathToFileURL(resolve(out, `${probe}.mjs`)).href);
const compiled = await m.compile(readFileSync(resolve(out, `${probe}.wasm`)));
const inst = await compiled.instantiate({});
inst.invokeMain();
