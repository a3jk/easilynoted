import 'dart:async';
import 'dart:typed_data';

import 'package:notes_core/notes_core.dart';

class MemoryStore implements NoteStore {
  final saved = <String, Note>{};
  Completer<void>? gate;

  @override
  Future<List<Note>> load() async => saved.values.toList();

  @override
  Future<void> save(Note note) async {
    await gate?.future;
    saved[note.id] = note;
  }
}

/// One end of a connection between two devices in the same test.
class FakeConnection implements MessageConnection {
  static (FakeConnection, FakeConnection) pair() {
    final a = FakeConnection._(), b = FakeConnection._();
    a._other = b;
    b._other = a;
    return (a, b);
  }

  FakeConnection._();

  final _incoming = StreamController<Uint8List>();
  late final FakeConnection _other;

  /// Everything sent from this end.
  final sent = <Uint8List>[];

  @override
  Stream<Uint8List> get messages => _incoming.stream;

  @override
  Future<void> send(Uint8List message) async {
    if (_incoming.isClosed) throw StateError('Connection closed');
    sent.add(message);
    _other._incoming.add(Uint8List.fromList(message));
  }

  @override
  Future<void> close() async {
    if (!_incoming.isClosed) unawaited(_incoming.close());
    if (!_other._incoming.isClosed) unawaited(_other._incoming.close());
  }
}
