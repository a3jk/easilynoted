import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:cryptography/cryptography.dart';

/// A received message was not written by someone holding the right key.
class DecryptionException implements Exception {
  @override
  String toString() => 'DecryptionException: wrong key or altered message';
}

/// The Noise protocol handshake `NNpsk2` (https://noiseprotocol.org).
///
/// Two devices that share a secret get fresh encryption keys for one
/// connection. A recording can't be decrypted later, even if the shared secret
/// leaks. The tests check this against published test vectors.
class NoiseHandshake {
  NoiseHandshake._(this._initiator, this._keyPair, List<int> prologue) {
    _hash = _sha256(utf8.encode('Noise_NNpsk2_25519_ChaChaPoly_SHA256'));
    _chainingKey = _hash;
    _mixHash(prologue);
  }

  /// [prologue] must be the same on both sides. [ephemeralSeed] is for tests.
  static Future<NoiseHandshake> start({
    required bool initiator,
    required List<int> prologue,
    List<int>? ephemeralSeed,
  }) async => NoiseHandshake._(
    initiator,
    ephemeralSeed == null
        ? await _x25519.newKeyPair()
        : await _x25519.newKeyPairFromSeed(ephemeralSeed),
    prologue,
  );

  static final _x25519 = X25519();

  final bool _initiator;
  final SimpleKeyPair _keyPair;
  late Uint8List _hash;
  late Uint8List _chainingKey;
  NoiseCipher? _cipher;
  List<int>? _remoteKey;

  /// Initiator: writes the first message.
  Future<Uint8List> writeHello([List<int> payload = const []]) async {
    assert(_initiator);
    return _concat([await _writeKey(), await _encryptAndHash(payload)]);
  }

  /// Responder: reads the first message.
  Future<Uint8List> readHello(Uint8List message) {
    assert(!_initiator);
    return _decryptAndHash(_readKey(message));
  }

  /// Responder: writes the reply. Afterwards the handshake is complete.
  Future<Uint8List> writeReply(
    List<int> sharedSecret, [
    List<int> payload = const [],
  ]) async {
    assert(!_initiator);
    final key = await _writeKey();
    await _mixSharedKeys(sharedSecret);
    return _concat([key, await _encryptAndHash(payload)]);
  }

  /// Initiator: reads the reply. Throws a [DecryptionException] if the other
  /// side doesn't have the same [sharedSecret].
  Future<Uint8List> readReply(Uint8List message, List<int> sharedSecret) async {
    assert(_initiator);
    final rest = _readKey(message);
    await _mixSharedKeys(sharedSecret);
    return _decryptAndHash(rest);
  }

  /// The ciphers for everything after the handshake.
  ({NoiseCipher send, NoiseCipher receive}) finish() {
    final keys = _hkdf(_chainingKey, const [], 2);
    final fromInitiator = NoiseCipher(keys[0]);
    final fromResponder = NoiseCipher(keys[1]);
    return _initiator
        ? (send: fromInitiator, receive: fromResponder)
        : (send: fromResponder, receive: fromInitiator);
  }

  Future<Uint8List> _writeKey() async {
    final key = Uint8List.fromList((await _keyPair.extractPublicKey()).bytes);
    _mixHash(key);
    _mixKey(key);
    return key;
  }

  Uint8List _readKey(Uint8List message) {
    if (message.length < 32) throw DecryptionException();
    final key = _remoteKey = Uint8List.sublistView(message, 0, 32);
    _mixHash(key);
    _mixKey(key);
    return Uint8List.sublistView(message, 32);
  }

  Future<void> _mixSharedKeys(List<int> sharedSecret) async {
    final agreed = await _x25519.sharedSecretKey(
      keyPair: _keyPair,
      remotePublicKey: SimplePublicKey(_remoteKey!, type: KeyPairType.x25519),
    );
    final bytes = await agreed.extractBytes();
    if (bytes.every((byte) => byte == 0)) throw DecryptionException();
    _mixKey(bytes);

    final keys = _hkdf(_chainingKey, sharedSecret, 3);
    _chainingKey = keys[0];
    _mixHash(keys[1]);
    _cipher = NoiseCipher(keys[2]);
  }

  void _mixHash(List<int> data) => _hash = _sha256([..._hash, ...data]);

  void _mixKey(List<int> input) {
    final keys = _hkdf(_chainingKey, input, 2);
    _chainingKey = keys[0];
    _cipher = NoiseCipher(keys[1]);
  }

  Future<Uint8List> _encryptAndHash(List<int> payload) async {
    final encrypted = await _cipher!.encrypt(payload, associated: _hash);
    _mixHash(encrypted);
    return encrypted;
  }

  Future<Uint8List> _decryptAndHash(Uint8List encrypted) async {
    final payload = await _cipher!.decrypt(encrypted, associated: _hash);
    _mixHash(encrypted);
    return payload;
  }
}

/// Encrypts a sequence of messages with one key. Both sides count messages, so
/// repeated, dropped or reordered messages are rejected too.
class NoiseCipher {
  NoiseCipher(List<int> key) : _key = SecretKey(key);

  static final _algorithm = Chacha20.poly1305Aead();
  static const _macLength = 16;

  final SecretKey _key;
  int _counter = 0;

  Future<Uint8List> encrypt(
    List<int> message, {
    List<int> associated = const [],
  }) async {
    final box = await _algorithm.encrypt(
      message,
      secretKey: _key,
      nonce: _nextNonce(),
      aad: associated,
    );
    return _concat([box.cipherText, box.mac.bytes]);
  }

  Future<Uint8List> decrypt(
    Uint8List message, {
    List<int> associated = const [],
  }) async {
    final textLength = message.length - _macLength;
    if (textLength < 0) throw DecryptionException();
    try {
      return Uint8List.fromList(
        await _algorithm.decrypt(
          SecretBox(
            Uint8List.sublistView(message, 0, textLength),
            nonce: _nextNonce(),
            mac: Mac(Uint8List.sublistView(message, textLength)),
          ),
          secretKey: _key,
          aad: associated,
        ),
      );
    } on SecretBoxAuthenticationError {
      throw DecryptionException();
    }
  }

  Uint8List _nextNonce() {
    final nonce = Uint8List(12);
    ByteData.sublistView(nonce).setUint64(4, _counter++, Endian.little);
    return nonce;
  }
}

Uint8List _sha256(List<int> data) =>
    Uint8List.fromList(hash.sha256.convert(data).bytes);

List<Uint8List> _hkdf(List<int> chainingKey, List<int> input, int count) {
  final secret = hash.Hmac(
    hash.sha256,
    hash.Hmac(hash.sha256, chainingKey).convert(input).bytes,
  );
  final outputs = <Uint8List>[];
  for (var i = 1; i <= count; i++) {
    final previous = outputs.isEmpty ? const <int>[] : outputs.last;
    outputs.add(Uint8List.fromList(secret.convert([...previous, i]).bytes));
  }
  return outputs;
}

Uint8List _concat(List<List<int>> parts) {
  final bytes = BytesBuilder(copy: false);
  parts.forEach(bytes.add);
  return bytes.takeBytes();
}
