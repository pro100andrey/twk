// The gallery where there is no page: runApp over a Terminal on a TwkLink to
// twk_web's port on twk_term's emulator (packages/twk_web/test/fake_twk.dart;
// node has no DOM), every page of the
// catalog in turn, the next once the port has the frame of the last, then
// the Images page with its PNG, which only decodes on the web through
// package:twk_rich/image.dart's own inflater; then quit. What
// tool/web_check.dart compiles for the web and runs, handing it its bound
// (main's one argument, in milliseconds): it prints a line per part, then
// `done` unless a page showed an error (an exception's text, a thrown
// Unsupported operation) but App › ErrorWidget, whose widget it is, or
// the bound passed first, which it says with the page it stopped at.

// a browser has no stdout: print is its console
// ignore_for_file: avoid_print

import 'package:gallery/gallery.dart';
import 'package:twk/twk.dart';
import 'package:twk_core/twk_core.dart' show Terminal;
import 'package:twk_web/twk_web.dart';

// twk_web's own test double, shared as tool/web_check.dart's apps compile it
// in (a test of another package, so no package: URI)
import '../../../twk_web/test/fake_twk.dart';

/// What a page that failed shows.
const _errors = ['Unsupported operation', 'Exception', 'Error:'];

Future<void> main(List<String> args) async {
  // tool/web_check.dart's, which waits for the run a while longer
  final bound = Duration(milliseconds: int.parse(args.single));
  final routes = [
    for (final g in catalog)
      for (final p in g.pages) '#/${slug(g.title)}/${slug(p.title)}?t=2000',
    // the PNG, in half blocks
    '#/images/image?o=picture:logo.png&t=2000',
  ];
  final at = ValueNotifier(0);
  final twk = FakeTwk();
  AppBinding? binding;
  // marks[i]: how many writes the port was given when routes[i] was first
  // built; a write after it, and up to the next page's mark, is the frame
  // of that page
  final marks = <int>[];
  final terminal = await Terminal.overLink(TwkLink(twk));
  final ran = runApp(
    terminal: terminal,
    Builder(
      builder: (context) {
        binding = AppBinding.of(context);
        return ListenableBuilder(
          listenable: at,
          builder: (context, _) {
            if (marks.length == at.value) {
              marks.add(twk.writes);
            }
            return galleryApp(route: GalleryRoute.parse(routes[at.value]));
          },
        );
      },
    ),
  );
  final failed = <String>[];
  // a page a frame: what it wrote looked at once the port has it, then the
  // next page
  twk.written.add((wrote, n) {
    final page = marks.lastIndexWhere((mark) => mark < n);
    if (page < 0) {
      // what twk_web asks the terminal before the app is built
      return;
    }
    // App › ErrorWidget shows a failed build: that is its widget
    final own = routes[page].startsWith('#/app/errorwidget');
    for (final error in _errors) {
      if (wrote.contains(error) && !own) {
        failed.add('${routes[page]}: $error');
      }
    }
    if (page != at.value) {
      // a frame of a page already left
      return;
    }
    if (at.value + 1 < routes.length) {
      at.value++;
    } else if (wrote.contains('▀') || twk.text.toString().contains('12 rows')) {
      binding?.quit();
    }
  });
  try {
    await ran.timeout(
      bound,
      onTimeout: () => throw StateError(
        'the gallery stopped at ${routes[at.value]} '
        'after ${bound.inMilliseconds} ms',
      ),
    );
  } finally {
    twk.written.clear();
  }
  print('gallery: ${routes.length} routes shown, then quit');
  if (failed.isNotEmpty) {
    throw StateError('pages showed an error:\n${failed.join('\n')}');
  }
  print('pages: none showed an error');
  print('done');
}
