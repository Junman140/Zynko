// Add a camera: a phone that asks to join shows a code here and on its
// own screen. If they match, accept it.

import 'package:flutter/material.dart';

import 'controller.dart';
import 'theme.dart';

class PairSheet extends StatelessWidget {
  const PairSheet({super.key, required this.hub});
  final HubController hub;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final s = hub.snap;
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Text('Add a camera', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                      tooltip: 'Close'),
                ]),
                const SizedBox(height: 4),
                if (s.pairing.isEmpty) ...[
                  const Text('Open Zynko Camera on the phone and tap Connect to Zynko Hub.',
                      style: TextStyle(color: Z.muted)),
                  const SizedBox(height: 4),
                  const Text('The phone needs to be on the same Wi-Fi as this computer, or on its USB cable with USB tethering on.',
                      style: TextStyle(color: Z.muted)),
                  const SizedBox(height: 18),
                  const Row(children: [
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Z.next)),
                    SizedBox(width: 10),
                    Text('Waiting for a phone…', style: TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ] else
                  for (final p in s.pairing)
                    Container(
                      margin: const EdgeInsets.only(top: 14),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                          color: Z.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Z.next, width: 2)),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${p.name}${p.model.isNotEmpty && p.model != p.name ? ' · ${p.model}' : ''} wants to join',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        const SizedBox(height: 4),
                        const Text('Check that the phone shows the same code.', style: TextStyle(color: Z.muted)),
                        const SizedBox(height: 14),
                        Text(p.spaced,
                            style: const TextStyle(
                                fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 6, fontFeatures: [])),
                        const SizedBox(height: 16),
                        Row(children: [
                          FilledButton(
                            style: FilledButton.styleFrom(
                                backgroundColor: Z.paper,
                                foregroundColor: Z.ink,
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16)),
                            onPressed: () => hub.accept(p.deviceId),
                            child: const Text('The codes match, add it',
                                style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                                foregroundColor: Z.paper,
                                side: const BorderSide(color: Z.lineStrong),
                                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16)),
                            onPressed: () => hub.reject(p.deviceId),
                            child: const Text('They don\'t match'),
                          ),
                        ]),
                      ]),
                    ),
                const SizedBox(height: 22),
                const Divider(),
                const SizedBox(height: 10),
                const Text("If the phone doesn't find the hub, type one of these addresses on it:",
                    style: TextStyle(color: Z.muted, fontSize: 13)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final a in s.addresses)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                          color: Z.raised, borderRadius: BorderRadius.circular(6), border: Border.all(color: Z.line)),
                      child: SelectableText(a, style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  if (s.addresses.isEmpty)
                    const Text('No network found on this computer.', style: TextStyle(color: Z.warn)),
                ]),
              ]),
            ),
          ),
        );
      },
    );
  }
}
