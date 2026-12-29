import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'ids.dart';
import 'note.dart';

/// Merges two versions of the same note.
///
/// If one builds on the other, it simply replaces it. If both were edited
/// separately, one is kept and the other is returned as a `conflictCopy`, so no
/// text is lost.
///
/// Every device must reach the same result no matter in which order it sees the
/// versions. So nothing here may depend on the current time or device.
({Note note, Note? conflictCopy}) mergeNotes(Note a, Note b) {
  assert(a.id == b.id);
  final aIsNewer = _hasEditsMissingFrom(a, b);
  final bIsNewer = _hasEditsMissingFrom(b, a);
  if (aIsNewer && !bIsNewer) return (note: a, conflictCopy: null);
  if (bIsNewer && !aIsNewer) return (note: b, conflictCopy: null);

  final (winner, loser) = _compare(a, b) >= 0 ? (a, b) : (b, a);
  final merged = winner.withVersion({
    for (final device in {...a.version.keys, ...b.version.keys})
      device: max(a.version[device] ?? 0, b.version[device] ?? 0),
  });
  final losesText =
      !loser.deleted && !loser.isBlank && loser.text != winner.text;
  return (note: merged, conflictCopy: losesText ? _conflictCopy(loser) : null);
}

bool _hasEditsMissingFrom(Note a, Note b) =>
    a.version.entries.any((e) => e.value > (b.version[e.key] ?? 0));

int _compare(Note a, Note b) {
  // An edit beats a deletion made without knowing about that edit.
  if (a.deleted != b.deleted) return a.deleted ? -1 : 1;
  final byTime = a.modifiedAt.compareTo(b.modifiedAt);
  if (byTime != 0) return byTime;
  final byText = a.text.compareTo(b.text);
  if (byText != 0) return byText;
  if (a.conflictCopy != b.conflictCopy) return a.conflictCopy ? -1 : 1;
  return a.createdAt.compareTo(b.createdAt);
}

/// The id depends only on the content, so every device that finds this conflict
/// creates the same copy instead of one each.
Note _conflictCopy(Note loser) {
  final hash = sha256.convert(
    utf8.encode(jsonEncode(['conflict copy', loser.id, loser.text])),
  );
  return Note(
    id: hexEncode(hash.bytes.sublist(0, 16)),
    text: loser.text,
    createdAt: loser.createdAt,
    modifiedAt: loser.modifiedAt,
    conflictCopy: true,
    version: const {'conflict': 1},
  );
}
