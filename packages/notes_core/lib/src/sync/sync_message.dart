import 'dart:convert';
import 'dart:typed_data';

import '../ids.dart';
import '../note.dart';

/// The other device sent something that makes no sense.
class SyncProtocolException implements Exception {
  SyncProtocolException(this.message);
  final String message;

  @override
  String toString() => 'SyncProtocolException: $message';
}

/// What devices say to each other. The first byte is the type.
sealed class SyncMessage {
  const SyncMessage();

  factory SyncMessage.decode(Uint8List bytes) {
    if (bytes.isEmpty) throw SyncProtocolException('Empty message');
    final body = Uint8List.sublistView(bytes, 1);
    switch (bytes[0]) {
      case 1 when body.length == 16:
        return RootMessage(body);
      case 2 when body.length % 24 == 0:
        return SummaryMessage({
          for (var i = 0; i < body.length; i += 24)
            hexEncode(body.sublist(i, i + 16)): hexEncode(
              body.sublist(i + 16, i + 24),
            ),
        });
      case 3 when body.length % 16 == 0:
        return WantMessage([
          for (var i = 0; i < body.length; i += 16)
            hexEncode(body.sublist(i, i + 16)),
        ]);
      case 4:
        try {
          final json = jsonDecode(utf8.decode(body));
          return NoteMessage(Note.fromJson(json as Map<String, dynamic>));
        } catch (error) {
          throw SyncProtocolException('Invalid note: $error');
        }
      case 5 when body.length == 16:
        return InSyncMessage(body);
      default:
        throw SyncProtocolException('Unknown message type ${bytes[0]}');
    }
  }

  Uint8List encode();
}

Uint8List _message(int type, Iterable<List<int>> parts) {
  final bytes = BytesBuilder(copy: false)..addByte(type);
  parts.forEach(bytes.add);
  return bytes.takeBytes();
}

/// "This is the digest of everything I have."
class RootMessage extends SyncMessage {
  const RootMessage(this.root);
  final Uint8List root;

  @override
  Uint8List encode() => _message(1, [root]);
}

/// "That differs from mine. This is the digest of each of my notes."
class SummaryMessage extends SyncMessage {
  const SummaryMessage(this.digests);
  final Map<String, String> digests;

  @override
  Uint8List encode() => _message(2, [
    for (final MapEntry(:key, :value) in digests.entries) ...[
      hexDecode(key),
      hexDecode(value),
    ],
  ]);
}

/// "I don't have these notes. Please send them."
class WantMessage extends SyncMessage {
  const WantMessage(this.ids);
  final List<String> ids;

  @override
  Uint8List encode() => _message(3, ids.map(hexDecode));
}

class NoteMessage extends SyncMessage {
  const NoteMessage(this.note);
  final Note note;

  @override
  Uint8List encode() => _message(4, [utf8.encode(jsonEncode(note.toJson()))]);
}

/// "I have saved exactly the notes with this root digest too."
class InSyncMessage extends SyncMessage {
  const InSyncMessage(this.root);
  final Uint8List root;

  @override
  Uint8List encode() => _message(5, [root]);
}
