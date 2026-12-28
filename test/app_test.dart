import 'dart:async';
import 'dart:io';

import 'package:easilynoted/app.dart';
import 'package:easilynoted/notes_controller.dart';
import 'package:easilynoted/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';

import 'fake_bluetooth.dart';

class MemoryStore implements NoteStore {
  final saved = <String, Note>{};
  bool failing = false;
  Completer<void>? gate;

  @override
  Future<List<Note>> load() async => saved.values.toList();

  @override
  Future<void> save(Note note) async {
    await gate?.future;
    if (failing) throw Exception('disk full');
    saved[note.id] = note;
  }
}

void main() {
  late MemoryStore store;
  late NotesController controller;
  late Directory directory;
  late SyncService sync;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    store = MemoryStore();
    controller = NotesController(NoteRepository(store, deviceId: 'a' * 32));
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('easilynoted_test');
    sync = SyncService(
      repository: controller.repository,
      registry: await DeviceRegistry.load(
        File('${directory.path}/device.json'),
        deviceName: 'Test',
      ),
      link: FakeBluetooth().phoneLink,
    );
  });
  tearDown(() => directory.delete(recursive: true));

  Future<void> start(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(EasilyNotedApp(controller: controller, sync: sync));
  }

  const phone = Size(390, 844);
  const desktop = Size(1200, 800);
  final editor = find.widgetWithText(TextField, 'Start writing');

  testWidgets('phone: write a note, go back, reopen it', (tester) async {
    await start(tester, phone);
    await tester.tap(find.byTooltip('New note'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, 'Groceries\nMilk');
    await tester.tap(find.byTooltip('Back to notes'));
    await tester.pumpAndSettle();
    expect(find.text('Groceries'), findsOneWidget);
    expect(store.saved.values.single.text, 'Groceries\nMilk');
    await tester.tap(find.text('Groceries'));
    await tester.pumpAndSettle();
    expect(find.text('Groceries\nMilk'), findsOneWidget);
  });

  testWidgets('desktop: switching notes keeps their text apart', (
    tester,
  ) async {
    await start(tester, desktop);
    for (final text in ['One', 'Two']) {
      await tester.tap(find.byTooltip('New note'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, text);
      await tester.pump(NoteRepository.saveDelay);
    }
    await tester.tap(find.widgetWithText(ListTile, 'One'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'One changed');
    await tester.pump(NoteRepository.saveDelay);
    await controller.settle();
    expect(
      store.saved.values.map((n) => n.text),
      unorderedEquals(['One changed', 'Two']),
    );
  });

  testWidgets('deleting keeps a marker, and undo restores', (tester) async {
    await start(tester, desktop);
    final note = controller.create();
    controller.edit(note.id, 'Keep me');
    await controller.flush();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListTile), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(find.text('Keep me'), findsNothing);
    expect(store.saved[note.id]!.deleted, isTrue);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Keep me'), findsOneWidget);
    expect(store.saved[note.id]!.deleted, isFalse);
  });

  testWidgets('search filters the list', (tester) async {
    await start(tester, phone);
    for (final text in ['Apples', 'Pears']) {
      controller.edit(controller.create().id, text);
    }
    await controller.settle();
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'app');
    await tester.pump();
    expect(find.text('Apples'), findsOneWidget);
    expect(find.text('Pears'), findsNothing);
  });

  test('blank new notes are never stored', () async {
    final note = controller.create();
    await controller.finishEditing(note.id);
    expect(controller.notes, isEmpty);
    expect(store.saved, isEmpty);
  });

  test('a failed save is reported and can be retried', () async {
    final note = controller.create();
    store.failing = true;
    controller.edit(note.id, 'Important');
    await controller.flush();
    expect(controller.saveError, isNotNull);
    store.failing = false;
    await controller.flush();
    expect(controller.saveError, isNull);
    expect(store.saved[note.id]!.text, 'Important');
  });

  test('flush waits for a save that is already running', () async {
    final gate = store.gate = Completer<void>();
    controller.edit(controller.create().id, 'Last words');
    unawaited(controller.flush());
    await pumpEventQueue();
    var finished = false;
    final second = controller.flush().then((_) => finished = true);
    await pumpEventQueue();
    expect(finished, isFalse);
    gate.complete();
    await second;
    expect(store.saved.values.single.text, 'Last words');
  });

  testWidgets('an open note follows changes from another device', (
    tester,
  ) async {
    await start(tester, desktop);
    final note = controller.create();
    controller.edit(note.id, 'From here');
    await controller.settle();
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'From here'));
    await tester.pumpAndSettle();

    final theirs = controller[note.id]!.edited(
      deviceId: 'b' * 32,
      text: 'From there',
    );
    controller.repository.applyRemote(theirs);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'From there'), findsOneWidget);

    controller.repository.applyRemote(
      theirs.edited(deviceId: 'b' * 32, text: '', deleted: true),
    );
    await tester.pumpAndSettle();
    expect(find.text('No note selected'), findsOneWidget);
    await controller.flush();
  });

  testWidgets('the phone checks a code before using Bluetooth', (tester) async {
    await start(tester, phone);
    await tester.tap(find.byTooltip('Devices'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Pair'));
    await tester.pump();
    expect(find.text('The code has 16 letters and digits.'), findsOneWidget);
    expect(sync.link.isRunning, isFalse);
  });
}
