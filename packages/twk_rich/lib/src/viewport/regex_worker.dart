/// The worker a regular-expression search scans in, where the platform has
/// isolates (the VM): an isolate of its own that a search can kill when a
/// pattern does not end. Where there are none (the web) `RegexWorker.supported`
/// is false and the search scans in the app's own isolate.
library;

export 'regex_worker_stub.dart' if (dart.library.io) 'regex_worker_io.dart';
