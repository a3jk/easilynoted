import 'dart:convert';
import 'dart:typed_data';

/// Bluetooth test message: one version byte, the send time in milliseconds
/// since 1970 (8 bytes, big-endian), then UTF-8 text. The send time doubles as
/// the message id, and the phone sends those 8 bytes back to confirm arrival.
///
/// BleReceiver.swift decodes the same format, so change both together.
class BleMessage {
  BleMessage(this.id, this.text);

  static const version = 1;

  /// Keeps a message within a single Bluetooth notification.
  static const maxTextBytes = 100;

  final int id;
  final String text;

  static bool fits(String text) => utf8.encode(text).length <= maxTextBytes;

  Uint8List encode() {
    final body = utf8.encode(text);
    final frame = Uint8List(9 + body.length)..setAll(9, body);
    ByteData.sublistView(frame)
      ..setUint8(0, version)
      ..setUint64(1, id);
    return frame;
  }

  /// Returns the confirmed message id, or null if [ack] is malformed.
  static int? decodeAck(Uint8List ack) =>
      ack.length == 8 ? ByteData.sublistView(ack).getUint64(0) : null;
}
