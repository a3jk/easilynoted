import 'dart:typed_data';

import 'package:notes_core/notes_core.dart';
import 'package:test/test.dart';

void main() {
  test('messages of any length survive being split', () {
    final joiner = PacketJoiner();
    for (final length in [0, 1, 18, 19, 20, 38, 39, 1000]) {
      final message = Uint8List.fromList(List.generate(length, (i) => i % 256));
      final packets = splitIntoPackets(message, 20).toList();
      expect(packets.every((p) => p.length <= 20), isTrue);
      for (final packet in packets.take(packets.length - 1)) {
        expect(joiner.add(packet), isNull);
      }
      expect(joiner.add(packets.last), message);
    }
  });

  test('endless messages are cut off', () {
    final joiner = PacketJoiner();
    final packet = Uint8List(1024 * 1024);
    expect(() {
      for (var i = 0; i < 10; i++) {
        joiner.add(packet);
      }
    }, throwsFormatException);
  });
}
