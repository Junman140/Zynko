// Where the hub's pictures and sound go, so vMix or OBS can pick them up.

import 'package:flutter/material.dart';

import 'model.dart';
import 'theme.dart';

class OutputsSheet extends StatelessWidget {
  const OutputsSheet({super.key, required this.snap});
  final HubSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final phones = snap.inputs.where((i) => i.kind != 'test_pattern').toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Text('Outputs', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const Spacer(),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
            ]),
            const SizedBox(height: 4),
            const Text('In vMix or OBS, add an NDI source and pick one of these. They are always on.',
                style: TextStyle(color: Z.muted)),
            const SizedBox(height: 16),
            _Row(
              name: 'Zynko Program',
              what: 'The switched picture with the sound mix · 1080p${snap.fps.round()} · stereo',
              on: true,
              main: true,
            ),
            for (final p in phones)
              _Row(name: 'Zynko CAM ${p.id}', what: '${p.name} on its own, untouched by the switcher', on: true),
            const SizedBox(height: 14),
            const Text('Coming next', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const _Row(
                name: 'Webcam and microphone',
                what: 'Program as a webcam for vMix, OBS or Zoom on this computer',
                on: false),
            const _Row(
                name: 'HDMI out',
                what: 'Program on a second screen output, for a capture dongle on another PC',
                on: false),
            const _Row(name: 'Recording', what: 'Program and each camera saved to disk', on: false),
          ]),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.name, required this.what, required this.on, this.main = false});
  final String name;
  final String what;
  final bool on;
  final bool main;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: main ? Z.raised : Z.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: main ? Z.lineStrong : Z.line)),
      child: Row(children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: on ? Z.next : Z.idle)),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: TextStyle(fontWeight: FontWeight.w700, color: on ? Z.paper : Z.muted)),
            Text(what, style: const TextStyle(color: Z.muted, fontSize: 12.5)),
          ]),
        ),
        Text(on ? 'On' : 'Not yet', style: TextStyle(color: on ? Z.next : Z.idle, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}
