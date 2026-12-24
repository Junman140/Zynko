// Add a camera: Zynko phones, capture cards and webcams plugged into this
// PC, and NDI sources on the network, all found by themselves.

import 'package:flutter/material.dart';

import 'controller.dart';
import 'model.dart';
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
        final wired = s.available.where((a) => a.kind == 'capture').toList();
        final ndi = s.available.where((a) => a.kind == 'ndi').toList();
        final inUse = s.inputs.where((i) => i.kind != 'test_pattern').toList();
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640, maxHeight: 760),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Text('Add a camera', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const Spacer(),
                  IconButton(
                      onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
                ]),
                const Text(
                    'Cameras on this network and plugged into this PC show up here by themselves. Pick one to add it.',
                    style: TextStyle(color: Z.muted)),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    const _Heading('ZYNKO PHONES'),
                    if (s.pairing.isEmpty)
                      const _Hint(
                          'Open Zynko Camera on a phone and tap Connect to Zynko Hub. It needs the same Wi-Fi, or this PC\'s USB cable with USB tethering on.')
                    else
                      for (final p in s.pairing) _PairCard(hub: hub, p: p),
                    const _Heading('PLUGGED INTO THIS PC'),
                    if (wired.isEmpty)
                      const _Hint('No capture card or webcam found. Plug one in and it appears here.')
                    else
                      for (final w in wired)
                        _SourceRow(
                            icon: Icons.videocam_outlined, src: w, onAdd: () => hub.addSource(w)),
                    const _Heading('NDI ON THE NETWORK'),
                    if (ndi.isEmpty)
                      const _Hint('No NDI sources found yet. Cameras and PCs sending NDI on this network appear here.')
                    else
                      for (final n in ndi)
                        _SourceRow(icon: Icons.lan_outlined, src: n, onAdd: () => hub.addSource(n)),
                    if (inUse.isNotEmpty) ...[
                      const _Heading('IN USE'),
                      for (final i in inUse)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(children: [
                            Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                    shape: BoxShape.circle, color: i.connected ? Z.next : Z.warn)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text('${i.name} · ${i.kindLabel}',
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            Text(i.isPhone ? 'Added · reconnects by itself' : i.health,
                                style: const TextStyle(color: Z.muted, fontSize: 12.5)),
                          ]),
                        ),
                    ],
                  ]),
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 8),
                const Text("Phone doesn't see the hub? Type one of these addresses on it:",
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

class _PairCard extends StatelessWidget {
  const _PairCard({required this.hub, required this.p});
  final HubController hub;
  final PairInfo p;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          color: Z.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: Z.next, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${p.name}${p.model.isNotEmpty && p.model != p.name ? ' · ${p.model}' : ''} wants to join',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
        const SizedBox(height: 4),
        const Text('Check that the phone shows the same code.', style: TextStyle(color: Z.muted)),
        const SizedBox(height: 12),
        Text(p.spaced, style: const TextStyle(fontSize: 44, fontWeight: FontWeight.w800, letterSpacing: 6)),
        const SizedBox(height: 14),
        Row(children: [
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Z.paper,
                foregroundColor: Z.ink,
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16)),
            onPressed: () => hub.accept(p.deviceId),
            child: const Text('Codes match, add camera', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
                foregroundColor: Z.paper,
                side: const BorderSide(color: Z.lineStrong),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16)),
            onPressed: () => hub.reject(p.deviceId),
            child: const Text('Not mine'),
          ),
        ]),
      ]),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.icon, required this.src, required this.onAdd});
  final IconData icon;
  final SourceInfo src;
  final VoidCallback onAdd;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
          color: Z.surface, borderRadius: BorderRadius.circular(8), border: Border.all(color: Z.line)),
      child: Row(children: [
        Icon(icon, size: 20, color: Z.muted),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(src.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text(src.info, style: const TextStyle(color: Z.muted, fontSize: 12.5)),
          ]),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Z.paper, foregroundColor: Z.ink),
          onPressed: onAdd,
          child: const Text('Add', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ]),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(text,
            style: const TextStyle(color: Z.muted, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1)),
      );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: Z.idle, fontSize: 13));
}
