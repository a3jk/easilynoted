import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:notes_core/notes_core.dart';

import 'ble_link.dart';

/// Pairs with other devices and keeps notes in sync with them.
class SyncService extends ChangeNotifier {
  SyncService({
    required this.repository,
    required this.registry,
    required this.link,
  }) : _hub = SyncHub(repository) {
    link.connections.listen(_onConnected);
    link.changes.listen((_) => notifyListeners());
    _hub.changes.listen((_) => notifyListeners());
  }

  /// How long to look for the other device when pairing.
  static const pairingTimeout = Duration(seconds: 45);

  /// How long to wait before connecting again after something went wrong.
  static const retryDelay = Duration(seconds: 20);

  final NoteRepository repository;
  final DeviceRegistry registry;
  final BleLink link;
  final SyncHub _hub;

  PairingOffer? _offer;
  Timer? _offerTimer;
  ({PairingCode code, Completer<void> done})? _pairing;
  Completer<void>? _retryNow;

  List<PairedDevice> get devices => registry.peers;
  bool get isPairing => _pairing != null;

  /// The code to enter on the other device, while one is shown.
  PairingCode? get offeredCode =>
      (_offer?.isOpen ?? false) ? _offer!.code : null;

  /// Set when a paired device doesn't recognise this one anymore.
  bool wasRemovedElsewhere = false;

  Future<void> start() => _updateLink();

  /// Whether [device] is connected, and if so whether it has all our notes.
  ({bool connected, bool inSync}) statusOf(PairedDevice device) {
    final sessions = _hub.sessions.where((s) => s.peerId == device.id);
    return (
      connected: sessions.isNotEmpty,
      inSync: sessions.any((session) => session.inSync),
    );
  }

  /// Host: shows a code for another device to pair with.
  Future<void> offerPairing() async {
    _offerTimer?.cancel();
    final offer = _offer = PairingOffer();
    _offerTimer = Timer(
      offer.expiresAt.difference(DateTime.now()) + const Duration(seconds: 1),
      cancelOffer,
    );
    notifyListeners();
    await _updateLink();
  }

  void cancelOffer() {
    _offerTimer?.cancel();
    _offer = null;
    notifyListeners();
    unawaited(_updateLink());
  }

  /// Phone: pairs with the device that shows [code]. Throws a
  /// [ConnectionRefused] or a [TimeoutException] if that doesn't work.
  Future<void> pair(PairingCode code) async {
    if (_pairing != null) return;
    final pairing = _pairing = (code: code, done: Completer<void>());
    notifyListeners();
    try {
      // Skip a waiting retry, so the connection becomes free for pairing.
      _retryNow?.complete();
      _retryNow = null;
      for (final session in _hub.sessions.toList()) {
        await session.close();
      }
      await _updateLink();
      await pairing.done.future.timeout(pairingTimeout);
      wasRemovedElsewhere = false;
    } finally {
      _pairing = null;
      await _updateLink();
      notifyListeners();
    }
  }

  Future<void> forget(PairedDevice device) async {
    await registry.removePeer(device.id);
    for (final session in _hub.sessions.toList()) {
      if (session.peerId == device.id) await session.close();
    }
    wasRemovedElsewhere = false;
    notifyListeners();
    await _updateLink();
  }

  /// Sends the latest edits before the app closes, if a device is connected.
  Future<void> finish() async {
    await repository.settle();
    await _hub.waitUntilSynced(const Duration(seconds: 3));
  }

  /// Bluetooth is only used while there is someone to talk to.
  Future<void> _updateLink() async {
    try {
      if (devices.isNotEmpty || _pairing != null || offeredCode != null) {
        await link.start();
      } else {
        await link.stop();
      }
    } catch (error) {
      debugPrint('Bluetooth could not be started or stopped: $error');
    }
  }

  Future<void> _onConnected(BleConnection connection) async {
    var retryLater = false;
    final pairing = _pairing;
    try {
      final SecureConnection secure;
      final PairedDevice device;
      if (link.isHost) {
        (secure, device) = await SecureConnection.accept(
          connection,
          registry,
          offer: () => _offer,
        );
        if (offeredCode == null) _offer = null;
      } else if (pairing != null) {
        (secure, device) = await SecureConnection.pair(
          connection,
          registry,
          pairing.code,
        );
        if (!pairing.done.isCompleted) pairing.done.complete();
      } else if (devices.isNotEmpty) {
        (secure, device) = await SecureConnection.connect(connection, registry);
        wasRemovedElsewhere = false;
      } else {
        return;
      }
      final session = _hub.add(
        secure,
        peerId: device.id,
        startsSync: !link.isHost,
      );
      await session.done;
      if (session.error case final error?) {
        debugPrint('Sync with ${device.name} ended: $error');
        retryLater = true;
      }
    } catch (error) {
      debugPrint('Connection failed: $error');
      if (pairing != null && !link.isHost) {
        if (!pairing.done.isCompleted) pairing.done.completeError(error);
      } else {
        retryLater = true;
        if (error is ConnectionRefused &&
            error.reason == RefusalReason.unknownDevice) {
          wasRemovedElsewhere = true;
        }
      }
    } finally {
      // The phone reconnects as soon as this connection is closed, so wait
      // first if it would probably fail again.
      if (retryLater && !link.isHost) {
        final now = _retryNow = Completer<void>();
        await now.future.timeout(retryDelay, onTimeout: () {});
        if (_retryNow == now) _retryNow = null;
      }
      await connection.close().catchError((_) {});
      notifyListeners();
    }
  }
}
