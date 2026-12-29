import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ids.dart';
import 'note.dart';
import 'note_merge.dart';
import 'note_store.dart';

/// The notes on this device. Local edits and synced notes both go through here,
/// so they can never overwrite each other unnoticed.
class NoteRepository {
  NoteRepository(this._store, {required this.deviceId});

  /// How long to wait after a keystroke before saving to disk.
  static const saveDelay = Duration(milliseconds: 500);

  /// How long to wait after a keystroke before sending to other devices.
  static const syncDelay = Duration(seconds: 5);

  final String deviceId;
  final NoteStore _store;
  final _notes = <String, Note>{};

  /// Notes that exist beyond an open, still blank editor.
  final _known = <String>{};
  final _unsaved = <String>{};
  final _unsettled = <String>{};
  final _changes = StreamController<void>.broadcast(sync: true);
  final _settled = StreamController<List<Note>>.broadcast(sync: true);
  Timer? _saveTimer;
  Timer? _settleTimer;
  Future<void>? _lastFlush;

  /// Set when the last save failed, and cleared by the next successful one.
  Object? saveError;

  /// Fires whenever something the user can see may have changed.
  Stream<void> get changes => _changes.stream;

  /// Local edits that are ready to be sent to other devices.
  Stream<List<Note>> get settled => _settled.stream;

  /// Visible notes, most recently edited first.
  List<Note> get notes =>
      _notes.values.where((note) => !note.deleted).toList()
        ..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));

  Note? operator [](String id) => _notes[id];

  /// Everything other devices should have, including deletion markers.
  Iterable<Note> get syncable =>
      _notes.values.where((note) => _known.contains(note.id));

  /// Equal on two devices exactly when they hold the same notes.
  Uint8List get rootDigest {
    final notes = syncable.toList()..sort((a, b) => a.id.compareTo(b.id));
    final bytes = BytesBuilder(copy: false);
    for (final note in notes) {
      bytes
        ..add(hexDecode(note.id))
        ..add(note.digest);
    }
    return Uint8List.fromList(
      sha256.convert(bytes.takeBytes()).bytes.sublist(0, 16),
    );
  }

  Future<void> load() async {
    for (final note in await _store.load()) {
      // Notes from before sync existed count as this device's first edit.
      _notes[note.id] = note.version.isEmpty
          ? note.withVersion({deviceId: 1})
          : note;
      _known.add(note.id);
    }
    _notify();
  }

  Note create() {
    final note = Note.create();
    _notes[note.id] = note;
    _notify();
    return note;
  }

  void edit(String id, String text) {
    final note = _notes[id];
    if (note == null || note.deleted || note.text == text) return;
    if (text.trim().isNotEmpty) _known.add(id);
    _putLocal(note.edited(deviceId: deviceId, text: text));
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDelay, flush);
    _settleTimer?.cancel();
    _settleTimer = Timer(syncDelay, settle);
  }

  /// Call when the user leaves a note. Blank notes are thrown away.
  Future<void> finishEditing(String id) async {
    final note = _notes[id];
    if (note != null && !note.deleted && note.isBlank) {
      await delete(id);
    } else {
      await settle();
    }
  }

  Future<void> delete(String id) async {
    final note = _notes[id];
    if (note == null || note.deleted) return;
    if (_known.contains(id)) {
      _putLocal(note.edited(deviceId: deviceId, text: '', deleted: true));
    } else {
      _notes.remove(id);
      _unsaved.remove(id);
      _unsettled.remove(id);
      _notify();
    }
    await settle();
  }

  /// Brings back [deleted], a note that was just deleted.
  Future<void> restore(Note deleted) async {
    final marker = _notes[deleted.id] ?? deleted;
    _putLocal(marker.edited(deviceId: deviceId, text: deleted.text));
    await settle();
  }

  /// Merges a note from another device and returns what changed here.
  List<Note> applyRemote(Note incoming) {
    final changed = <Note>[];
    void apply(Note note) {
      final current = _notes[note.id];
      var result = note;
      if (current != null) {
        final merge = mergeNotes(current, note);
        result = merge.note;
        if (merge.conflictCopy case final copy?) apply(copy);
      }
      _known.add(note.id);
      if (current != null && _sameBytes(current.digest, result.digest)) return;
      _notes[note.id] = result;
      _unsaved.add(note.id);
      changed.add(result);
    }

    apply(incoming);
    if (changed.isNotEmpty) _notify();
    return changed;
  }

  /// Saves pending edits and hands them over for sending.
  Future<void> settle() async {
    _settleTimer?.cancel();
    final notes = [
      for (final id in _unsettled)
        if (_known.contains(id) || !_notes[id]!.isBlank) _notes[id]!,
    ];
    _unsettled.clear();
    await flush();
    if (notes.isNotEmpty && !_settled.isClosed) _settled.add(notes);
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
      if (note.isBlank && !note.deleted && !_known.contains(note.id)) continue;
      try {
        await _store.save(note);
      } catch (e) {
        error = e;
        if (_notes.containsKey(note.id)) _unsaved.add(note.id);
      }
    }
    if (error != saveError) {
      saveError = error;
      _notify();
    }
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _putLocal(Note note) {
    _notes[note.id] = note;
    _unsaved.add(note.id);
    _unsettled.add(note.id);
    _notify();
  }

  void dispose() {
    _saveTimer?.cancel();
    _settleTimer?.cancel();
    _changes.close();
    _settled.close();
  }
}

bool _sameBytes(Uint8List a, Uint8List b) => hexEncode(a) == hexEncode(b);
