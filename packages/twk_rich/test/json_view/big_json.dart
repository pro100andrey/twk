// A generated JSON text of any size, for tests and probes: minified, one
// line, an array of records of a few dozen nodes each.
import 'dart:convert';
import 'dart:typed_data';

const _words = [
  'alpha',
  'bravo',
  'charlie',
  'delta',
  'echo',
  'foxtrot',
  'golf',
  'hotel',
  'india',
  'juliet',
  'kilo',
  'lima',
];

/// UTF-8 JSON text of about [target] bytes: an array of records, each
/// with a dozen keys, a list of tags and an object inside, the same for the
/// same [target].
Uint8List bigJson(int target) {
  final out = BytesBuilder(copy: false)..add(const [0x5B]);
  var i = 0;
  final chunk = StringBuffer();
  while (out.length + chunk.length < target) {
    if (i > 0) {
      chunk.write(',');
    }
    final bio = StringBuffer();
    for (var w = 0; w < 18; w++) {
      if (w > 0) {
        bio.write(' ');
      }
      bio.write(_words[(i * 7 + w * 3) % _words.length]);
    }
    chunk
      ..write('{"id":$i,"name":"user $i","email":"user_$i@example.com",')
      ..write(
        '"bio":"$bio","tags":["${_words[i % 12]}","${_words[(i + 5) % 12]}"',
      )
      ..write(',"x\\u00e9"],"score":${(i % 1000) / 8},"active":${i.isEven},')
      ..write('"address":{"city":"Berlin","zip":"${10000 + i % 9000}"},')
      ..write('"note":null,"rank":${i * 31 % 977}}');
    i++;
    if (chunk.length > 1 << 20) {
      out.add(utf8.encode('$chunk'));
      chunk.clear();
    }
  }
  out
    ..add(utf8.encode('$chunk'))
    ..add(const [0x5D]);
  return out.takeBytes();
}

/// [bytes] with the first `}` of the boundary between two records after
/// [at] made an `@`, which is no JSON there.
Uint8List broken(Uint8List bytes, int at) {
  var i = at;
  while (!(bytes[i] == 0x7D && bytes[i + 1] == 0x2C && bytes[i + 2] == 0x7B)) {
    i++;
  }
  return Uint8List.fromList(bytes)..[i] = 0x40;
}
