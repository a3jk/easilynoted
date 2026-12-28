import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'note.dart';
import 'note_store.dart';

/// Stores each note as its own JSON file.
class FileNoteStore implements NoteStore {
  FileNoteStore(this.directory);

  final Directory directory;
  Future<void> _lastSave = Future.value();

  static final _validId = RegExp(r'^[0-9a-f]{32}$');

  @override
  Future<List<Note>> load() async {
    await directory.create(recursive: true);
    final notes = <Note>[];
    await for (final entry in directory.list()) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try {
        final json = jsonDecode(await entry.readAsString());
        notes.add(Note.fromJson(json as Map<String, dynamic>));
      } catch (error) {
        // One damaged file must not hide the rest. It is left on disk.
        debugPrint('Skipping unreadable note ${entry.path}: $error');
      }
    }
    return notes;
  }

  @override
  Future<void> save(Note note) {
    // The id becomes a file name, so never trust it blindly.
    if (!_validId.hasMatch(note.id)) {
      throw ArgumentError.value(note.id, 'note.id', 'Invalid note id');
    }
    // Saves run one at a time so an older version can't land last.
    final save = _lastSave.then((_) => _write(note));
    _lastSave = save.catchError((_) {});
    return save;
  }

  Future<void> _write(Note note) async {
    // Write then rename, so a crash can't leave a half-written note.
    final path = '${directory.path}${Platform.pathSeparator}${note.id}.json';
    final temporary = File('$path.tmp');
    await temporary.writeAsString(jsonEncode(note.toJson()), flush: true);
    await temporary.rename(path);
  }
}
