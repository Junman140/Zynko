import 'package:flutter/material.dart';

/// Presents hub endpoint and PIN fields and forwards connection actions.
class ControllerConnectionCard extends StatelessWidget {
  const ControllerConnectionCard({
    super.key,
    required this.connected,
    required this.busy,
    required this.hasSavedToken,
    required this.hostController,
    required this.portController,
    required this.fingerprintController,
    required this.pinController,
    required this.onRefresh,
    required this.onDisconnect,
    required this.onReconnect,
    required this.onPair,
  });

  final bool connected;
  final bool busy;
  final bool hasSavedToken;
  final TextEditingController hostController;
  final TextEditingController portController;
  final TextEditingController fingerprintController;
  final TextEditingController pinController;
  final VoidCallback onRefresh;
  final VoidCallback onDisconnect;
  final VoidCallback onReconnect;
  final VoidCallback onPair;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  connected ? 'Connected to Hub' : 'Pair with Hub',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (connected)
                IconButton(
                  tooltip: 'Refresh switcher state',
                  onPressed: busy ? null : onRefresh,
                  icon: const Icon(Icons.refresh),
                ),
              if (connected)
                IconButton(
                  tooltip: 'Disconnect',
                  onPressed: busy ? null : onDisconnect,
                  icon: const Icon(Icons.link_off),
                ),
            ],
          ),
          if (!connected) ...[
            TextField(
              controller: hostController,
              decoration: const InputDecoration(labelText: 'Hub IP address'),
              keyboardType: TextInputType.url,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: portController,
                    decoration: const InputDecoration(labelText: 'Port'),
                    keyboardType: TextInputType.number,
                  ),
                ),
              ],
            ),
            TextField(
              controller: fingerprintController,
              decoration: const InputDecoration(
                labelText: 'Hub TLS fingerprint (from Hub pairing panel)',
              ),
            ),
            TextField(
              controller: pinController,
              decoration: const InputDecoration(labelText: 'Six-digit PIN'),
              keyboardType: TextInputType.number,
              maxLength: 6,
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (hasSavedToken) ...[
                  OutlinedButton.icon(
                    onPressed: busy ? null : onReconnect,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Reconnect'),
                  ),
                  const SizedBox(width: 8),
                ],
                FilledButton.icon(
                  onPressed: busy ? null : onPair,
                  icon: const Icon(Icons.phonelink_lock),
                  label: Text(busy ? 'Pairing…' : 'Pair and connect'),
                ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
