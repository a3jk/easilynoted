import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../device_registry.dart';
import '../ids.dart';
import '../sync/message_connection.dart';
import 'noise.dart';
import 'pairing_code.dart';

enum RefusalReason {
  /// The other device ended the connection normally.
  closed,
  notPairing,
  unknownDevice,
  wrongCode,
  incompatibleVersion,
}

/// The connection could not be secured.
class ConnectionRefused implements Exception {
  ConnectionRefused(this.reason);
  final RefusalReason reason;

  @override
  String toString() => 'ConnectionRefused: ${reason.name}';
}

/// An encrypted connection to a paired device, on top of any connection.
class SecureConnection implements MessageConnection {
  SecureConnection._(this._raw, this._incoming, this._send, this._receive);

  static const _protocolVersion = 1;
  static const _replyTimeout = Duration(seconds: 15);
  static const _saltLength = 16;
  static const _tagLength = 8;

  // Types of messages, as their first byte.
  static const _hello = 1, _reply = 2, _data = 3, _refused = 4;

  final MessageConnection _raw;
  final StreamIterator<Uint8List> _incoming;
  final NoiseCipher _send;
  final NoiseCipher _receive;
  Future<void> _lastSend = Future.value();
  bool _closed = false;

  /// Connects to whichever paired device is on the other end of [raw].
  static Future<(SecureConnection, PairedDevice)> connect(
    MessageConnection raw,
    DeviceRegistry registry,
  ) async {
    final peers = registry.peers;
    final (connection, index) = await _initiate(raw, [
      for (final peer in peers) peer.key,
    ]);
    return (connection, peers[index]);
  }

  /// Pairs with the device showing [code], and connects to it.
  static Future<(SecureConnection, PairedDevice)> pair(
    MessageConnection raw,
    DeviceRegistry registry,
    PairingCode code,
  ) async {
    final (connection, _) = await _initiate(raw, [code.secret], pairing: true);
    await connection._sendJson({
      'id': registry.deviceId,
      'name': registry.deviceName,
    });
    final answer = await connection._receiveJson();
    final peer = PairedDevice.fromJson(answer);
    if (peer.id == registry.deviceId) {
      throw const FormatException('This is the same device');
    }
    await registry.addPeer(peer);
    return (connection, peer);
  }

  /// Answers a device that opened [raw]. Pairing is refused unless [offer]
  /// returns an open offer.
  static Future<(SecureConnection, PairedDevice)> accept(
    MessageConnection raw,
    DeviceRegistry registry, {
    PairingOffer? Function()? offer,
  }) async {
    final incoming = StreamIterator(raw.messages);
    final hello = await _next(incoming);
    Never refuse(RefusalReason reason) {
      unawaited(raw.send(_refusal(reason)).catchError((_) {}));
      throw ConnectionRefused(reason);
    }

    if (hello.length < 2 || hello[0] != _hello) {
      throw const FormatException('Expected a hello');
    }
    if (hello[1] != _protocolVersion) {
      refuse(RefusalReason.incompatibleVersion);
    }
    if (hello.length < 4 + _saltLength) {
      throw const FormatException('Hello is too short');
    }
    final tagsStart = 4 + _saltLength;
    final headerLength = tagsStart + hello[3 + _saltLength] * _tagLength;
    if (hello.length < headerLength) {
      throw const FormatException('Hello is too short');
    }

    final List<int> secret;
    PairedDevice? peer;
    PairingOffer? openOffer;
    var tagIndex = 0;
    if (hello[2] == 1) {
      openOffer = offer?.call();
      if (openOffer == null || !openOffer.isOpen) {
        refuse(RefusalReason.notPairing);
      }
      secret = openOffer.code.secret;
    } else {
      final salt = hello.sublist(3, 3 + _saltLength);
      final tags = [
        for (var i = tagsStart; i < headerLength; i += _tagLength)
          hexEncode(hello.sublist(i, i + _tagLength)),
      ];
      for (final candidate in registry.peers) {
        tagIndex = tags.indexOf(hexEncode(_tag(candidate.key, salt)));
        if (tagIndex >= 0) {
          peer = candidate;
          break;
        }
      }
      if (peer == null) refuse(RefusalReason.unknownDevice);
      secret = peer.key;
    }

    final noise = await NoiseHandshake.start(
      initiator: false,
      prologue: Uint8List.sublistView(hello, 0, headerLength),
    );
    await noise.readHello(Uint8List.sublistView(hello, headerLength));
    await raw.send(
      Uint8List.fromList([_reply, tagIndex, ...await noise.writeReply(secret)]),
    );
    final ciphers = noise.finish();
    final connection = SecureConnection._(
      raw,
      incoming,
      ciphers.send,
      ciphers.receive,
    );

    if (peer == null) {
      // Being able to decrypt this proves that the other side knows the code.
      final introduction = await connection._receiveJson();
      final id = introduction['id'] as String;
      if (!isValidId(id) || id == registry.deviceId) {
        throw FormatException('Invalid device id', id);
      }
      if (!openOffer!.isOpen) refuse(RefusalReason.notPairing);
      openOffer.close();
      peer = PairedDevice(
        id: id,
        name: introduction['name'] as String,
        key: randomBytes(32),
      );
      await registry.addPeer(peer);
      await connection._sendJson(
        PairedDevice(
          id: registry.deviceId,
          name: registry.deviceName,
          key: peer.key,
        ).toJson(),
      );
    }
    return (connection, peer);
  }

  static Future<(SecureConnection, int)> _initiate(
    MessageConnection raw,
    List<List<int>> secrets, {
    bool pairing = false,
  }) async {
    final incoming = StreamIterator(raw.messages);
    final salt = randomBytes(_saltLength);
    // The tags let the other device find our shared key. They look random, so
    // nobody else can recognise this device by them.
    final header = Uint8List.fromList([
      _hello,
      _protocolVersion,
      pairing ? 1 : 0,
      ...salt,
      pairing ? 0 : secrets.length,
      if (!pairing)
        for (final secret in secrets) ..._tag(secret, salt),
    ]);
    final noise = await NoiseHandshake.start(initiator: true, prologue: header);
    await raw.send(
      Uint8List.fromList([...header, ...await noise.writeHello()]),
    );

    final reply = await _next(incoming).timeout(_replyTimeout);
    if (reply.length < 2 || reply[0] != _reply || reply[1] >= secrets.length) {
      throw const FormatException('Expected a reply');
    }
    try {
      await noise.readReply(Uint8List.sublistView(reply, 2), secrets[reply[1]]);
    } on DecryptionException {
      if (pairing) throw ConnectionRefused(RefusalReason.wrongCode);
      rethrow;
    }
    final ciphers = noise.finish();
    return (
      SecureConnection._(raw, incoming, ciphers.send, ciphers.receive),
      reply[1],
    );
  }

  static Uint8List _tag(List<int> key, List<int> salt) => Uint8List.fromList(
    Hmac(
      sha256,
      key,
    ).convert([...utf8.encode('hello'), ...salt]).bytes.sublist(0, _tagLength),
  );

  static Uint8List _refusal(RefusalReason reason) =>
      Uint8List.fromList([_refused, reason.index]);

  static Future<Uint8List> _next(StreamIterator<Uint8List> incoming) async {
    if (!await incoming.moveNext()) {
      throw ConnectionRefused(RefusalReason.closed);
    }
    final message = incoming.current;
    if (message.length == 2 && message[0] == _refused) {
      throw ConnectionRefused(
        RefusalReason.values.elementAtOrNull(message[1]) ??
            RefusalReason.closed,
      );
    }
    return message;
  }

  @override
  late final Stream<Uint8List> messages = _decrypted();

  Stream<Uint8List> _decrypted() async* {
    while (true) {
      final Uint8List message;
      try {
        message = await _receiveMessage();
      } on ConnectionRefused {
        return;
      }
      yield message;
    }
  }

  Future<Uint8List> _receiveMessage() async {
    final message = await _next(_incoming);
    if (message.isEmpty || message[0] != _data) {
      throw const FormatException('Expected encrypted data');
    }
    return _receive.decrypt(Uint8List.sublistView(message, 1));
  }

  @override
  Future<void> send(Uint8List message) {
    if (_closed) return Future.error(StateError('Connection closed'));
    // One at a time: messages must arrive in the order they were encrypted.
    final sent = _lastSend.then((_) async {
      final encrypted = await _send.encrypt(message);
      await _raw.send(Uint8List.fromList([_data, ...encrypted]));
    });
    _lastSend = sent.catchError((_) {});
    return sent;
  }

  Future<void> _sendJson(Map<String, dynamic> json) =>
      send(utf8.encode(jsonEncode(json)));

  Future<Map<String, dynamic>> _receiveJson() async {
    final message = await _receiveMessage().timeout(_replyTimeout);
    return jsonDecode(utf8.decode(message)) as Map<String, dynamic>;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    // Tells the other side right away, as some connections can't be dropped.
    unawaited(_raw.send(_refusal(RefusalReason.closed)).catchError((_) {}));
    await _raw.close();
  }
}
