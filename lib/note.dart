import 'dart:math';

/// A single note. The first non-empty line acts as its title.
class Note {
  const Note({
    required this.id,
    required this.text,
    required this.createdAt,
    required this.modifiedAt,
    this.deleted = false,
  });

  factory Note.create() {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final now = DateTime.now().toUtc();
    return Note(id: id, text: '', createdAt: now, modifiedAt: now);
  }

  factory Note.fromJson(Map<String, dynamic> json) => Note(
    id: json['id'] as String,
    text: json['text'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    modifiedAt: DateTime.parse(json['modifiedAt'] as String),
    deleted: json['deleted'] as bool? ?? false,
  );

  final String id;
  final String text;

  /// Timestamps are always UTC so that devices can compare them.
  final DateTime createdAt;
  final DateTime modifiedAt;

  /// Deleted notes are kept as empty markers. Without them, another device
  /// that still has the note would bring it back when syncing.
  final bool deleted;

  bool get isBlank => text.trim().isEmpty;

  Iterable<String> get _lines =>
      text.split('\n').map((line) => line.trim()).where((l) => l.isNotEmpty);

  String get title => _lines.firstOrNull ?? 'New Note';

  String get preview => _lines.skip(1).firstOrNull ?? 'No additional text';

  Note edited({required String text, bool deleted = false}) => Note(
    id: id,
    text: text,
    createdAt: createdAt,
    modifiedAt: DateTime.now().toUtc(),
    deleted: deleted,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'createdAt': createdAt.toIso8601String(),
    'modifiedAt': modifiedAt.toIso8601String(),
    'deleted': deleted,
  };
}
