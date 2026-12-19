// Where sixel, kitty and iTerm2 images go on the screen and what removes
// them, by each protocol's rules; the cell is 8 x 16 pixels in all of it.
// ignore_for_file: cascade_invocations
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_term/emulator.dart';

TerminalEmulator _term({int width = 20, int height = 6, int scrollback = 100}) {
  final t = TerminalEmulator(
    width: width,
    height: height,
    scrollbackLimit: scrollback,
  );
  t
    ..cellPixelWidth = 8
    ..cellPixelHeight = 16
    ..keepImages = true;
  return t;
}

/// A PNG's first bytes: the signature and an IHDR of [w] by [h], base64.
String _png(int w, int h) {
  final b = ByteData(33)
    ..setUint32(8, 13)
    ..setUint32(16, w)
    ..setUint32(20, h);
  final bytes = b.buffer.asUint8List()
    ..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..setAll(12, 'IHDR'.codeUnits);
  return base64.encode(bytes);
}

/// A sixel [w] by [h] pixels, as its raster attributes say.
String _sixel(int w, int h) => '\x1bPq"1;1;$w;$h#0;2;0;0;0~\x1b\\';

String _kitty(String controls, [String data = '']) =>
    '\x1b_G$controls${data.isEmpty ? '' : ';$data'}\x1b\\';

String _iterm(String args, String data) => '\x1b]1337;File=$args:$data\x07';

String _at(int row, int col) => '\x1b[${row + 1};${col + 1}H';

void main() {
  group('sixel', () {
    test('is placed at the cursor, as many cells as its pixels, and the '
        'cursor goes to the start of the line under it', () {
      final t = _term();
      t.feedText('${_at(1, 3)}${_sixel(20, 40)}');
      final p = t.images.placements.single;
      expect((p.row, p.column, p.columns, p.rows), (1, 3, 3, 3));
      expect(p.protocol, ImageProtocol.sixel);
      expect((t.cursorX, t.cursorY), (0, 4));
    });

    test("without raster attributes the size is the data's", () {
      final t = _term();
      // 4 columns of two bands: 4 x 12 pixels
      t.feedText('\x1bPq#0;2;0;0;0~~~~-~~~~\x1b\\');
      final p = t.images.placements.single;
      expect((p.columns, p.rows), (1, 1));
      t.feedText('\x1bPq!20~-~\x1b\\');
      expect(t.images.placements.last.columns, 3);
      expect(t.images.placements.last.rows, 1);
    });

    test('cut at the right edge of the screen', () {
      final t = _term();
      t.feedText('${_at(0, 18)}${_sixel(80, 16)}');
      final p = t.images.placements.single;
      expect(p.columns, 2);
      expect(p.sourceWidth, 16);
    });

    test('scrolls with the text; its absolute row stays', () {
      final t = _term(height: 4);
      t.feedText('${_sixel(8, 16)}\r\n\r\n\r\n\r\n\r\n');
      final p = t.images.placements.single;
      expect(p.row, 0);
      expect(t.scrollbackAdded, greaterThan(0));
      expect(p.row - t.scrollbackAdded, lessThan(0)); // above the screen
    });

    test('falls off with the scrollback', () {
      final t = _term(height: 4, scrollback: 3);
      t.feedText(_sixel(8, 16));
      expect(t.images.placements, hasLength(1));
      for (var i = 0; i < 10; i++) {
        t.feedText('\r\nline $i');
      }
      expect(t.images.placements, isEmpty);
      expect(t.images.images, isEmpty);
    });

    test('goes with ED 2 and EL over it, and ED 0 from above it', () {
      final t = _term();
      t.feedText('${_at(2, 0)}${_sixel(16, 16)}');
      t.feedText('${_at(5, 0)}\x1b[K');
      expect(t.images.placements, hasLength(1)); // a line it is not on
      t.feedText('${_at(2, 10)}\x1b[K');
      expect(t.images.placements, hasLength(1)); // right of it
      t.feedText('${_at(2, 1)}\x1b[K');
      expect(t.images.placements, isEmpty);

      t.feedText('${_at(2, 0)}${_sixel(16, 16)}${_at(1, 0)}\x1b[J');
      expect(t.images.placements, isEmpty);

      t.feedText('${_at(2, 0)}${_sixel(16, 16)}${_at(3, 0)}\x1b[2J');
      expect(t.images.placements, isEmpty);

      t.feedText('${_at(2, 0)}${_sixel(16, 16)}${_at(2, 5)}\x1b[1J');
      expect(t.images.placements, isEmpty);
    });

    test('goes where ECH, DCH and ICH change its row', () {
      for (final seq in ['\x1b[3X', '\x1b[P', '\x1b[@']) {
        final t = _term();
        t.feedText('${_at(1, 0)}${_sixel(16, 16)}${_at(1, 1)}$seq');
        expect(t.images.placements, isEmpty, reason: seq);
      }
    });

    test('goes where text is written over it', () {
      final t = _term();
      t.feedText('${_at(1, 0)}${_sixel(24, 16)}');
      t.feedText('${_at(5, 0)}elsewhere');
      expect(t.images.placements, hasLength(1));
      t.feedText('${_at(1, 2)}x');
      expect(t.images.placements, isEmpty);
    });

    test('over text, it stays until the text is written again', () {
      final t = _term();
      t.feedText('${_at(1, 0)}abc${_at(1, 0)}${_sixel(24, 16)}');
      expect(t.images.placements, hasLength(1));
      t.feedText('${_at(1, 0)}abc'); // the same text again: nothing changed
      expect(t.images.placements, hasLength(1));
      t.feedText('${_at(1, 0)}abd');
      expect(t.images.placements, isEmpty);
    });

    test('moves with a scrolled margin region and goes out of it', () {
      final t = _term();
      t.feedText('\x1b[2;5r${_at(2, 0)}${_sixel(8, 16)}');
      final p = t.images.placements.single;
      expect(p.row, 2);
      t.feedText('${_at(4, 0)}\n'); // the region scrolls up one row
      expect(t.images.placements.single.row, 1);
      t.feedText('\n');
      expect(t.images.placements, isEmpty); // its row left the region
    });

    test('IL and DL move it with the rows under the cursor', () {
      final t = _term();
      t.feedText('${_at(3, 0)}${_sixel(8, 16)}${_at(1, 0)}\x1b[L');
      expect(t.images.placements.single.row, 4);
      t.feedText('\x1b[M');
      expect(t.images.placements.single.row, 3);
    });

    test('on the alternate screen is its own, and gone on leaving', () {
      final t = _term();
      t.feedText(_sixel(8, 16));
      t.feedText('\x1b[?1049h');
      expect(t.images.placements, isEmpty); // the primary's are not shown
      t.feedText(_sixel(8, 16));
      expect(t.images.placements, hasLength(1));
      t.feedText('\x1b[?1049l');
      expect(t.images.placements.single.row, 0); // the primary's again
      t.feedText('\x1b[?1049h');
      expect(t.images.placements, isEmpty); // the alternate's went
    });

    test('goes with a resize and a reset', () {
      final t = _term();
      t.feedText(_sixel(8, 16));
      t.resize(30, 6);
      expect(t.images.placements, isEmpty);
      t.feedText(_sixel(8, 16));
      t.feedText('\x1bc');
      expect(t.images.placements, isEmpty);
      expect(t.images.images, isEmpty);
    });

    test('is not kept where keepImages is off', () {
      final t = _term()..keepImages = false;
      t.feedText(_sixel(8, 16));
      expect(t.images.placements, isEmpty);
      expect(t.cursorY, 0);
    });

    test('a refused string places nothing', () {
      final t = _term()..imageLimit = (1 << 20) + 10;
      t.feedText('\x1bPq"1;1;8;16#0;2;0;0;0${'~' * ((1 << 20) + 100)}\x1b\\');
      expect(t.images.placements, isEmpty);
      expect(t.cursorY, 0);
    });
  });

  group('kitty graphics', () {
    test('a=T places at the cursor and the cursor goes down its rows less '
        'one and right by its columns', () {
      final t = _term();
      t.feedText(
        '${_at(1, 2)}${_kitty('a=T,f=100,i=7,p=3', _png(20, 40))}',
      );
      final p = t.images.placements.single;
      expect((p.row, p.column, p.columns, p.rows), (1, 2, 3, 3));
      expect((p.image.id, p.placementId), (7, 3));
      expect((t.cursorX, t.cursorY), (5, 3));
    });

    test('C=1 leaves the cursor', () {
      final t = _term();
      t.feedText(
        '${_at(1, 2)}${_kitty('a=T,f=100,i=7,C=1', _png(20, 40))}',
      );
      expect((t.cursorX, t.cursorY), (2, 1));
    });

    test('c and r give the cells; one of them keeps the shape', () {
      final t = _term();
      t
        ..feedText(_kitty('a=T,f=100,i=1,c=5,r=2,C=1', _png(8, 8)))
        ..feedText(_kitty('a=T,f=100,i=2,c=4,C=1', _png(16, 32)))
        ..feedText(_kitty('a=T,f=100,i=3,r=4,C=1', _png(16, 32)));
      final ps = t.images.placements;
      expect((ps[0].columns, ps[0].rows), (5, 2));
      expect((ps[1].columns, ps[1].rows), (4, 4));
      expect((ps[2].columns, ps[2].rows), (4, 4));
    });

    test('raw RGBA takes its size from s and v', () {
      final t = _term();
      t.feedText(_kitty('a=T,f=32,s=16,v=32,i=1,C=1', 'AAAA'));
      expect(
        (t.images.placements.single.columns, t.images.placements.single.rows),
        (2, 2),
      );
    });

    test('a=t keeps the image, a=p places it, more than once', () {
      final t = _term();
      t.feedText(_kitty('a=t,f=100,i=9', _png(8, 16)));
      expect(t.images.placements, isEmpty);
      expect(t.images.image(9), isNotNull);
      expect(t.cursorY, 0);
      t.feedText(_kitty('a=p,i=9,p=1,C=1'));
      t.feedText('${_at(3, 0)}${_kitty('a=p,i=9,p=2,C=1')}');
      expect(t.images.placements.map((p) => p.placementId), [1, 2]);
      expect(t.images.placements.last.row, 3);
    });

    test('a=p of an unknown image does nothing', () {
      final t = _term();
      t.feedText(_kitty('a=p,i=4'));
      expect(t.images.placements, isEmpty);
      expect(t.cursorX, 0);
    });

    test('the same image and placement id is replaced, not doubled', () {
      final t = _term();
      t
        ..feedText(_kitty('a=T,f=100,i=1,p=1,C=1', _png(8, 16)))
        ..feedText('${_at(2, 0)}${_kitty('a=p,i=1,p=1,C=1')}');
      final p = t.images.placements.single;
      expect(p.row, 2);
    });

    test('a new transmission of an id drops the old image and placements', () {
      final t = _term();
      t
        ..feedText(_kitty('a=T,f=100,i=1,C=1', _png(8, 16)))
        ..feedText(_kitty('a=t,f=100,i=1', _png(16, 16)));
      expect(t.images.placements, isEmpty);
      expect(t.images.image(1)!.size, (16, 16));
    });

    test('chunks (m=1) are joined; the last one places', () {
      final t = _term();
      final data = _png(16, 32);
      final half = data.length ~/ 2;
      t
        ..feedText(_kitty('a=T,f=100,i=5,m=1,C=1', data.substring(0, half)))
        ..feedText(_kitty('m=1'))
        ..feedText(_kitty('m=0', data.substring(half)));
      final p = t.images.placements.single;
      expect((p.columns, p.rows), (2, 2));
      expect(t.images.image(5)!.size, (16, 32));
      expect(
        utf8.decode(t.images.image(5)!.payload.sublist(0, 14)),
        startsWith('a=T,f=100,i=5'),
      );
    });

    test('a file or shared memory is refused', () {
      final t = _term();
      t.feedText(_kitty('a=T,t=f,f=100,i=1', 'L3RtcC94'));
      expect(t.images.placements, isEmpty);
      expect(t.images.image(1), isNull);
    });

    test('z orders the placements', () {
      final t = _term();
      t
        ..feedText(_kitty('a=T,f=100,i=1,z=5,C=1', _png(8, 16)))
        ..feedText(_kitty('a=T,f=100,i=2,z=-1,C=1', _png(8, 16)))
        ..feedText(_kitty('a=T,f=100,i=3,C=1', _png(8, 16)));
      expect(t.images.placements.map((p) => p.image.id), [2, 3, 1]);
    });

    test('a virtual placement has no place and does not move the cursor', () {
      final t = _term();
      t.feedText(_kitty('a=T,f=100,i=1,U=1,c=4,r=2', _png(8, 16)));
      final p = t.images.placements.single;
      expect(p.virtual, isTrue);
      expect((p.columns, p.rows), (4, 2));
      expect((t.cursorX, t.cursorY), (0, 0));
      t.feedText(_kitty('a=d,d=i,i=1'));
      expect(t.images.placements, isEmpty);
    });

    test('scrolls with the text and falls off with the scrollback', () {
      final t = _term(height: 4, scrollback: 3);
      t.feedText(_kitty('a=T,f=100,i=1,C=1', _png(8, 16)));
      t.feedText('\r\n\r\n\r\n\r\n');
      expect(t.images.placements.single.row, 0);
      for (var i = 0; i < 10; i++) {
        t.feedText('\r\n');
      }
      expect(t.images.placements, isEmpty);
      // the data of a kitty image stays for a new placement
      expect(t.images.image(1), isNotNull);
    });

    test('is not erased by EL, ED 0 or by text over it, but by ED 2', () {
      final t = _term();
      t.feedText('${_at(1, 0)}${_kitty('a=T,f=100,i=1,C=1', _png(16, 16))}');
      t.feedText('${_at(1, 0)}\x1b[K\x1b[X\x1b[J${_at(1, 0)}text');
      expect(t.images.placements, hasLength(1));
      t.feedText('\x1b[2J');
      expect(t.images.placements, isEmpty);
      expect(t.images.image(1), isNotNull); // placements only
    });

    test('ED 3 clears what is in the scrollback only', () {
      final t = _term(height: 4);
      t.feedText(_kitty('a=T,f=100,i=1,C=1', _png(8, 16)));
      t.feedText('\r\n\r\n\r\n\r\n\r\n'); // scrolls it into the scrollback
      t.feedText('${_kitty('a=T,f=100,i=2,C=1', _png(8, 16))}\x1b[3J');
      expect(t.images.placements.map((p) => p.image.id), [2]);
    });

    group('a=d', () {
      TerminalEmulator three() {
        final t = _term();
        t
          ..feedText(
            '${_at(0, 0)}${_kitty('a=T,f=100,i=1,p=1,C=1', _png(8, 16))}',
          )
          ..feedText(
            '${_at(2, 4)}${_kitty('a=T,f=100,i=2,p=1,z=3,C=1', _png(16, 32))}',
          )
          ..feedText(
            '${_at(4, 10)}${_kitty('a=p,i=2,p=2,c=1,r=1,C=1')}',
          );
        expect(t.images.placements, hasLength(3));
        return t;
      }

      List<String> left(TerminalEmulator t) => [
        for (final p in t.images.placements) '${p.image.id}/${p.placementId}',
      ];

      test('all visible, by default', () {
        final t = three();
        t.feedText(_kitty('a=d'));
        expect(t.images.placements, isEmpty);
        expect(t.images.image(1), isNotNull); // lower case keeps the data
        t.feedText(_kitty('a=d,d=A'));
        expect(t.images.image(1), isNotNull); // none placed: nothing to free
      });

      test('by id, and by id and placement id', () {
        final t = three();
        t.feedText(_kitty('a=d,d=i,i=2,p=2'));
        expect(left(t), ['1/1', '2/1']);
        t.feedText(_kitty('a=d,d=i,i=2'));
        expect(left(t), ['1/1']);
        expect(t.images.image(2), isNotNull);
      });

      test('upper case frees the data of images no placement shows', () {
        final t = three();
        t.feedText(_kitty('a=d,d=I,i=2,p=2'));
        expect(t.images.image(2), isNotNull); // another placement shows it
        t.feedText(_kitty('a=d,d=I,i=2'));
        expect(t.images.image(2), isNull);
        expect(t.images.image(1), isNotNull);
      });

      test('by image number', () {
        final t = _term();
        t
          ..feedText(_kitty('a=T,f=100,i=1,I=77,C=1', _png(8, 16)))
          ..feedText(_kitty('a=d,d=n,I=77'));
        expect(t.images.placements, isEmpty);
      });

      test('at the cursor', () {
        final t = three();
        t.feedText('${_at(3, 5)}${_kitty('a=d,d=c')}');
        expect(left(t), ['1/1', '2/2']); // 2/1 covers rows 2 and 3, col 4-5
      });

      test('at a cell, and at a cell and z', () {
        final t = three();
        t.feedText(_kitty('a=d,d=p,x=5,y=3')); // 1-based: row 2, column 4
        expect(left(t), ['1/1', '2/2']);
        final u = three();
        u.feedText(_kitty('a=d,d=q,x=5,y=3,z=9'));
        expect(left(u), hasLength(3)); // z does not match
        u.feedText(_kitty('a=d,d=q,x=5,y=3,z=3'));
        expect(left(u), ['1/1', '2/2']);
      });

      test('by column and by row', () {
        final t = three();
        t.feedText(_kitty('a=d,d=x,x=11')); // column 10
        expect(left(t), ['1/1', '2/1']);
        t.feedText(_kitty('a=d,d=y,y=1'));
        expect(left(t), ['2/1']);
      });

      test('by id range and by z', () {
        final t = three();
        t.feedText(_kitty('a=d,d=r,x=2,y=9'));
        expect(left(t), ['1/1']);
        final u = three();
        u.feedText(_kitty('a=d,d=z,z=3'));
        expect(left(u), ['1/1', '2/2']);
      });

      test('only what is visible with a, not what is in the scrollback', () {
        final t = _term(height: 4);
        t.feedText(_kitty('a=T,f=100,i=1,C=1', _png(8, 16)));
        t.feedText('\r\n\r\n\r\n\r\n\r\n');
        t.feedText(_kitty('a=d'));
        expect(t.images.placements, hasLength(1));
      });
    });

    test('the images kept for later are bounded; placed ones stay', () {
      final t = _term();
      t.images.byteLimit = 100;
      final big = base64.encode(Uint8List(60));
      t
        ..feedText(_kitty('a=t,f=24,s=1,v=1,i=1', big))
        ..feedText(_kitty('a=T,f=24,s=1,v=1,i=2,C=1', big))
        ..feedText(_kitty('a=t,f=24,s=1,v=1,i=3', big));
      expect(t.images.image(1), isNull);
      expect(t.images.image(2), isNotNull); // a placement shows it
      expect(t.images.image(3), isNotNull);
    });
  });

  group('iTerm2', () {
    test('placed at the cursor by its pixels; the cursor goes down and '
        'right of it', () {
      final t = _term();
      t.feedText('${_at(1, 1)}${_iterm('inline=1', _png(24, 32))}');
      final p = t.images.placements.single;
      expect((p.row, p.column, p.columns, p.rows), (1, 1, 3, 2));
      expect(p.protocol, ImageProtocol.iterm2);
      expect((t.cursorX, t.cursorY), (4, 2));
    });

    test('width and height in cells, pixels, percent', () {
      final t = _term();
      t
        ..feedText(_iterm('inline=1;width=10;height=3', _png(8, 8)))
        ..feedText(_iterm('inline=1;width=40px;height=32px', _png(8, 8)))
        ..feedText(_iterm('inline=1;width=50%;height=1', _png(8, 8)));
      final ps = t.images.placements;
      expect((ps[0].columns, ps[0].rows), (10, 3));
      expect((ps[1].columns, ps[1].rows), (5, 2));
      expect((ps[2].columns, ps[2].rows), (10, 1));
    });

    test('one side given keeps the shape unless told not to', () {
      final t = _term();
      t
        ..feedText(_iterm('inline=1;width=4', _png(16, 32)))
        ..feedText(
          _iterm('inline=1;width=4;preserveAspectRatio=0', _png(16, 32)),
        );
      expect(t.images.placements[0].rows, 4); // 32 px wide, 64 tall
      expect(t.images.placements[1].rows, 2); // its own height
    });

    test('wider than the screen, it is shrunk to it', () {
      final t = _term(width: 10);
      t.feedText(_iterm('inline=1', _png(160, 160)));
      final p = t.images.placements.single;
      expect(p.columns, 10);
      expect(p.rows, 5); // 20 x 10 cells scaled by half
    });

    test('inline=0 is a download, not drawn', () {
      final t = _term();
      t.feedText(_iterm('inline=0', _png(8, 8)));
      expect(t.images.placements, isEmpty);
      expect(t.cursorX, 0);
    });

    test('goes where ED, EL and text over it go', () {
      final t = _term();
      t.feedText(
        '${_at(1, 0)}${_iterm('inline=1;width=3;height=2', _png(8, 8))}',
      );
      t.feedText('${_at(3, 0)}\x1b[K');
      expect(t.images.placements, hasLength(1));
      t.feedText('${_at(2, 0)}\x1b[2K');
      expect(t.images.placements, isEmpty);
    });
  });

  group('the store', () {
    test('tells its changes by version', () {
      final t = _term();
      final v = t.images.version;
      t.feedText(_sixel(8, 16));
      expect(t.images.version, greaterThan(v));
    });

    test('inRows picks the placements that touch the rows', () {
      final t = _term();
      t.feedText('${_at(2, 0)}${_sixel(8, 32)}');
      expect(t.images.inRows(0, 1), isEmpty);
      expect(t.images.inRows(3, 3), hasLength(1));
      expect(t.images.inRows(4, 9), isEmpty);
    });

    test(
      'the sizes of PNG, GIF, JPEG and WebP are read from their headers',
      () {
        expect(
          imageSize(base64.decode(_png(30, 40))),
          (30, 40),
        );
        expect(
          imageSize(
            Uint8List.fromList([
              ...'GIF89a'.codeUnits,
              5,
              0,
              7,
              0,
              0,
              0,
            ]),
          ),
          (5, 7),
        );
        expect(
          imageSize(
            Uint8List.fromList([
              0xFF, 0xD8, 0xFF, 0xE0, 0, 4, 0, 0, //
              0xFF, 0xC0, 0, 11, 8, 0, 9, 0, 12, 3, 0, 0, 0,
            ]),
          ),
          (12, 9),
        );
        final webp = Uint8List(30)
          ..setAll(0, 'RIFF'.codeUnits)
          ..setAll(8, 'WEBPVP8X'.codeUnits)
          ..[24] = 99
          ..[27] = 49;
        expect(imageSize(webp), (100, 50));
        expect(imageSize(Uint8List(8)), isNull);
      },
    );
  });
}
