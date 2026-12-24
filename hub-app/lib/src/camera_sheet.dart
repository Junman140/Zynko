// One camera's settings: how its picture is arriving, its battery and
// heat, zoom from the hub, and talkback.

import 'package:flutter/material.dart';

import 'controller.dart';
import 'theme.dart';

class CameraSheet extends StatefulWidget {
  const CameraSheet({super.key, required this.hub, required this.input});
  final HubController hub;
  final int input;

  @override
  State<CameraSheet> createState() => _CameraSheetState();
}

class _CameraSheetState extends State<CameraSheet> {
  double? _zoom;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.hub,
      builder: (context, _) {
        final info = widget.hub.snap.input(widget.input);
        if (info == null) {
          return AlertDialog(
            title: const Text('This camera has left'),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
          );
        }
        final zoom = (_zoom ?? info.zoom).clamp(info.zoomMin, info.zoomMax);
        final channel = widget.hub.snap.channelFor(info.id);
        return Dialog(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Text(info.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 10),
                  if (info.live || info.next)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                          color: info.live ? Z.live : Z.next, borderRadius: BorderRadius.circular(5)),
                      child: Text(info.live ? 'LIVE' : 'NEXT',
                          style: const TextStyle(color: Z.ink, fontWeight: FontWeight.w800, fontSize: 11)),
                    ),
                  const Spacer(),
                  IconButton(
                      onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
                ]),
                const SizedBox(height: 14),
                _Fact('Picture', info.health),
                _Fact('Sound', info.connected ? '${info.soundPercent.round()}% arriving' : 'None'),
                if (info.battery != null) _Fact('Battery', '${info.battery}%'),
                if (info.temperature != null)
                  _Fact('Heat', '${info.temperature!.toStringAsFixed(0)} °C',
                      warn: info.temperature! >= 42),
                const SizedBox(height: 18),
                Text('Zoom  ${zoom.toStringAsFixed(1)}×', style: const TextStyle(fontWeight: FontWeight.w700)),
                if (info.zoomMax > info.zoomMin)
                  Slider(
                    value: zoom,
                    min: info.zoomMin,
                    max: info.zoomMax,
                    activeColor: Z.paper,
                    inactiveColor: Z.lineStrong,
                    onChanged: (v) => setState(() => _zoom = v),
                    onChangeEnd: (v) => widget.hub.zoom(info.id, v),
                  )
                else
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('This camera has no zoom.', style: TextStyle(color: Z.muted)),
                  ),
                if (channel != null) ...[
                  const SizedBox(height: 8),
                  Row(children: [
                    const Text('Camera microphone in the mix', style: TextStyle(fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Switch(
                      value: !channel.mute,
                      activeThumbColor: Z.ink,
                      activeTrackColor: Z.paper,
                      onChanged: (on) => widget.hub.mute(channel.id, !on),
                    ),
                  ]),
                ],
                const SizedBox(height: 8),
                Row(children: [
                  Listener(
                    onPointerDown: (_) => widget.hub.talk(info.id, true),
                    onPointerUp: (_) => widget.hub.talk(info.id, false),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                          color: Z.raised,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Z.lineStrong)),
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.headset_mic_outlined, size: 18),
                        SizedBox(width: 8),
                        Text('Hold to talk to this camera', style: TextStyle(fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
                  if (info.talking) ...[
                    const SizedBox(width: 12),
                    const Text('The operator is talking', style: TextStyle(color: Z.next)),
                  ],
                ]),
              ]),
            ),
          ),
        );
      },
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.warn = false});
  final String label;
  final String value;
  final bool warn;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(children: [
        SizedBox(width: 90, child: Text(label, style: const TextStyle(color: Z.muted))),
        Text(value, style: TextStyle(fontWeight: FontWeight.w600, color: warn ? Z.warn : Z.paper)),
      ]),
    );
  }
}
