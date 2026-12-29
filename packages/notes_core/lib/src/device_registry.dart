import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'file_note_store.dart';
import 'ids.dart';

/// Another device that this one may sync with.
class PairedDevice {
  PairedDevice({required this.id, required this.name, required this.key});

  factory PairedDevice.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String;
    final key = base64Decode(json['key'] as String);
    if (!isValidId(id) || key.length != 32) {
      throw const FormatException('Invalid paired device');
    }
    return PairedDevice(id: id, name: json['name'] as String, key: key);
  }

  final String id;
  final String name;

  /// Known only to these two devices.
  final Uint8List key;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'key': base64Encode(key),
  };
}

/// What this device knows about itself and the devices it is paired with.
///
/// The keys are stored next to the notes and are protected the same way: by
/// the user's account on the PC, and by the app's sandbox on the phone.
class DeviceRegistry {
  DeviceRegistry._(this._file, this.deviceId, this.deviceName, this._peers);

  /// Loads the registry from [file], creating it on first use.
  static Future<DeviceRegistry> load(
    File file, {
    required String deviceName,
  }) async {
    if (await file.exists()) {
      try {
        final json =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final id = json['id'] as String;
        if (!isValidId(id)) throw const FormatException('Invalid device id');
        return DeviceRegistry._(file, id, deviceName, [
          for (final peer in json['peers'] as List? ?? const [])
            PairedDevice.fromJson(peer as Map<String, dynamic>),
        ]);
      } catch (error) {
        stderr.writeln('Unreadable ${file.path}: $error');
        await file.rename('${file.path}.damaged');
      }
    }
    await file.parent.create(recursive: true);
    final registry = DeviceRegistry._(file, newId(), deviceName, []);
    await registry._save();
    return registry;
  }

  final File _file;

  /// Tells this device's edits apart from those made on other devices.
  final String deviceId;
  final String deviceName;
  List<PairedDevice> _peers;
  Future<void> _lastSave = Future.value();

  List<PairedDevice> get peers => List.unmodifiable(_peers);

  /// Adds [peer], replacing an earlier pairing with the same device.
  Future<void> addPeer(PairedDevice peer) {
    _peers = [..._peers.where((p) => p.id != peer.id), peer];
    return _save();
  }

  Future<void> removePeer(String id) {
    _peers = _peers.where((peer) => peer.id != id).toList();
    return _save();
  }

  Future<void> _save() {
    final save = _lastSave.then(
      (_) => writeFileSafely(
        _file,
        jsonEncode({
          'id': deviceId,
          'peers': [for (final peer in _peers) peer.toJson()],
        }),
      ),
    );
    _lastSave = save.catchError((_) {});
    return save;
  }
}
