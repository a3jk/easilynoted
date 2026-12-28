import 'dart:io';

import 'package:notes_core/notes_core.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late FileNoteStore store;
  final device = 'a' * 32;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('notes_core_test');
    store = FileNoteStore(directory);
  });
  tearDown(() => directory.delete(recursive: true));

  test('notes survive a round trip, and the last save wins', () async {
    final note = Note.create();
    final first = note.edited(deviceId: device, text: 'first');
    final second = first.edited(deviceId: device, text: 'Åäö 🎉\nsecond');
    await Future.wait([store.save(first), store.save(second)]);
    final loaded = await FileNoteStore(directory).load();
    expect(loaded.single.toJson(), second.toJson());
  });

  test('notes from before sync existed can still be read', () async {
    final id = 'c' * 32;
    await File('${directory.path}/$id.json').writeAsString(
      '{"id":"$id","text":"Old","createdAt":"2026-12-28T09:00:00.000Z",'
      '"modifiedAt":"2026-12-28T09:00:00.000Z","deleted":false}',
    );
    final repository = NoteRepository(store, deviceId: device);
    await repository.load();
    expect(repository.notes.single.text, 'Old');
    expect(repository.notes.single.version, {device: 1});
  });

  test('a damaged file does not hide other notes', () async {
    await store.save(Note.create().edited(deviceId: device, text: 'fine'));
    final damaged = File('${directory.path}/damaged.json');
    await damaged.writeAsString('{oops');
    expect((await store.load()).single.text, 'fine');
    expect(damaged.existsSync(), isTrue);
  });

  test('ids that could escape the folder are rejected', () {
    final now = DateTime.now().toUtc();
    final note = Note(id: '../x', text: '', createdAt: now, modifiedAt: now);
    expect(() => store.save(note), throwsArgumentError);
    expect(() => Note.fromJson(note.toJson()), throwsFormatException);
  });

  test('the device keeps its id', () async {
    final file = File('${directory.path}/device.json');
    final first = await DeviceRegistry.load(file, deviceName: 'PC');
    expect(
      (await DeviceRegistry.load(file, deviceName: 'PC')).deviceId,
      first.deviceId,
    );
  });
}
