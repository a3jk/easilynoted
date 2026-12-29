import 'dart:math';
import 'dart:typed_data';

final _random = Random.secure();
final _validId = RegExp(r'^[0-9a-f]{32}$');

Uint8List randomBytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

/// Ids of notes and devices are 16 random bytes in lowercase hex.
String newId() => hexEncode(randomBytes(16));

bool isValidId(String id) => _validId.hasMatch(id);

String hexEncode(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Uint8List hexDecode(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);
