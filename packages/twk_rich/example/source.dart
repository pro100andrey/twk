// A viewer of source files and JSON. A file whose name ends in .json shows as
// a tree (JsonView), any other as highlighted code with line numbers
// (CodeView over an EditableSourceDocument, the language from the file's
// extension). On code, `a` adds a line at the top of the file and `d` takes
// the first line off, edits the view shows at once, lexing again only the
// lines they changed; the arrows, PgUp, PgDn, Home, End and the wheel scroll,
// `/` searches; q quits.
//
//   dart run example/source.dart lib/twk_rich.dart
//   dart run example/source.dart pubspec.lock.json
import 'dart:io';

import 'package:twk/twk.dart';
import 'package:twk_rich/twk_rich.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('usage: dart run example/source.dart FILE');
    exitCode = 64;
    return;
  }
  final String text;
  try {
    text = File(args.single).readAsStringSync();
  } on FileSystemException catch (e) {
    stderr.writeln('${args.single}: ${e.osError?.message ?? e.message}');
    exitCode = 66;
    return;
  }
  await runApp(SourceViewer(args.single, text));
}

/// The file [name] holding [text], as JSON or as code.
final class SourceViewer extends StatefulWidget {
  const SourceViewer(this.name, this.text, {super.key});

  /// The file's name, in the title; its extension says what it is.
  final String name;

  final String text;

  @override
  State<SourceViewer> createState() => _SourceViewerState();
}

final class _SourceViewerState extends State<SourceViewer> {
  late final _document = EditableSourceDocument(
    widget.text,
  );

  bool get _isJson => widget.name.toLowerCase().endsWith('.json');

  /// The language of the file's extension; plain text for one none is for.
  Language get _language {
    final dot = widget.name.lastIndexOf('.');
    return dot < 0
        ? Language.plain
        : languageNamed(widget.name.substring(dot + 1));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return KeyBindings(
      {
        'q': () => AppBinding.of(context).quit(),
        if (!_isJson) ...{
          'a': () => _document.insert(0, '// a line added by the viewer\n'),
          'd': () {
            if (_document.lineCount > 1) {
              _document.remove(0, _document.lineStart(1));
            }
          },
        },
      },
      hints: {
        'q': 'quit',
        if (!_isJson) ...{'a': 'add a line', 'd': 'delete the first'},
      },
      child: Box(
        style: theme.background.merge(theme.text),
        child: Column(
          crossAxisAlignment: .stretch,
          children: [
            Text.rich([
              Span(' ${widget.name}  ', theme.primary).bold,
              Span(_isJson ? 'JSON' : _language.name, theme.muted),
            ], wrap: .none),
            Expanded(
              child: _isJson
                  ? JsonView.parse(widget.text, autofocus: true)
                  : CodeView.source(
                      _document,
                      language: _language,
                      lineNumbers: true,
                      autofocus: true,
                    ),
            ),
            const KeyHintsBar(),
          ],
        ),
      ),
    );
  }
}
