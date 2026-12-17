# twk_term: the 17 % code-layout swing of the row and scroll loads (termcore-hot-loop-layout)

Research slice with one small change (`copyAscii` in
`packages/twk_term/lib/src/emulator/print_runs.dart`). Measured on s1 (Ryzen 7
8745HS, Zen 4), AOT `tb_vm`, CPU 15 under `flock ~/twk-dn/timing.lock`;
cycles and instructions are `perf stat :u`, `time 6` minus `time 1` (five
rounds) in the timing tables, `time 6` alone in the 16-build sweeps. Builds:
`8cb62cda` ("fast") and `9214e2f3` ("slow", HEAD before this slice).

## The loop

`vte-region-bottom` read 1398 MB/s at `8cb62cda` and 1176 at `9214e2f3`, with
instructions -0.8 % and the other half of `termcore-port-text-cursor` not on
the path. The two binaries hold the same machine code for the hot loop;
`perf record` puts 45 % of the cycles in it in both, and the share in the
slow one is 25 % more time:

```
copyAscii's loop, 62 bytes, 15 instructions (same bytes in both builds)
  mov %rax,%r8 / add $1,%r8 / cmp %rdx,%r8 / jge exit
  movzbq 0x17(%rdi,%r8,1),%r10 / cmp $0x20,%r10 / jl exit / cmp $0x7f,%r10 / jge exit
  or %r9,%rcx / mov %rcx,0x17(%rbx,%rsi,8) / add $1,%rsi / mov %r8,%rax / mov %r10,%rcx / jmp top
```

The only difference is where the build put it: the loop head is at 48 mod 64
in the fast build and 60 mod 64 in the slow one. Counters, `time 6`
(slow / fast): cycles 240 / 203 M; instructions the same;
`de_no_dispatch_per_slot.no_ops_from_frontend` **261 M / 51 M**;
`backend_stalls` 148 / 116 M; `de_src_op_disp.op_cache` 1034 / 1051 M (so the
op cache does deliver, and delivers less often per cycle); `ls_stlf` and
`ls_misal_loads` within 10 %; branch mispredictions 63 k / 63 k; L1i and op
cache misses equal. So it is a front end that starves on a loop of 15 ops
and 62 bytes, by where the loop falls; no data or branch effect showed.

Loop head mod 64, against the cycles of region-bottom over the builds made
by a dead function of K statements before `copyAscii` (K = 0 to 15, each
about 20 bytes: every offset to 4 bytes is sampled):

| head mod 64 | 0 | 4 | 24 | 32 | 44 | 48 | 60 |
|---|---|---|---|---|---|---|---|
| cycles (M, 5 rounds) | 139 to 144 | 168 to 169 | 164 to 166 | 164 to 168 | 140 | 139 to 151 | 167 |

It is neither "the loop crosses a 64-byte line" (0 and 32 both fit in one,
48 does not) nor a 32-byte window: of the seven offsets met, three are fast and four slow.

## What `vm:align-loops` does, and why it does not hold this

`@pragma('vm:align-loops')` makes the compiler pad the head of each loop of
the function to **32 bytes** with `nop`s (as twk_core's `_commonStart` and
`_commonEnd` do, where the loop is a few instructions in 16 or 32 bytes
and the 32-byte start is the whole of what the front end wants). Applied to
`copyAscii` the head lands at 0 or 32 mod 64 and stays there across
builds: of 16 builds with padding before it (K = 0 to 7), the heads are at 32
(four builds, 164 to 168 M cycles, slow) and 0 (four builds, 139 to 144 M, fast). So the pragma
fixes the offset to two values, and half the builds hit the bad one:
spread 20 %, as without it. Not kept. (A 64-byte alignment is not offered.)

## What narrows it: four characters a pass

A loop of one character a pass is 62 bytes for a body of work that two
instructions of arithmetic repeat. Taking four characters a pass (`copyAscii`:
`while (k + 4 < stop)`, the four checks `||`-ed, four stores; the one-character
loop is kept for the rest) makes it longer, with the loop head, the bound and the `jmp`
shared over four characters. Its time does not
depend on where it falls (below), and the instructions fall.

Spread over the 16 builds (K = 0 to 15, the same padding), `time 6` cycles in
millions, min / median / max, and (max / min - 1):

| load | one character (now) | two a pass | **four a pass** |
|---|---|---|---|
| vte-region-bottom | 199.6 / 238 / 241 (**+21 %**) | 199 / 201 / 207.6 (+4.3 %) | 200 / 201 / 208.6 (**+4.3 %**) |
| vte-region-top | 232 / 248 / 279 (**+20 %**) | 230 / 233 / 237 (+3 %) | 234 / 237 / 237 (**+1.5 %**) |
| vte-scrolling-lines | 219.5 / 222.8 / 259 (**+18 %**) | 219 / 221 / 234 (+6.8 %) | 219.5 / 221.3 / 222.6 (**+1.4 %**) |

The floor is the same (the best layout of the one-character loop is as fast);
what goes is the bad half: the worst build of the three loads moves from
about 0.83 to 1.0 of the best. A range check in one compare (`(t | (0x5E - t)) < 0`)
instead of two was tried too: 20 % more instructions (a `sub`, a `sub` and an
`or` against two `cmp`) and 22 % more cycles (243 to 256 M: narrow, and slow).

MB/s, five builds each (K = 0 to 4 for one character; 0, 2, 5, 9, 13 for four):

| load | one character, min to max | four a pass, min to max |
|---|---|---|
| vte-region-bottom | 1165 to 1412 | 1342 to 1411 |
| vte-region-top | 1069 to 1307 | 1265 to 1293 |
| vte-scrolling-lines | 1141 to 1394 | 1357 to 1379 |

## Instructions and the other loads

`instructions:u` per five rounds, `9214e2f3` against the change (no padding):

| load | before | after | |
|---|---|---|---|
| vte-region-bottom | 812.5 M | 706.1 M | -13.1 % |
| vte-region-top | 855.0 M | 748.7 M | -12.4 % |
| vte-scrolling-lines | 797.3 M | 691.0 M | -13.3 % |
| vte-light-cells (`time 6`) | 1010.9 M | 860.6 M | -14.9 % |
| cat | 438.5 M | 422.1 M | -3.7 % |
| uni-cjk, uni-emoji, uni-mixed, cursor-motion, dense-cells, vte-scrolling | | | equal |
| frames-log-bar, frames-wrap | | | -0.2 % to -0.5 % |
| **color** | 3266.9 M | 3295.8 M | **+0.9 %** |
| **vte-medium-cells** | 4661.4 M | 4701.2 M | **+0.9 %** |

The two that grow are loads whose runs are one to three characters: the
four-a-pass loop's guard (`k + 4 < stop`) is one more compare and branch a call.
`color` read 716 to 721 M cycles before and 724 to 742 M after (+1 to 3 %,
inside the layout noise of that load, not measured past it); the gate's limit
for instructions is 2 %. The two-a-pass loop costs these two +0.2 % and
narrows the spread to 3 to 7 %: the choice made is four, for the Ghostty-gap
loads, and it is a trade the reviewer can reverse by lowering the stride.

## Checks

`xdump` (1000 seeds), `xdump1` (600) and `xdump2` (1500) identical to
`9214e2f3`; `print_runs_test` (it holds `copyAscii` to a checked loop on random
bytes) passes, and fails with the third check of the four replaced by `false`.

## Under dart2wasm (termcore-copy-wasm-stride)

`termcore-text-one-char` measured the four-a-pass loop under dart2wasm at 0.2 to
5.3 % slower than the one-character loop on 19 of 22 loads. The swing it
removes is an AOT one (a front end that starves on where a loop falls), so
`copyAscii` now takes the four-a-pass loop only where
`const bool _wasm = bool.fromEnvironment('dart.tool.dart2wasm')` is false.

- **The constant folds.** `dart.tool.dart2wasm` is defined by dart2wasm and
  not elsewhere. A probe program printing one of two strings by it carries
  only the string of the `true` branch in its `.wasm`; and `tb_web.wasm` of
  the termbench harness is 221 967 bytes with the guard, 221 961 with the
  four-a-pass loop removed outright, 222 316 without the guard. On the VM and
  AOT the constant is `false`: `while (!_wasm && k + 4 < stop)` is the old
  condition.
- **Strides 1, 2, 4 under wasm** (`-O2`, node 26.15, s1, CPU 15 under the
  timing lock, `time 15`; five rounds of each build in alternating order,
  fifteen runs of the three; the figures are against stride 4, above 1 =
  faster; median of the runs / best of the rounds):

| load | stride 1 | stride 2 |
|---|---|---|
| cat | 1.044 / 1.061 | 1.007 / 1.006 |
| color | 1.018 / 1.026 | 0.986 / 1.015 |
| vte-medium-cells | 1.047 / 1.053 | 1.021 / 1.014 |
| vte-light-cells | 1.017 / 1.021 | 0.956 / 0.955 |
| vte-region-bottom | 1.020 / 1.020 | 0.963 / 0.961 |
| vte-region-top | 1.022 / 1.025 | 0.974 / 0.967 |
| vte-scrolling-lines | 1.019 / 1.024 | 0.971 / 0.965 |
| frames-* (9 loads) | 0.995 to 1.014 | 0.998 to 1.017 |
| uni-cjk, uni-emoji, uni-mixed, cursor-motion, dense-cells, vte-scrolling | 0.991 to 1.000 | 0.991 to 1.001 |

  Stride 2 loses the row loads (-3 to -4 %); stride 1 wins or ties everywhere
  but the unchanged-path loads, whose -0.5 to -1 % is inside the layout noise
  of a build. **One character** is kept under wasm.
- **The kept build against the stride-4 build**, three rounds of each,
  median / best: cat 1.057 / 1.084, color 1.043 / 1.027, vte-medium-cells
  1.055 / 1.056, vte-region-bottom 1.037 / 1.034, region-top 1.027 / 1.030,
  scrolling-lines 1.022 / 1.025, light-cells 1.021 / 1.022, frames-wrap
  1.029; uni-cjk 0.988, uni-emoji 0.989 (inside the noise of an unchanged path).
- **AOT unchanged**: `instructions:u` of `time 6` (`tb_vm`, before / after) for
  vte-region-bottom 998 489 210 / 998 482 579, cat 422 037 397 / 422 065 561,
  vte-medium-cells 4 702 494 858 / 4 702 486 004, color 3 247 576 847 /
  3 247 549 150: within 0.007 %.
- `print_runs_test` passes on the VM and under `dart test -p node
  --compiler dart2wasm` (216 tests).

## Not done

Wasm was not measured in the slice itself (see the section above for it). The other loops of
`print_runs.dart` (`fillRun` and the two beside it) were not looked at: the
swing was found only on the loads that run `copyAscii`.
