/// The VP8L lossless bitstream of WebP (RFC 9649) and the lossless
/// compression of the `ALPH` chunk, which is the same stream without its
/// header.
///
/// Every size the stream gives is checked before an array of it is made, and
/// what the stream can ask of memory is capped: the Huffman codes of all
/// the meta groups take [_maxTableEntries] entries at most and a stream has
/// [_maxGroups] groups at most (CVE-2023-4863 was a Huffman table that
/// overflowed), each code is checked to be a complete prefix code (the Kraft
/// sum is exactly one) before its table is made, and a stream is read to
/// its end before an error of data cut short is thrown, never past it.
library;

import 'dart:typed_data';

/// The most meta Huffman groups a stream may have: the format allows 65536,
/// of five codes each, which is a gigabyte from a few kilobytes.
const int _maxGroups = 1 << 14;

/// The most entries, of 4 bytes, the Huffman tables of one stream may have
/// together: 16 MiB.
const int _maxTableEntries = 1 << 22;

/// How deep sub-images (of transforms, of the meta groups) may go: the
/// format has them one deep.
const _maxDepth = 2;

const _rootBits = 8;
const _maxCodeLength = 15;
const _codeLengthRootBits = 7;

const _numLiteral = 256;
const _numLength = 24;
const _numDistance = 40;

const _codeLengthOrder = [
  17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, //
];

/// The 120 first distance codes, each `yoffset << 4 | (8 - xoffset)`.
const _distanceMap = [
  0x18, 0x07, 0x17, 0x19, 0x28, 0x06, 0x27, 0x29, 0x16, 0x1a, //
  0x26, 0x2a, 0x38, 0x05, 0x37, 0x39, 0x15, 0x1b, 0x36, 0x3a, //
  0x25, 0x2b, 0x48, 0x04, 0x47, 0x49, 0x14, 0x1c, 0x35, 0x3b, //
  0x46, 0x4a, 0x24, 0x2c, 0x58, 0x45, 0x4b, 0x34, 0x3c, 0x03, //
  0x57, 0x59, 0x13, 0x1d, 0x56, 0x5a, 0x23, 0x2d, 0x44, 0x4c, //
  0x55, 0x5b, 0x33, 0x3d, 0x68, 0x02, 0x67, 0x69, 0x12, 0x1e, //
  0x66, 0x6a, 0x22, 0x2e, 0x54, 0x5c, 0x43, 0x4d, 0x65, 0x6b, //
  0x32, 0x3e, 0x78, 0x01, 0x77, 0x79, 0x53, 0x5d, 0x11, 0x1f, //
  0x64, 0x6c, 0x42, 0x4e, 0x76, 0x7a, 0x21, 0x2f, 0x75, 0x7b, //
  0x31, 0x3f, 0x63, 0x6d, 0x52, 0x5e, 0x00, 0x74, 0x7c, 0x41, //
  0x4f, 0x10, 0x20, 0x62, 0x6e, 0x30, 0x73, 0x7d, 0x51, 0x5f, //
  0x40, 0x72, 0x7e, 0x61, 0x6f, 0x50, 0x71, 0x7f, 0x60, 0x70, //
];

/// The size of a VP8L image, from its 5 byte header at
/// `bytes[start]` ... `bytes[end - 1]`.
///
/// Throws a [FormatException] for a header cut short, without the
/// signature byte, or of a version but 0.
({int width, int height, bool hasAlpha}) readVp8lHeader(
  Uint8List bytes,
  int start,
  int end,
) {
  if (end - start < 5) {
    throw const FormatException('WebP VP8L header cut short');
  }
  if (bytes[start] != 0x2f) {
    throw const FormatException('WebP VP8L without its signature');
  }
  final bits =
      bytes[start + 1] |
      bytes[start + 2] << 8 |
      bytes[start + 3] << 16 |
      bytes[start + 4] << 24;
  if (bits >>> 29 != 0) {
    throw const FormatException('WebP VP8L of a version but 0');
  }
  return (
    width: (bits & 0x3fff) + 1,
    height: (bits >>> 14 & 0x3fff) + 1,
    hasAlpha: bits >>> 28 & 1 == 1,
  );
}

/// The pixels, as `0xAARRGGBB`, of the VP8L image in
/// `bytes[start]` ... `bytes[end - 1]`, row by row, at most
/// [maxPixels] of them.
///
/// Throws a [FormatException] for a stream that is not a valid VP8L one or
/// is cut short.
Uint32List decodeVp8l(
  Uint8List bytes,
  int start,
  int end, {
  required int maxPixels,
}) {
  final header = readVp8lHeader(bytes, start, end);
  if (header.width * header.height > maxPixels) {
    throw FormatException(
      'WebP of ${header.width} × ${header.height} pixels',
    );
  }
  return _Vp8lDecoder(
    bytes,
    start + 5,
    end,
  ).decodeMain(header.width, header.height);
}

/// The alpha plane of an `ALPH` chunk's [bytes] (`bytes[start]` ...
/// `bytes[end - 1]`, its header byte first) for an image of [width] ×
/// [height]: one byte for each pixel, row by row, the filtering undone.
///
/// Throws a [FormatException] for data that does not decode.
Uint8List decodeAlph(
  Uint8List bytes,
  int start,
  int end,
  int width,
  int height,
) {
  if (end - start < 1) {
    throw const FormatException('WebP ALPH chunk empty');
  }
  final header = bytes[start];
  final compression = header & 3;
  final filter = header >> 2 & 3;
  if (header >> 4 & 3 > 1 || header >> 6 != 0) {
    // libwebp: pre-processing 0 or 1 (level reduction), reserved bits 0
    throw const FormatException('WebP ALPH header is not right');
  }
  final size = width * height;
  final Uint8List plane;
  switch (compression) {
    case 0:
      if (end - start - 1 < size) {
        throw const FormatException('WebP ALPH data cut short');
      }
      plane = Uint8List.sublistView(bytes, start + 1, start + 1 + size);
    case 1:
      final argb = _Vp8lDecoder(
        bytes,
        start + 1,
        end,
      ).decodeMain(width, height);
      plane = Uint8List(size);
      for (var i = 0; i < size; i++) {
        plane[i] = argb[i] >> 8;
      }
    default:
      throw const FormatException('WebP ALPH of an unknown compression');
  }
  if (filter != 0) {
    _unfilter(filter, plane, width, height);
  }
  return plane;
}

void _unfilter(int filter, Uint8List a, int width, int height) {
  for (var y = 0; y < height; y++) {
    final row = y * width;
    if (y == 0 || filter == 1) {
      var pred = y == 0 ? 0 : a[row - width];
      for (var x = 0; x < width; x++) {
        pred = a[row + x] = pred + a[row + x] & 0xff;
      }
    } else if (filter == 2) {
      for (var x = 0; x < width; x++) {
        a[row + x] = a[row + x] + a[row - width + x] & 0xff;
      }
    } else {
      var left = a[row - width];
      var topLeft = left;
      for (var x = 0; x < width; x++) {
        final top = a[row - width + x];
        final p = left + top - topLeft;
        left = a[row + x] =
            a[row + x] +
                (p < 0
                    ? 0
                    : p > 255
                    ? 255
                    : p) &
            0xff;
        topLeft = top;
      }
    }
  }
}

// ---------------------------------------------------------------------------

/// A prefix code as a table: an entry is `bits << 24 | value`; the first
/// [_rootBits] bits of the stream index it, and an entry of more bits than
/// that gives where a table of the rest starts.
final class _Huffman {
  _Huffman(this.table, this.mask);

  /// A code of one symbol, which takes no bits.
  _Huffman.single(int symbol) : table = Int32List(1)..[0] = symbol, mask = 0;

  final Int32List table;

  /// What the first bits of the stream are masked with to index [table].
  final int mask;
}

/// A bit reader of a stream, least significant bit first. What it reads past
/// the end is zeros, and says so by [isEndOfStream].
final class _BitReader {
  _BitReader(this._data, this._pos, this._end);

  final Uint8List _data;
  final int _end;
  int _pos;
  var _value = 0;
  var _count = 0;
  var _padding = 0;

  /// Whether more bits were read than the stream has.
  bool get isEndOfStream => _padding * 8 > _count;

  void _fill() {
    while (_count <= 24) {
      var byte = 0;
      if (_pos < _end) {
        byte = _data[_pos];
      } else {
        _padding++;
      }
      _pos++;
      _value |= byte << _count;
      _count += 8;
    }
  }

  /// The next [n] bits, 24 at most.
  int read(int n) {
    if (_count < n) {
      _fill();
    }
    final v = _value & (1 << n) - 1;
    _value >>>= n;
    _count -= n;
    return v;
  }

  /// The next 15 bits, not taken.
  int peek() {
    if (_count < _maxCodeLength) {
      _fill();
    }
    return _value;
  }

  void skip(int n) {
    _value >>>= n;
    _count -= n;
  }

  int symbol(_Huffman h) {
    var entry = h.table[peek() & h.mask];
    var bits = entry >> 24;
    if (bits > _rootBits) {
      skip(_rootBits);
      entry =
          h.table[(entry & 0xffffff) + (_value & (1 << bits - _rootBits) - 1)];
      bits = entry >> 24;
    }
    skip(bits);
    return entry & 0xffffff;
  }
}

enum _Transform { predictor, crossColor, subtractGreen, colorIndexing }

final class _TransformData {
  _TransformData(this.type, this.width, this.height);

  final _Transform type;

  /// The size of the image it is applied to the inverse of.
  final int width;
  final int height;
  var bits = 0;
  var data = Uint32List(0);
}

/// The Huffman codes of one meta group: green with the length codes and
/// the cache, red, blue, alpha and distance.
final class _Group {
  _Group(this.green, this.red, this.blue, this.alpha, this.distance);

  final _Huffman green;
  final _Huffman red;
  final _Huffman blue;
  final _Huffman alpha;
  final _Huffman distance;
}

int _subsample(int size, int bits) => size + (1 << bits) - 1 >> bits;

final class _Vp8lDecoder {
  _Vp8lDecoder(Uint8List data, int start, int end)
    : _r = _BitReader(data, start, end);

  final _BitReader _r;
  var _tableEntries = 0;
  final _lengths = Uint8List(_numLiteral + _numLength + (1 << 11));

  FormatException _cutShort() =>
      const FormatException('WebP VP8L data cut short');

  /// The pixels of the whole image, transforms undone.
  Uint32List decodeMain(int width, int height) {
    final transforms = <_TransformData>[];
    var xsize = width;
    var seen = 0;
    while (_r.read(1) == 1) {
      final type = _Transform.values[_r.read(2)];
      if (seen & (1 << type.index) != 0) {
        throw const FormatException('WebP VP8L transform used twice');
      }
      seen |= 1 << type.index;
      final t = _TransformData(type, xsize, height);
      switch (type) {
        case _Transform.predictor:
        case _Transform.crossColor:
          t.bits = _r.read(3) + 2;
          t.data = _decodeStream(
            _subsample(xsize, t.bits),
            _subsample(height, t.bits),
            1,
          );
        case _Transform.subtractGreen:
          break;
        case _Transform.colorIndexing:
          final colors = _r.read(8) + 1;
          t.bits = colors > 16
              ? 0
              : colors > 4
              ? 1
              : colors > 2
              ? 2
              : 3;
          final delta = _decodeStream(colors, 1, 1);
          // the palette is stored as the differences of its entries
          final palette = Uint32List(1 << (8 >> t.bits));
          var prev = 0;
          for (var i = 0; i < colors; i++) {
            palette[i] = prev = _addPixels(prev, delta[i]);
          }
          t.data = palette;
          xsize = _subsample(xsize, t.bits);
      }
      transforms.add(t);
    }
    var pixels = _decodeStream(xsize, height, 0, isMain: true);
    for (var i = transforms.length - 1; i >= 0; i--) {
      pixels = _inverse(transforms[i], pixels);
    }
    return pixels;
  }

  /// An entropy coded image of [xsize] × [ysize]: the main one, or the
  /// sub-image of a transform or of the meta groups.
  Uint32List _decodeStream(
    int xsize,
    int ysize,
    int depth, {
    bool isMain = false,
  }) {
    if (depth >= _maxDepth) {
      throw const FormatException('WebP VP8L sub-images nested too deep');
    }
    var cacheBits = 0;
    if (_r.read(1) == 1) {
      cacheBits = _r.read(4);
      if (cacheBits < 1 || cacheBits > 11) {
        throw FormatException('WebP VP8L color cache of $cacheBits bits');
      }
    }
    // the meta Huffman image, of the main image only
    var metaBits = 0;
    Uint32List? metaImage;
    var groupCount = 1;
    var metaWidth = 0;
    if (isMain && _r.read(1) == 1) {
      metaBits = _r.read(3) + 2;
      metaWidth = _subsample(xsize, metaBits);
      metaImage = _decodeStream(
        metaWidth,
        _subsample(ysize, metaBits),
        depth + 1,
      );
      var most = 0;
      for (var i = 0; i < metaImage.length; i++) {
        final g = metaImage[i] >> 8 & 0xffff;
        metaImage[i] = g;
        if (g > most) {
          most = g;
        }
      }
      groupCount = most + 1;
      if (groupCount > _maxGroups) {
        throw FormatException('WebP VP8L of $groupCount Huffman groups');
      }
    }
    final greenSize =
        _numLiteral + _numLength + (cacheBits > 0 ? 1 << cacheBits : 0);
    final groups = <_Group>[];
    for (var i = 0; i < groupCount; i++) {
      groups.add(
        _Group(
          _readCode(greenSize),
          _readCode(_numLiteral),
          _readCode(_numLiteral),
          _readCode(_numLiteral),
          _readCode(_numDistance),
        ),
      );
    }
    if (_r.isEndOfStream) {
      throw _cutShort();
    }
    return _decodePixels(
      xsize,
      ysize,
      groups,
      metaImage,
      metaBits,
      metaWidth,
      cacheBits,
    );
  }

  Uint32List _decodePixels(
    int width,
    int height,
    List<_Group> groups,
    Uint32List? metaImage,
    int metaBits,
    int metaWidth,
    int cacheBits,
  ) {
    final total = width * height;
    final out = Uint32List(total);
    final cache = cacheBits > 0 ? Uint32List(1 << cacheBits) : null;
    final cacheShift = 32 - cacheBits;
    final metaMask = metaImage != null ? (1 << metaBits) - 1 : -1;
    final r = _r;
    var pos = 0;
    var x = 0;
    var y = 0;
    var group = groups[0];
    var fetch = true;
    while (pos < total) {
      if (fetch || x & metaMask == 0) {
        if (metaImage != null) {
          group =
              groups[metaImage[(y >> metaBits) * metaWidth + (x >> metaBits)]];
        }
        fetch = false;
      }
      final code = r.symbol(group.green);
      if (code < _numLiteral) {
        final red = r.symbol(group.red);
        final blue = r.symbol(group.blue);
        final alpha = r.symbol(group.alpha);
        final argb = alpha << 24 | red << 16 | code << 8 | blue;
        out[pos++] = argb;
        cache?[_cacheKey(argb, cacheShift)] = argb;
        if (++x == width) {
          x = 0;
          y++;
          if (r.isEndOfStream) {
            throw _cutShort();
          }
        }
      } else if (code < _numLiteral + _numLength) {
        final length = _copyValue(code - _numLiteral);
        final distanceCode = _copyValue(r.symbol(group.distance));
        final distance = _planeDistance(width, distanceCode);
        if (r.isEndOfStream) {
          throw _cutShort();
        }
        if (distance > pos) {
          throw const FormatException('WebP VP8L copies from before the image');
        }
        if (length > total - pos) {
          throw const FormatException('WebP VP8L copies past the image');
        }
        for (var i = 0; i < length; i++) {
          final argb = out[pos + i] = out[pos + i - distance];
          cache?[_cacheKey(argb, cacheShift)] = argb;
        }
        pos += length;
        x += length;
        if (x >= width) {
          y += x ~/ width;
          x %= width;
        }
        fetch = true;
        if (r.isEndOfStream) {
          throw _cutShort();
        }
      } else {
        final key = code - _numLiteral - _numLength;
        if (cache == null || key >= cache.length) {
          throw const FormatException(
            'WebP VP8L color cache index out of range',
          );
        }
        out[pos++] = cache[key];
        if (++x == width) {
          x = 0;
          y++;
          if (r.isEndOfStream) {
            throw _cutShort();
          }
        }
      }
    }
    return out;
  }

  /// A prefix code of [alphabetSize] symbols.
  _Huffman _readCode(int alphabetSize) {
    final lengths = _lengths..fillRange(0, alphabetSize, 0);
    final r = _r;
    final isSimple = r.read(1) == 1;
    if (r.isEndOfStream) {
      throw _cutShort();
    }
    if (isSimple) {
      // a simple code of one or two symbols
      final count = r.read(1) + 1;
      final first = r.read(r.read(1) == 0 ? 1 : 8);
      if (first < alphabetSize) {
        lengths[first] = 1;
      }
      if (count == 2) {
        final second = r.read(8);
        if (second < alphabetSize) {
          lengths[second] = 1;
        }
      }
    } else {
      final codeCount = r.read(4) + 4;
      if (codeCount > _codeLengthOrder.length) {
        throw const FormatException('WebP VP8L code of too many lengths');
      }
      final codeLengths = Uint8List(_codeLengthOrder.length);
      for (var i = 0; i < codeCount; i++) {
        codeLengths[_codeLengthOrder[i]] = r.read(3);
      }
      if (r.isEndOfStream) {
        throw _cutShort();
      }
      final lengthCode = _buildCode(
        codeLengths,
        codeLengths.length,
        _codeLengthRootBits,
      );
      var maxSymbol = alphabetSize;
      if (r.read(1) == 1) {
        final bits = 2 + 2 * r.read(3);
        maxSymbol = 2 + r.read(bits);
        if (maxSymbol > alphabetSize) {
          throw const FormatException('WebP VP8L code of too many symbols');
        }
      }
      var symbol = 0;
      var previous = 8;
      while (symbol < alphabetSize && maxSymbol-- > 0) {
        final length = r.symbol(lengthCode);
        if (length < 16) {
          lengths[symbol++] = length;
          if (length != 0) {
            previous = length;
          }
        } else {
          final slot = length - 16;
          final repeat = r.read(const [2, 3, 7][slot]) + const [3, 3, 11][slot];
          if (symbol + repeat > alphabetSize) {
            throw const FormatException('WebP VP8L code lengths overrun');
          }
          final value = length == 16 ? previous : 0;
          lengths.fillRange(symbol, symbol + repeat, value);
          symbol += repeat;
        }
        if (r.isEndOfStream) {
          throw _cutShort();
        }
      }
    }
    if (r.isEndOfStream) {
      throw _cutShort();
    }
    return _buildCode(lengths, alphabetSize, _rootBits);
  }

  /// The table of the code whose symbols have [lengths] (0 for none).
  /// It is a complete prefix code or a single symbol, else the stream is
  /// refused; the entries are counted against the cap before they are made.
  _Huffman _buildCode(Uint8List lengths, int size, int rootBits) {
    final count = Int32List(_maxCodeLength + 1);
    for (var i = 0; i < size; i++) {
      count[lengths[i]]++;
    }
    final used = size - count[0];
    if (used == 0) {
      throw const FormatException('WebP VP8L code without symbols');
    }
    if (used == 1) {
      for (var i = 0; i < size; i++) {
        if (lengths[i] != 0) {
          return _Huffman.single(i);
        }
      }
    }
    // the Kraft sum: the code is complete and no length overfills
    var open = 1;
    for (var len = 1; len <= _maxCodeLength; len++) {
      open = open * 2 - count[len];
      if (open < 0) {
        throw const FormatException('WebP VP8L code is over-subscribed');
      }
    }
    if (open != 0) {
      throw const FormatException('WebP VP8L code is incomplete');
    }
    final offset = Int32List(_maxCodeLength + 2);
    for (var len = 1; len <= _maxCodeLength; len++) {
      offset[len + 1] = offset[len] + count[len];
    }
    final sorted = Uint16List(used);
    for (var i = 0; i < size; i++) {
      if (lengths[i] != 0) {
        sorted[offset[lengths[i]]++] = i;
      }
    }
    // the table's size, then the table
    final total = _fillTable(null, rootBits, count, sorted);
    _tableEntries += total;
    if (_tableEntries > _maxTableEntries) {
      throw const FormatException('WebP VP8L Huffman tables too large');
    }
    final table = Int32List(total);
    _fillTable(table, rootBits, count, sorted);
    return _Huffman(table, (1 << rootBits) - 1);
  }

  /// Makes the table of [sorted] symbols (by length, then value) with the
  /// [count] of each length, as many entries as it returns; none written for
  /// a null [table].
  int _fillTable(
    Int32List? table,
    int rootBits,
    Int32List count,
    Uint16List sorted,
  ) {
    final left = Int32List.fromList(count);
    var base = 0;
    var tableBits = rootBits;
    var tableSize = 1 << tableBits;
    var total = tableSize;
    var key = 0;
    var symbol = 0;
    var step = 2;
    for (var len = 1; len <= rootBits; len++, step <<= 1) {
      for (; left[len] > 0; left[len]--) {
        if (table != null) {
          _replicate(
            table,
            base + key,
            step,
            tableSize,
            len << 24 | sorted[symbol],
          );
        }
        symbol++;
        key = _nextKey(key, len);
      }
    }
    final mask = total - 1;
    var low = -1;
    step = 2;
    for (var len = rootBits + 1; len <= _maxCodeLength; len++, step <<= 1) {
      for (; left[len] > 0; left[len]--) {
        if (key & mask != low) {
          base += tableSize;
          tableBits = _nextTableBits(left, len, rootBits);
          tableSize = 1 << tableBits;
          total += tableSize;
          low = key & mask;
          if (table != null) {
            table[low] = (tableBits + rootBits) << 24 | base;
          }
        }
        if (table != null) {
          _replicate(
            table,
            base + (key >> rootBits),
            step,
            tableSize,
            (len - rootBits) << 24 | sorted[symbol],
          );
        }
        symbol++;
        key = _nextKey(key, len);
      }
    }
    return total;
  }

  static void _replicate(
    Int32List table,
    int from,
    int step,
    int size,
    int code,
  ) {
    var end = size;
    do {
      end -= step;
      table[from + end] = code;
    } while (end > 0);
  }

  static int _nextKey(int key, int len) {
    var step = 1 << len - 1;
    while (key & step != 0) {
      step >>= 1;
    }
    return step != 0 ? (key & step - 1) + step : key;
  }

  static int _nextTableBits(Int32List count, int length, int rootBits) {
    var len = length;
    var left = 1 << len - rootBits;
    while (len < _maxCodeLength) {
      left -= count[len];
      if (left <= 0) {
        break;
      }
      len++;
      left <<= 1;
    }
    return len - rootBits;
  }

  int _copyValue(int symbol) {
    if (symbol < 4) {
      return symbol + 1;
    }
    final extra = symbol - 2 >> 1;
    final offset = (2 + (symbol & 1)) << extra;
    return offset + _r.read(extra) + 1;
  }

  static int _planeDistance(int width, int code) {
    if (code > 120) {
      return code - 120;
    }
    final d = _distanceMap[code - 1];
    final distance = (d >> 4) * width + 8 - (d & 15);
    return distance >= 1 ? distance : 1;
  }
}

int _cacheKey(int argb, int shift) {
  // 0x1e35a7bd * argb modulo 2^32, in pieces that stay within 53 bits
  const k = 0x1e35a7bd;
  final lo = (argb & 0xffff) * k;
  final hi = ((argb >>> 16) * k & 0xffff) << 16;
  return (lo + hi & 0xffffffff) >>> shift;
}

int _addPixels(int a, int b) {
  final ag = (a & 0xff00ff00) + (b & 0xff00ff00);
  final rb = (a & 0x00ff00ff) + (b & 0x00ff00ff);
  return (ag & 0xff00ff00) | (rb & 0x00ff00ff);
}

int _average2(int a, int b) => (((a ^ b) & 0xfefefefe) >>> 1) + (a & b);

int _clamp(int v) => v < 0
    ? 0
    : v > 255
    ? 255
    : v;

int _predict(int mode, int left, int top, int topLeft, int topRight) {
  switch (mode) {
    case 1:
      return left;
    case 2:
      return top;
    case 3:
      return topRight;
    case 4:
      return topLeft;
    case 5:
      return _average2(_average2(left, topRight), top);
    case 6:
      return _average2(left, topLeft);
    case 7:
      return _average2(left, top);
    case 8:
      return _average2(topLeft, top);
    case 9:
      return _average2(top, topRight);
    case 10:
      return _average2(_average2(left, topLeft), _average2(top, topRight));
    case 11:
      var pl = 0; // distance of the estimate to left, then to top
      var pt = 0;
      for (var s = 0; s < 32; s += 8) {
        final l = left >> s & 0xff;
        final t = top >> s & 0xff;
        final tl = topLeft >> s & 0xff;
        pl += (t - tl).abs();
        pt += (l - tl).abs();
      }
      return pl < pt ? left : top;
    case 12:
      var out = 0;
      for (var s = 0; s < 32; s += 8) {
        out |=
            _clamp(
              (left >> s & 0xff) + (top >> s & 0xff) - (topLeft >> s & 0xff),
            ) <<
            s;
      }
      return out;
    case 13:
      final avg = _average2(left, top);
      var out = 0;
      for (var s = 0; s < 32; s += 8) {
        final a = avg >> s & 0xff;
        out |= _clamp(a + (a - (topLeft >> s & 0xff)) ~/ 2) << s;
      }
      return out;
    default:
      return 0xff000000;
  }
}

int _signed8(int v) => (v ^ 0x80) - 0x80;

/// [pixels] with [t] undone.
Uint32List _inverse(_TransformData t, Uint32List pixels) {
  final width = t.width;
  final height = t.height;
  switch (t.type) {
    case _Transform.predictor:
      final bits = t.bits;
      final tiles = _subsample(width, bits);
      pixels[0] = _addPixels(pixels[0], 0xff000000);
      for (var x = 1; x < width; x++) {
        pixels[x] = _addPixels(pixels[x], pixels[x - 1]);
      }
      for (var y = 1; y < height; y++) {
        final row = y * width;
        pixels[row] = _addPixels(pixels[row], pixels[row - width]);
        final tileRow = (y >> bits) * tiles;
        for (var x = 1; x < width; x++) {
          final mode = t.data[tileRow + (x >> bits)] >> 8 & 15;
          final i = row + x;
          final up = i - width;
          pixels[i] = _addPixels(
            pixels[i],
            _predict(
              mode,
              pixels[i - 1],
              pixels[up],
              pixels[up - 1],
              pixels[up + 1],
            ),
          );
        }
      }
    case _Transform.crossColor:
      final bits = t.bits;
      final tiles = _subsample(width, bits);
      for (var y = 0; y < height; y++) {
        final tileRow = (y >> bits) * tiles;
        for (var x = 0; x < width; x++) {
          final m = t.data[tileRow + (x >> bits)];
          final greenToRed = _signed8(m & 0xff);
          final greenToBlue = _signed8(m >> 8 & 0xff);
          final redToBlue = _signed8(m >> 16 & 0xff);
          final i = y * width + x;
          final argb = pixels[i];
          final green = _signed8(argb >> 8 & 0xff);
          final red = argb >> 16 & 0xff;
          final newRed = red + (greenToRed * green >> 5) & 0xff;
          final newBlue =
              (argb & 0xff) +
                  (greenToBlue * green >> 5) +
                  (redToBlue * _signed8(newRed) >> 5) &
              0xff;
          pixels[i] = argb & 0xff00ff00 | newRed << 16 | newBlue;
        }
      }
    case _Transform.subtractGreen:
      for (var i = 0; i < pixels.length; i++) {
        final argb = pixels[i];
        final green = argb >> 8 & 0xff;
        final rb = (argb & 0x00ff00ff) + (green << 16 | green) & 0x00ff00ff;
        pixels[i] = argb & 0xff00ff00 | rb;
      }
    case _Transform.colorIndexing:
      final palette = t.data;
      final bits = t.bits;
      if (bits == 0) {
        for (var i = 0; i < pixels.length; i++) {
          pixels[i] = palette[pixels[i] >> 8 & 0xff];
        }
        return pixels;
      }
      final packed = _subsample(width, bits);
      final perWord = 1 << bits;
      final depth = 8 >> bits;
      final mask = (1 << depth) - 1;
      final out = Uint32List(width * height);
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final word = pixels[y * packed + (x >> bits)] >> 8 & 0xff;
          out[y * width + x] =
              palette[word >> (x & perWord - 1) * depth & mask];
        }
      }
      return out;
  }
  return pixels;
}
