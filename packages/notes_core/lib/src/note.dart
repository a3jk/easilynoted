import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ids.dart';

/// A single note. The first non-empty line acts as its title.
class Note {
  const Note({
    required this.id,
    required this.text,
    required this.createdAt,
    required this.modifiedAt,
    this.deleted = false,
    this.conflictCopy = false,
    this.version = const {},
  });

  factory Note.create() {
    final now = DateTime.now().toUtc();
    return Note(id: newId(), text: '', createdAt: now, modifiedAt: now);
  }

  /// Throws a [FormatException] or [TypeError] if [json] isn't a valid note.
  factory Note.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    // The id becomes a file name, and may come from another device.
    if (!isValidId(id)) throw FormatException('Invalid note id', id);
    final version = (json['version'] as Map<String, dynamic>? ?? const {})
        .cast<String, int>();
    if (version.values.any((count) => count < 1)) {
      throw FormatException('Invalid note version', id);
    }
    return Note(
      id: id,
      text: json['text'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
      modifiedAt: DateTime.parse(json['modifiedAt'] as String).toUtc(),
      deleted: json['deleted'] as bool? ?? false,
      conflictCopy: json['conflictCopy'] as bool? ?? false,
      version: Map.unmodifiable(version),
    );
  }

  final String id;
  final String text;

  /// Timestamps are always UTC so that devices can compare them.
  final DateTime createdAt;
  final DateTime modifiedAt;

  /// Deleted notes are kept as empty markers. Without them, another device
  /// that still has the note would bring it back when syncing.
  final bool deleted;

  /// True for the version that lost when the same note was edited on two
  /// devices, until the user edits it.
  final bool conflictCopy;

  /// How many edits each device has made to this note, by device id. Unlike
  /// timestamps, this shows whether one version builds on another.
  final Map<String, int> version;

  bool get isBlank => text.trim().isEmpty;

  Iterable<String> get _lines =>
      text.split('\n').map((line) => line.trim()).where((l) => l.isNotEmpty);

  String get title => _lines.firstOrNull ?? 'New Note';

  String get preview => _lines.skip(1).firstOrNull ?? 'No additional text';

  Note edited({
    required String deviceId,
    required String text,
    bool deleted = false,
  }) {
    // Never earlier than the previous edit, even if this clock is behind.
    final now = DateTime.now().toUtc();
    final earliest = modifiedAt.add(const Duration(milliseconds: 1));
    return Note(
      id: id,
      text: text,
      createdAt: createdAt,
      modifiedAt: now.isAfter(earliest) ? now : earliest,
      deleted: deleted,
      version: Map.unmodifiable({
        ...version,
        deviceId: (version[deviceId] ?? 0) + 1,
      }),
    );
  }

  Note withVersion(Map<String, int> version) => Note(
    id: id,
    text: text,
    createdAt: createdAt,
    modifiedAt: modifiedAt,
    deleted: deleted,
    conflictCopy: conflictCopy,
    version: Map.unmodifiable(version),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'createdAt': createdAt.toIso8601String(),
    'modifiedAt': modifiedAt.toIso8601String(),
    'deleted': deleted,
    'conflictCopy': conflictCopy,
    // Sorted, so that equal notes always have equal digests.
    'version': {
      for (final device in version.keys.toList()..sort())
        device: version[device],
    },
  };

  /// Identifies this exact version when comparing notes between devices.
  Uint8List get digest => Uint8List.fromList(
    sha256.convert(utf8.encode(jsonEncode(toJson()))).bytes.sublist(0, 8),
  );
}
