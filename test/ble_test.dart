import 'package:easilynoted/prototype/ble_message.dart';
import 'package:easilynoted/prototype/ble_sender.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('messages use the format the phone expects', () {
    expect(BleMessage(0x0102, 'Hå').encode(), [
      1, 0, 0, 0, 0, 0, 0, 1, 2, 0x48, 0xC3, 0xA5, //
    ]);
    expect(BleMessage.fits('å' * 50), isTrue);
    expect(BleMessage.fits('å' * 51), isFalse);
    expect(BleMessage.decodeAck(Uint8List(3)), isNull);
  });

  testWidgets('messages wait for the phone and are resent until confirmed', (
    tester,
  ) async {
    const channel = MethodChannel('easilynoted/ble');
    final messenger = tester.binding.defaultBinaryMessenger;
    final sent = <Uint8List>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'send') sent.add(call.arguments as Uint8List);
      return null;
    });
    Future<void> native(String method, Object argument) =>
        messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, argument),
          ),
          (_) {},
        );

    final sender = BleSender();
    await sender.start();
    await native('status', 'Started');
    sender.send('Hello');
    expect(sent, isEmpty);

    await native('subscribers', 1);
    expect(sent, hasLength(1));
    await tester.pump(BleSender.retryInterval);
    expect(sent, hasLength(2));

    await native('ack', Uint8List.sublistView(sent.first, 1, 9));
    expect(sender.pending, isEmpty);
    expect(sender.delivered.single.message.text, 'Hello');
    await tester.pump(BleSender.retryInterval);
    expect(sent, hasLength(2));
    sender.dispose();
  });
}
