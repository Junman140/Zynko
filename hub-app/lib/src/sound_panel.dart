// The Sound page: the whole mixer on a page of its own, one click from the
// live screen. The sound desk (soundcards) is what goes out on Program;
// camera mics are for talkback and start muted; talkback sits apart.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'channel_screen.dart';
import 'controller.dart';
import 'model.dart';
import 'theme.dart';

const _presets = ['Preaching', 'Music', 'Podcast', 'Flat'];

class SoundScreen extends StatelessWidget {
  const SoundScreen({super.key, required this.hub});
  final HubController hub;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final s = hub.snap;
        final desk = s.channels.where((c) => c.isDesk).toList();
        final cams = s.channels.where((c) => !c.isDesk).toList();
        return Scaffold(
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Z.line))),
              child: Row(children: [
                TextButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.arrow_back, size: 18, color: Z.paper),
                  label: const Text('Back to live',
                      style: TextStyle(color: Z.paper, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 14),
                const Text('Sound', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                const SizedBox(width: 12),
                const Text('The sound desk goes out on Program, 48 kHz',
                    style: TextStyle(color: Z.muted, fontSize: 12.5)),
                const Spacer(),
                _Loudness(snap: s),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        const Text('What is happening now', style: TextStyle(color: Z.muted, fontSize: 12.5)),
                        const SizedBox(width: 12),
                        for (final p in _presets)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _Chip(label: p, selected: s.preset == p, onTap: () => hub.preset(p)),
                          ),
                      ]),
                      const SizedBox(height: 16),
                      _Section(
                        grow: 3,
                        title: 'Sound desk',
                        sub: 'Soundcards and USB audio interfaces. This is the sound that goes out.',
                        action: _AddSoundButton(hub: hub),
                        child: desk.isEmpty
                            ? _Empty(
                                s.soundcardSupported
                                    ? 'Nothing from the sound desk yet. Plug in the soundcard and press Add sound input.'
                                    : 'Soundcard input works in the Windows hub. This test build on Linux can\'t open one.',
                              )
                            : _Strips(hub: hub, channels: desk),
                      ),
                      const SizedBox(height: 14),
                      _Section(
                        grow: 2,
                        title: 'Camera mics',
                        sub: 'Off by default: camera sound is for talkback. Unmute one only if you need it.',
                        child: cams.isEmpty
                            ? const _Empty('Each camera\'s own mic shows here, muted.')
                            : _Strips(hub: hub, channels: cams),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(
                    width: 96,
                    child: _Strip(
                      name: 'Program',
                      sub: 'Limiter on',
                      db: s.masterDb,
                      peak: s.masterPeakDb,
                      clipped: false,
                      mute: false,
                      master: true,
                      onFader: hub.masterDb,
                    ),
                  ),
                  const SizedBox(width: 16),
                  SizedBox(width: 300, child: _Talkback(hub: hub)),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.sub, required this.child, this.action, this.grow = 1});
  final String title;
  final String sub;
  final Widget child;
  final Widget? action;
  final int grow;
  @override
  Widget build(BuildContext context) {
    return Expanded(
      flex: grow,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: Z.panel, borderRadius: BorderRadius.circular(10), border: Border.all(color: Z.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            const SizedBox(width: 10),
            Expanded(
                child: Text(sub,
                    overflow: TextOverflow.ellipsis, style: const TextStyle(color: Z.muted, fontSize: 12))),
            ?action,
          ]),
          const SizedBox(height: 10),
          Expanded(child: child),
        ]),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Center(
      child: Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Z.muted, fontSize: 13)));
}

class _Strips extends StatelessWidget {
  const _Strips({required this.hub, required this.channels});
  final HubController hub;
  final List<ChannelInfo> channels;
  @override
  Widget build(BuildContext context) {
    return ListView(scrollDirection: Axis.horizontal, children: [
      for (final c in channels)
        _Strip(
          name: c.name,
          sub: c.input != null ? 'CAM ${c.input}' : 'Sound desk',
          db: c.faderDb,
          peak: c.peakDb,
          clipped: c.clipped,
          mute: c.mute,
          onFader: (v) => hub.fader(c.id, v),
          onMute: () => hub.mute(c.id, !c.mute),
          onOpen: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => ChannelScreen(hub: hub, channel: c.id))),
        ),
    ]);
  }
}

class _AddSoundButton extends StatelessWidget {
  const _AddSoundButton({required this.hub});
  final HubController hub;
  @override
  Widget build(BuildContext context) {
    final s = hub.snap;
    return FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: Z.paper, foregroundColor: Z.ink),
      onPressed: !s.soundcardSupported
          ? null
          : () => showDialog<void>(context: context, builder: (_) => _SoundInputs(hub: hub)),
      icon: const Icon(Icons.add, size: 18),
      label: const Text('Add sound input', style: TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}

class _SoundInputs extends StatelessWidget {
  const _SoundInputs({required this.hub});
  final HubController hub;
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final devices = hub.snap.soundDevices;
        return AlertDialog(
          backgroundColor: Z.panel,
          title: const Text('Add sound input'),
          content: SizedBox(
            width: 520,
            child: devices.isEmpty
                ? const Text('No soundcard found. Plug in the sound desk\'s USB cable; it appears here by itself.',
                    style: TextStyle(color: Z.muted))
                : Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final d in devices)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(children: [
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(d.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                              Text(
                                  '${d.channels} ${d.channels == 1 ? 'input' : 'inputs'} · ${d.sampleRate ~/ 1000} kHz'
                                  '${d.isDefault ? ' · computer default' : ''}',
                                  style: const TextStyle(color: Z.muted, fontSize: 12)),
                            ]),
                          ),
                          if (d.inUse)
                            TextButton(
                                onPressed: () => hub.removeSoundcard(d.name),
                                child: const Text('Take out', style: TextStyle(color: Z.live)))
                          else ...[
                            OutlinedButton(
                                onPressed: () {
                                  hub.addSoundcard(d.name);
                                  Navigator.of(context).pop();
                                },
                                child: Text(d.channels >= 2 ? 'Add as stereo (1-2)' : 'Add')),
                            if (d.channels > 2) ...[
                              const SizedBox(width: 6),
                              OutlinedButton(
                                  onPressed: () {
                                    hub.addSoundcard(d.name, layout: 'each');
                                    Navigator.of(context).pop();
                                  },
                                  child: Text('Each input (${d.channels})')),
                            ],
                          ],
                        ]),
                      ),
                  ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
        );
      },
    );
  }
}

/// Talkback (comms): the hub operator and the camera operators, apart from
/// the mix. Nothing here goes out on Program.
class _Talkback extends StatelessWidget {
  const _Talkback({required this.hub});
  final HubController hub;
  @override
  Widget build(BuildContext context) {
    final s = hub.snap;
    final phones = s.inputs.where((i) => i.isPhone).toList();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: Z.panel, borderRadius: BorderRadius.circular(10), border: Border.all(color: Z.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Talkback', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 2),
        const Text('Comms with camera operators on their earpieces. Never goes out on Program.',
            style: TextStyle(color: Z.muted, fontSize: 12)),
        if (s.talkbackProblem != null) ...[
          const SizedBox(height: 10),
          Text(s.talkbackProblem!, style: const TextStyle(color: Z.warn, fontSize: 12.5, fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 12),
        GestureDetector(
          onTapDown: (_) => hub.talkAll(true),
          onTapUp: (_) => hub.talkAll(false),
          onTapCancel: () => hub.talkAll(false),
          child: Container(
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: s.talkAll ? Z.paper : Z.raised,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: Z.lineStrong)),
            child: Text(s.talkAll ? 'Talking to all' : 'Hold to talk to all',
                style: TextStyle(fontWeight: FontWeight.w800, color: s.talkAll ? Z.ink : Z.paper)),
          ),
        ),
        const SizedBox(height: 12),
        if (phones.isEmpty)
          const Text('Camera operators appear here when their phones join.',
              style: TextStyle(color: Z.muted, fontSize: 12.5)),
        for (final p in phones)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(shape: BoxShape.circle, color: p.talking ? Z.next : Z.idle)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(p.talking ? '${p.name} is talking to you' : p.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: p.talking ? FontWeight.w800 : FontWeight.w600)),
              ),
              GestureDetector(
                onTapDown: (_) => hub.talk(p.id, true),
                onTapUp: (_) => hub.talk(p.id, false),
                onTapCancel: () => hub.talk(p.id, false),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                      color: Z.raised,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: Z.lineStrong)),
                  child: const Text('Hold to talk', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}

/// A small Program level for the live screen's top bar.
class ProgramMeter extends StatelessWidget {
  const ProgramMeter({super.key, required this.snap});
  final HubSnapshot snap;
  @override
  Widget build(BuildContext context) {
    final level = ((snap.masterPeakDb + 60) / 60).clamp(0.0, 1.0);
    return Container(
      width: 70,
      height: 8,
      decoration: BoxDecoration(color: Z.ink, borderRadius: BorderRadius.circular(3)),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: level,
        child: Container(
            decoration: BoxDecoration(
                color: snap.masterPeakDb > -3 ? Z.warn : Z.next, borderRadius: BorderRadius.circular(3))),
      ),
    );
  }
}

class _Loudness extends StatelessWidget {
  const _Loudness({required this.snap});
  final HubSnapshot snap;
  @override
  Widget build(BuildContext context) {
    final rms = snap.masterRmsDb;
    final (text, color) = rms < -40
        ? ('Quiet: nothing much coming in', Z.idle)
        : rms > -10
            ? ('Too loud: turn the Program fader down', Z.warn)
            : ('Level is good', Z.next);
    return Row(children: [
      Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
      const SizedBox(width: 8),
      Text(text, style: const TextStyle(fontSize: 12.5)),
    ]);
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.name,
    required this.sub,
    required this.db,
    required this.peak,
    required this.clipped,
    required this.mute,
    required this.onFader,
    this.onMute,
    this.onOpen,
    this.master = false,
  });
  final String name;
  final String sub;
  final double db;
  final double peak;
  final bool clipped;
  final bool mute;
  final bool master;
  final ValueChanged<double> onFader;
  final VoidCallback? onMute;
  final VoidCallback? onOpen;

  // Meter: -60 dB at the bottom, 0 dB at the top.
  static double _meter(double db) => ((db + 60) / 60).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final level = _meter(peak);
    return Container(
      width: 72,
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: BoxDecoration(
          color: master ? const Color(0xFF1D1D21) : const Color(0xFF1A1A1D),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: master ? Z.lineStrong : const Color(0xFF2A2A30))),
      child: Column(children: [
        InkWell(
          onTap: onOpen,
          borderRadius: BorderRadius.circular(4),
          child: Tooltip(
            message: onOpen == null ? '' : 'Open this channel',
            child: Column(children: [
              Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                      decoration: onOpen == null ? null : TextDecoration.underline,
                      decorationColor: Z.idle)),
              Text(sub,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Z.muted, fontSize: 10.5)),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            // Level meter.
            Container(
              width: 8,
              decoration: BoxDecoration(color: Z.ink, borderRadius: BorderRadius.circular(3)),
              alignment: Alignment.bottomCenter,
              child: FractionallySizedBox(
                heightFactor: level,
                child: Container(
                  decoration: BoxDecoration(
                    color: (clipped || peak > -3 ? Z.warn : Z.next).withValues(alpha: mute ? 0.25 : 1),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            // Fader, -60 to +10 dB.
            RotatedBox(
              quarterTurns: 3,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: Z.lineStrong,
                  inactiveTrackColor: Z.lineStrong,
                  thumbColor: Z.paper,
                  overlayShape: SliderComponentShape.noOverlay,
                  thumbShape: const _FaderThumb(),
                ),
                child: Slider(
                  value: db.clamp(-60, 10),
                  min: -60,
                  max: 10,
                  onChanged: onFader,
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(_dbText(db), style: const TextStyle(fontSize: 11, color: Z.muted)),
        const SizedBox(height: 6),
        if (onMute != null)
          InkWell(
            onTap: onMute,
            borderRadius: BorderRadius.circular(5),
            child: Container(
              width: 28,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                  color: mute ? Z.live : Z.raised,
                  borderRadius: BorderRadius.circular(5),
                  border: mute ? null : Border.all(color: const Color(0xFF34343B))),
              child: Text('M',
                  style: TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 11, color: mute ? Z.ink : Z.muted)),
            ),
          )
        else
          const SizedBox(height: 24),
      ]),
    );
  }

  static String _dbText(double db) {
    if (db <= -59.5) return '−∞';
    final v = db.round();
    return v > 0 ? '+$v dB' : v == 0 ? '0 dB' : '−${v.abs()} dB';
  }
}

class _FaderThumb extends SliderComponentShape {
  const _FaderThumb();
  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(12, 24);
  @override
  void paint(PaintingContext context, Offset center,
      {required Animation<double> activationAnimation,
      required Animation<double> enableAnimation,
      required bool isDiscrete,
      required TextPainter labelPainter,
      required RenderBox parentBox,
      required SliderThemeData sliderTheme,
      required TextDirection textDirection,
      required double value,
      required double textScaleFactor,
      required Size sizeWithOverflow}) {
    // Drawn sideways because the slider is rotated: a wide, flat cap.
    final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 12, height: 24), const Radius.circular(3));
    context.canvas.drawRRect(r, Paint()..color = Z.paper);
    context.canvas.drawLine(Offset(center.dx, center.dy - 8), Offset(center.dx, center.dy + 8),
        Paint()
          ..color = Z.ink
          ..strokeWidth = math.max(1, 1.5));
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
            color: selected ? Z.paper : Z.raised,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: selected ? Z.paper : Z.lineStrong)),
        child: Text(label,
            style: TextStyle(
                color: selected ? Z.ink : Z.paper, fontWeight: FontWeight.w700, fontSize: 12.5)),
      ),
    );
  }
}
