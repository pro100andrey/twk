/// Where the imported oracle data is.
library;

import 'dart:isolate';

/// The directory `ref/` of this package (the cases of Alacritty and libvterm),
/// found from where the package's own library is, so that it does not depend
/// on the working directory.
String refRoot() {
  final lib = Isolate.resolvePackageUriSync(
    Uri.parse('package:twk_term_conformance/src/ref/ref_paths.dart'),
  )!;
  // <package>/lib/src/ref/ref_paths.dart
  return lib.resolve('../../../ref').toFilePath();
}

/// The repository's root, three levels above the package.
String repoRoot() => Uri.directory(refRoot()).resolve('../../../').toFilePath();
