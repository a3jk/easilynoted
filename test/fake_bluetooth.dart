import 'package:easilynoted/sync/ble_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the native code of a PC and a phone that are near each other.
class FakeBluetooth {
  FakeBluetooth() {
    _handle(_pc, _phone);
    _handle(_phone, _pc);
  }

  static const _pc = MethodChannel('test/pc');
  static const _phone = MethodChannel('test/phone');
  static const _packetSize = 60;

  final pcLink = BleLink(isHost: true, channel: _pc);
  final phoneLink = BleLink(isHost: false, channel: _phone);

  final _running = <MethodChannel>{};
  bool _inRange = true;
  bool _connected = false;
  int packets = 0;

  set inRange(bool value) {
    _inRange = value;
    _update();
  }

  void _handle(MethodChannel from, MethodChannel to) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(from, (call) async {
          switch (call.method) {
            case 'start':
              _running.add(from);
              _update();
            case 'stop':
              _running.remove(from);
              _update();
            case 'disconnect' when from == _phone && _connected:
              _setConnected(false);
              _update();
            case 'send':
              if (!_connected) throw PlatformException(code: 'not_sent');
              final data = (call.arguments as Map)['data'] as Uint8List;
              expect(data.length, lessThanOrEqualTo(_packetSize));
              packets++;
              await _emit(to, 'packet', {'id': 'other', 'data': data});
          }
          return null;
        });
  }

  void _update() => _setConnected(_inRange && _running.length == 2);

  void _setConnected(bool value) {
    if (_connected == value) return;
    _connected = value;
    final clients = value ? {'other': _packetSize} : <String, int>{};
    _emit(_pc, 'clients', clients);
    _emit(_phone, 'clients', clients);
  }

  Future<void> _emit(MethodChannel to, String method, Object arguments) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            to.name,
            to.codec.encodeMethodCall(MethodCall(method, arguments)),
            (_) {},
          );
}
