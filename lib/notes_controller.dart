import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:notes_core/notes_core.dart';

/// Makes a [NoteRepository] observable for the user interface.
class NotesController extends ChangeNotifier {
  NotesController(this.repository) {
    _subscription = repository.changes.listen((_) => notifyListeners());
  }

  final NoteRepository repository;
  late final StreamSubscription<void> _subscription;

  List<Note> get notes => repository.notes;
  Object? get saveError => repository.saveError;
  Note? operator [](String id) => repository[id];

  Note create() => repository.create();
  void edit(String id, String text) => repository.edit(id, text);
  Future<void> finishEditing(String id) => repository.finishEditing(id);
  Future<void> delete(String id) => repository.delete(id);
  Future<void> restore(Note note) => repository.restore(note);
  Future<void> flush() => repository.flush();
  Future<void> settle() => repository.settle();

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}
