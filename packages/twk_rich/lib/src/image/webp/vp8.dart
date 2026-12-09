// The decoder of the lossy WebP image: one key frame of VP8 (RFC 6386) as
// libwebp's decoder reads it, to the byte: the boolean decoder, the headers
// and probability updates, the intra prediction of 16 × 16, 8 × 8 and 4 × 4
// blocks, the inverse transforms, the normal and the simple loop filter and
// the conversion of the YUV 4:2:0 planes to RGB with libwebp's "fancy"
// (bilinear) upsampling of the chroma, an `ALPH` plane put in the alpha.
//
// Everything a stream says is checked before it is used: a size before the
// memory for it, a partition inside the data, a token read inside its
// partition (a partition read past its end is a [FormatException], as in
// libwebp). Nothing is allocated for a pixel; the planes, the work block
// and the per-block tables are typed lists made once for the image.
import 'dart:typed_data';

import 'vp8_tables.dart';
import 'vp8l.dart' show decodeAlph;

/// The size of the key frame of the VP8 chunk's data at [from] (its frame
/// tag), read from its header: [dataEnd] is the end of the data the frame
/// may use, [chunkEnd] the end of its chunk (libwebp reads a still image's
/// partitions to the end of the file, but holds the first partition's length
/// to the chunk's).
///
/// Throws a [FormatException] for a frame that is not a displayable key
/// frame.
({int width, int height}) readVp8Header(
  Uint8List bytes,
  int from,
  int dataEnd,
  int chunkEnd,
) {
  if (dataEnd - from < 10) {
    throw const FormatException('WebP VP8 chunk is not a key frame');
  }
  final bits = bytes[from] | bytes[from + 1] << 8 | bytes[from + 2] << 16;
  if (bits & 1 != 0 ||
      bytes[from + 3] != 0x9d ||
      bytes[from + 4] != 0x01 ||
      bytes[from + 5] != 0x2a) {
    throw const FormatException('WebP VP8 chunk is not a key frame');
  }
  if ((bits >> 1) & 7 > 3) {
    throw const FormatException('WebP VP8 frame of an unknown profile');
  }
  if ((bits >> 4) & 1 == 0) {
    throw const FormatException('WebP VP8 frame is not displayable');
  }
  if (bits >> 5 >= chunkEnd - from) {
    throw const FormatException('WebP VP8 partition longer than its chunk');
  }
  final width = (bytes[from + 6] | bytes[from + 7] << 8) & 0x3fff;
  final height = (bytes[from + 8] | bytes[from + 9] << 8) & 0x3fff;
  if (width == 0 || height == 0) {
    throw const FormatException('WebP VP8 image of no pixels');
  }
  return (width: width, height: height);
}

/// The pixels of the VP8 key frame whose data are `bytes[from]` ...
/// `bytes[dataEnd - 1]`, `0xAARRGGBB`, row by row; the alpha is 255 or, where
/// `ALPH` data (`bytes[alphaFrom]` ... `bytes[alphaEnd - 1]`) are given, the
/// plane they decode to.
///
/// Throws a [FormatException] for a frame that does not decode, is cut
/// short, or has more than [maxPixels] pixels.
Uint32List decodeVp8(
  Uint8List bytes,
  int from,
  int dataEnd,
  int chunkEnd, {
  required int maxPixels,
  int alphaFrom = -1,
  int alphaEnd = -1,
}) {
  final size = readVp8Header(bytes, from, dataEnd, chunkEnd);
  if (size.width * size.height > maxPixels) {
    throw FormatException(
      'WebP of ${size.width} × ${size.height} pixels',
    );
  }
  return _Vp8Decoder(
    bytes,
    from,
    dataEnd,
    size.width,
    size.height,
  ).decode(alphaFrom, alphaEnd);
}

// ---------------------------------------------------------------------------
// The boolean decoder (RFC 6386 section 7), libwebp's formulation: `range` is
// the range minus one, `value` holds `bits + 8` bits not yet consumed.
//
// libwebp loads 7 bytes at a time into a 64 bit register while 8 bytes
// remain, and a byte at a time after. Both read the same bits unless the
// stream begins with a byte of 255, which no encoder writes: the value is
// then more than the range, and a load shifts the extra bits out of the
// register. [_lwBits] follows libwebp's loads for that case alone, so that
// such a stream decodes as there too.

final class _BitReader {
  _BitReader(this._buf, this._pos, this._end) {
    if (_end - _pos >= 8) {
      _bulk = true;
      _lwBits = 48;
      _lwPos = _pos + 7;
    }
    _load();
  }

  final Uint8List _buf;
  int _pos;
  final int _end;
  var range = 254;
  var value = 0;
  var bits = -8;
  var eof = false;

  /// The bits libwebp has loaded and not used, less 8, while its loads are
  /// of 7 bytes ([_bulk]; it is not followed from the last 7 bytes of data
  /// on, where both load a byte at a time).
  var _lwBits = 0;
  var _lwPos = 0;
  var _bulk = false;

  void _lwLoad() {
    if (_lwPos + 8 <= _end) {
      // what is above the 8 low bits of the value is lost
      value &= 0xff;
      _lwBits += 56;
      _lwPos += 7;
    } else {
      _bulk = false;
    }
  }

  void _load() {
    if (_pos < _end) {
      bits += 8;
      value = _buf[_pos++] | value << 8;
    } else if (!eof) {
      value <<= 8;
      bits += 8;
      eof = true;
    } else {
      bits = 0;
    }
  }

  int bit(int prob) {
    var r = range;
    if (_bulk && _lwBits < 0) {
      _lwLoad();
    }
    if (bits < 0) {
      _load();
    }
    final pos = bits;
    final split = (r * prob) >> 8;
    final int result;
    if (value >> pos > split) {
      r -= split;
      value -= (split + 1) << pos;
      result = 1;
    } else {
      r = split + 1;
      result = 0;
    }
    final shift = 7 ^ (r.bitLength - 1);
    bits -= shift;
    _lwBits -= shift;
    range = (r << shift) - 1;
    return result;
  }

  /// The bit of probability 1/2, as [value]'s sign: [v] or -[v].
  int signed(int v) {
    if (_bulk && _lwBits < 0) {
      _lwLoad();
    }
    if (bits < 0) {
      _load();
    }
    final pos = bits;
    final split = range >> 1;
    final mask = split < value >> pos ? -1 : 0;
    bits -= 1;
    _lwBits -= 1;
    range = (range + mask) | 1;
    value -= ((split + 1) & mask) << pos;
    return (v ^ mask) - mask;
  }

  int literal(int count) {
    var v = 0;
    for (var i = count - 1; i >= 0; i--) {
      v |= bit(0x80) << i;
    }
    return v;
  }

  int signedLiteral(int count) {
    final v = literal(count);
    return bit(0x80) == 1 ? -v : v;
  }
}

// ---------------------------------------------------------------------------

const _bps = 32;
const int _yOff = _bps + 8;
const int _uOff = _yOff + _bps * 16 + _bps;
const int _vOff = _uOff + 16;

// The modes of the 4 × 4 blocks and, below 4, of the larger ones.
const _dcPred = 0;
const _tmPred = 1;
const _vePred = 2;
const _hePred = 3;
const _rdPred = 4;
const _vrPred = 5;
const _ldPred = 6;
const _vlPred = 7;
const _hdPred = 8;
const _huPred = 9;

final _bands = Uint8List.fromList(const [
  0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, //
  0, // the sentinel after the last coefficient
]);

final _zigzag = Uint8List.fromList(const [
  0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15, //
]);

final _cat3 = Uint8List.fromList(const [173, 148, 140]);
final _cat4 = Uint8List.fromList(const [176, 155, 140, 135]);
final _cat5 = Uint8List.fromList(const [180, 157, 141, 134, 130]);
final _cat6 = Uint8List.fromList(const [
  254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129, //
]);
final List<Uint8List> _cat3456 = [_cat3, _cat4, _cat5, _cat6];

// YUV to RGB, libwebp's fixed point: each term of the sum by itself.
final _yTerm = Int32List.fromList([
  for (var y = 0; y < 256; y++) (y * 19077) >> 8,
]);
final _vToR = Int32List.fromList([
  for (var v = 0; v < 256; v++) ((v * 26149) >> 8) - 14234,
]);
final _uToG = Int32List.fromList([
  for (var u = 0; u < 256; u++) (u * 6419) >> 8,
]);
final _vToG = Int32List.fromList([
  for (var v = 0; v < 256; v++) ((v * 13320) >> 8) - 8708,
]);
final _uToB = Int32List.fromList([
  for (var u = 0; u < 256; u++) ((u * 33050) >> 8) - 17685,
]);

int _clip8(int v) => (v & ~0x3fff) == 0 ? v >> 6 : (v < 0 ? 0 : 255);

int _clip255(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

int _sclip1(int v) => v < -128 ? -128 : (v > 127 ? 127 : v);

int _sclip2(int v) => v < -16 ? -16 : (v > 15 ? 15 : v);

int _mul1(int a) => (((a * 20091).toSigned(32)) >> 16) + a;

int _mul2(int a) => ((a * 35468).toSigned(32)) >> 16;

int _avg3(int a, int b, int c) => (a + 2 * b + c + 2) >> 2;

int _avg2(int a, int b) => (a + b + 1) >> 1;

final class _Vp8Decoder {
  _Vp8Decoder(this._bytes, this._from, this._end, this.width, this.height)
    : mbW = (width + 15) >> 4,
      mbH = (height + 15) >> 4 {
    yStride = mbW * 16;
    uvStride = mbW * 8;
  }

  final Uint8List _bytes;
  final int _from;
  final int _end;
  final int width;
  final int height;
  final int mbW;
  final int mbH;
  late final int yStride;
  late final int uvStride;

  // header
  late _BitReader _br;
  final List<_BitReader> _parts = [];
  var _partMask = 0;
  var _useSegment = false;
  var _updateMap = false;
  var _absoluteDelta = true;
  final _segQuant = Int32List(4);
  final _segFilter = Int32List(4);
  final _segProba = Uint8List.fromList(const [255, 255, 255]);
  var _simple = false;
  var _level = 0;
  var _sharpness = 0;
  var _useLfDelta = false;
  final _refLfDelta = Int32List(4);
  final _modeLfDelta = Int32List(4);
  var _filterType = 0;
  // y1 dc, y1 ac, y2 dc, y2 ac, uv dc, uv ac for each of 4 segments
  final _dq = Int32List(24);
  final _probas = Uint8List.fromList(coeffsProba0);
  var _useSkipProba = false;
  var _skipP = 0;

  // filter strengths [segment * 2 + i4x4]
  final _fLimit = Uint8List(8);
  final _fILevel = Uint8List(8);
  final _fHev = Uint8List(8);
  final _fInner = Uint8List(8);

  // the planes, macroblock-aligned
  late final Uint8List _y;
  late final Uint8List _u;
  late final Uint8List _v;

  // per macroblock, for the filter
  late final Uint8List _mbLimit;
  late final Uint8List _mbILevel;
  late final Uint8List _mbHev;
  late final Uint8List _mbInner;

  // work
  final _work = Uint8List(_bps * 17 + _bps * 9);
  final _coeffs = Int16List(384);
  final _dc = Int16List(16);
  late final Uint8List _topNz;
  late final Uint8List _topNzDc;
  var _leftNz = 0;
  var _leftNzDc = 0;
  late final Uint8List _topModes;
  final _leftModes = Uint8List(4);
  late final Uint8List _imodes;
  late final Uint8List _uvModes;
  late final Uint8List _isI4;
  late final Uint8List _segments;
  late final Uint8List _skips;
  var _nonZeroY = 0;
  var _nonZeroUv = 0;

  Uint32List decode(int alphaFrom, int alphaEnd) {
    _readHeaders();
    // what the planes and the tables are, made once the headers are good
    _topNz = Uint8List(mbW);
    _topNzDc = Uint8List(mbW);
    _topModes = Uint8List(mbW * 4);
    _imodes = Uint8List(mbW * 16);
    _uvModes = Uint8List(mbW);
    _isI4 = Uint8List(mbW);
    _segments = Uint8List(mbW);
    _skips = Uint8List(mbW);
    if (_filterType > 0) {
      _mbLimit = Uint8List(mbW * mbH);
      _mbILevel = Uint8List(mbW * mbH);
      _mbHev = Uint8List(mbW * mbH);
      _mbInner = Uint8List(mbW * mbH);
      _precomputeFilterStrengths();
    }
    _decodeFrame();
    if (_filterType > 0) {
      _filterFrame();
    }
    Uint8List? alpha;
    if (alphaFrom >= 0) {
      alpha = decodeAlph(_bytes, alphaFrom, alphaEnd, width, height);
    }
    return _toArgb(alpha);
  }

  // headers ---------------------------------------------------------------

  void _readHeaders() {
    final bits =
        _bytes[_from] | _bytes[_from + 1] << 8 | _bytes[_from + 2] << 16;
    final firstLength = bits >> 5;
    var buf = _from + 10;
    if (firstLength > _end - buf) {
      throw const FormatException('WebP VP8 partition length is not right');
    }
    final br = _br = _BitReader(_bytes, buf, buf + firstLength);
    buf += firstLength;
    br
      ..bit(0x80) // colour space
      ..bit(0x80); // clamping type
    _parseSegmentHeader(br);
    if (br.eof) {
      throw const FormatException('WebP VP8 segment header is cut short');
    }
    _parseFilterHeader(br);
    if (br.eof) {
      throw const FormatException('WebP VP8 filter header is cut short');
    }
    _parsePartitions(br, buf);
    _parseQuant(br);
    br.bit(0x80); // whether the probabilities are kept: not used
    _parseProba(br);
  }

  void _parseSegmentHeader(_BitReader br) {
    _useSegment = br.bit(0x80) == 1;
    if (_useSegment) {
      _updateMap = br.bit(0x80) == 1;
      if (br.bit(0x80) == 1) {
        _absoluteDelta = br.bit(0x80) == 1;
        for (var s = 0; s < 4; s++) {
          _segQuant[s] = br.bit(0x80) == 1 ? br.signedLiteral(7) : 0;
        }
        for (var s = 0; s < 4; s++) {
          _segFilter[s] = br.bit(0x80) == 1 ? br.signedLiteral(6) : 0;
        }
      }
      if (_updateMap) {
        for (var s = 0; s < 3; s++) {
          _segProba[s] = br.bit(0x80) == 1 ? br.literal(8) : 255;
        }
      }
    } else {
      _updateMap = false;
    }
  }

  void _parseFilterHeader(_BitReader br) {
    _simple = br.bit(0x80) == 1;
    _level = br.literal(6);
    _sharpness = br.literal(3);
    _useLfDelta = br.bit(0x80) == 1;
    if (_useLfDelta && br.bit(0x80) == 1) {
      for (var i = 0; i < 4; i++) {
        if (br.bit(0x80) == 1) {
          _refLfDelta[i] = br.signedLiteral(6);
        }
      }
      for (var i = 0; i < 4; i++) {
        if (br.bit(0x80) == 1) {
          _modeLfDelta[i] = br.signedLiteral(6);
        }
      }
    }
    _filterType = _level == 0 ? 0 : (_simple ? 1 : 2);
  }

  void _parsePartitions(_BitReader br, int buf) {
    final lastPart = (1 << br.literal(2)) - 1;
    _partMask = lastPart;
    var sizeLeft = _end - buf;
    if (sizeLeft < 3 * lastPart) {
      throw const FormatException('WebP VP8 partitions are cut short');
    }
    var sz = buf;
    var start = buf + lastPart * 3;
    sizeLeft -= lastPart * 3;
    for (var p = 0; p < lastPart; p++) {
      var psize = _bytes[sz] | _bytes[sz + 1] << 8 | _bytes[sz + 2] << 16;
      if (psize > sizeLeft) {
        psize = sizeLeft;
      }
      _parts.add(_BitReader(_bytes, start, start + psize));
      start += psize;
      sizeLeft -= psize;
      sz += 3;
    }
    _parts.add(_BitReader(_bytes, start, start + sizeLeft));
    if (start >= _end) {
      throw const FormatException('WebP VP8 partitions are cut short');
    }
  }

  void _parseQuant(_BitReader br) {
    final baseQ0 = br.literal(7);
    final dqy1Dc = br.bit(0x80) == 1 ? br.signedLiteral(4) : 0;
    final dqy2Dc = br.bit(0x80) == 1 ? br.signedLiteral(4) : 0;
    final dqy2Ac = br.bit(0x80) == 1 ? br.signedLiteral(4) : 0;
    final dquvDc = br.bit(0x80) == 1 ? br.signedLiteral(4) : 0;
    final dquvAc = br.bit(0x80) == 1 ? br.signedLiteral(4) : 0;
    int clip(int v, int m) => v < 0 ? 0 : (v > m ? m : v);
    for (var i = 0; i < 4; i++) {
      int q;
      if (_useSegment) {
        q = _segQuant[i];
        if (!_absoluteDelta) {
          q += baseQ0;
        }
      } else {
        if (i > 0) {
          for (var k = 0; k < 6; k++) {
            _dq[i * 6 + k] = _dq[k];
          }
          continue;
        }
        q = baseQ0;
      }
      final o = i * 6;
      _dq[o] = dcTable[clip(q + dqy1Dc, 127)];
      _dq[o + 1] = acTable[clip(q, 127)];
      _dq[o + 2] = dcTable[clip(q + dqy2Dc, 127)] * 2;
      var y2ac = (acTable[clip(q + dqy2Ac, 127)] * 101581) >> 16;
      if (y2ac < 8) {
        y2ac = 8;
      }
      _dq[o + 3] = y2ac;
      _dq[o + 4] = dcTable[clip(q + dquvDc, 117)];
      _dq[o + 5] = acTable[clip(q + dquvAc, 127)];
    }
  }

  void _parseProba(_BitReader br) {
    for (var i = 0; i < 1056; i++) {
      if (br.bit(coeffsUpdateProba[i]) == 1) {
        _probas[i] = br.literal(8);
      }
    }
    _useSkipProba = br.bit(0x80) == 1;
    if (_useSkipProba) {
      _skipP = br.literal(8);
    }
  }

  void _precomputeFilterStrengths() {
    for (var s = 0; s < 4; s++) {
      int base;
      if (_useSegment) {
        base = _segFilter[s];
        if (!_absoluteDelta) {
          base += _level;
        }
      } else {
        base = _level;
      }
      for (var i4 = 0; i4 <= 1; i4++) {
        final k = s * 2 + i4;
        var level = base;
        if (_useLfDelta) {
          level += _refLfDelta[0];
          if (i4 == 1) {
            level += _modeLfDelta[0];
          }
        }
        level = level < 0 ? 0 : (level > 63 ? 63 : level);
        if (level > 0) {
          var ilevel = level;
          if (_sharpness > 0) {
            ilevel >>= _sharpness > 4 ? 2 : 1;
            if (ilevel > 9 - _sharpness) {
              ilevel = 9 - _sharpness;
            }
          }
          if (ilevel < 1) {
            ilevel = 1;
          }
          _fILevel[k] = ilevel;
          _fLimit[k] = 2 * level + ilevel;
          _fHev[k] = level >= 40 ? 2 : (level >= 15 ? 1 : 0);
        } else {
          _fLimit[k] = 0;
        }
        _fInner[k] = i4;
      }
    }
  }

  // the macroblocks -------------------------------------------------------

  void _decodeFrame() {
    final br = _br;
    final work = _work;
    for (var mbY = 0; mbY < mbH; mbY++) {
      final token = _parts[mbY & _partMask];
      // the modes of the whole row, from the first partition
      _leftModes.fillRange(0, 4, _dcPred);
      for (var mbX = 0; mbX < mbW; mbX++) {
        _parseIntraMode(br, mbX);
      }
      if (br.eof) {
        throw const FormatException('WebP VP8 modes are cut short');
      }
      if (mbY == 0) {
        // the planes are made once the first row has been read: a frame
        // of a huge size and no data is refused before they are
        _y = Uint8List(yStride * mbH * 16);
        _u = Uint8List(uvStride * mbH * 8);
        _v = Uint8List(uvStride * mbH * 8);
      }
      _leftNz = 0;
      _leftNzDc = 0;
      _initRow(mbY);
      for (var mbX = 0; mbX < mbW; mbX++) {
        var skip = _useSkipProba && _skips[mbX] == 1;
        if (!skip) {
          skip = _parseResiduals(token, mbX);
        } else {
          _leftNz = 0;
          _topNz[mbX] = 0;
          if (_isI4[mbX] == 0) {
            _leftNzDc = 0;
            _topNzDc[mbX] = 0;
          }
          _nonZeroY = 0;
          _nonZeroUv = 0;
        }
        if (_filterType > 0) {
          final k = _segments[mbX] * 2 + _isI4[mbX];
          final m = mbY * mbW + mbX;
          _mbLimit[m] = _fLimit[k];
          _mbILevel[m] = _fILevel[k];
          _mbHev[m] = _fHev[k];
          _mbInner[m] = _fInner[k] | (skip ? 0 : 1);
        }
        if (token.eof) {
          throw const FormatException('WebP VP8 coefficients are cut short');
        }
        _reconstruct(work, mbX, mbY);
      }
    }
  }

  void _parseIntraMode(_BitReader br, int mbX) {
    final top = mbX * 4;
    if (_updateMap) {
      _segments[mbX] = br.bit(_segProba[0]) == 0
          ? br.bit(_segProba[1])
          : br.bit(_segProba[2]) + 2;
    } else {
      _segments[mbX] = 0;
    }
    _skips[mbX] = _useSkipProba ? br.bit(_skipP) : 0;
    final isI4 = br.bit(145) == 0;
    _isI4[mbX] = isI4 ? 1 : 0;
    final modes = mbX * 16;
    if (!isI4) {
      final ymode = br.bit(156) == 1
          ? (br.bit(128) == 1 ? _tmPred : _hePred)
          : (br.bit(163) == 1 ? _vePred : _dcPred);
      _imodes[modes] = ymode;
      for (var i = 0; i < 4; i++) {
        _topModes[top + i] = ymode;
        _leftModes[i] = ymode;
      }
    } else {
      var o = modes;
      for (var y = 0; y < 4; y++) {
        var ymode = _leftModes[y];
        for (var x = 0; x < 4; x++) {
          final p = (_topModes[top + x] * 10 + ymode) * 9;
          ymode = br.bit(bModesProba[p]) == 0
              ? _dcPred
              : br.bit(bModesProba[p + 1]) == 0
              ? _tmPred
              : br.bit(bModesProba[p + 2]) == 0
              ? _vePred
              : br.bit(bModesProba[p + 3]) == 0
              ? (br.bit(bModesProba[p + 4]) == 0
                    ? _hePred
                    : (br.bit(bModesProba[p + 5]) == 0 ? _rdPred : _vrPred))
              : (br.bit(bModesProba[p + 6]) == 0
                    ? _ldPred
                    : (br.bit(bModesProba[p + 7]) == 0
                          ? _vlPred
                          : (br.bit(bModesProba[p + 8]) == 0
                                ? _hdPred
                                : _huPred)));
          _topModes[top + x] = ymode;
        }
        for (var x = 0; x < 4; x++) {
          _imodes[o + x] = _topModes[top + x];
        }
        o += 4;
        _leftModes[y] = ymode;
      }
    }
    _uvModes[mbX] = br.bit(142) == 0
        ? _dcPred
        : br.bit(114) == 0
        ? _vePred
        : (br.bit(183) == 1 ? _tmPred : _hePred);
  }

  // the tokens ------------------------------------------------------------

  int _largeValue(_BitReader br, int p) {
    final probas = _probas;
    int v;
    if (br.bit(probas[p + 3]) == 0) {
      if (br.bit(probas[p + 4]) == 0) {
        v = 2;
      } else {
        v = 3 + br.bit(probas[p + 5]);
      }
    } else {
      if (br.bit(probas[p + 6]) == 0) {
        if (br.bit(probas[p + 7]) == 0) {
          v = 5 + br.bit(159);
        } else {
          v = 7 + 2 * br.bit(165);
          v += br.bit(145);
        }
      } else {
        final bit1 = br.bit(probas[p + 8]);
        final bit0 = br.bit(probas[p + 9 + bit1]);
        final cat = 2 * bit1 + bit0;
        v = 0;
        final tab = _cat3456[cat];
        for (var i = 0; i < tab.length; i++) {
          v += v + br.bit(tab[i]);
        }
        v += 3 + (8 << cat);
      }
    }
    return v;
  }

  /// The coefficients of one block from `first` on, of token type [type] in
  /// context [ctx], times the quantizer steps at `_dq[dq]` (the first for
  /// the coefficient 0, the second for the others), into
  /// `out[outAt]` ... (a 16 bit value, as in libwebp); the position after
  /// the last non-zero one.
  int _getCoeffs(
    _BitReader br,
    int type,
    int ctx,
    int dq,
    int first,
    Int16List out,
    int outAt,
  ) {
    var n = first;
    final probas = _probas;
    final t = type * 8;
    var p = ((t + _bands[n]) * 3 + ctx) * 11;
    for (; n < 16; n++) {
      if (br.bit(probas[p]) == 0) {
        return n;
      }
      while (br.bit(probas[p + 1]) == 0) {
        p = (t + _bands[++n]) * 33;
        if (n == 16) {
          return 16;
        }
      }
      final next = (t + _bands[n + 1]) * 33;
      int v;
      if (br.bit(probas[p + 2]) == 0) {
        v = 1;
        p = next + 11;
      } else {
        v = _largeValue(br, p);
        p = next + 22;
      }
      out[outAt + _zigzag[n]] = br.signed(v) * _dq[n > 0 ? dq + 1 : dq];
    }
    return 16;
  }

  static int _nzCode(int nzCoeffs, int nz, bool dcNz) =>
      nzCoeffs << 2 | (nz > 3 ? 3 : (nz > 1 ? 2 : (dcNz ? 1 : 0)));

  /// Reads the residuals of the macroblock [mbX] of the row from [br]; true
  /// if it has none.
  bool _parseResiduals(_BitReader br, int mbX) {
    final coeffs = _coeffs;
    final q = _segments[mbX] * 6;
    coeffs.fillRange(0, 384, 0);
    var at = 0;
    final int first;
    final int type;
    if (_isI4[mbX] == 0) {
      final dc = _dc..fillRange(0, 16, 0);
      final ctx = _topNzDc[mbX] + _leftNzDc;
      final nz = _getCoeffs(br, 1, ctx, q + 2, 0, dc, 0);
      _topNzDc[mbX] = _leftNzDc = nz > 0 ? 1 : 0;
      if (nz > 1) {
        _transformWht(dc, coeffs);
      } else {
        final dc0 = (dc[0] + 3) >> 3;
        for (var i = 0; i < 256; i += 16) {
          coeffs[i] = dc0;
        }
      }
      first = 1;
      type = 0;
    } else {
      first = 0;
      type = 3;
    }
    var tnz = _topNz[mbX] & 0x0f;
    var lnz = _leftNz & 0x0f;
    var nonZeroY = 0;
    for (var y = 0; y < 4; y++) {
      var l = lnz & 1;
      var nzCoeffs = 0;
      for (var x = 0; x < 4; x++) {
        final ctx = l + (tnz & 1);
        final nz = _getCoeffs(br, type, ctx, q, first, coeffs, at);
        l = nz > first ? 1 : 0;
        tnz = (tnz >> 1) | (l << 7);
        nzCoeffs = _nzCode(nzCoeffs, nz, coeffs[at] != 0);
        at += 16;
      }
      tnz >>= 4;
      lnz = (lnz >> 1) | (l << 7);
      nonZeroY = (nonZeroY << 8) | nzCoeffs;
    }
    var outT = tnz;
    var outL = lnz >> 4;
    var nonZeroUv = 0;
    for (var ch = 0; ch < 4; ch += 2) {
      var nzCoeffs = 0;
      tnz = _topNz[mbX] >> (4 + ch);
      lnz = _leftNz >> (4 + ch);
      for (var y = 0; y < 2; y++) {
        var l = lnz & 1;
        for (var x = 0; x < 2; x++) {
          final ctx = l + (tnz & 1);
          final nz = _getCoeffs(br, 2, ctx, q + 4, 0, coeffs, at);
          l = nz > 0 ? 1 : 0;
          tnz = (tnz >> 1) | (l << 3);
          nzCoeffs = _nzCode(nzCoeffs, nz, coeffs[at] != 0);
          at += 16;
        }
        tnz >>= 2;
        lnz = (lnz >> 1) | (l << 5);
      }
      nonZeroUv |= nzCoeffs << (4 * ch);
      outT |= (tnz << 4) << ch;
      outL |= (lnz & 0xf0) << ch;
    }
    _topNz[mbX] = outT;
    _leftNz = outL & 0xff;
    _nonZeroY = nonZeroY;
    _nonZeroUv = nonZeroUv;
    return (nonZeroY | nonZeroUv) == 0;
  }

  // reconstruction --------------------------------------------------------

  void _initRow(int mbY) {
    final w = _work;
    for (var j = 0; j < 16; j++) {
      w[_yOff + j * _bps - 1] = 129;
    }
    for (var j = 0; j < 8; j++) {
      w[_uOff + j * _bps - 1] = 129;
      w[_vOff + j * _bps - 1] = 129;
    }
    if (mbY > 0) {
      w[_yOff - 1 - _bps] = w[_uOff - 1 - _bps] = w[_vOff - 1 - _bps] = 129;
    } else {
      w
        ..fillRange(_yOff - _bps - 1, _yOff - _bps - 1 + 21, 127)
        ..fillRange(_uOff - _bps - 1, _uOff - _bps - 1 + 9, 127)
        ..fillRange(_vOff - _bps - 1, _vOff - _bps - 1 + 9, 127);
    }
  }

  void _reconstruct(Uint8List w, int mbX, int mbY) {
    if (mbX > 0) {
      for (var j = -1; j < 16; j++) {
        final o = _yOff + j * _bps;
        w.setRange(o - 4, o, w, o + 12);
      }
      for (var j = -1; j < 8; j++) {
        final u = _uOff + j * _bps;
        w.setRange(u - 4, u, w, u + 4);
        final v = _vOff + j * _bps;
        w.setRange(v - 4, v, w, v + 4);
      }
    }
    final coeffs = _coeffs;
    final bits = _nonZeroY;
    if (mbY > 0) {
      final ty = (mbY * 16 - 1) * yStride + mbX * 16;
      w.setRange(_yOff - _bps, _yOff - _bps + 16, _y, ty);
      final tuv = (mbY * 8 - 1) * uvStride + mbX * 8;
      w
        ..setRange(_uOff - _bps, _uOff - _bps + 8, _u, tuv)
        ..setRange(_vOff - _bps, _vOff - _bps + 8, _v, tuv);
    }
    if (_isI4[mbX] == 1) {
      const tr = _yOff - _bps + 16;
      if (mbY > 0) {
        final ty = (mbY * 16 - 1) * yStride + mbX * 16;
        if (mbX >= mbW - 1) {
          w.fillRange(tr, tr + 4, _y[ty + 15]);
        } else {
          w.setRange(tr, tr + 4, _y, ty + 16);
        }
      }
      for (var k = 1; k <= 3; k++) {
        w.setRange(tr + 4 * _bps * k, tr + 4 * _bps * k + 4, w, tr);
      }
      final modes = mbX * 16;
      for (var n = 0; n < 16; n++) {
        final dst = _yOff + (n >> 2) * 4 * _bps + (n & 3) * 4;
        _predLuma4(w, dst, _imodes[modes + n]);
        _doTransform((bits >> (30 - 2 * n)) & 3, coeffs, n * 16, w, dst);
      }
    } else {
      _predLuma16(w, _checkMode(mbX, mbY, _imodes[mbX * 16]));
      if (bits != 0) {
        for (var n = 0; n < 16; n++) {
          _doTransform(
            (bits >> (30 - 2 * n)) & 3,
            coeffs,
            n * 16,
            w,
            _yOff + (n >> 2) * 4 * _bps + (n & 3) * 4,
          );
        }
      }
    }
    final mode = _checkMode(mbX, mbY, _uvModes[mbX]);
    _predChroma8(w, _uOff, mode);
    _predChroma8(w, _vOff, mode);
    _doUvTransform(_nonZeroUv, coeffs, 256, w, _uOff);
    _doUvTransform(_nonZeroUv >> 8, coeffs, 320, w, _vOff);
    // out to the planes
    var o = mbY * 16 * yStride + mbX * 16;
    for (var j = 0; j < 16; j++) {
      final s = _yOff + j * _bps;
      _y.setRange(o, o + 16, w, s);
      o += yStride;
    }
    o = mbY * 8 * uvStride + mbX * 8;
    for (var j = 0; j < 8; j++) {
      final su = _uOff + j * _bps;
      _u.setRange(o, o + 8, w, su);
      final sv = _vOff + j * _bps;
      _v.setRange(o, o + 8, w, sv);
      o += uvStride;
    }
  }

  static int _checkMode(int mbX, int mbY, int mode) {
    if (mode == _dcPred) {
      if (mbX == 0) {
        return mbY == 0 ? 6 : 5;
      }
      return mbY == 0 ? 4 : _dcPred;
    }
    return mode;
  }

  void _doTransform(int code, Int16List src, int at, Uint8List dst, int d) {
    if (code == 3 || code == 2) {
      _transform(src, at, dst, d);
    } else if (code == 1) {
      _transformDc(src[at], dst, d);
    }
  }

  void _doUvTransform(int bits, Int16List src, int at, Uint8List dst, int d) {
    if (bits & 0xff != 0) {
      if (bits & 0xaa != 0) {
        for (var n = 0; n < 4; n++) {
          _transform(
            src,
            at + n * 16,
            dst,
            d + (n >> 1) * 4 * _bps + (n & 1) * 4,
          );
        }
      } else {
        for (var n = 0; n < 4; n++) {
          if (src[at + n * 16] != 0) {
            _transformDc(
              src[at + n * 16],
              dst,
              d + (n >> 1) * 4 * _bps + (n & 1) * 4,
            );
          }
        }
      }
    }
  }

  // transforms ------------------------------------------------------------

  final _tmp = Int32List(16);

  void _transform(Int16List src, int at, Uint8List dst, int start) {
    final c = _tmp;
    var d = start;
    for (var i = 0; i < 4; i++) {
      final in0 = src[at + i];
      final in4 = src[at + 4 + i];
      final in8 = src[at + 8 + i];
      final in12 = src[at + 12 + i];
      final a = in0 + in8;
      final b = in0 - in8;
      final cc = _mul2(in4) - _mul1(in12);
      final dd = _mul1(in4) + _mul2(in12);
      c[i * 4] = a + dd;
      c[i * 4 + 1] = b + cc;
      c[i * 4 + 2] = b - cc;
      c[i * 4 + 3] = a - dd;
    }
    for (var i = 0; i < 4; i++) {
      final dc = c[i] + 4;
      final a = dc + c[8 + i];
      final b = dc - c[8 + i];
      final cc = _mul2(c[4 + i]) - _mul1(c[12 + i]);
      final dd = _mul1(c[4 + i]) + _mul2(c[12 + i]);
      _store(dst, d, a + dd);
      _store(dst, d + 1, b + cc);
      _store(dst, d + 2, b - cc);
      _store(dst, d + 3, a - dd);
      d += _bps;
    }
  }

  static void _store(Uint8List dst, int at, int v) {
    final r = dst[at] + (v >> 3);
    dst[at] = r < 0 ? 0 : (r > 255 ? 255 : r);
  }

  void _transformDc(int dc, Uint8List dst, int start) {
    final v = dc + 4;
    for (var j = 0; j < 4; j++) {
      for (var i = 0; i < 4; i++) {
        _store(dst, start + j * _bps + i, v);
      }
    }
  }

  void _transformWht(Int16List input, Int16List out) {
    final tmp = _tmp;
    for (var i = 0; i < 4; i++) {
      final a0 = input[i] + input[12 + i];
      final a1 = input[4 + i] + input[8 + i];
      final a2 = input[4 + i] - input[8 + i];
      final a3 = input[i] - input[12 + i];
      tmp[i] = a0 + a1;
      tmp[8 + i] = a0 - a1;
      tmp[4 + i] = a3 + a2;
      tmp[12 + i] = a3 - a2;
    }
    var o = 0;
    for (var i = 0; i < 4; i++) {
      final dc = tmp[i * 4] + 3;
      final a0 = dc + tmp[3 + i * 4];
      final a1 = tmp[1 + i * 4] + tmp[2 + i * 4];
      final a2 = tmp[1 + i * 4] - tmp[2 + i * 4];
      final a3 = dc - tmp[3 + i * 4];
      out[o] = (a0 + a1) >> 3;
      out[o + 16] = (a3 + a2) >> 3;
      out[o + 32] = (a0 - a1) >> 3;
      out[o + 48] = (a3 - a2) >> 3;
      o += 64;
    }
  }

  // prediction ------------------------------------------------------------

  void _trueMotion(Uint8List b, int d, int size) {
    final top = d - _bps;
    final topLeft = b[top - 1];
    for (var y = 0; y < size; y++) {
      final row = d + y * _bps;
      final left = b[row - 1] - topLeft;
      for (var x = 0; x < size; x++) {
        b[row + x] = _clip255(b[top + x] + left);
      }
    }
  }

  void _predLuma16(Uint8List b, int mode) {
    const d = _yOff;
    switch (mode) {
      case _dcPred:
        var dc = 16;
        for (var j = 0; j < 16; j++) {
          dc += b[d - 1 + j * _bps] + b[d + j - _bps];
        }
        _put(b, d, 16, dc >> 5);
      case _tmPred:
        _trueMotion(b, d, 16);
      case _vePred:
        for (var j = 0; j < 16; j++) {
          b.setRange(d + j * _bps, d + j * _bps + 16, b, d - _bps);
        }
      case _hePred:
        for (var j = 0; j < 16; j++) {
          final o = d + j * _bps;
          b.fillRange(o, o + 16, b[o - 1]);
        }
      case 4: // no top
        var dc = 8;
        for (var j = 0; j < 16; j++) {
          dc += b[d - 1 + j * _bps];
        }
        _put(b, d, 16, dc >> 4);
      case 5: // no left
        var dc = 8;
        for (var i = 0; i < 16; i++) {
          dc += b[d + i - _bps];
        }
        _put(b, d, 16, dc >> 4);
      default:
        _put(b, d, 16, 0x80);
    }
  }

  void _predChroma8(Uint8List b, int d, int mode) {
    switch (mode) {
      case _dcPred:
        var dc = 8;
        for (var i = 0; i < 8; i++) {
          dc += b[d + i - _bps] + b[d - 1 + i * _bps];
        }
        _put(b, d, 8, dc >> 4);
      case _tmPred:
        _trueMotion(b, d, 8);
      case _vePred:
        for (var j = 0; j < 8; j++) {
          b.setRange(d + j * _bps, d + j * _bps + 8, b, d - _bps);
        }
      case _hePred:
        for (var j = 0; j < 8; j++) {
          final o = d + j * _bps;
          b.fillRange(o, o + 8, b[o - 1]);
        }
      case 4: // no top
        var dc = 4;
        for (var i = 0; i < 8; i++) {
          dc += b[d - 1 + i * _bps];
        }
        _put(b, d, 8, dc >> 3);
      case 5: // no left
        var dc = 4;
        for (var i = 0; i < 8; i++) {
          dc += b[d + i - _bps];
        }
        _put(b, d, 8, dc >> 3);
      default:
        _put(b, d, 8, 0x80);
    }
  }

  static void _put(Uint8List b, int d, int size, int v) {
    for (var j = 0; j < size; j++) {
      b.fillRange(d + j * _bps, d + j * _bps + size, v);
    }
  }

  void _predLuma4(Uint8List b, int d, int mode) {
    final t = d - _bps;
    switch (mode) {
      case _dcPred:
        var dc = 4;
        for (var i = 0; i < 4; i++) {
          dc += b[t + i] + b[d - 1 + i * _bps];
        }
        _put(b, d, 4, dc >> 3);
      case _tmPred:
        _trueMotion(b, d, 4);
      case _vePred:
        final a = b[t - 1];
        final v0 = _avg3(a, b[t], b[t + 1]);
        final v1 = _avg3(b[t], b[t + 1], b[t + 2]);
        final v2 = _avg3(b[t + 1], b[t + 2], b[t + 3]);
        final v3 = _avg3(b[t + 2], b[t + 3], b[t + 4]);
        for (var i = 0; i < 4; i++) {
          final o = d + i * _bps;
          b[o] = v0;
          b[o + 1] = v1;
          b[o + 2] = v2;
          b[o + 3] = v3;
        }
      case _hePred:
        final a = b[d - 1 - _bps];
        final bb = b[d - 1];
        final c = b[d - 1 + _bps];
        final dd = b[d - 1 + 2 * _bps];
        final e = b[d - 1 + 3 * _bps];
        b
          ..fillRange(d, d + 4, _avg3(a, bb, c))
          ..fillRange(d + _bps, d + _bps + 4, _avg3(bb, c, dd))
          ..fillRange(d + 2 * _bps, d + 2 * _bps + 4, _avg3(c, dd, e))
          ..fillRange(d + 3 * _bps, d + 3 * _bps + 4, _avg3(dd, e, e));
      case _rdPred:
        final i = b[d - 1];
        final j = b[d - 1 + _bps];
        final k = b[d - 1 + 2 * _bps];
        final l = b[d - 1 + 3 * _bps];
        final x = b[d - 1 - _bps];
        final a = b[t];
        final bb = b[t + 1];
        final c = b[t + 2];
        final dd = b[t + 3];
        _p(b, d, 0, 3, _avg3(j, k, l));
        final v1 = _avg3(i, j, k);
        _p(b, d, 1, 3, v1);
        _p(b, d, 0, 2, v1);
        final v2 = _avg3(x, i, j);
        _p(b, d, 2, 3, v2);
        _p(b, d, 1, 2, v2);
        _p(b, d, 0, 1, v2);
        final v3 = _avg3(a, x, i);
        _p(b, d, 3, 3, v3);
        _p(b, d, 2, 2, v3);
        _p(b, d, 1, 1, v3);
        _p(b, d, 0, 0, v3);
        final v4 = _avg3(bb, a, x);
        _p(b, d, 3, 2, v4);
        _p(b, d, 2, 1, v4);
        _p(b, d, 1, 0, v4);
        final v5 = _avg3(c, bb, a);
        _p(b, d, 3, 1, v5);
        _p(b, d, 2, 0, v5);
        _p(b, d, 3, 0, _avg3(dd, c, bb));
      case _vrPred:
        final i = b[d - 1];
        final j = b[d - 1 + _bps];
        final k = b[d - 1 + 2 * _bps];
        final x = b[d - 1 - _bps];
        final a = b[t];
        final bb = b[t + 1];
        final c = b[t + 2];
        final dd = b[t + 3];
        final v0 = _avg2(x, a);
        _p(b, d, 0, 0, v0);
        _p(b, d, 1, 2, v0);
        final v1 = _avg2(a, bb);
        _p(b, d, 1, 0, v1);
        _p(b, d, 2, 2, v1);
        final v2 = _avg2(bb, c);
        _p(b, d, 2, 0, v2);
        _p(b, d, 3, 2, v2);
        _p(b, d, 3, 0, _avg2(c, dd));
        _p(b, d, 0, 3, _avg3(k, j, i));
        _p(b, d, 0, 2, _avg3(j, i, x));
        final v3 = _avg3(i, x, a);
        _p(b, d, 0, 1, v3);
        _p(b, d, 1, 3, v3);
        final v4 = _avg3(x, a, bb);
        _p(b, d, 1, 1, v4);
        _p(b, d, 2, 3, v4);
        final v5 = _avg3(a, bb, c);
        _p(b, d, 2, 1, v5);
        _p(b, d, 3, 3, v5);
        _p(b, d, 3, 1, _avg3(bb, c, dd));
      case _ldPred:
        final a = b[t];
        final bb = b[t + 1];
        final c = b[t + 2];
        final dd = b[t + 3];
        final e = b[t + 4];
        final f = b[t + 5];
        final g = b[t + 6];
        final h = b[t + 7];
        _p(b, d, 0, 0, _avg3(a, bb, c));
        final v1 = _avg3(bb, c, dd);
        _p(b, d, 1, 0, v1);
        _p(b, d, 0, 1, v1);
        final v2 = _avg3(c, dd, e);
        _p(b, d, 2, 0, v2);
        _p(b, d, 1, 1, v2);
        _p(b, d, 0, 2, v2);
        final v3 = _avg3(dd, e, f);
        _p(b, d, 3, 0, v3);
        _p(b, d, 2, 1, v3);
        _p(b, d, 1, 2, v3);
        _p(b, d, 0, 3, v3);
        final v4 = _avg3(e, f, g);
        _p(b, d, 3, 1, v4);
        _p(b, d, 2, 2, v4);
        _p(b, d, 1, 3, v4);
        final v5 = _avg3(f, g, h);
        _p(b, d, 3, 2, v5);
        _p(b, d, 2, 3, v5);
        _p(b, d, 3, 3, _avg3(g, h, h));
      case _vlPred:
        final a = b[t];
        final bb = b[t + 1];
        final c = b[t + 2];
        final dd = b[t + 3];
        final e = b[t + 4];
        final f = b[t + 5];
        final g = b[t + 6];
        final h = b[t + 7];
        _p(b, d, 0, 0, _avg2(a, bb));
        final v1 = _avg2(bb, c);
        _p(b, d, 1, 0, v1);
        _p(b, d, 0, 2, v1);
        final v2 = _avg2(c, dd);
        _p(b, d, 2, 0, v2);
        _p(b, d, 1, 2, v2);
        final v3 = _avg2(dd, e);
        _p(b, d, 3, 0, v3);
        _p(b, d, 2, 2, v3);
        _p(b, d, 0, 1, _avg3(a, bb, c));
        final v4 = _avg3(bb, c, dd);
        _p(b, d, 1, 1, v4);
        _p(b, d, 0, 3, v4);
        final v5 = _avg3(c, dd, e);
        _p(b, d, 2, 1, v5);
        _p(b, d, 1, 3, v5);
        final v6 = _avg3(dd, e, f);
        _p(b, d, 3, 1, v6);
        _p(b, d, 2, 3, v6);
        _p(b, d, 3, 2, _avg3(e, f, g));
        _p(b, d, 3, 3, _avg3(f, g, h));
      case _hdPred:
        final i = b[d - 1];
        final j = b[d - 1 + _bps];
        final k = b[d - 1 + 2 * _bps];
        final l = b[d - 1 + 3 * _bps];
        final x = b[d - 1 - _bps];
        final a = b[t];
        final bb = b[t + 1];
        final c = b[t + 2];
        final v0 = _avg2(i, x);
        _p(b, d, 0, 0, v0);
        _p(b, d, 2, 1, v0);
        final v1 = _avg2(j, i);
        _p(b, d, 0, 1, v1);
        _p(b, d, 2, 2, v1);
        final v2 = _avg2(k, j);
        _p(b, d, 0, 2, v2);
        _p(b, d, 2, 3, v2);
        _p(b, d, 0, 3, _avg2(l, k));
        _p(b, d, 3, 0, _avg3(a, bb, c));
        _p(b, d, 2, 0, _avg3(x, a, bb));
        final v3 = _avg3(i, x, a);
        _p(b, d, 1, 0, v3);
        _p(b, d, 3, 1, v3);
        final v4 = _avg3(j, i, x);
        _p(b, d, 1, 1, v4);
        _p(b, d, 3, 2, v4);
        final v5 = _avg3(k, j, i);
        _p(b, d, 1, 2, v5);
        _p(b, d, 3, 3, v5);
        _p(b, d, 1, 3, _avg3(l, k, j));
      default: // _huPred
        final i = b[d - 1];
        final j = b[d - 1 + _bps];
        final k = b[d - 1 + 2 * _bps];
        final l = b[d - 1 + 3 * _bps];
        _p(b, d, 0, 0, _avg2(i, j));
        final v1 = _avg2(j, k);
        _p(b, d, 2, 0, v1);
        _p(b, d, 0, 1, v1);
        final v2 = _avg2(k, l);
        _p(b, d, 2, 1, v2);
        _p(b, d, 0, 2, v2);
        _p(b, d, 1, 0, _avg3(i, j, k));
        final v3 = _avg3(j, k, l);
        _p(b, d, 3, 0, v3);
        _p(b, d, 1, 1, v3);
        final v4 = _avg3(k, l, l);
        _p(b, d, 3, 1, v4);
        _p(b, d, 1, 2, v4);
        _p(b, d, 3, 2, l);
        _p(b, d, 2, 2, l);
        _p(b, d, 0, 3, l);
        _p(b, d, 1, 3, l);
        _p(b, d, 2, 3, l);
        _p(b, d, 3, 3, l);
    }
  }

  static void _p(Uint8List b, int d, int x, int y, int v) {
    b[d + x + y * _bps] = v;
  }

  // the loop filter -------------------------------------------------------

  void _filterFrame() {
    final limits = _mbLimit;
    final ilevels = _mbILevel;
    final hevs = _mbHev;
    final inners = _mbInner;
    for (var mbY = 0; mbY < mbH; mbY++) {
      for (var mbX = 0; mbX < mbW; mbX++) {
        final m = mbY * mbW + mbX;
        final limit = limits[m];
        if (limit == 0) {
          continue;
        }
        final ilevel = ilevels[m];
        final inner = inners[m] != 0;
        final y = mbY * 16 * yStride + mbX * 16;
        if (_filterType == 1) {
          if (mbX > 0) {
            _simpleFilter16(y, 1, yStride, limit + 4);
          }
          if (inner) {
            for (var k = 4; k < 16; k += 4) {
              _simpleFilter16(y + k, 1, yStride, limit);
            }
          }
          if (mbY > 0) {
            _simpleFilter16(y, yStride, 1, limit + 4);
          }
          if (inner) {
            for (var k = 4; k < 16; k += 4) {
              _simpleFilter16(y + k * yStride, yStride, 1, limit);
            }
          }
        } else {
          final uv = mbY * 8 * uvStride + mbX * 8;
          final hev = hevs[m];
          if (mbX > 0) {
            _loop26(_y, y, 1, yStride, 16, limit + 4, ilevel, hev);
            _loop26(_u, uv, 1, uvStride, 8, limit + 4, ilevel, hev);
            _loop26(_v, uv, 1, uvStride, 8, limit + 4, ilevel, hev);
          }
          if (inner) {
            for (var k = 4; k < 16; k += 4) {
              _loop24(_y, y + k, 1, yStride, 16, limit, ilevel, hev);
            }
            _loop24(_u, uv + 4, 1, uvStride, 8, limit, ilevel, hev);
            _loop24(_v, uv + 4, 1, uvStride, 8, limit, ilevel, hev);
          }
          if (mbY > 0) {
            _loop26(_y, y, yStride, 1, 16, limit + 4, ilevel, hev);
            _loop26(_u, uv, uvStride, 1, 8, limit + 4, ilevel, hev);
            _loop26(_v, uv, uvStride, 1, 8, limit + 4, ilevel, hev);
          }
          if (inner) {
            for (var k = 4; k < 16; k += 4) {
              _loop24(_y, y + k * yStride, yStride, 1, 16, limit, ilevel, hev);
            }
            _loop24(_u, uv + 4 * uvStride, uvStride, 1, 8, limit, ilevel, hev);
            _loop24(_v, uv + 4 * uvStride, uvStride, 1, 8, limit, ilevel, hev);
          }
        }
      }
    }
  }

  void _simpleFilter16(int start, int hstride, int vstride, int thresh) {
    final p = _y;
    final t = 2 * thresh + 1;
    for (var i = 0, at = start; i < 16; i++, at += vstride) {
      final p1 = p[at - 2 * hstride];
      final p0 = p[at - hstride];
      final q0 = p[at];
      final q1 = p[at + hstride];
      if (4 * (p0 - q0).abs() + (p1 - q1).abs() <= t) {
        _filter2(p, at, hstride, p1, p0, q0, q1);
      }
    }
  }

  static void _filter2(
    Uint8List p,
    int at,
    int step,
    int p1,
    int p0,
    int q0,
    int q1,
  ) {
    final a = 3 * (q0 - p0) + _sclip1(p1 - q1);
    final a1 = _sclip2((a + 4) >> 3);
    final a2 = _sclip2((a + 3) >> 3);
    p[at - step] = _clip255(p0 + a2);
    p[at] = _clip255(q0 - a1);
  }

  static void _loop26(
    Uint8List p,
    int start,
    int hstride,
    int vstride,
    int size,
    int thresh,
    int ithresh,
    int hevThresh,
  ) {
    final t = 2 * thresh + 1;
    for (var i = 0, at = start; i < size; i++, at += vstride) {
      final p3 = p[at - 4 * hstride];
      final p2 = p[at - 3 * hstride];
      final p1 = p[at - 2 * hstride];
      final p0 = p[at - hstride];
      final q0 = p[at];
      final q1 = p[at + hstride];
      final q2 = p[at + 2 * hstride];
      final q3 = p[at + 3 * hstride];
      if (4 * (p0 - q0).abs() + (p1 - q1).abs() > t ||
          (p3 - p2).abs() > ithresh ||
          (p2 - p1).abs() > ithresh ||
          (p1 - p0).abs() > ithresh ||
          (q3 - q2).abs() > ithresh ||
          (q2 - q1).abs() > ithresh ||
          (q1 - q0).abs() > ithresh) {
        continue;
      }
      if ((p1 - p0).abs() > hevThresh || (q1 - q0).abs() > hevThresh) {
        _filter2(p, at, hstride, p1, p0, q0, q1);
      } else {
        final a = _sclip1(3 * (q0 - p0) + _sclip1(p1 - q1));
        final a1 = (27 * a + 63) >> 7;
        final a2 = (18 * a + 63) >> 7;
        final a3 = (9 * a + 63) >> 7;
        p[at - 3 * hstride] = _clip255(p2 + a3);
        p[at - 2 * hstride] = _clip255(p1 + a2);
        p[at - hstride] = _clip255(p0 + a1);
        p[at] = _clip255(q0 - a1);
        p[at + hstride] = _clip255(q1 - a2);
        p[at + 2 * hstride] = _clip255(q2 - a3);
      }
    }
  }

  static void _loop24(
    Uint8List p,
    int start,
    int hstride,
    int vstride,
    int size,
    int thresh,
    int ithresh,
    int hevThresh,
  ) {
    final t = 2 * thresh + 1;
    for (var i = 0, at = start; i < size; i++, at += vstride) {
      final p3 = p[at - 4 * hstride];
      final p2 = p[at - 3 * hstride];
      final p1 = p[at - 2 * hstride];
      final p0 = p[at - hstride];
      final q0 = p[at];
      final q1 = p[at + hstride];
      final q2 = p[at + 2 * hstride];
      final q3 = p[at + 3 * hstride];
      if (4 * (p0 - q0).abs() + (p1 - q1).abs() > t ||
          (p3 - p2).abs() > ithresh ||
          (p2 - p1).abs() > ithresh ||
          (p1 - p0).abs() > ithresh ||
          (q3 - q2).abs() > ithresh ||
          (q2 - q1).abs() > ithresh ||
          (q1 - q0).abs() > ithresh) {
        continue;
      }
      if ((p1 - p0).abs() > hevThresh || (q1 - q0).abs() > hevThresh) {
        _filter2(p, at, hstride, p1, p0, q0, q1);
      } else {
        final a = 3 * (q0 - p0);
        final a1 = _sclip2((a + 4) >> 3);
        final a2 = _sclip2((a + 3) >> 3);
        final a3 = (a1 + 1) >> 1;
        p[at - 2 * hstride] = _clip255(p1 + a3);
        p[at - hstride] = _clip255(p0 + a2);
        p[at] = _clip255(q0 - a1);
        p[at + hstride] = _clip255(q1 - a3);
      }
    }
  }

  // the colours -----------------------------------------------------------

  Uint32List _toArgb(Uint8List? alpha) {
    final out = Uint32List(width * height);
    final uvRows = (height + 1) >> 1;
    for (var r = 0; r < height; r++) {
      final near = r >> 1;
      final int far;
      if (r.isOdd) {
        far = near + 1 < uvRows ? near + 1 : near;
      } else {
        far = r == 0 ? 0 : near - 1;
      }
      _row(out, r, near * uvStride, far * uvStride, alpha);
    }
    return out;
  }

  /// The row [r] of the picture from the chroma rows at [n] (the nearer) and
  /// [f] (the other), libwebp's fancy upsampling.
  void _row(Uint32List out, int r, int n, int f, Uint8List? alpha) {
    final y = _y;
    final yAt = r * yStride;
    final o = r * width;
    final a = alpha == null ? 0xff000000 : 0;
    final u = _u;
    final v = _v;
    // the first pixel
    _put32(
      out,
      o,
      y[yAt],
      (3 * u[n] + u[f] + 2) >> 2,
      (3 * v[n] + v[f] + 2) >> 2,
      a,
      alpha,
    );
    final last = (width - 1) >> 1;
    for (var x = 1; x <= last; x++) {
      final n0u = u[n + x - 1];
      final n1u = u[n + x];
      final f0u = u[f + x - 1];
      final f1u = u[f + x];
      final su = n0u + n1u + f0u + f1u + 8;
      final n0v = v[n + x - 1];
      final n1v = v[n + x];
      final f0v = v[f + x - 1];
      final f1v = v[f + x];
      final sv = n0v + n1v + f0v + f1v + 8;
      final au = (su + 2 * (n1u + f0u)) >> 3;
      final bu = (su + 2 * (n0u + f1u)) >> 3;
      final av = (sv + 2 * (n1v + f0v)) >> 3;
      final bv = (sv + 2 * (n0v + f1v)) >> 3;
      _put32(
        out,
        o + 2 * x - 1,
        y[yAt + 2 * x - 1],
        (au + n0u) >> 1,
        (av + n0v) >> 1,
        a,
        alpha,
      );
      _put32(
        out,
        o + 2 * x,
        y[yAt + 2 * x],
        (bu + n1u) >> 1,
        (bv + n1v) >> 1,
        a,
        alpha,
      );
    }
    if (width.isEven) {
      final x = width >> 1;
      _put32(
        out,
        o + width - 1,
        y[yAt + width - 1],
        (3 * u[n + x - 1] + u[f + x - 1] + 2) >> 2,
        (3 * v[n + x - 1] + v[f + x - 1] + 2) >> 2,
        a,
        alpha,
      );
    }
  }

  void _put32(
    Uint32List out,
    int at,
    int y,
    int u,
    int v,
    int a,
    Uint8List? alpha,
  ) {
    final yy = _yTerm[y];
    out[at] =
        (alpha == null ? a : alpha[at] << 24) |
        _clip8(yy + _vToR[v]) << 16 |
        _clip8(yy - _uToG[u] - _vToG[v]) << 8 |
        _clip8(yy + _uToB[u]);
  }
}
