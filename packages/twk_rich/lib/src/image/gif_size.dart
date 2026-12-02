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
