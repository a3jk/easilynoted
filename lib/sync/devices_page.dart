import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:notes_core/notes_core.dart';

import 'sync_service.dart';

/// Shows paired devices, and pairs new ones.
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key, required this.sync});

  final SyncService sync;

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  final _code = TextEditingController();
  String? _codeError;

  SyncService get _sync => widget.sync;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    final code = PairingCode.tryParse(_code.text);
    if (code == null) {
      setState(() => _codeError = 'The code has 16 letters and digits.');
      return;
    }
    setState(() => _codeError = null);
    String? problem;
    try {
      await _sync.pair(code);
    } on ConnectionRefused catch (error) {
      problem = switch (error.reason) {
        RefusalReason.wrongCode => "That code isn't right. Check it on the PC.",
        RefusalReason.notPairing =>
          'The code has expired. Show a new one on the PC.',
        RefusalReason.incompatibleVersion =>
          'Install the same version of EasilyNoted on both devices.',
        _ => 'The connection was lost. Try again.',
      };
    } on TimeoutException {
      problem = 'No PC found. Keep both devices close, with Bluetooth on.';
    } catch (error) {
      debugPrint('Pairing failed: $error');
      problem = "Pairing didn't work. Try again.";
    }
    if (!mounted) return;
    if (problem == null) _code.clear();
    setState(() => _codeError = problem);
  }

  Future<void> _forget(PairedDevice device) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${device.name}?'),
        content: const Text(
          'It stops syncing with this device. Notes stay on both.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) await _sync.forget(device);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Devices')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _sync,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (_sync.link.problem case final problem?) _warning(problem),
            if (_sync.wasRemovedElsewhere)
              _warning(
                "The other device doesn't recognise this one anymore. "
                'Pair them again.',
              ),
            for (final device in _sync.devices) _deviceTile(device),
            if (_sync.devices.isEmpty)
              const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text(
                  'Pair another device to keep the same notes on both. They '
                  'are sent directly over Bluetooth, encrypted.',
                ),
              ),
            const SizedBox(height: 8),
            if (_sync.link.isHost) ..._offer(context) else ..._enterCode(),
          ],
        ),
      ),
    ),
  );

  Widget _warning(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Text(
      text,
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );

  Widget _deviceTile(PairedDevice device) {
    final status = _sync.statusOf(device);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        status.connected ? Icons.bluetooth_connected : Icons.bluetooth,
      ),
      title: Text(device.name),
      subtitle: Text(
        !status.connected
            ? 'Not connected'
            : status.inSync
            ? 'Up to date'
            : 'Syncing',
      ),
      trailing: TextButton(
        onPressed: () => _forget(device),
        child: const Text('Remove'),
      ),
    );
  }

  List<Widget> _offer(BuildContext context) {
    final code = _sync.offeredCode;
    if (code == null) {
      return [
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: _sync.offerPairing,
            child: const Text('Pair a phone'),
          ),
        ),
      ];
    }
    return [
      const Text('Open Devices on your phone and enter this code:'),
      const SizedBox(height: 8),
      SelectableText(
        '$code',
        style: Theme.of(context).textTheme.headlineMedium
            ?.copyWith(letterSpacing: 2),
      ),
      const SizedBox(height: 8),
      const Text('It works once, for 5 minutes.'),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: _sync.cancelOffer,
          child: const Text('Cancel'),
        ),
      ),
    ];
  }

  List<Widget> _enterCode() => [
    TextField(
      controller: _code,
      enabled: !_sync.isPairing,
      autocorrect: false,
      enableSuggestions: false,
      textCapitalization: TextCapitalization.characters,
      decoration: InputDecoration(
        labelText: 'Code shown on your PC',
        helperText: 'On the PC, open Devices and choose Pair a phone.',
        errorText: _codeError,
        errorMaxLines: 3,
        border: const OutlineInputBorder(),
      ),
      onSubmitted: (_) => _pair(),
    ),
    const SizedBox(height: 12),
    Align(
      alignment: Alignment.centerLeft,
      child: FilledButton(
        onPressed: _sync.isPairing ? null : _pair,
        child: Text(_sync.isPairing ? 'Looking for your PC' : 'Pair'),
      ),
    ),
  ];
}
