/// The twk gallery: every widget on a page of its own, in the gallery's
/// shell (doc/design.md). [galleryApp] is the whole app, for `runApp` or
/// a headless test; [GalleryRoute] says where it opens, as a URL hash
/// would.
library;

import 'dart:async';

import 'package:twk/twk.dart' hide Clock;
import 'package:twk_rich/image.dart' show ImageCacheScope, ImageDecodeCache;

import 'src/motion.dart';
import 'src/pages/pages.dart';
import 'src/route.dart';
import 'src/view/shell.dart';

export 'src/catalog.dart' show CatalogGroup, CatalogPage, catalog;
export 'src/motion.dart' show Clock;
export 'src/page.dart'
    show
        ChoiceOption,
        CodeApp,
        ColorOption,
        GalleryPage,
        Options,
        PageControl,
        PageHints,
        PageOption,
        SelectOption,
        SliderOption,
        StageRoom,
        StageSize,
        SwitchOption,
        ToastKind;
export 'src/pages/pages.dart' show galleryPages;
export 'src/route.dart' show GalleryRoute, slug;
export 'src/view/tokens.dart' show galleryThemes;

/// The gallery, opened at [route] (the first page, dark, when null), on
/// [clock]: by default the app's, or stopped at the route's `t=`. The
/// terminal's title is `twk gallery`, which a page's own `TerminalTitle`
/// gives way to while it shows (App › Window title).
Widget galleryApp({GalleryRoute? route, Clock? clock}) {
  final t = route?.t;
  return _ImageCaches(
    child: TerminalTitle(
      title: 'twk gallery',
      child: GalleryShell(
        key: ValueKey(route?.toString()),
        pages: galleryPages,
        route: route,
        clock: clock ?? (t == null ? const Clock.app() : Clock.frozen(t)),
      ),
    ),
  );
}

/// Where the gallery's [ImageDecodeCache] is made and let go: one for the
/// app, shared by every image page below, as long as the app is mounted.
final class _ImageCaches extends StatefulWidget {
  const _ImageCaches({required this.child});

  final Widget child;

  @override
  State<_ImageCaches> createState() => _ImageCachesState();
}

final class _ImageCachesState extends State<_ImageCaches> {
  final _cache = ImageDecodeCache();

  @override
  void dispose() {
    unawaited(_cache.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      ImageCacheScope(cache: _cache, child: widget.child);
}
