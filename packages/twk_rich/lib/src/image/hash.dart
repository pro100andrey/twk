// The constants are 64-bit: this runs on the VM and in WebAssembly, whose
// integers are, not compiled to JavaScript.
// ignore_for_file: avoid_js_rounded_ints

import 'dart:typed_data';

const _p1 = 0x9E3779B185EBCA87;
const _p2 = 0xC2B2AE3D27D4EB4F;
const _p3 = 0x165667B19E3779F9;
const _p4 = 0x85EBCA77C2B2AE63;
const _p5 = 0x27D4EB2F165667C5;

int _rotl(int x, int r) => (x << r) | (x >>> (64 - r));

int _round(int acc, int input) => _rotl(acc + input * _p2, 31) * _p1;

int _merge(int acc, int val) => (acc ^ _round(0, val)) * _p1 + _p4;

/// The 64-bit xxHash (XXH64) of all of [bytes], with [seed]: the key of a
/// file's content, a pass over it at some GB/s.
int xxHash64(Uint8List bytes, [int seed = 0]) {
  final data = ByteData.sublistView(bytes);
  final n = bytes.length;
  var p = 0;
  int h;
  if (n >= 32) {
    var v1 = seed + _p1 + _p2;
    var v2 = seed + _p2;
    var v3 = seed;
    var v4 = seed - _p1;
    for (; p <= n - 32; p += 32) {
      v1 = _round(v1, data.getInt64(p, Endian.little));
      v2 = _round(v2, data.getInt64(p + 8, Endian.little));
      v3 = _round(v3, data.getInt64(p + 16, Endian.little));
      v4 = _round(v4, data.getInt64(p + 24, Endian.little));
    }
    h = _rotl(v1, 1) + _rotl(v2, 7) + _rotl(v3, 12) + _rotl(v4, 18);
    h = _merge(h, v1);
    h = _merge(h, v2);
    h = _merge(h, v3);
    h = _merge(h, v4);
  } else {
    h = seed + _p5;
  }
  h += n;
  for (; p + 8 <= n; p += 8) {
    h = _rotl(h ^ _round(0, data.getInt64(p, Endian.little)), 27) * _p1 + _p4;
  }
  if (p + 4 <= n) {
    h = _rotl(h ^ (data.getUint32(p, Endian.little) * _p1), 23) * _p2 + _p3;
    p += 4;
  }
  for (; p < n; p++) {
    h = _rotl(h ^ (bytes[p] * _p5), 11) * _p1;
  }
  h ^= h >>> 33;
  h *= _p2;
  h ^= h >>> 29;
  h *= _p3;
  h ^= h >>> 32;
  return h;
}
