import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'notes_controller.dart';
import 'sync/ble_link.dart';
import 'sync/sync_service.dart';

/// On iOS this also runs without a screen, when the system starts the app in
/// the background because the PC has something to send.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = (await getApplicationSupportDirectory()).path;
  final separator = Platform.pathSeparator;
  final registry = await DeviceRegistry.load(
    File('$support${separator}device.json'),
    deviceName: Platform.localHostname,
  );
  final repository = NoteRepository(
    FileNoteStore(Directory('$support${separator}notes')),
    deviceId: registry.deviceId,
  );
  await repository.load();
  final sync = SyncService(
    repository: repository,
    registry: registry,
    link: BleLink(),
  );
  await sync.start();
  runApp(EasilyNotedApp(controller: NotesController(repository), sync: sync));
}
