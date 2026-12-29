import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:notes_core/notes_core.dart';
import 'package:test/test.dart';

import 'support.dart';

class Device {
  Device(String letter) : store = MemoryStore(), id = letter * 32 {
    notes = NoteRepository(store, deviceId: id);
    hub = SyncHub(notes);
  }

  final MemoryStore store;
  final String id;
  late final NoteRepository notes;
  late final SyncHub hub;

  Future<Note> write(String text) async {
    final note = notes.create();
    notes.edit(note.id, text);
    await notes.settle();
    return notes[note.id]!;
  }

  Set<String> get texts => notes.notes.map((note) => note.text).toSet();
}

Future<FakeConnection> connect(Device a, Device b) async {
  final (toB, toA) = FakeConnection.pair();
  a.hub.add(toB, peerId: b.id, startsSync: true);
  b.hub.add(toA, peerId: a.id, startsSync: false);
  await settled([a, b]);
  return toB;
}

Future<void> settled(List<Device> devices) async {
  await pumpEventQueue(times: 200);
  for (final device in devices) {
    expect(device.hub.sessions.every((s) => s.inSync), isTrue);
  }
}

void main() {
  late Device pc, phone, pi;
  setUp(() {
    pc = Device('a');
    phone = Device('b');
    pi = Device('c');
  });

  test('connecting exchanges what each side is missing', () async {
    await pc.write('From PC');
    await phone.write('From phone');
    await connect(phone, pc);
    expect(pc.texts, {'From PC', 'From phone'});
    expect(phone.texts, pc.texts);
    expect(phone.store.saved, hasLength(2));
  });

  test('edits and deletions are sent while connected', () async {
    await connect(phone, pc);
    final note = await pc.write('Draft');
    await settled([pc, phone]);
    expect(phone.texts, {'Draft'});

    phone.notes.edit(note.id, 'Changed on phone');
    await phone.notes.settle();
    await settled([pc, phone]);
    expect(pc.texts, {'Changed on phone'});

    await pc.notes.delete(note.id);
    await settled([pc, phone]);
    expect(phone.texts, isEmpty);
  });

  test('typing is sent once, after the pause', () async {
    final connection = await connect(pc, phone);
    connection.sent.clear();
    final note = pc.notes.create();
    pc.notes.edit(note.id, 'H');
    pc.notes.edit(note.id, 'Hi');
    await Future<void>.delayed(const Duration(milliseconds: 4500));
    expect(phone.texts, isEmpty);
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(phone.texts, {'Hi'});
    expect(connection.sent.where((m) => m[0] == 4), hasLength(1));
  });

  test('an always-on device delivers after the author went offline', () async {
    final link = await connect(pc, pi);
    await pc.write('Written on PC');
    await settled([pc, pi]);
    await link.close();
    await pumpEventQueue();
    expect(pc.hub.sessions, isEmpty);

    await connect(phone, pi);
    expect(phone.texts, {'Written on PC'});
  });

  test('an always-on device passes edits on immediately', () async {
    await connect(pc, pi);
    await connect(phone, pi);
    await pc.write('Hello');
    await settled([pc, pi, phone]);
    expect(phone.texts, {'Hello'});
  });

  test('editing on both sides keeps both texts, on both sides', () async {
    final note = await pc.write('Original');
    final link = await connect(phone, pc);
    await link.close();
    pc.notes.edit(note.id, 'PC version');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    phone.notes.edit(note.id, 'Phone version');

    await connect(phone, pc);
    expect(pc.texts, {'PC version', 'Phone version'});
    expect(phone.texts, pc.texts);
    for (final device in [pc, phone]) {
      expect(device.notes[note.id]!.text, 'Phone version');
      expect(
        device.notes.notes.singleWhere((n) => n.conflictCopy).text,
        'PC version',
      );
    }
  });

  test('an edit survives a deletion elsewhere', () async {
    final note = await pc.write('Original');
    final link = await connect(phone, pc);
    await link.close();
    phone.notes.edit(note.id, 'Still needed');
    await pc.notes.delete(note.id);
    await connect(phone, pc);
    expect(pc.texts, {'Still needed'});
    expect(phone.texts, {'Still needed'});
  });

  test('arrival is confirmed only once saved', () async {
    await connect(phone, pc);
    final gate = phone.store.gate = Completer<void>();
    await pc.write('Precious');
    await pumpEventQueue();
    expect(pc.hub.sessions.single.inSync, isFalse);
    gate.complete();
    await settled([pc, phone]);
  });

  test('nonsense ends the session without harming notes', () async {
    await pc.write('Safe');
    final (ours, theirs) = FakeConnection.pair();
    final session = pc.hub.add(ours, peerId: 'x', startsSync: false);
    await theirs.send(Uint8List.fromList([4, 1, 2, 3]));
    await session.done;
    expect(session.error, isA<SyncProtocolException>());
    expect(pc.texts, {'Safe'});
  });

  test('random edits in any order always end up the same', () async {
    for (var seed = 0; seed < 150; seed++) {
      final random = Random(seed);
      final devices = [for (final l in 'abcd'.split('')) Device(l)];
      final first = await devices[0].write('start');
      for (final device in devices.skip(1)) {
        device.notes.applyRemote(first);
      }
      for (var step = 0; step < 40; step++) {
        final device = devices[random.nextInt(4)];
        final all = device.notes.syncable.toList();
        final note = all[random.nextInt(all.length)];
        switch (random.nextInt(8)) {
          case 0:
            await device.notes.delete(note.id);
          case 1 when note.deleted:
            await device.notes.restore(note);
          case 2 || 3:
            device.notes.edit(note.id, 'seed $seed step $step');
          default:
            devices[random.nextInt(4)].notes.applyRemote(note);
        }
      }
      // Pass everything around until nothing changes anymore.
      var changed = true;
      for (var round = 0; changed; round++) {
        expect(round, lessThan(20), reason: 'seed $seed never settles');
        changed = false;
        for (final from in devices) {
          for (final to in devices) {
            for (final note in from.notes.syncable.toList()) {
              if (to.notes.applyRemote(note).isNotEmpty) changed = true;
            }
          }
        }
      }
      for (final device in devices) {
        expect(
          device.notes.rootDigest,
          devices[0].notes.rootDigest,
          reason: 'seed $seed',
        );
        device.notes.dispose();
      }
    }
  });
}
