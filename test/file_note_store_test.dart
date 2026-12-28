import 'dart:io';

import 'package:easilynoted/file_note_store.dart';
import 'package:easilynoted/note.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory directory;
  late FileNoteStore store;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('easilynoted_test');
    store = FileNoteStore(directory);
  });
  tearDown(() => directory.delete(recursive: true));

  test('notes survive a round trip, and the last save wins', () async {
    final note = Note.create();
    await Future.wait([
      store.save(note.edited(text: 'first')),
      store.save(note.edited(text: 'Åäö 🎉\nsecond')),
    ]);
    final loaded = await FileNoteStore(directory).load();
    expect(loaded.single.text, 'Åäö 🎉\nsecond');
    expect(loaded.single.createdAt, note.createdAt);
  });

  test('a damaged file does not hide other notes', () async {
    await store.save(Note.create().edited(text: 'fine'));
    final damaged = File('${directory.path}/damaged.json');
    await damaged.writeAsString('{oops');
    expect((await store.load()).single.text, 'fine');
    expect(damaged.existsSync(), isTrue);
  });

  test('ids that could escape the folder are rejected', () {
    final now = DateTime.now().toUtc();
    final note = Note(id: '../x', text: '', createdAt: now, modifiedAt: now);
    expect(() => store.save(note), throwsArgumentError);
  });
}
