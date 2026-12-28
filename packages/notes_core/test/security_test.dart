import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:notes_core/notes_core.dart';
import 'package:notes_core/src/ids.dart';
import 'package:notes_core/src/security/noise.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('the handshake matches the published Noise test vector', () async {
    // From https://github.com/haskell-cryptography/cacophony
    final vector = jsonDecode(
      await File('test/data/noise_nnpsk2_vector.json').readAsString(),
    );
    Uint8List hex(dynamic value) => hexDecode(value as String);
    final messages = vector['messages'] as List;
    final psk = hex(vector['init_psks'][0]);
    final phone = await NoiseHandshake.start(
      initiator: true,
      prologue: hex(vector['init_prologue']),
      ephemeralSeed: hex(vector['init_ephemeral']),
    );
    final pc = await NoiseHandshake.start(
      initiator: false,
      prologue: hex(vector['resp_prologue']),
      ephemeralSeed: hex(vector['resp_ephemeral']),
    );

    final hello = await phone.writeHello(hex(messages[0]['payload']));
    expect(hexEncode(hello), messages[0]['ciphertext']);
    expect(hexEncode(await pc.readHello(hello)), messages[0]['payload']);
    final reply = await pc.writeReply(psk, hex(messages[1]['payload']));
    expect(hexEncode(reply), messages[1]['ciphertext']);
    expect(
      hexEncode(await phone.readReply(reply, psk)),
      messages[1]['payload'],
    );

    final phoneCiphers = phone.finish(), pcCiphers = pc.finish();
    expect(messages.length, greaterThan(4));
    for (var i = 2; i < messages.length; i++) {
      final (from, to) = i.isEven
          ? (phoneCiphers, pcCiphers)
          : (pcCiphers, phoneCiphers);
      final encrypted = await from.send.encrypt(hex(messages[i]['payload']));
      expect(hexEncode(encrypted), messages[i]['ciphertext']);
      expect(
        hexEncode(await to.receive.decrypt(encrypted)),
        messages[i]['payload'],
      );
    }
  });

  test('codes are forgiving about how they are typed', () {
    final code = PairingCode.generate();
    expect('$code', matches(RegExp(r'^([0-9A-HJKMNP-TV-Z]{4}-?){4}$')));
    final typed = '$code'.toLowerCase().replaceAll('-', ' ');
    expect(PairingCode.tryParse(typed)!.secret, code.secret);
    expect(
      '${PairingCode.tryParse('oil0-0000-0000-0000')}',
      '0110-0000-0000-0000',
    );
    expect(PairingCode.tryParse('123456'), isNull);
    expect(PairingCode.tryParse('UUUU-0000-0000-0000'), isNull);
  });

  group('connecting', () {
    late Directory directory;
    late DeviceRegistry pc, phone;

    Future<DeviceRegistry> registry(String name) => DeviceRegistry.load(
      File('${directory.path}/$name.json'),
      deviceName: name,
    );

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('notes_core_test');
      pc = await registry('pc');
      phone = await registry('phone');
    });
    tearDown(() => directory.delete(recursive: true));

    Future<(SecureConnection, SecureConnection)> pairDevices({
      FakeConnection? phoneEnd,
      FakeConnection? pcEnd,
    }) async {
      if (phoneEnd == null) (phoneEnd, pcEnd) = FakeConnection.pair();
      final offer = PairingOffer();
      final accepted = SecureConnection.accept(pcEnd!, pc, offer: () => offer);
      final (onPhone, _) = await SecureConnection.pair(
        phoneEnd,
        phone,
        PairingCode.tryParse('${offer.code}')!,
      );
      final (onPc, _) = await accepted;
      expect(offer.isOpen, isFalse);
      return (onPhone, onPc);
    }

    test(
      'paired devices reconnect without a code, also after restart',
      () async {
        await pairDevices();
        pc = await registry('pc');
        phone = await registry('phone');
        expect(pc.peers.single.name, 'phone');
        expect(phone.peers.single.name, 'pc');

        final (phoneEnd, pcEnd) = FakeConnection.pair();
        final accepted = SecureConnection.accept(pcEnd, pc);
        final (_, seenByPhone) = await SecureConnection.connect(
          phoneEnd,
          phone,
        );
        final (_, seenByPc) = await accepted;
        expect(seenByPhone.id, pc.deviceId);
        expect(seenByPc.id, phone.deviceId);
      },
    );

    test('the right device is recognised among several', () async {
      await pairDevices();
      final pi = await registry('pi');
      final offer = PairingOffer();
      var (phoneEnd, piEnd) = FakeConnection.pair();
      var accepted = SecureConnection.accept(piEnd, pi, offer: () => offer);
      await SecureConnection.pair(phoneEnd, phone, offer.code);
      await accepted;

      (phoneEnd, piEnd) = FakeConnection.pair();
      accepted = SecureConnection.accept(piEnd, pi);
      final (_, peer) = await SecureConnection.connect(phoneEnd, phone);
      expect(peer.name, 'pi');
      await accepted;
    });

    test('notes sync, and never cross the connection readable', () async {
      final (phoneEnd, pcEnd) = FakeConnection.pair();
      final (onPhone, onPc) = await pairDevices(
        phoneEnd: phoneEnd,
        pcEnd: pcEnd,
      );
      final pcNotes = NoteRepository(MemoryStore(), deviceId: pc.deviceId);
      final phoneNotes = NoteRepository(
        MemoryStore(),
        deviceId: phone.deviceId,
      );
      pcNotes.edit(pcNotes.create().id, 'Top secret');
      SyncHub(pcNotes).add(onPc, peerId: phone.deviceId, startsSync: false);
      final session = SyncHub(phoneNotes)
          .add(onPhone, peerId: pc.deviceId, startsSync: true);
      await _until(() => session.inSync && phoneNotes.notes.isNotEmpty);
      expect(phoneNotes.notes.single.text, 'Top secret');
      for (final message in [...pcEnd.sent, ...phoneEnd.sent]) {
        final readable = latin1.decode(message);
        expect(readable, isNot(contains('secret')));
        expect(readable, isNot(contains(pc.deviceId)));
      }
      pcNotes.dispose();
      phoneNotes.dispose();
    });

    test('a wrong code pairs nothing', () async {
      final (phoneEnd, pcEnd) = FakeConnection.pair();
      final offer = PairingOffer();
      final accepted = expectLater(
        SecureConnection.accept(pcEnd, pc, offer: () => offer),
        throwsA(isA<ConnectionRefused>()),
      );
      await expectLater(
        SecureConnection.pair(phoneEnd, phone, PairingCode.generate()),
        throwsA(_refused(RefusalReason.wrongCode)),
      );
      await phoneEnd.close();
      await accepted;
      expect(pc.peers, isEmpty);
      expect(phone.peers, isEmpty);
      expect(offer.isOpen, isTrue);
    });

    test('pairing is refused unless it was offered', () async {
      final expired = PairingOffer(validFor: Duration.zero);
      for (final offer in [null, expired]) {
        final (phoneEnd, pcEnd) = FakeConnection.pair();
        final accepted = expectLater(
          SecureConnection.accept(pcEnd, pc, offer: () => offer),
          throwsA(_refused(RefusalReason.notPairing)),
        );
        await expectLater(
          SecureConnection.pair(phoneEnd, phone, expired.code),
          throwsA(_refused(RefusalReason.notPairing)),
        );
        await accepted;
      }
    });

    test('a removed device can no longer connect', () async {
      await pairDevices();
      await pc.removePeer(phone.deviceId);
      final (phoneEnd, pcEnd) = FakeConnection.pair();
      final accepted = expectLater(
        SecureConnection.accept(pcEnd, pc),
        throwsA(_refused(RefusalReason.unknownDevice)),
      );
      await expectLater(
        SecureConnection.connect(phoneEnd, phone),
        throwsA(_refused(RefusalReason.unknownDevice)),
      );
      await accepted;
    });

    test('altered and repeated messages are rejected', () async {
      for (final alter in [true, false]) {
        final (phoneEnd, pcEnd) = FakeConnection.pair();
        final (onPhone, onPc) = await pairDevices(
          phoneEnd: phoneEnd,
          pcEnd: pcEnd,
        );
        final received = StreamIterator(onPc.messages);
        await onPhone.send(utf8.encode('Hello'));
        expect(await received.moveNext(), isTrue);
        final again = Uint8List.fromList(phoneEnd.sent.last);
        if (alter) again.last ^= 1;
        await phoneEnd.send(again);
        await expectLater(
          received.moveNext(),
          throwsA(isA<DecryptionException>()),
        );
      }
    });
  });
}

Matcher _refused(RefusalReason reason) =>
    isA<ConnectionRefused>().having((e) => e.reason, 'reason', reason);

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
}
