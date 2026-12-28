import 'dart:typed_data';

/// Sends whole messages to one other device, in order.
///
/// Sync only knows this interface. Bluetooth, Wi-Fi or a VPN connection to a
/// fixed address each provide their own implementation.
abstract interface class MessageConnection {
  /// Ends when the connection is lost or closed. Can be listened to once.
  Stream<Uint8List> get messages;

  /// Completes when the message has been handed over for delivery.
  Future<void> send(Uint8List message);

  Future<void> close();
}
