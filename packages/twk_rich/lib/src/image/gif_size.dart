import 'dart:typed_data';

/// The size of the first image descriptor of the GIF [bytes], null where
/// there is none (or the file is cut short before it).
({int width, int height})? gifFirstImageSize(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  if (bytes.length < 13) {
    return null;
  }
  var pos = 13;
  if (bytes[10] & 0x80 != 0) {
    pos += 3 << ((bytes[10] & 7) + 1);
  }
  while (pos < bytes.length) {
    switch (bytes[pos]) {
      case 0x2C:
        if (pos + 9 > bytes.length) {
          return null;
        }
        return (
          width: data.getUint16(pos + 5, Endian.little),
          height: data.getUint16(pos + 7, Endian.little),
        );
      case 0x21:
        pos += 2;
        while (pos < bytes.length && bytes[pos] != 0) {
          pos += bytes[pos] + 1;
        }
        pos++;
      default:
        return null;
    }
  }
  return null;
}

/// Whether the GIF [bytes] have at least [count] images, told by the
/// image descriptors, without decoding any of them.
bool gifHasFrames(Uint8List bytes, int count) {
  if (bytes.length < 13) {
    return false;
  }
  var pos = 13;
  if (bytes[10] & 0x80 != 0) {
    pos += 3 << ((bytes[10] & 7) + 1);
  }
  var seen = 0;
  // sub-blocks, each a length and its bytes, up to a length of 0
  int skipBlocks(int from) {
    var at = from;
    while (at < bytes.length && bytes[at] != 0) {
      at += bytes[at] + 1;
    }
    return at + 1;
  }

  while (pos < bytes.length) {
    switch (bytes[pos]) {
      case 0x2C:
        if (++seen >= count) {
          return true;
        }
        if (pos + 10 > bytes.length) {
          return false;
        }
        final packed = bytes[pos + 9];
        pos += 10;
        if (packed & 0x80 != 0) {
          pos += 3 << ((packed & 7) + 1);
        }
        pos = skipBlocks(pos + 1); // the LZW code size, then the data
      case 0x21:
        pos = skipBlocks(pos + 2);
      default:
        return false;
    }
  }
  return false;
}
