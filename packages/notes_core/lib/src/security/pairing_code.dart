import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../ids.dart';

/// The code shown on one device and typed on the other to pair them.
///
/// It has 80 random bits, so it can't be guessed even by someone who recorded
/// the pairing and has years to try. That is why it isn't just 6 digits.
class PairingCode {
  PairingCode._(this._characters);

  factory PairingCode.generate() => PairingCode._(
    // 256 is a multiple of 32, so every character is equally likely.
    randomBytes(_length).map((byte) => _alphabet[byte % 32]).join(),
  );

  /// Reads a typed code, or returns null if it can't be one. Accepts
  /// lowercase, any separators, and characters that are easily mixed up.
  static PairingCode? tryParse(String input) {
    final characters = input
        .toUpperCase()
        .replaceAll(RegExp(r'[\s-]'), '')
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    final valid =
        characters.length == _length &&
        characters.split('').every(_alphabet.contains);
    return valid ? PairingCode._(characters) : null;
  }

  static const _length = 16;

  /// Leaves out I, L, O and U.
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  final String _characters;

  Uint8List get secret => Uint8List.fromList(
    sha256.convert(utf8.encode('EasilyNoted pairing 1 $_characters')).bytes,
  );

  /// In groups of four, for example `7KQM-2X9D-VB4T-H0RW`.
  @override
  String toString() =>
      [for (var i = 0; i < _length; i += 4) _characters.substring(i, i + 4)]
          .join('-');
}

/// Allows one device to pair, for a short time.
class PairingOffer {
  PairingOffer({Duration validFor = const Duration(minutes: 5)})
    : code = PairingCode.generate(),
      expiresAt = DateTime.now().add(validFor);

  final PairingCode code;
  final DateTime expiresAt;
  bool _used = false;

  bool get isOpen => !_used && DateTime.now().isBefore(expiresAt);

  void close() => _used = true;
}
