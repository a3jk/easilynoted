import 'dart:io';
import 'dart:typed_data';

import 'package:easilynoted/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_core/notes_core.dart';

import 'fake_bluetooth.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late FakeBluetooth bluetooth;
  late SyncService pc, phone;

  Future<SyncService> device(String name) async {
    final registry = await DeviceRegistry.load(
      File('${directory.path}/$name.json'),
      deviceName: name,
    );
    final repository = NoteRepository(
      FileNoteStore(Directory('${directory.path}/$name')),
      deviceId: registry.deviceId,
    );
    await repository.load();
    final sync = SyncService(
      repository: repository,
      registry: registry,
      link: name == 'PC' ? bluetooth.pcLink : bluetooth.phoneLink,
    );
    await sync.start();
    return sync;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('easilynoted_test');
    bluetooth = FakeBluetooth();
    pc = await device('PC');
    phone = await device('Phone');
  });
  tearDown(() async {
    await pc.link.stop();
    await phone.link.stop();
    pc.cancelOffer();
    await pc.repository.flush();
    await phone.repository.flush();
    await directory.delete(recursive: true);
  });

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 300 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(condition(), isTrue);
  }

  Future<void> pairDevices() async {
    await pc.offerPairing();
    await phone.pair(pc.offeredCode!);
  }

  Set<String> textsOn(SyncService sync) =>
      sync.repository.notes.map((note) => note.text).toSet();

  Future<Note> write(SyncService sync, String text) async {
    final note = sync.repository.create();
    sync.repository.edit(note.id, text);
    await sync.repository.settle();
    return note;
  }

  test('Bluetooth stays off until there is someone to pair with', () async {
    expect(pc.link.isRunning, isFalse);
    expect(phone.link.isRunning, isFalse);
    await pc.offerPairing();
    expect(pc.link.isRunning, isTrue);
    pc.cancelOffer();
    await pumpEventQueue();
    expect(pc.link.isRunning, isFalse);
  });

  test('pairing brings over existing notes, then new edits', () async {
    final long = 'Long note ${'åäö ' * 2000}';
    await write(pc, long);
    await write(phone, 'From phone');
    await pairDevices();
    await until(() => textsOn(phone).length == 2 && textsOn(pc).length == 2);
    expect(textsOn(phone), {long, 'From phone'});
    expect(pc.offeredCode, isNull);

    final note = await write(pc, 'New on PC');
    await until(() => textsOn(phone).contains('New on PC'));
    phone.repository.edit(note.id, 'Edited on phone');
    await phone.finish();
    expect(textsOn(pc), contains('Edited on phone'));
    expect(phone.statusOf(phone.devices.single).inSync, isTrue);
  });

  test('edits made out of range arrive on return', () async {
    await pairDevices();
    await until(() => phone.statusOf(phone.devices.single).inSync);
    bluetooth.inRange = false;
    await until(() => !pc.statusOf(pc.devices.single).connected);
    await write(pc, 'While away');
    bluetooth.inRange = true;
    await until(() => textsOn(phone).contains('While away'));
  });

  test('a wrong code is reported, and the right one still works', () async {
    await pc.offerPairing();
    await expectLater(
      phone.pair(PairingCode.generate()),
      throwsA(
        isA<ConnectionRefused>().having(
          (e) => e.reason,
          'reason',
          RefusalReason.wrongCode,
        ),
      ),
    );
    expect(phone.devices, isEmpty);
    await phone.pair(pc.offeredCode!);
    expect(phone.devices.single.name, 'PC');
  });

  test('a removed phone gets no more notes and is told so', () async {
    await pairDevices();
    await until(() => phone.statusOf(phone.devices.single).inSync);
    // A second paired device keeps Bluetooth on.
    await pc.registry.addPeer(
      PairedDevice(id: 'e' * 32, name: 'Other', key: Uint8List(32)),
    );
    await pc.forget(pc.devices.firstWhere((d) => d.name == 'Phone'));
    await until(() => phone.wasRemovedElsewhere);
    await write(pc, 'Not for you');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(textsOn(phone), isEmpty);

    // Pairing again works right away, without waiting for a retry.
    await pairDevices();
    await until(() => textsOn(phone).contains('Not for you'));
    expect(phone.wasRemovedElsewhere, isFalse);
  });
}
