import 'dart:convert';
import 'dart:io';

import 'ids.dart';
import 'note.dart';
import 'note_store.dart';

/// Stores each note as its own JSON file.
class FileNoteStore implements NoteStore {
  FileNoteStore(this.directory);

  final Directory directory;
  Future<void> _lastSave = Future.value();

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
        stderr.writeln('Skipping unreadable note ${entry.path}: $error');
      }
    }
    return notes;
  }

  @override
  Future<void> save(Note note) {
    // The id becomes a file name, so never trust it blindly.
    if (!isValidId(note.id)) {
      throw ArgumentError.value(note.id, 'note.id', 'Invalid note id');
    }
    // Saves run one at a time so an older version can't land last.
    final save = _lastSave.then(
      (_) => writeFileSafely(
        File('${directory.path}${Platform.pathSeparator}${note.id}.json'),
        jsonEncode(note.toJson()),
      ),
    );
    _lastSave = save.catchError((_) {});
    return save;
  }
}

/// Writes to a temporary file and renames it, so a crash can't leave a
/// half-written file behind.
Future<void> writeFileSafely(File file, String contents) async {
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsString(contents, flush: true);
  await temporary.rename(file.path);
}
