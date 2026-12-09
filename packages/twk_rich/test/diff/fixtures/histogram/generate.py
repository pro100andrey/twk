#!/usr/bin/env python3
"""Writes cases.json: the changes git finds, once (not run by the tests).

Usage: generate.py  (needs git; run from this directory)
Each case holds the two texts as lines and, per algorithm, the changes
`git diff --no-index -U0` finds as [oldStart, oldEnd, newStart, newEnd]
(lines from 0): histogram with the indent heuristic, histogram without it,
Myers without it.
"""
import json, os, random, re, subprocess, tempfile

FLAGS = {
    'histogram': ['--histogram', '--indent-heuristic'],
    'histogramPlain': ['--histogram', '--no-indent-heuristic'],
    'myers': ['--diff-algorithm=myers', '--no-indent-heuristic'],
}


def git_changes(old, new, flags):
    with tempfile.TemporaryDirectory() as d:
        a, b = os.path.join(d, 'a'), os.path.join(d, 'b')
        for p, lines in ((a, old), (b, new)):
            with open(p, 'w') as f:
                f.write(''.join(l + '\n' for l in lines))
        out = subprocess.run(
            ['git', 'diff', '--no-index', '-U0', '--no-color'] + flags + [a, b],
            capture_output=True, text=True).stdout
    res = []
    for m in re.finditer(r'^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@', out, re.M):
        os_, oc, ns, nc = m.groups()
        oc = 1 if oc is None else int(oc)
        nc = 1 if nc is None else int(nc)
        os_, ns = int(os_), int(ns)
        os_ = os_ if oc == 0 else os_ - 1
        ns = ns if nc == 0 else ns - 1
        res.append([os_, os_ + oc, ns, ns + nc])
    return res


def case(name, old, new):
    c = {'name': name, 'old': old, 'new': new}
    for k, f in FLAGS.items():
        c[k] = git_changes(old, new, f)
    return c


def code(rnd):
    """A C-like file: functions of a few statements, nested blocks."""
    lines = []
    for f in range(rnd.randint(3, 7)):
        lines.append('int f%d(int x) {' % rnd.randint(0, 3))
        for _ in range(rnd.randint(1, 5)):
            r = rnd.random()
            if r < 0.3:
                lines += ['    if (x > %d) {' % rnd.randint(0, 2),
                          '        return x;', '    }']
            elif r < 0.5:
                lines += ['    for (;;) {', '        x++;', '    }']
            else:
                lines.append('    x += %d;' % rnd.randint(0, 3))
        lines += ['}', ''] if rnd.random() < 0.8 else ['}']
    return lines


def edit(rnd, lines):
    out = list(lines)
    for _ in range(rnd.randint(1, 4)):
        r = rnd.random()
        at = rnd.randint(0, len(out))
        if r < 0.4 and out:
            del out[at % len(out):at % len(out) + rnd.randint(1, 8)]
        elif r < 0.8:
            src = rnd.randint(0, len(out) - 1)
            out[at:at] = out[src:src + rnd.randint(2, 9)]
        else:
            out[at:at] = ['    y = %d;' % rnd.randint(0, 9)]
    return out


def main():
    cases = []
    cases.append(case('insert function after a blank line',
        ['void a() {', '    x();', '}', '', 'void c() {', '    z();', '}'],
        ['void a() {', '    x();', '}', '', 'void b() {', '    y();', '}', '',
         'void c() {', '    z();', '}']))
    cases.append(case('insert block between similar blocks',
        ['if (a) {', '    one();', '}', 'if (b) {', '    two();', '}'],
        ['if (a) {', '    one();', '}', 'if (c) {', '    three();', '}',
         'if (b) {', '    two();', '}']))
    cases.append(case('braces shared by two functions',
        ['int a() {', '    return 1;', '}', '', 'int b() {', '    return 2;',
         '}'],
        ['int b() {', '    return 2;', '}', '', 'int a() {', '    return 1;',
         '}']))
    cases.append(case('repeated closing braces and blank lines',
        ['{', '  {', '    a;', '  }', '', '  {', '    b;', '  }', '}'],
        ['{', '  {', '    a;', '  }', '', '  {', '    c;', '  }', '',
         '  {', '    b;', '  }', '}']))
    cases.append(case('moved function',
        ['void a() {', '  1;', '}', '', 'void b() {', '  2;', '}', '',
         'void c() {', '  3;', '}'],
        ['void b() {', '  2;', '}', '', 'void c() {', '  3;', '}', '',
         'void a() {', '  1;', '}']))
    rnd = random.Random(20260)
    # random files: 20 where Myers and histogram differ, 15 where the indent
    # heuristic moves a change, 15 of neither
    want = {'myers': 20, 'indent': 15, 'plain': 15}
    for _ in range(4000):
        old = code(rnd)
        new = edit(rnd, old)
        if old == new:
            continue
        c = case('random %d' % len(cases), old, new)
        kind = ('myers' if c['histogramPlain'] != c['myers'] else
                'indent' if c['histogram'] != c['histogramPlain'] else
                'plain')
        if want[kind] > 0:
            want[kind] -= 1
            c['name'] = 'random %s %d' % (kind, len(cases))
            cases.append(c)
        if not any(want.values()):
            break
    with open('cases.json', 'w') as f:
        json.dump(cases, f, indent=None, separators=(',', ':'))
        f.write('\n')


main()
