import 'dart:async';

import '../ids.dart';
import '../note.dart';
import '../note_repository.dart';
import 'message_connection.dart';
import 'sync_message.dart';

/// Keeps this device's notes in sync with every connected device.
///
/// Notes received from one device are passed on to the others. That is what
/// lets an always-on device deliver a note after its author has gone offline.
class SyncHub {
  SyncHub(this.repository) {
    _settled = repository.settled.listen(_broadcast);
  }

  final NoteRepository repository;
  final _sessions = <SyncSession>{};
  final _changes = StreamController<void>.broadcast();
  late final StreamSubscription<List<Note>> _settled;

  Iterable<SyncSession> get sessions => _sessions;

  /// Fires when a device connects, disconnects or gets in sync.
  Stream<void> get changes => _changes.stream;

  /// Starts syncing over [connection], which must already be trusted. Exactly
  /// one side sets [startsSync].
  SyncSession add(
    MessageConnection connection, {
    required String peerId,
    required bool startsSync,
  }) {
    final session = SyncSession._(this, connection, peerId);
    _sessions.add(session);
    session._run(startsSync).whenComplete(() {
      _sessions.remove(session);
      _changed();
    });
    _changed();
    return session;
  }

  /// Waits until all connected devices have confirmed the latest notes, for
  /// use before exiting. Gives up after [timeout].
  Future<void> waitUntilSynced(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (_sessions.any((session) => !session.inSync) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  void _broadcast(List<Note> notes, {SyncSession? except}) {
    for (final session in _sessions.toList()) {
      if (session != except) session._push(notes);
    }
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() async {
    await _settled.cancel();
    await Future.wait(_sessions.toList().map((session) => session.close()));
    await _changes.close();
  }
}

/// Syncs with one connected device. See docs/sync.md for the exchange.
class SyncSession {
  SyncSession._(this._hub, this._connection, this.peerId);

  /// How long the other device may stay silent when a reply is due.
  static const replyTimeout = Duration(seconds: 30);

  final SyncHub _hub;
  final MessageConnection _connection;
  final String peerId;
  final _done = Completer<void>();
  Timer? _replyTimer;
  bool _awaitingReply = false;

  NoteRepository get _repository => _hub.repository;

  /// Whether the other device has confirmed that it has all our notes.
  bool inSync = false;

  /// Why the session ended, if it was because of a problem.
  Object? error;

  /// Completes when the session has ended.
  Future<void> get done => _done.future;

  Future<void> close() => _connection.close();

  Future<void> _run(bool startsSync) async {
    try {
      if (startsSync) await _sendRoot();
      await for (final bytes in _connection.messages) {
        if (_awaitingReply) _startReplyTimer();
        await _handle(SyncMessage.decode(bytes));
      }
    } catch (e) {
      error ??= e;
    } finally {
      _replyTimer?.cancel();
      inSync = false;
      await _connection.close().catchError((_) {});
      _done.complete();
    }
  }

  Future<void> _handle(SyncMessage message) async {
    switch (message) {
      case RootMessage(:final root):
        // Confirm only what is safely on disk.
        await _repository.flush();
        if (_repository.saveError != null) {
          throw StateError('Notes could not be saved');
        }
        if (hexEncode(root) == hexEncode(_repository.rootDigest)) {
          _setInSync(true);
          await _send(InSyncMessage(root));
        } else {
          await _send(
            SummaryMessage({
              for (final note in _repository.syncable)
                note.id: hexEncode(note.digest),
            }),
          );
        }

      case SummaryMessage(:final digests):
        _replyArrived();
        final mine = {for (final n in _repository.syncable) n.id: n};
        for (final note in mine.values) {
          if (digests[note.id] != hexEncode(note.digest)) {
            await _send(NoteMessage(note));
          }
        }
        final missing = digests.keys.where((id) => !mine.containsKey(id));
        if (missing.isEmpty) {
          await _sendRoot();
        } else {
          await _send(WantMessage(missing.toList()));
          _expectReply();
        }

      case WantMessage(:final ids):
        for (final id in ids) {
          if (_repository[id] case final note?) await _send(NoteMessage(note));
        }
        await _sendRoot();

      case NoteMessage(:final note):
        final changed = _repository.applyRemote(note);
        final received = hexEncode(note.digest);
        if (changed.isNotEmpty) _hub._broadcast(changed, except: this);
        // Tell the sender if merging gave something other than what it has.
        final current = _repository[note.id]!;
        for (final result in {current, ...changed}) {
          if (hexEncode(result.digest) != received) {
            await _send(NoteMessage(result));
          }
        }

      case InSyncMessage(:final root):
        _replyArrived();
        // Not true anymore if a newer edit was made in the meantime. That edit
        // is sent once the user stops typing.
        if (hexEncode(root) == hexEncode(_repository.rootDigest)) {
          _setInSync(true);
        }
    }
    // The other device answers a root only after handling what came before it.
    if (message is RootMessage) _replyArrived();
  }

  Future<void> _push(List<Note> notes) async {
    _setInSync(false);
    try {
      for (final note in notes) {
        await _send(NoteMessage(note));
      }
      await _sendRoot();
    } catch (e) {
      error ??= e;
      await close();
    }
  }

  Future<void> _sendRoot() async {
    await _send(RootMessage(_repository.rootDigest));
    _expectReply();
  }

  Future<void> _send(SyncMessage message) => _connection.send(message.encode());

  void _expectReply() {
    if (_done.isCompleted) return;
    _awaitingReply = true;
    _startReplyTimer();
  }

  void _startReplyTimer() {
    _replyTimer?.cancel();
    _replyTimer = Timer(replyTimeout, () {
      error = TimeoutException('The other device stopped answering');
      close();
    });
  }

  void _replyArrived() {
    _awaitingReply = false;
    _replyTimer?.cancel();
  }

  void _setInSync(bool value) {
    if (inSync == value) return;
    inSync = value;
    _hub._changed();
  }
}
