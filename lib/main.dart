import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'file_note_store.dart';
import 'notes_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final controller = NotesController(
    FileNoteStore(Directory('${support.path}${Platform.pathSeparator}notes')),
  );
  await controller.load();
  runApp(EasilyNotedApp(controller: controller));
}
