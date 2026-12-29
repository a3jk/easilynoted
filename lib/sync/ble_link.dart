import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:notes_core/notes_core.dart';

/// Bluetooth connections to nearby devices. The PC is the host: it advertises,
/// and the phone connects to it. The native side is in ble_host.cpp and
/// BleClient.swift.
class BleLink {
  BleLink({
    bool? isHost,
    this._channel = const MethodChannel('easilynoted/ble'),
  }) : isHost = isHost ?? defaultTargetPlatform != TargetPlatform.iOS {
    _channel.setMethodCallHandler(_onNativeEvent);
  }

  static const _restartInterval = Duration(seconds: 30);

  final MethodChannel _channel;
  final bool isHost;
  final _open = <String, BleConnection>{};
  final _connections = StreamController<BleConnection>();
  final _changes = StreamController<void>.broadcast();
  Timer? _restartTimer;
  bool _advertising = false;

  /// Every new connection. Not yet secure.
  Stream<BleConnection> get connections => _connections.stream;

  /// Fires when [problem] may have changed.
  Stream<void> get changes => _changes.stream;

  /// Why Bluetooth doesn't work right now, for the user.
  String? problem;

  bool get isRunning => _restartTimer != null;

  Future<void> start() async {
    if (isRunning) return;
    _restartTimer = Timer.periodic(_restartInterval, (_) {
      // Advertising ends when Bluetooth is turned off or the PC sleeps.
      if (isHost && !_advertising) _channel.invokeMethod<void>('start');
    });
    await _channel.invokeMethod<void>('start');
  }

  Future<void> stop() async {
    if (!isRunning) return;
    _restartTimer?.cancel();
    _restartTimer = null;
    _advertising = false;
    _setProblem(null);
    await _channel.invokeMethod<void>('stop');
    _keepOnly(const {});
  }

  Future<void> _onNativeEvent(MethodCall call) async {
    final arguments = call.arguments;
    switch (call.method) {
      case 'advertising':
        _advertising = arguments as bool;
        if (_advertising) _setProblem(null);
      case 'problem':
        _setProblem(arguments as String?);
      case 'clients':
        // All connected devices, by id, with the packet size each can take.
        final clients = (arguments as Map).cast<String, int>();
        _keepOnly(clients.keys.toSet());
        clients.forEach((id, maxPacket) {
          if (_open.containsKey(id)) return;
          final connection = _open[id] = BleConnection._(
            _channel,
            id,
            maxPacket,
          );
          _connections.add(connection);
        });
      case 'packet':
        final packet = arguments as Map;
        _open[packet['id']]?._receive(packet['data'] as Uint8List);
    }
  }

  void _keepOnly(Set<String> ids) {
    final gone = _open.keys.where((id) => !ids.contains(id)).toList();
    for (final id in gone) {
      _open.remove(id)!._lost();
    }
  }

  void _setProblem(String? value) {
    if (problem == value) return;
    problem = value;
    _changes.add(null);
  }
}

class BleConnection implements MessageConnection {
  BleConnection._(this._channel, this._id, this._maxPacket);

  final MethodChannel _channel;
  final String _id;
  final int _maxPacket;
  final _messages = StreamController<Uint8List>();
  final _joiner = PacketJoiner();
  Future<void> _lastSend = Future.value();

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  Future<void> send(Uint8List message) {
    // Packets of different messages must not mix.
    final sent = _lastSend.then((_) async {
      for (final packet in splitIntoPackets(message, _maxPacket)) {
        if (_messages.isClosed) throw StateError('Connection closed');
        await _channel.invokeMethod<void>('send', {'id': _id, 'data': packet});
      }
    });
    _lastSend = sent.catchError((_) {});
    return sent;
  }

  void _receive(Uint8List packet) {
    if (_messages.isClosed) return;
    try {
      if (_joiner.add(packet) case final message?) _messages.add(message);
    } on FormatException catch (error) {
      _messages.addError(error);
    }
  }

  void _lost() {
    if (!_messages.isClosed) unawaited(_messages.close());
  }

  /// The phone disconnects. A PC can't, so there this only stops listening.
  @override
  Future<void> close() async {
    if (_messages.isClosed) return;
    // Let a goodbye that is already on its way go out first.
    await _lastSend.timeout(const Duration(seconds: 2), onTimeout: () {});
    _lost();
    await _channel.invokeMethod<void>('disconnect', _id);
  }
}
