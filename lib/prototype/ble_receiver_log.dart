import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Something that happened on the phone, recorded by BleReceiver.swift.
class BleLogEntry {
  BleLogEntry.fromJson(Map<String, dynamic> json)
    : at = DateTime.fromMillisecondsSinceEpoch(json['at'] as int),
      sentAt = json['sentAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(json['sentAt'] as int),
      text = json['text'] as String,
      appState = json['state'] as String;

  final DateTime at;

  /// Only set for messages, not for events such as connecting.
  final DateTime? sentAt;
  final String text;

  /// Whether the app was active, inactive or in the background.
  final String appState;
}

/// Phone side of the Bluetooth test. The receiving is done in Swift, because
/// Flutter may not be running when iOS wakes the app.
class BleReceiverLog extends ChangeNotifier {
  BleReceiverLog() {
    _channel.setMethodCallHandler((_) => refresh());
  }

  static final instance = BleReceiverLog();
  static const _channel = MethodChannel('easilynoted/ble');

  /// Newest first.
  List<BleLogEntry> entries = [];

  Future<void> start() async {
    await _channel.invokeMethod<void>('start');
    await refresh();
  }

  Future<void> clear() async {
    await _channel.invokeMethod<void>('clear');
    await refresh();
  }

  Future<void> refresh() async {
    final log = await _channel.invokeMethod<String>('log') ?? '';
    entries = [
      for (final line in const LineSplitter().convert(log).reversed)
        BleLogEntry.fromJson(jsonDecode(line) as Map<String, dynamic>),
    ];
    notifyListeners();
  }
}
