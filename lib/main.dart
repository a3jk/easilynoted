import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'notes_controller.dart';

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
  runApp(EasilyNotedApp(controller: NotesController(repository)));
}
