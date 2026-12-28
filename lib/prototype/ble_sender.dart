import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ble_message.dart';

/// PC side of the Bluetooth test. Holds each message until the phone confirms
/// it, so messages written while the phone is away arrive when it returns.
class BleSender extends ChangeNotifier {
  BleSender() {
    _channel.setMethodCallHandler(_onNativeEvent);
  }

  /// Lives as long as the app, so leaving the test screen doesn't stop it.
  static final instance = BleSender();

  static const _channel = MethodChannel('easilynoted/ble');
  static const retryInterval = Duration(seconds: 30);
  static const autoSendInterval = Duration(minutes: 15);

  final _pending = <int, BleMessage>{};
  final delivered = <({BleMessage message, DateTime confirmedAt})>[];
  Timer? _retryTimer;
  Timer? _autoTimer;
  int _lastId = 0;

  String status = 'Not started';
  String? error;
  int phones = 0;

  List<BleMessage> get pending => _pending.values.toList();
  bool get autoSend => _autoTimer != null;

  Future<void> start() async {
    if (_retryTimer != null) return;
    _retryTimer = Timer.periodic(retryInterval, (_) {
      // Advertising stops when Bluetooth is turned off or the PC sleeps.
      if (status != 'Started') {
        _channel.invokeMethod<void>('start');
      } else {
        _sendPending();
      }
    });
    await _channel.invokeMethod<void>('start');
  }

  void send(String text) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _lastId = now > _lastId ? now : _lastId + 1;
    final message = BleMessage(_lastId, text);
    _pending[message.id] = message;
    notifyListeners();
    if (phones > 0) _notify(message);
  }

  set autoSend(bool on) {
    _autoTimer?.cancel();
    _autoTimer = on
        ? Timer.periodic(autoSendInterval, (_) => send('Automatic test'))
        : null;
    notifyListeners();
  }

  void _sendPending() {
    if (phones > 0) pending.forEach(_notify);
  }

  void _notify(BleMessage message) =>
      _channel.invokeMethod<void>('send', message.encode());

  Future<void> _onNativeEvent(MethodCall call) async {
    switch (call.method) {
      case 'status':
        status = call.arguments as String;
        if (status == 'Started') error = null;
      case 'error':
        error = call.arguments as String;
      case 'subscribers':
        phones = call.arguments as int;
        _sendPending();
      case 'ack':
        final id = BleMessage.decodeAck(call.arguments as Uint8List);
        final message = _pending.remove(id);
        if (message != null) {
          delivered.insert(0, (message: message, confirmedAt: DateTime.now()));
        }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _autoTimer?.cancel();
    super.dispose();
  }
}
