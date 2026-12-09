/// The model a rich view shows: a [RichDocument] of [DocItem]s, each
/// known by a key, built when in view, with the changes it makes kept in
/// a ring ([DocChangeLog]); [DocPosition]s that follow them; and the
/// [DocSearchQuery] a [DocSearchMatcher] scans its text with, into a
/// [MatchSink]. [ListDocument] holds its items in a list.
library;

import 'item.dart';
import 'position.dart';
import 'rich_document.dart';
import 'search.dart';

export 'content.dart';
export 'item.dart';
export 'position.dart';
export 'rich_document.dart';
export 'search.dart';
