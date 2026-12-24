// The sound mixer, always on screen beside the cameras: one strip per
// source and the Program strip, with the preset for what is happening.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'channel_screen.dart';
import 'controller.dart';
import 'model.dart';
import 'theme.dart';

const _presets = ['Preaching', 'Music', 'Podcast', 'Flat'];

class SoundPanel extends StatelessWidget {
  const SoundPanel({super.key, required this.hub});
  final HubController hub;

  @override
  Widget build(BuildContext context) {
    final s = hub.snap;
    return Container(
      color: Z.panel,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Row(children: [
          Text('Sound', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          SizedBox(width: 10),
          Text('48 kHz · into Program', style: TextStyle(color: Z.muted, fontSize: 12.5)),
        ]),
        const SizedBox(height: 12),
        const Text('What is happening now', style: TextStyle(color: Z.muted, fontSize: 12)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final p in _presets)
            _Chip(label: p, selected: s.preset == p, onTap: () => hub.preset(p)),
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: s.channels.isEmpty
                  ? const Center(
                      child: Text('Sound sources appear here as cameras and soundcards join.',
                          textAlign: TextAlign.center, style: TextStyle(color: Z.muted, fontSize: 12.5)))
                  : ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final c in s.channels)
                          _Strip(
                            name: c.name,
                            sub: c.input != null ? 'CAM ${c.input}' : 'Input',
                            db: c.faderDb,
                            peak: c.peakDb,
                            clipped: c.clipped,
                            mute: c.mute,
                            onFader: (v) => hub.fader(c.id, v),
                            onMute: () => hub.mute(c.id, !c.mute),
                            onOpen: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                builder: (_) => ChannelScreen(hub: hub, channel: c.id))),
                          ),
                      ],
                    ),
            ),
            const SizedBox(width: 8),
            _Strip(
              name: 'Program',
              sub: 'Limiter on',
              db: s.masterDb,
              peak: s.masterPeakDb,
              clipped: false,
              mute: false,
              master: true,
              onFader: hub.masterDb,
            ),
          ]),
        ),
        const SizedBox(height: 10),
        _Loudness(snap: s),
      ]),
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
