// One camera in full: its picture with the people tracking sees, who to
// follow, shot size and movement, and its zoom, battery and talkback.

import 'package:flutter/material.dart';

import 'controller.dart';
import 'model.dart';
import 'monitor.dart';
import 'theme.dart';

const _follow = [
  ('off', 'Off', 'The whole picture, no tracking'),
  ('speaker', 'Speaker', 'Whoever is talking or moving most'),
  ('group', 'Everyone', 'All the people on stage in one shot'),
  ('person', 'One person', 'Click a person in the picture'),
];

class CameraScreen extends StatelessWidget {
  const CameraScreen({super.key, required this.hub, required this.input});
  final HubController hub;
  final int input;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final info = hub.snap.input(input);
        final number = info == null ? 0 : hub.snap.inputs.indexOf(info) + 1;
        return Scaffold(
          body: Column(children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: const BoxDecoration(color: Z.panel, border: Border(bottom: BorderSide(color: Z.line))),
              child: Row(children: [
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Z.paper),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('Back to live', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 16),
                Text(info == null ? 'Camera' : 'Camera $number · ${info.name}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(width: 10),
                if (info != null && (info.live || info.next))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration:
                        BoxDecoration(color: info.live ? Z.live : Z.next, borderRadius: BorderRadius.circular(5)),
                    child: Text(info.live ? 'LIVE' : 'NEXT',
                        style: const TextStyle(color: Z.ink, fontWeight: FontWeight.w800, fontSize: 11)),
                  ),
                const SizedBox(width: 12),
                if (info != null) Text(_line(info), style: const TextStyle(color: Z.muted, fontSize: 12.5)),
              ]),
            ),
            Expanded(
              child: info == null
                  ? const Center(child: Text('This camera has left.', style: TextStyle(color: Z.muted)))
                  : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(child: _Picture(hub: hub, info: info)),
                      Container(width: 1, color: Z.line),
                      SizedBox(width: 380, child: _Controls(hub: hub, info: info)),
                    ]),
            ),
          ]),
        );
      },
    );
  }

  static String _line(InputInfo i) {
    final parts = <String>[i.kindLabel, i.health];
    if (i.battery != null) parts.add('battery ${i.battery}%');
    if (i.temperature != null) {
      parts.add(i.temperature! >= 42 ? 'running hot (${i.temperature!.round()} °C)' : 'temperature normal');
    }
    return parts.join(' · ');
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.hub, required this.info});
  final HubController hub;
  final InputInfo info;

  @override
  Widget build(BuildContext context) {
    final t = info.tracking;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Z.line)),
          clipBehavior: Clip.antiAlias,
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: LayoutBuilder(builder: (context, c) {
              final w = c.maxWidth, h = c.maxHeight;
              return Stack(children: [
                Positioned.fill(child: Monitor(engine: hub.engine, input: info.id, fps: 30, expand: true)),
                if (t != null) ...[
                  // The part sent to Program.
                  Positioned(
                    left: t.frame[0] * w,
                    top: t.frame[1] * h,
                    width: t.frame[2] * w,
                    height: t.frame[3] * h,
                    child: IgnorePointer(
                      child: Container(decoration: BoxDecoration(border: Border.all(color: Z.live, width: 2))),
                    ),
                  ),
                  for (final p in t.people)
                    Positioned(
                      left: p.x * w,
                      top: p.y * h,
                      width: p.w * w,
                      height: p.h * h,
                      child: GestureDetector(
                        onTap: () => hub.track(info.id,
                            follow: 'person', person: p.id, shot: t.shot, movement: t.movement),
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(
                                color: p.followed ? Z.next : Z.paper.withValues(alpha: p.holding ? 0.35 : 0.7),
                                width: p.followed ? 3 : 1.5),
                          ),
                          alignment: Alignment.topLeft,
                          child: Container(
                            color: p.followed ? Z.next : Z.ink.withValues(alpha: 0.75),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            child: Text(p.followed ? 'Following: ${p.name}' : p.name,
                                style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: p.followed ? Z.ink : Z.paper)),
                          ),
                        ),
                      ),
                    ),
                ],
              ]);
            }),
          ),
        ),
        const SizedBox(height: 12),
        if (t != null)
          Text(
              'Green is the person being followed, red is the picture sent out. Click any person to follow them instead. '
              'Framing runs all the time, so Preview shows it before you cut.',
              style: const TextStyle(color: Z.muted, fontSize: 12.5))
        else
          const Text('Turn on auto tracking on the right to follow people in this picture.',
              style: TextStyle(color: Z.muted, fontSize: 12.5)),
        if (t != null && t.people.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in t.people)
              ActionChip(
                backgroundColor: Z.raised,
                side: const BorderSide(color: Z.lineStrong),
                label: Text('Rename ${p.name}', style: const TextStyle(color: Z.paper, fontSize: 12.5)),
                onPressed: () => _rename(context, p),
              ),
          ]),
        ],
      ]),
    );
  }

  Future<void> _rename(BuildContext context, PersonInfo p) async {
    final ctl = TextEditingController(text: p.label);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Name ${p.name}'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'For example Pastor'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Z.paper, foregroundColor: Z.ink),
            onPressed: () => Navigator.pop(context, ctl.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) hub.namePerson(info.id, p.id, name.trim());
  }
}

class _Controls extends StatefulWidget {
  const _Controls({required this.hub, required this.info});
  final HubController hub;
  final InputInfo info;
  @override
  State<_Controls> createState() => _ControlsState();
}

class _ControlsState extends State<_Controls> {
  double? _zoom;
  double? _move;

  @override
  Widget build(BuildContext context) {
    final hub = widget.hub, info = widget.info, t = info.tracking;
    final follow = t?.follow ?? 'off';
    final shot = t?.shot ?? 'auto';
    final movement = _move ?? t?.movement ?? 0.5;
    void set({String? f, String? s, double? m}) => hub.track(info.id,
        follow: f ?? follow, person: t?.person, shot: s ?? shot, movement: m ?? movement);
    final zoom = (_zoom ?? info.zoom).clamp(info.zoomMin, info.zoomMax);

    return ListView(padding: const EdgeInsets.all(20), children: [
      Row(children: [
        const Text('Auto tracking', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const Spacer(),
        if (t != null && t.status.isNotEmpty)
          Flexible(
            child: Text(t.status,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: t.status.startsWith('Lost') || t.status.startsWith('Looking') ? Z.warn : Z.next,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5)),
          ),
      ]),
      if (!hub.snap.trackingReady)
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('The person model (yolox_nano.onnx) isn\'t installed beside the hub app, so tracking can\'t start.',
              style: TextStyle(color: Z.warn, fontSize: 12.5)),
        ),
      const SizedBox(height: 10),
      for (final f in _follow)
        _Choice(
          title: f.$2,
          info: f.$3,
          selected: follow == f.$1,
          onTap: () => set(f: f.$1),
        ),
      const SizedBox(height: 16),
      const Text('Shot size', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Row(children: [
        for (final s in const [('auto', 'Auto'), ('close', 'Close'), ('medium', 'Medium'), ('wide', 'Wide')])
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _Pill(label: s.$2, selected: shot == s.$1, onTap: follow == 'off' ? null : () => set(s: s.$1)),
            ),
          ),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        const Text('Movement', style: TextStyle(fontWeight: FontWeight.w700)),
        const Spacer(),
        Text(movement < 0.34 ? 'Calm' : movement > 0.66 ? 'Quick' : 'Steady',
            style: const TextStyle(color: Z.muted, fontSize: 12.5)),
      ]),
      Slider(
        value: movement,
        activeColor: Z.paper,
        inactiveColor: Z.lineStrong,
        onChanged: follow == 'off' ? null : (v) => setState(() => _move = v),
        onChangeEnd: (v) {
          setState(() => _move = null);
          set(m: v);
        },
      ),
      const Text('Calm suits preaching; quick suits a worship leader who walks.',
          style: TextStyle(color: Z.muted, fontSize: 12)),
      const SizedBox(height: 22),
      const Divider(),
      const SizedBox(height: 12),
      const Text('Picture', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
      const SizedBox(height: 10),
      Row(children: [
        const Text('Zoom', style: TextStyle(fontWeight: FontWeight.w700)),
        const Spacer(),
        Text('${zoom.toStringAsFixed(1)}×', style: const TextStyle(color: Z.muted)),
      ]),
      if (info.zoomMax > info.zoomMin)
        Slider(
          value: zoom,
          min: info.zoomMin,
          max: info.zoomMax,
          activeColor: Z.paper,
          inactiveColor: Z.lineStrong,
          onChanged: (v) => setState(() => _zoom = v),
          onChangeEnd: (v) {
            setState(() => _zoom = null);
            hub.zoom(info.id, v);
          },
        )
      else
        const Padding(
          padding: EdgeInsets.only(top: 4, bottom: 8),
          child: Text('This camera has no zoom the hub can change.', style: TextStyle(color: Z.muted, fontSize: 12.5)),
        ),
      if (info.isPhone) ...[
        const SizedBox(height: 6),
        Row(children: [
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Mirror picture', style: TextStyle(fontWeight: FontWeight.w700)),
              SizedBox(height: 2),
              Text('Flips left and right on the phone, here and on Program. Writing reads backwards while it\'s on.',
                  style: TextStyle(color: Z.muted, fontSize: 12)),
            ]),
          ),
          Switch(
            value: info.mirrored,
            activeTrackColor: Z.paper,
            onChanged: (v) => hub.mirror(info.id, v),
          ),
        ]),
        const SizedBox(height: 8),
      ],
      if (info.isPhone)
        const Text('Focus, exposure and white balance are set on the phone, in its camera tray (Auto by default).',
            style: TextStyle(color: Z.muted, fontSize: 12)),
      if (info.isPhone) ...[
        const SizedBox(height: 16),
        Listener(
          onPointerDown: (_) => hub.talk(info.id, true),
          onPointerUp: (_) => hub.talk(info.id, false),
          onPointerCancel: (_) => hub.talk(info.id, false),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
                color: Z.raised, borderRadius: BorderRadius.circular(8), border: Border.all(color: Z.lineStrong)),
            child: Row(children: [
              const Icon(Icons.headset_mic_outlined, size: 18),
              const SizedBox(width: 8),
              const Text('Hold to talk to this camera', style: TextStyle(fontWeight: FontWeight.w700)),
              const Spacer(),
              if (info.talking) const Text('Operator talking', style: TextStyle(color: Z.next, fontSize: 12)),
            ]),
          ),
        ),
      ],
    ]);
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.title, required this.info, required this.selected, required this.onTap});
  final String title;
  final String info;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: selected ? Z.paper : Z.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: selected ? Z.paper : Z.line)),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    style: TextStyle(fontWeight: FontWeight.w800, color: selected ? Z.ink : Z.paper)),
                Text(info,
                    style: TextStyle(fontSize: 12, color: selected ? Z.ink.withValues(alpha: 0.7) : Z.muted)),
              ]),
            ),
            if (selected) const Icon(Icons.check, color: Z.ink, size: 18),
          ]),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final off = onTap == null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        height: 34,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: selected && !off ? Z.paper : Z.raised,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: selected && !off ? Z.paper : Z.lineStrong)),
        child: Text(label,
            style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
                color: off ? Z.idle : (selected ? Z.ink : Z.paper))),
      ),
    );
  }
}
