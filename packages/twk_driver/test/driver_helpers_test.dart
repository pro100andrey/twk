import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:twk_core/twk_core.dart'
    show KeyCode, KeyEvent, MouseEvent, MouseKind;
import 'package:twk_driver/twk_driver.dart';

void main() {
  group('EmulatorScreen', () {
    test('feeds output, tracks cursor/wide continuation, and answers DA1', () {
      final answers = <String>[];
      final screen = EmulatorScreen(width: 10, height: 3)
        ..answerTo((bytes) => answers.add(utf8.decode(bytes)))
        ..feedAnswering(utf8.encode('\x1b[c'))
        ..feedFrame(utf8.encode('\x1b[?2026h\x1b[?1049h\x1b[?25l界a'));

      expect(answers, isNotEmpty);
      expect(screen.frame.updating, isTrue);
      expect(screen.frame.alternateScreen, isTrue);
      expect(screen.frame.cursorVisible, isFalse);
      expect(screen.frame.isContinuation(1, 0), isTrue);
      expect(screen.frame.line(0), '界a');
      expect(screen.frame.cursorX, 3);
      expect(screen.frame.cursorY, 0);

      screen
        ..feedFrame(utf8.encode('\x1b[?2026l\x1b[?1049l\x1b[?25h'))
        ..resizeAnswering(12, 4)
        ..resizeFrame(12, 4);
      expect(screen.frame.updating, isFalse);
      expect(screen.frame.alternateScreen, isFalse);
      expect(screen.frame.cursorVisible, isTrue);
      expect((screen.frame.width, screen.frame.height), (12, 4));
      expect(screen.encodeText('hi'), utf8.encode('hi'));
      expect(screen.encodePaste('p'), utf8.encode('p'));
      expect(
        screen.encodeKey(const KeyEvent(KeyCode.enter)),
        isA<Uint8List>().having((b) => b, 'non-empty', isNotEmpty),
      );
      expect(
        screen.encodeMouse(const MouseEvent(MouseKind.down, 1, 1)),
        isEmpty,
      );
    });
  });

  group('foundOf', () {
    test('parses valid nodes and rejects malformed rectangles', () {
      final nodes = foundOf({
        'matches': [
          {
            'id': 3,
            'type': 'Text',
            'key': null,
            'text': 'Save',
            'rect': {'x': 1, 'y': 2, 'width': 4, 'height': 1},
            'shown': {'x': 1, 'y': 2, 'width': 4, 'height': 1},
          },
        ],
      });
      expect(nodes.single.describe, "Text 'Save' (node 3)");
      expect(nodes.single.rect.toString(), '1,2 4x1');

      expect(
        () => foundOf({
          'matches': [
            {'id': 1, 'type': 'Text', 'rect': 'bad'},
          ],
        }),
        throwsA(isA<DriverError>()),
      );
    });
  });

  group('treeText', () {
    test('renders empty, full, and depth-limited trees', () {
      expect(treeText({}), 'the app has drawn no frame: no tree yet');
      final answer = {
        'app': 2,
        'root': {
          'id': 1,
          'name': 'Root',
          'children': [
            {
              'id': 2,
              'name': 'Column',
              'key': "'col'",
              'size': {'width': 40, 'height': 10},
              'properties': [
                {'name': 'mainAxisSize', 'value': 'max'},
              ],
              'children': [
                {'id': 3, 'name': 'Text'},
                {'id': 4, 'name': 'Button'},
              ],
            },
          ],
        },
      };
      expect(
        treeText(answer),
        "Column #2 ['col'] 40x10  mainAxisSize=max\n"
        '  Text #3\n'
        '  Button #4',
      );
      expect(
        treeText(answer, depth: 0),
        "Column #2 ['col'] 40x10  mainAxisSize=max\n"
        '  ... 2 more below',
      );
    });
  });
}
