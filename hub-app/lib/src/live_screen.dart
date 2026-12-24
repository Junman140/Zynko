// The hub's one main screen: Preview and Program, the switcher buttons,
// every camera with its tally, and the sound mixer, always in view.
//
// Keys: 1–9 put a camera on Preview, Space cuts, Enter mixes.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'camera_screen.dart';
import 'controller.dart';
import 'model.dart';
import 'monitor.dart';
import 'pair_sheet.dart';
import 'outputs_sheet.dart';
import 'sound_panel.dart';
import 'theme.dart';

class LiveScreen extends StatefulWidget {
  const LiveScreen({super.key, required this.hub});
  final HubController hub;

  @override
  State<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends State<LiveScreen> {
  final _focus = FocusNode();
  bool _pairOpen = false;

  HubController get hub => widget.hub;

  @override
  void initState() {
    super.initState();
    hub.addListener(_maybeOpenPairing);
  }

  @override
  void dispose() {
    hub.removeListener(_maybeOpenPairing);
    _focus.dispose();
    super.dispose();
  }

  // A phone asking to pair opens the pairing window by itself, so the
  // operator only has to compare the code.
  void _maybeOpenPairing() {
    if (hub.pairWaiting && !_pairOpen && hub.snap.pairing.isNotEmpty) {
      hub.pairWaiting = false;
      _openPairing();
    }
  }

  Future<void> _openPairing() async {
    _pairOpen = true;
    await showDialog<void>(context: context, builder: (_) => PairSheet(hub: hub));
    _pairOpen = false;
    hub.pairWaiting = false;
    _focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.space) {
      hub.cut();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
      hub.auto();
      return KeyEventResult.handled;
    }
    final label = k.keyLabel;
    final n = int.tryParse(label);
    if (n != null && n >= 1 && n <= 9) {
      final cams = hub.snap.inputs;
      if (n <= cams.length) hub.preview(cams[n - 1].id);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: ListenableBuilder(
        listenable: hub,
        builder: (context, _) {
          final s = hub.snap;
          return Scaffold(
            body: Column(children: [
              _TopBar(
                snap: s,
                onAdd: _openPairing,
                onSound: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => SoundScreen(hub: hub))),
                onOutputs: () => showDialog<void>(
                    context: context, builder: (_) => OutputsSheet(snap: s)),
              ),
              Expanded(
                child: _SwitcherArea(hub: hub, onAdd: _openPairing),
              ),
            ]),
            floatingActionButton: hub.notes.isEmpty
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [for (final n in hub.notes) _Note(n)],
                  ),
          );
        },
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.snap, required this.onAdd, required this.onOutputs, required this.onSound});
  final HubSnapshot snap;
  final VoidCallback onAdd;
  final VoidCallback onOutputs;
  final VoidCallback onSound;

  @override
  Widget build(BuildContext context) {
    final phones = snap.inputs.where((i) => i.isPhone).length;
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: const BoxDecoration(
          color: Z.panel, border: Border(bottom: BorderSide(color: Z.line))),
      child: Row(children: [
        const Wordmark(),
        const SizedBox(width: 22),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
              color: Z.raised,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Z.line)),
          child: Row(children: [
            Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: Z.next)),
            const SizedBox(width: 8),
            const Text('Program out is on',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            const SizedBox(width: 10),
            Text('NDI “Zynko Program” · 1080p${snap.fps.round()} · stereo',
                style: const TextStyle(color: Z.muted, fontSize: 12.5)),
          ]),
        ),
        const SizedBox(width: 14),
        Text(
            '${snap.inputs.length} ${snap.inputs.length == 1 ? 'input' : 'inputs'} · '
            '${phones == 0 ? 'no phones yet' : '$phones ${phones == 1 ? 'phone' : 'phones'}'} · '
            'each also sent as its own NDI source',
            style: const TextStyle(color: Z.muted, fontSize: 12.5)),
        const Spacer(),
        if (snap.pairing.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: _Pill(
                text: '${snap.pairing.length} phone waiting to join',
                color: Z.next,
                onTap: onAdd),
          ),
        _Button(label: 'Add camera', icon: Icons.add, onTap: onAdd, primary: true),
        const SizedBox(width: 8),
        Tooltip(
          message: 'The sound mixer, sound desk and talkback',
          child: InkWell(
            onTap: onSound,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                  color: Z.raised, borderRadius: BorderRadius.circular(8), border: Border.all(color: Z.lineStrong)),
              child: Row(children: [
                const Icon(Icons.graphic_eq, size: 18),
                const SizedBox(width: 8),
                const Text('Sound mixer', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(width: 10),
                ProgramMeter(snap: snap),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _Button(label: 'Outputs', icon: Icons.output, onTap: onOutputs),
      ]),
    );
  }
}

class _SwitcherArea extends StatelessWidget {
  const _SwitcherArea({required this.hub, required this.onAdd});
  final HubController hub;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final s = hub.snap;
    final next = s.input(s.next);
    final live = s.input(s.live);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: _BigMonitor(
              hub: hub,
              input: s.next,
              label: 'PREVIEW · NEXT',
              title: next == null ? 'Nothing on Preview' : '${_num(s, next)} · ${next.name}',
              color: next == null ? Z.idle : Z.next,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: _BigMonitor(
              hub: hub,
              input: null,
              label: s.black ? 'PROGRAM · FADED TO BLACK' : 'PROGRAM · LIVE',
              title: live == null ? 'Black' : '${_num(s, live)} · ${live.name}',
              color: Z.live,
              onAir: !s.black,
            ),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          _BigButton(label: 'CUT', color: Z.live, onTap: hub.cut, hint: 'Space'),
          const SizedBox(width: 10),
          _BigButton(label: 'AUTO', color: Z.paper, onTap: hub.auto, hint: 'Enter'),
          const SizedBox(width: 10),
          _Button(
              label: s.black ? 'Back from black' : 'Fade to black',
              icon: Icons.brightness_2_outlined,
              onTap: hub.fadeToBlack,
              selected: s.black),
          const SizedBox(width: 10),
          _Button(
              label: s.talkAll ? 'Talking to all' : 'Talk to all',
              icon: Icons.headset_mic_outlined,
              onTap: () => hub.talkAll(!s.talkAll),
              selected: s.talkAll),
          const Spacer(),
          const Text('Keys: 1–9 preview · Space cut · Enter auto',
              style: TextStyle(color: Z.idle, fontSize: 12)),
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: s.inputs.isEmpty
              ? const _EmptyCameras()
              : LayoutBuilder(builder: (context, c) {
                  final cols = c.maxWidth > 1100 ? 5 : (c.maxWidth > 800 ? 4 : 3);
                  return GridView.count(
                    crossAxisCount: cols,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.25,
                    children: [
                      for (var i = 0; i < s.inputs.length; i++)
                        _CameraTile(hub: hub, info: s.inputs[i], key: ValueKey(s.inputs[i].id), number: i + 1),
                      _AddTile(onTap: onAdd),
                    ],
                  );
                }),
        ),
      ]),
    );
  }

  static int _num(HubSnapshot s, InputInfo i) => s.inputs.indexOf(i) + 1;
}

class _BigMonitor extends StatelessWidget {
  const _BigMonitor({
    required this.hub,
    required this.input,
    required this.label,
    required this.title,
    required this.color,
    this.onAir = false,
  });
  final HubController hub;
  final int? input;
  final String label;
  final String title;
  final Color color;
  final bool onAir;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(label,
            style: TextStyle(
                color: color, fontWeight: FontWeight.w800, fontSize: 11.5, letterSpacing: 1.2)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
        ),
        if (onAir)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(color: Z.live, borderRadius: BorderRadius.circular(4)),
            child: const Text('ON AIR',
                style: TextStyle(
                    color: Z.ink, fontWeight: FontWeight.w800, fontSize: 10.5, letterSpacing: 1)),
          ),
      ]),
      const SizedBox(height: 6),
      Container(
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10), border: Border.all(color: color, width: 3)),
        clipBehavior: Clip.antiAlias,
        child: input == null && label.startsWith('PREVIEW')
            ? const AspectRatio(aspectRatio: 16 / 9, child: ColoredBox(color: Colors.black))
            : Monitor(engine: hub.engine, input: input, fps: 30),
      ),
    ]);
  }
}

class _CameraTile extends StatelessWidget {
  const _CameraTile({super.key, required this.hub, required this.info, required this.number});
  final HubController hub;
  final InputInfo info;
  final int number;

  @override
  Widget build(BuildContext context) {
    final tally = info.live ? Z.live : (info.next ? Z.next : null);
    final ok = info.connected;
    return Material(
      color: Z.surface,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => hub.preview(info.id),
        onDoubleTap: () {
          hub.preview(info.id);
          hub.cut();
        },
        child: Container(
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: tally == null
                  ? Border.all(color: Z.line)
                  : Border.all(color: tally, width: 3)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: Stack(children: [
              Monitor(engine: hub.engine, input: info.id, fps: 15, expand: true),
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration:
                      BoxDecoration(color: Z.ink.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(5)),
                  child: Text('$number',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                ),
              ),
              if (info.tracking != null && info.tracking!.follow != 'off')
                Positioned(
                  left: 8,
                  bottom: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                        color: Z.ink.withValues(alpha: 0.8), borderRadius: BorderRadius.circular(5)),
                    child: Text('TRACKING · ${info.tracking!.follow.toUpperCase()}',
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                  ),
                ),
              if (tally != null)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: tally, borderRadius: BorderRadius.circular(5)),
                    child: Text(info.live ? 'LIVE' : 'NEXT',
                        style: const TextStyle(
                            color: Z.ink, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1)),
                  ),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
              child: Row(children: [
                Container(
                    width: 8,
                    height: 8,
                    decoration:
                        BoxDecoration(shape: BoxShape.circle, color: ok ? Z.next : Z.warn)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(info.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    Text(info.isPhone || info.kind == 'test_pattern' ? info.health : '${info.kindLabel} · ${info.health}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Z.muted, fontSize: 11.5)),
                  ]),
                ),
                if (info.kind != 'test_pattern')
                  _TrackButton(
                    on: (info.tracking?.follow ?? 'off') != 'off',
                    onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => CameraScreen(hub: hub, input: info.id))),
                  ),
                if (!info.isPhone && info.kind != 'test_pattern')
                  IconButton(
                    tooltip: 'Take this source out',
                    iconSize: 18,
                    visualDensity: VisualDensity.compact,
                    color: Z.muted,
                    icon: const Icon(Icons.close),
                    onPressed: () => hub.removeInput(info.id),
                  ),
                if (info.isPhone) ...[
                  _SmallButton(
                    label: info.talking ? 'Talking' : 'Talk',
                    selected: info.talking,
                    onDown: () => hub.talk(info.id, true),
                    onUp: () => hub.talk(info.id, false),
                  ),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10), border: Border.all(color: Z.lineStrong)),
        alignment: Alignment.center,
        child: const Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.add, size: 28, color: Z.muted),
          SizedBox(height: 8),
          Text('Add a camera', style: TextStyle(fontWeight: FontWeight.w700)),
          SizedBox(height: 2),
          Text('Phone, capture card or NDI', style: TextStyle(color: Z.muted, fontSize: 12)),
        ]),
      ),
    );
  }
}

class _EmptyCameras extends StatelessWidget {
  const _EmptyCameras();
  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10), border: Border.all(color: Z.line)),
      child: const Column(mainAxisSize: MainAxisSize.min, children: [
        Text('No cameras yet', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        SizedBox(height: 6),
        Text('Open Zynko Camera on a phone on the same network, then tap Add camera.',
            style: TextStyle(color: Z.muted)),
      ]),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: const BoxConstraints(maxWidth: 420),
      decoration: BoxDecoration(
          color: Z.raised,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Z.lineStrong)),
      child: Text(text, style: const TextStyle(fontSize: 13)),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({required this.label, required this.color, required this.onTap, required this.hint});
  final String label;
  final Color color;
  final VoidCallback onTap;
  final String hint;
  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: hint,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: SizedBox(
            width: 120,
            height: 48,
            child: Center(
              child: Text(label,
                  style: const TextStyle(
                      color: Z.ink, fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: 2)),
            ),
          ),
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button(
      {required this.label, required this.icon, required this.onTap, this.primary = false, this.selected = false});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final filled = primary || selected;
    return Material(
      color: filled ? Z.paper : Z.raised,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: filled ? Z.paper : Z.lineStrong)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 17, color: filled ? Z.ink : Z.paper),
            const SizedBox(width: 7),
            Text(label,
                style: TextStyle(
                    color: filled ? Z.ink : Z.paper, fontWeight: FontWeight.w700, fontSize: 13)),
          ]),
        ),
      ),
    );
  }
}

/// Hold to talk: talks while pressed.
/// Opens the camera's tracking and picture page; reads "Tracking" while on.
class _TrackButton extends StatelessWidget {
  const _TrackButton({required this.on, required this.onTap});
  final bool on;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: on ? Z.next : Z.raised,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: on ? Z.next : Z.lineStrong)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.center_focus_strong, size: 14, color: on ? Z.ink : Z.paper),
            const SizedBox(width: 5),
            Text(on ? 'Tracking' : 'Auto track',
                style: TextStyle(color: on ? Z.ink : Z.paper, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.selected, required this.onDown, required this.onUp});
  final String label;
  final bool selected;
  final VoidCallback onDown;
  final VoidCallback onUp;
  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Hold to talk to this camera',
      child: Listener(
        onPointerDown: (_) => onDown(),
        onPointerUp: (_) => onUp(),
        onPointerCancel: (_) => onUp(),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: selected ? Z.paper : Z.raised,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: selected ? Z.paper : Z.lineStrong)),
          child: Text(label,
              style: TextStyle(
                  color: selected ? Z.ink : Z.paper, fontSize: 11.5, fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.onTap});
  final String text;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20), border: Border.all(color: color)),
        child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12.5)),
      ),
    );
  }
}
