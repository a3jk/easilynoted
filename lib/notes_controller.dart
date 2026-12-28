import 'dart:async';

import 'package:flutter/foundation.dart';

import 'note.dart';
import 'note_store.dart';

/// Holds the notes in memory and saves edits to the [NoteStore].
class NotesController extends ChangeNotifier {
  NotesController(this._store);

  /// How long to wait after a keystroke before saving to disk.
  static const saveDelay = Duration(milliseconds: 500);

  final NoteStore _store;
  final _notes = <String, Note>{};
  final _stored = <String>{};
  final _unsaved = <String>{};
  Timer? _saveTimer;
  Future<void>? _lastFlush;

  /// Set when the last save failed, and cleared by the next successful one.
  Object? saveError;

  /// Visible notes, most recently edited first.
  List<Note> get notes =>
      _notes.values.where((note) => !note.deleted).toList()
        ..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));

  Note? operator [](String id) => _notes[id];

  Future<void> load() async {
    for (final note in await _store.load()) {
      _notes[note.id] = note;
      _stored.add(note.id);
    }
    notifyListeners();
  }

  Note create() {
    final note = Note.create();
    _notes[note.id] = note;
    notifyListeners();
    return note;
  }

  void edit(String id, String text) {
    final note = _notes[id];
    if (note == null || note.deleted || note.text == text) return;
    _put(note.edited(text: text));
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDelay, flush);
  }

  /// Call when the user leaves a note. Blank notes are thrown away.
  Future<void> finishEditing(String id) async {
    final note = _notes[id];
    if (note != null && !note.deleted && note.isBlank) {
      await delete(id);
    } else {
      await flush();
    }
  }

  Future<void> delete(String id) async {
    final note = _notes[id];
    if (note == null || note.deleted) return;
    if (_stored.contains(id)) {
      _put(note.edited(text: '', deleted: true));
    } else {
      _notes.remove(id);
      _unsaved.remove(id);
      notifyListeners();
    }
    await flush();
  }

  /// Brings back a note that was just deleted.
  Future<void> restore(Note note) async {
    _put(note.edited(text: note.text));
    await flush();
  }

  /// Writes all pending edits to disk now. Completes only once earlier saves
  /// have finished too, so it is safe to exit afterwards.
  Future<void> flush() {
    _saveTimer?.cancel();
    final previous = _lastFlush;
    return _lastFlush = previous == null
        ? _savePending()
        : previous.then((_) => _savePending());
  }

  Future<void> _savePending() async {
    final pending = _unsaved.map((id) => _notes[id]!).toList();
    _unsaved.clear();
    if (pending.isEmpty) return;

    Object? error;
    for (final note in pending) {
      // A new note that is still blank isn't worth a file.
      if (note.isBlank && !note.deleted && !_stored.contains(note.id)) continue;
      _stored.add(note.id);
      try {
        await _store.save(note);
      } catch (e) {
        error = e;
        if (_notes.containsKey(note.id)) _unsaved.add(note.id);
      }
    }
    if (error != saveError) {
      saveError = error;
      notifyListeners();
    }
  }

  void _put(Note note) {
    _notes[note.id] = note;
    _unsaved.add(note.id);
    notifyListeners();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
