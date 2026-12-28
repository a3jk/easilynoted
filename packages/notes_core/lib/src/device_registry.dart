import 'dart:convert';
import 'dart:io';

import 'file_note_store.dart';
import 'ids.dart';

/// What this device knows about itself.
class DeviceRegistry {
  DeviceRegistry._(this.deviceId);

  /// Loads the registry from [file], creating it on first use.
  static Future<DeviceRegistry> load(File file) async {
    if (await file.exists()) {
      try {
        final json = jsonDecode(await file.readAsString());
        final id = (json as Map<String, dynamic>)['id'] as String;
        if (isValidId(id)) return DeviceRegistry._(id);
      } catch (error) {
        stderr.writeln('Unreadable ${file.path}: $error');
      }
      await file.rename('${file.path}.damaged');
    }
    await file.parent.create(recursive: true);
    final registry = DeviceRegistry._(newId());
    await writeFileSafely(file, jsonEncode({'id': registry.deviceId}));
    return registry;
  }

  /// Tells this device's edits apart from those made on other devices.
  final String deviceId;
}
