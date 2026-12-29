import 'note.dart';

/// Where notes are kept on this device. Platforms without a file system, such
/// as the web, can supply their own implementation.
abstract interface class NoteStore {
  /// Returns every stored note, including deletion markers.
  Future<List<Note>> load();

  Future<void> save(Note note);
}
