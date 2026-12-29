import 'dart:math';
import 'dart:typed_data';

/// Splits messages into packets for connections that only carry small ones,
/// such as Bluetooth. Each packet starts with a byte that is 1 for the last
/// packet of a message and 0 otherwise.
Iterable<Uint8List> splitIntoPackets(Uint8List message, int maxPacket) sync* {
  final step = maxPacket - 1;
  if (step < 1) throw ArgumentError.value(maxPacket, 'maxPacket');
  var start = 0;
  do {
    final end = min(start + step, message.length);
    yield Uint8List(1 + end - start)
      ..[0] = end == message.length ? 1 : 0
      ..setRange(1, 1 + end - start, message, start);
    start = end;
  } while (start < message.length);
}

/// Puts packets from [splitIntoPackets] back together.
class PacketJoiner {
  /// Keeps a faulty or hostile device from filling up the memory.
  static const maxMessage = 8 * 1024 * 1024;

  final _message = BytesBuilder();

  /// Returns the message if [packet] was its last one.
  Uint8List? add(Uint8List packet) {
    if (packet.isEmpty || packet[0] > 1) {
      throw const FormatException('Invalid packet');
    }
    if (_message.length + packet.length > maxMessage) {
      throw const FormatException('Message is too large');
    }
    _message.add(Uint8List.sublistView(packet, 1));
    return packet[0] == 1 ? _message.takeBytes() : null;
  }
}
