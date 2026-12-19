/// The byte-level state machine of a DEC/xterm terminal (after Paul
/// Williams' VT500 parser): UTF-8 text in runs, C0 controls, ESC, CSI with
/// sub-parameters, OSC, DCS and the strings a terminal skips (SOS, PM,
/// APC). C1 controls as single bytes are not recognised: the input is
/// UTF-8, where 0x80..0x9F are parts of characters.
library;

import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;

/// What the parser hands its sequences to.
abstract interface class VtHandler {
  /// ASCII text from `data[start]`, a printable character: printable
  /// characters, and the line controls CR and LF among them as [execute]
  /// would take them, up to the first byte that is neither (or [end]),
  /// whose index it returns.
  int printAscii(Uint8List data, int start, int end);

  /// Text beyond ASCII as UTF-8 from `data[start]`, a lead byte or an
  /// ASCII character the text after it joins, as far
  /// as the handler takes it whole in one pass; returns the index of the
  /// first byte it left, [start] where it took none. What it leaves goes
  /// the way of [printUnits] (an ASCII byte, a control, or what it
  /// cannot tell alone: a mark joining a character, a malformed or cut
  /// sequence).
  int printUtf8(Uint8List data, int start, int end);

  /// Printable text with characters beyond ASCII (decoded from UTF-8, a
  /// malformed sequence as U+FFFD).
  void printText(String text);

  /// Printable text with characters beyond ASCII as UTF-16 code units, the
  /// first [length] of [units]: [printText]'s text without a String. The
  /// list is the parser's, written over by the next call.
  void printUnits(Uint16List units, int length);

  /// A C0 control (or DEL, which is ignored).
  void execute(int byte);

  /// `ESC [intermediates] final`; [intermediates] packed as in
  /// [VtParser.intermediates].
  void escDispatch(int intermediates, int finalByte);

  /// `CSI params m` (SGR), the most frequent sequence, read by the parser's
  /// fast path: what [csiDispatch] would be given it with no prefix and no
  /// intermediates.
  void sgr(VtParams params);

  /// `CSI row ; column H` (CUP), the cursor motion of full-screen programs,
  /// read by the parser's fast path: what [csiDispatch] would be given it
  /// with no prefix and no intermediates.
  void cursorPosition(VtParams params);

  /// `CSI [prefix] params [intermediates] final`.
  void csiDispatch(VtParams params, int prefix, int intermediates, int final_);

  /// `OSC data (BEL | ST)`: the payload, and whether it ended with BEL
  /// (an answer ends the same way).
  void oscDispatch(Uint8List data, int length, {required bool bel});

  /// `DCS [prefix] params [intermediates] final data ST`.
  void dcsDispatch(
    VtParams params,
    int prefix,
    int intermediates,
    int final_,
    Uint8List data,
    int length,
  );
}

/// Parameters of a CSI or DCS sequence. A parameter left out is -1; a
/// sub-parameter (after `:`) is flagged by [isSub].
final class VtParams {
  /// The most parameters a sequence keeps; those past it are dropped.
  static const max = 32;

  /// The parameters, the first [length] of them set: each a number, or -1
  /// where it was left out.
  final values = Int32List(max);

  /// How many of [values] the sequence has.
  var length = 0;
  var _sub = 0;

  /// Parameter [i], or [fallback] when it is missing or out of range.
  @pragma('vm:prefer-inline')
  int at(int i, [int fallback = 0]) {
    if (i >= length) {
      return fallback;
    }
    final v = values[i];
    return v < 0 ? fallback : v;
  }

  /// Parameter [i] where 0 and missing mean 1 (counts and positions).
  @pragma('vm:prefer-inline')
  int count(int i) {
    final v = at(i);
    return v == 0 ? 1 : v;
  }

  /// Whether parameter [i] is a sub-parameter of the one before (`:`).
  @pragma('vm:prefer-inline')
  bool isSub(int i) => (_sub >> i) & 1 != 0;

  /// Whether any parameter is a sub-parameter.
  bool get hasSub => _sub != 0;

  void _reset() {
    length = 0;
    _sub = 0;
  }

  @override
  String toString() => [
    for (var i = 0; i < length; i++) '${isSub(i) ? ':' : ';'}${values[i]}',
  ].join();
}

enum _State {
  ground,
  escape,
  escapeIntermediate,
  csiEntry,
  csiParam,
  csiIntermediate,
  csiIgnore,
  oscString,
  dcsEntry,
  dcsParam,
  dcsIntermediate,
  dcsPassthrough,
  dcsIgnore,
  ignoreString,
  apcString,
}

/// Feeds bytes to a [VtHandler]. Sequences may be split across [feed]
/// calls anywhere, a UTF-8 character too.
final class VtParser {
  /// A parser in the ground state, handing what it reads to [handler].
  VtParser(this.handler);

  /// What the parser hands its text, controls and sequences to.
  final VtHandler handler;

  /// The most bytes of an OSC or DCS string kept; the rest is dropped (the
  /// sequence is still dispatched, cut).
  static const int maxString = 1 << 20;

  _State _state = _State.ground;
  final _params = VtParams();

  /// More parameters than [VtParams.max] came: the rest are dropped.
  var _dropping = false;
  var _prefix = 0;

  /// Up to two intermediate bytes, the first in the low byte; 0xFFFF when
  /// there were more (the sequence is ignored).
  var intermediates = 0;
  var _string = Uint8List(256);
  var _stringLength = 0;
  var _dcsFinal = 0;

  /// ESC seen inside a string: a following `\` ends it (ST).
  var _stringEsc = false;

  /// Told each SOS, PM and APC string, and each sixel DCS, which the parser
  /// skips whole: `introducer` is `X`, `^`, `_` or `P`, `first` the byte after
  /// it (what an APC's protocol begins with, `G` for kitty's graphics; the
  /// `q` of a sixel), ESC where the string is empty or ends at once.
  void Function(int introducer, int first)? onIgnoredString;

  /// Told each image string instead of [onIgnoredString] and the handler,
  /// where it is set: a sixel DCS (`kind` is `P`, 0x50, `params` its
  /// parameters, `data` what follows the `q`), a kitty graphics APC (`_`,
  /// 0x5F, `data` what follows the `G`) and an iTerm2 `OSC 1337;File=` (`]`,
  /// 0x5D, `data` the whole string, `1337;File=` first). `data` is valid for
  /// the call only; `truncated` says the string passed [imageLimit] and the
  /// rest was dropped. Unset, as it is until a host asks for images, the
  /// parser does what it always did and nothing else costs.
  void Function(
    int kind,
    VtParams params,
    Uint8List data,
    int length,
    bool truncated,
  )?
  onImageString;

  /// The image kinds [onImageString] is told, bits of [imageSixel],
  /// [imageKitty] and [imageIterm2]; a string of a kind left out is skipped
  /// whole, and neither [onImageString] nor [onIgnoredString] is told of it
  /// (a string open when the kind is left out is skipped at its end). A sixel
  /// or kitty string of a kind left out is not buffered; an iTerm2
  /// `OSC 1337;File=` still is, up to [maxString], and dropped at its end.
  /// With [onImageString] unset a string is told to [onIgnoredString] or the
  /// handler as any other.
  int imageKinds = imageAll;

  /// Bit of [imageKinds]: a sixel DCS.
  static const imageSixel = 1;

  /// Bit of [imageKinds]: a kitty graphics APC.
  static const imageKitty = 2;

  /// Bit of [imageKinds]: an iTerm2 `OSC 1337;File=`.
  static const imageIterm2 = 4;

  /// Every bit of [imageKinds].
  static const imageAll = 7;

  /// The most bytes of an image string kept (never below [maxString]).
  int imageLimit = 32 << 20;

  // A string's bytes were dropped for want of room.
  var _truncated = false;

  // The introducer of the string skipped, and whether its first byte is
  // still to come: that byte goes through [_advance] to be told, the rest
  // is skipped at once.
  var _introducer = 0;
  var _stringHead = false;

  // UTF-8 decoding across feeds.
  var _need = 0;
  var _cp = 0;
  // the range the next byte of a character must be in: 80..BF, narrower
  // after E0, ED, F0 and F4 (so that no overlong form, surrogate or code
  // point past U+10FFFF is ever whole)
  var _lo = 0x80;
  var _hi = 0xBF;
  var _text = Uint16List(256);

  /// Back to the ground state, a partial sequence or character dropped.
  void reset() {
    _state = _State.ground;
    _need = 0;
    _lo = 0x80;
    _hi = 0xBF;
    _stringEsc = false;
    _stringHead = false;
  }

  // Under dart2wasm a Uint8List of several kinds (its own, views, JS's)
  // is read through a call that boxes each byte, and the VM reads a list of
  // one kind faster too: the bytes are copied into a buffer of one kind
  // first, that every read then knows.
  final _in = Uint8List(1 << 16);

  /// The size of the buffer feeds go through: fixed, whatever a chunk's.
  @visibleForTesting
  int get bufferLength => _in.length;

  /// The size of the buffer a string is read into.
  @visibleForTesting
  int get stringCapacity => _string.length;

  /// Whether a [feed] is running (set and read in asserts only, so in debug
  /// builds only; cleared when the feed ends, by a throw as well).
  var _feeding = false;

  bool _feedEnds() {
    _feeding = false;
    return true;
  }

  /// Reads [bytes], handing [handler] each piece of text, control and
  /// sequence they complete; one they start and don't end is completed by
  /// the next call.
  ///
  /// Not re-entrant: the bytes go through one buffer the parser owns, and
  /// its state is mid-sequence while a handler runs, so a handler that
  /// feeds this parser again (the answers a terminal sends wired straight
  /// back into its own input, say) overwrites what the outer call has yet to
  /// read. Hand such bytes over after the call returns (a microtask, a
  /// queue). Debug builds throw a [StateError] on it.
  ///
  /// A handler that throws ends the feed with its exception: the bytes after
  /// the point it threw at are not read, and the next call parses from the
  /// state the parser was in there (a [reset] drops that).
  void feed(List<int> bytes) {
    assert(() {
      if (_feeding) {
        throw StateError(
          'TerminalParser.feed called from a handler of its own feed: the '
          'parser is not re-entrant; feed after the call returns',
        );
      }
      _feeding = true;
      return true;
    }(), 'never false');
    try {
      // a chunk longer than the buffer goes through it in slices (the parser
      // resumes where a slice ends as it does where a feed does), so the
      // buffer never grows to the size of a chunk
      final total = bytes.length;
      if (total <= _in.length) {
        _feedSlice(bytes, 0, total);
        return;
      }
      for (var from = 0; from < total; from += _in.length) {
        final left = total - from;
        _feedSlice(bytes, from, left > _in.length ? from + _in.length : total);
      }
    } finally {
      assert(_feedEnds(), 'never false');
    }
  }

  @pragma('vm:prefer-inline')
  @pragma('wasm:prefer-inline')
  void _feedSlice(List<int> bytes, int from, int to) {
    final end = to - from;
    if (bytes is Uint8List) {
      _in.setRange(0, end, bytes, from);
    } else {
      for (var k = 0; k < end; k++) {
        _in[k] = bytes[from + k];
      }
    }
    final data = _in;
    var i = 0;
    while (i < end) {
      final b = data[i];
      if (_state == _State.ground) {
        if (b >= 0x20 && b != 0x7F) {
          // ASCII: the handler reads it, lines and all, and says where
          // it stopped
          if (_need == 0) {
            if (b < 0x80) {
              final j = handler.printAscii(data, i, end);
              if (j > i) {
                i = j;
                continue;
              }
              // a character the text after it joins: the two together
              final k = handler.printUtf8(data, i, end);
              i = k > i ? k : _printRun(data, i, end);
              continue;
            }
            final j = handler.printUtf8(data, i, end);
            if (j > i) {
              i = j;
              continue;
            }
          }
          i = _printRun(data, i, end);
          continue;
        }
        if (_need > 0) {
          _flushPartial();
        }
        if (b == 0x1B && i + 1 < end && data[i + 1] == 0x5B) {
          final j = _fastCsi(data, i + 2, end);
          if (j >= 0) {
            i = j;
            continue;
          }
        }
        i++;
        if (b == 0x1B) {
          _enterEscape();
        } else {
          handler.execute(b);
        }
        continue;
      }
      if (!_stringEsc &&
          (_state == _State.dcsIgnore || _state == _State.ignoreString) &&
          !_stringHead) {
        // a string skipped: up to what may end it, at once
        var j = i;
        while (j < end) {
          final c = data[j];
          if (c == 0x1B || c == 0x18 || c == 0x1A) {
            break;
          }
          j++;
        }
        if (j > i) {
          i = j;
          continue;
        }
      }
      i++;
      _advance(b);
    }
  }

  /// A CSI sequence whose parameters start at [start], read whole in one
  /// loop and dispatched; returns the index after it, or -1 where it has
  /// anything the state machine must see (intermediates, controls, a late
  /// private marker, too many parameters, the end of the chunk), nothing
  /// dispatched then.
  int _fastCsi(Uint8List data, int start, int end) {
    var j = start;
    if (j >= end) {
      return -1;
    }
    final p = _params;
    final values = p.values;
    var prefix = 0;
    var b = data[j];
    if (b >= 0x3C && b <= 0x3F) {
      prefix = b;
      j++;
    }
    var len = 0;
    var v = -1;
    var sub = 0;
    var any = false;
    while (j < end) {
      b = data[j];
      if (b >= 0x30 && b <= 0x39) {
        final d = (v < 0 ? 0 : v) * 10 + b - 0x30;
        v = d > 0xFFFF ? 0xFFFF : d;
        any = true;
        j++;
        continue;
      }
      if (b == 0x3B || b == 0x3A) {
        if (len >= VtParams.max - 1) {
          return -1;
        }
        values[len++] = v;
        if (b == 0x3A) {
          sub |= 1 << len;
        }
        v = -1;
        any = true;
        j++;
        continue;
      }
      if (b >= 0x40 && b < 0x7F) {
        if (any) {
          values[len++] = v;
        }
        p
          ..length = len
          .._sub = sub;
        _dropping = false;
        _prefix = prefix;
        intermediates = 0;
        if (b == 0x6D && prefix == 0) {
          handler.sgr(p);
        } else if (b == 0x48 && prefix == 0) {
          handler.cursorPosition(p);
        } else {
          handler.csiDispatch(p, prefix, 0, b);
        }
        return j + 1;
      }
      return -1;
    }
    return -1;
  }

  /// Prints the run of text bytes from [start]; returns where it ended.
  int _printRun(Uint8List data, int start, int end) {
    var j = start;
    var high = 0;
    while (j < end) {
      final b = data[j];
      if (b < 0x20 || b == 0x7F) {
        break;
      }
      high |= b;
      j++;
    }
    if (high < 0x80 && _need == 0) {
      return handler.printAscii(data, start, j);
    }
    // long stretches of ASCII between the rest go as ASCII; a mark after
    // one still joins its last character (the handler joins it)
    var from = start;
    for (var k = start; k < j;) {
      if (data[k] >= 0x80) {
        k++;
        continue;
      }
      var m = k + 1;
      while (m < j && data[m] < 0x80) {
        m++;
      }
      if (m - k >= _asciiStretch) {
        if (k > from) {
          _decode(data, from, k);
        }
        if (_need > 0) {
          _flushPartial();
        }
        from = handler.printAscii(data, k, m);
      }
      k = m;
    }
    if (from < j) {
      _decode(data, from, j);
    }
    return j;
  }

  /// The shortest stretch of ASCII in other text printed as ASCII.
  static const _asciiStretch = 16;

  void _decode(Uint8List data, int start, int end) {
    if (_text.length < end - start + 2) {
      _text = Uint16List((end - start + 2) * 2);
    }
    final out = _text;
    var n = 0;
    var need = _need;
    var cp = _cp;
    var lo = _lo;
    var hi = _hi;
    for (var i = start; i < end; i++) {
      final b = data[i];
      if (need > 0) {
        if (b >= lo && b <= hi) {
          cp = (cp << 6) | (b & 0x3F);
          lo = 0x80;
          hi = 0xBF;
          if (--need == 0) {
            n = _putCp(out, n, cp);
          }
          continue;
        }
        // the character is cut short: one U+FFFD for what came, and the
        // byte starts something new
        need = 0;
        lo = 0x80;
        hi = 0xBF;
        out[n++] = 0xFFFD;
      }
      if (b < 0x80) {
        out[n++] = b;
      } else if (b >= 0xC2 && b < 0xE0) {
        cp = b & 0x1F;
        need = 1;
      } else if (b >= 0xE0 && b < 0xF0) {
        cp = b & 0x0F;
        need = 2;
        if (b == 0xE0) {
          lo = 0xA0;
        } else if (b == 0xED) {
          hi = 0x9F;
        }
      } else if (b >= 0xF0 && b <= 0xF4) {
        cp = b & 0x07;
        need = 3;
        if (b == 0xF0) {
          lo = 0x90;
        } else if (b == 0xF4) {
          hi = 0x8F;
        }
      } else {
        out[n++] = 0xFFFD; // 80..C1 and F5..FF start nothing
      }
    }
    _need = need;
    _cp = cp;
    _lo = lo;
    _hi = hi;
    if (n > 0) {
      handler.printUnits(out, n);
    }
  }

  @pragma('vm:prefer-inline')
  static int _putCp(Uint16List out, int n, int cp) {
    if (cp > 0x10FFFF) {
      out[n] = 0xFFFD;
      return n + 1;
    }
    if (cp < 0x10000) {
      out[n] = cp;
      return n + 1;
    }
    final v = cp - 0x10000;
    out[n] = 0xD800 | (v >> 10);
    out[n + 1] = 0xDC00 | (v & 0x3FF);
    return n + 2;
  }

  /// A character cut short by a control: printed as U+FFFD.
  void _flushPartial() {
    _need = 0;
    _lo = 0x80;
    _hi = 0xBF;
    handler.printText('\uFFFD');
  }

  void _enterEscape() {
    _state = _State.escape;
    intermediates = 0;
  }

  void _clearParams() {
    _params._reset();
    _dropping = false;
    _prefix = 0;
    intermediates = 0;
  }

  void _collect(int b) {
    if (intermediates == 0) {
      intermediates = b;
    } else if (intermediates < 0x100) {
      intermediates |= b << 8;
    } else {
      intermediates = 0xFFFF;
    }
  }

  void _paramByte(int b) {
    final p = _params;
    if (b >= 0x30 && b <= 0x39) {
      if (_dropping) {
        return;
      }
      if (p.length == 0) {
        p.length = 1;
        p.values[0] = -1;
      }
      final v = p.values[p.length - 1];
      final d = (v < 0 ? 0 : v) * 10 + b - 0x30;
      p.values[p.length - 1] = d > 0xFFFF ? 0xFFFF : d;
      return;
    }
    // ';' or ':' starts the next parameter
    if (p.length == 0) {
      p.length = 1;
      p.values[0] = -1;
    }
    if (p.length < VtParams.max) {
      if (b == 0x3A) {
        p._sub |= 1 << p.length;
      }
      p.values[p.length++] = -1;
    } else {
      _dropping = true;
    }
  }

  void _stringPut(int b) {
    if (_stringLength == _string.length) {
      final cap = _stringCap();
      if (_stringLength >= cap) {
        _truncated = true;
        return;
      }
      final grown = _string.length * 2;
      _string = Uint8List(grown > cap ? cap : grown)..setAll(0, _string);
    }
    _string[_stringLength++] = b;
  }

  // The buffer after an image string (or at a string's start, where one was
  // cut short) goes back to a size a string may keep: the cap is asked only
  // where the buffer is full, so a later OSC 52 or title would grow past
  // [maxString] in the room an image string made.
  void _shrinkString() {
    if (_string.length > maxString) {
      _string = Uint8List(maxString);
    }
  }

  // How much of the string being read may be kept: an image's, where images
  // are kept, more. Asked only where the buffer is full.
  int _stringCap() {
    if (onImageString == null || imageLimit <= maxString) {
      return maxString;
    }
    final image = switch (_state) {
      _State.apcString => true,
      _State.dcsPassthrough =>
        _dcsFinal == 0x71 &&
            intermediates == 0 &&
            _prefix == 0 &&
            (imageKinds & imageSixel) != 0,
      _State.oscString => (imageKinds & imageIterm2) != 0 && _isFileOsc(),
      _ => false,
    };
    return image ? imageLimit : maxString;
  }

  // The OSC string so far begins `1337;File=`.
  bool _isFileOsc() {
    if (_stringLength < 10) {
      return false;
    }
    const prefix = [0x31, 0x33, 0x33, 0x37, 0x3B, 0x46, 0x69, 0x6C, 0x65, 0x3D];
    for (var k = 0; k < 10; k++) {
      if (_string[k] != prefix[k]) {
        return false;
      }
    }
    return true;
  }

  void _oscEnd(bool bel) {
    final hook = onImageString;
    if (hook != null && _isFileOsc()) {
      // an iTerm2 File string: told if its kind is still asked for (it may
      // have changed while the string was open), skipped at its end if not
      if ((imageKinds & imageIterm2) != 0) {
        hook(0x5D, _params, _string, _stringLength, _truncated);
      }
    } else {
      handler.oscDispatch(_string, _stringLength, bel: bel);
    }
    // an image string may have grown the buffer, the hook unset since
    _shrinkString();
  }

  /// One byte in any state but ground.
  void _advance(int b) {
    // anywhere: CAN and SUB abort, ESC starts over (in a string it may be
    // the start of ST)
    if (b == 0x18 || b == 0x1A) {
      _state = _State.ground;
      _stringEsc = false;
      _stringHead = false;
      return;
    }
    switch (_state) {
      case _State.ground:
        break;
      case _State.escape:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          handler.execute(b);
        } else if (b < 0x30) {
          _collect(b);
          _state = _State.escapeIntermediate;
        } else if (b == 0x5B) {
          _clearParams();
          _state = _State.csiEntry;
        } else if (b == 0x5D) {
          _stringLength = 0;
          _truncated = false;
          _shrinkString();
          _state = _State.oscString;
        } else if (b == 0x50) {
          _clearParams();
          _state = _State.dcsEntry;
        } else if (b == 0x5F && onImageString != null) {
          _clearParams();
          _stringLength = 0;
          _truncated = false;
          _shrinkString();
          _stringHead = true;
          _state = _State.apcString;
        } else if (b == 0x58 || b == 0x5E || b == 0x5F) {
          _state = _State.ignoreString;
          _introducer = b;
          _stringHead = true;
        } else if (b < 0x7F) {
          _state = _State.ground;
          handler.escDispatch(0, b);
        }
      case _State.escapeIntermediate:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          handler.execute(b);
        } else if (b < 0x30) {
          _collect(b);
        } else if (b < 0x7F) {
          _state = _State.ground;
          if (intermediates != 0xFFFF) {
            handler.escDispatch(intermediates, b);
          }
        }
      case _State.csiEntry || _State.csiParam:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          handler.execute(b);
        } else if (b < 0x30) {
          _collect(b);
          _state = _State.csiIntermediate;
        } else if (b < 0x3C) {
          _paramByte(b);
          _state = _State.csiParam;
        } else if (b < 0x40) {
          // a private marker opens the sequence; later it's malformed
          if (_state == _State.csiEntry) {
            _prefix = b;
            _state = _State.csiParam;
          } else {
            _state = _State.csiIgnore;
          }
        } else if (b < 0x7F) {
          _state = _State.ground;
          handler.csiDispatch(_params, _prefix, intermediates, b);
        }
      case _State.csiIntermediate:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          handler.execute(b);
        } else if (b < 0x30) {
          _collect(b);
        } else if (b < 0x40) {
          _state = _State.csiIgnore;
        } else if (b < 0x7F) {
          _state = _State.ground;
          if (intermediates != 0xFFFF) {
            handler.csiDispatch(_params, _prefix, intermediates, b);
          }
        }
      case _State.csiIgnore:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          handler.execute(b);
        } else if (b >= 0x40 && b < 0x7F) {
          _state = _State.ground;
        }
      case _State.oscString:
        if (_stringEsc) {
          _stringEsc = false;
          _state = _State.ground;
          _oscEnd(false);
          if (b != 0x5C) {
            // an ESC that is no ST ends the string and starts a sequence
            _enterEscape();
            _advance(b);
          }
        } else if (b == 0x07) {
          _state = _State.ground;
          _oscEnd(true);
        } else if (b == 0x1B) {
          _stringEsc = true;
        } else if (b >= 0x20 && b != 0x7F) {
          // DEL is ignored within a string, as in DEC's parser
          _stringPut(b);
        }
      case _State.dcsEntry || _State.dcsParam:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          // ignored
        } else if (b < 0x30) {
          _collect(b);
          _state = _State.dcsIntermediate;
        } else if (b < 0x3C) {
          _paramByte(b);
          _state = _State.dcsParam;
        } else if (b < 0x40) {
          if (_state == _State.dcsEntry) {
            _prefix = b;
            _state = _State.dcsParam;
          } else {
            _state = _State.dcsIgnore;
          }
        } else if (b < 0x7F) {
          _dcsStart(b);
        }
      case _State.dcsIntermediate:
        if (b == 0x1B) {
          _enterEscape();
        } else if (b < 0x20) {
          // ignored
        } else if (b < 0x30) {
          _collect(b);
        } else if (b < 0x40) {
          _state = _State.dcsIgnore;
        } else if (b < 0x7F) {
          _dcsStart(b);
        }
      case _State.dcsPassthrough:
        if (_stringEsc) {
          _stringEsc = false;
          _state = _State.ground;
          if (_dcsFinal == 0x71 && intermediates == 0 && _prefix == 0) {
            final hook = onImageString;
            // the kinds may have changed while the string was open
            if (hook != null && (imageKinds & imageSixel) != 0) {
              hook(0x50, _params, _string, _stringLength, _truncated);
            }
            // the hook may have been unset while the string was open
            _shrinkString();
          } else if (intermediates != 0xFFFF) {
            handler.dcsDispatch(
              _params,
              _prefix,
              intermediates,
              _dcsFinal,
              _string,
              _stringLength,
            );
          }
          if (b != 0x5C) {
            _enterEscape();
            _advance(b);
          }
        } else if (b == 0x1B) {
          _stringEsc = true;
        } else if (b != 0x7F) {
          _stringPut(b);
        }
      case _State.apcString:
        if (_stringEsc) {
          _stringEsc = false;
          _state = _State.ground;
          if (_stringHead) {
            _stringHead = false;
            onIgnoredString?.call(0x5F, 0x1B);
          } else {
            if ((imageKinds & imageKitty) != 0) {
              onImageString?.call(
                0x5F,
                _params,
                _string,
                _stringLength,
                _truncated,
              );
            }
            _shrinkString();
          }
          if (b != 0x5C) {
            _enterEscape();
            _advance(b);
          }
        } else if (b == 0x1B) {
          _stringEsc = true;
        } else if (_stringHead) {
          // the first byte says whose it is: `G` is kitty's graphics, kept
          // (the data starts after it), any other is skipped whole, as it was
          _stringHead = false;
          if (b != 0x47) {
            _state = _State.ignoreString;
            _introducer = 0x5F;
            onIgnoredString?.call(0x5F, b);
          } else if ((imageKinds & imageKitty) == 0) {
            // kitty's, left out: skipped whole and silently, never buffered
            _state = _State.ignoreString;
            _introducer = 0x5F;
          }
        } else if (b != 0x7F) {
          _stringPut(b);
        }
      case _State.dcsIgnore || _State.ignoreString:
        if (_stringHead) {
          _stringHead = false;
          onIgnoredString?.call(_introducer, b);
        }
        if (_stringEsc) {
          _stringEsc = false;
          if (b == 0x5C) {
            _state = _State.ground;
          } else {
            _enterEscape();
            _advance(b);
          }
        } else if (b == 0x1B) {
          _stringEsc = true;
        }
      // a BEL does not end it, as in xterm: only an OSC ends at BEL
    }
  }

  void _dcsStart(int b) {
    if (b == 0x71 && intermediates == 0) {
      if (onImageString == null || _prefix != 0) {
        _state = _State.dcsIgnore; // sixel graphics: not kept
        onIgnoredString?.call(0x50, b);
        return;
      }
      if ((imageKinds & imageSixel) == 0) {
        _state = _State.dcsIgnore; // left out of the kinds: silently
        return;
      }
    }
    _dcsFinal = b;
    _stringLength = 0;
    _truncated = false;
    _shrinkString();
    _state = _State.dcsPassthrough;
  }
}
