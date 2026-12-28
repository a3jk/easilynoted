import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'ble_message.dart';
import 'ble_receiver_log.dart';
import 'ble_sender.dart';

/// Temporary screen for testing whether the PC can wake the phone app.
class BlePrototypePage extends StatelessWidget {
  const BlePrototypePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Bluetooth test')),
    body: SafeArea(
      child: defaultTargetPlatform == TargetPlatform.iOS
          ? const _ReceiverView()
          : const _SenderView(),
    ),
  );
}

String _time(DateTime time) => time.toString().substring(0, 19);

String _delay(DateTime from, DateTime to) =>
    '${(to.difference(from).inMilliseconds / 1000).toStringAsFixed(1)} s';

class _SenderView extends StatefulWidget {
  const _SenderView();

  @override
  State<_SenderView> createState() => _SenderViewState();
}

class _SenderViewState extends State<_SenderView> {
  final _sender = BleSender.instance;
  final _text = TextEditingController();
  String? _textError;

  @override
  void initState() {
    super.initState();
    _sender.start();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    if (!BleMessage.fits(text)) {
      setState(() => _textError = 'Too long for this test');
      return;
    }
    setState(() => _textError = null);
    _sender.send(text);
    _text.clear();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sender,
    builder: (context, _) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Bluetooth: ${_sender.status}'),
        Text('Phones connected: ${_sender.phones}'),
        if (_sender.error != null)
          Text(
            _sender.error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 12),
        const Text(
          "Test messages are not encrypted, so don't send anything private.",
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          decoration: InputDecoration(
            labelText: 'Test message',
            errorText: _textError,
            border: const OutlineInputBorder(),
            suffixIcon: IconButton(
              tooltip: 'Send',
              icon: const Icon(Icons.send),
              onPressed: _send,
            ),
          ),
          onSubmitted: (_) => _send(),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Send automatically every 15 minutes'),
          subtitle: const Text('For the overnight test. Keep the PC awake.'),
          value: _sender.autoSend,
          onChanged: (on) => _sender.autoSend = on,
        ),
        for (final message in _sender.pending.reversed)
          ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(message.text),
            subtitle: const Text('Waiting for the phone'),
          ),
        for (final (:message, :confirmedAt) in _sender.delivered)
          ListTile(
            leading: const Icon(Icons.check),
            title: Text(message.text),
            subtitle: Text(
              'Confirmed ${_time(confirmedAt)}, after '
              '${_delay(DateTime.fromMillisecondsSinceEpoch(message.id), confirmedAt)}',
            ),
          ),
      ],
    ),
  );
}

class _ReceiverView extends StatefulWidget {
  const _ReceiverView();

  @override
  State<_ReceiverView> createState() => _ReceiverViewState();
}

class _ReceiverViewState extends State<_ReceiverView> {
  final _log = BleReceiverLog.instance;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _log.refresh);
    _log.start();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _log,
    builder: (context, _) => Column(
      children: [
        ListTile(
          title: const Text(
            'Open this same screen on the PC, then lock the phone.',
          ),
          trailing: TextButton(
            onPressed: _log.clear,
            child: const Text('Clear'),
          ),
        ),
        Expanded(
          child: ListView(
            children: [
              for (final entry in _log.entries)
                ListTile(
                  leading: Icon(
                    entry.sentAt == null ? Icons.bluetooth : Icons.message,
                  ),
                  title: Text(entry.text),
                  subtitle: Text(
                    '${_time(entry.at)}, app ${entry.appState}'
                    '${entry.sentAt == null ? '' : ', took ${_delay(entry.sentAt!, entry.at)}'}',
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}
