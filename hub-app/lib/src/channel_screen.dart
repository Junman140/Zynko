// One sound channel in full: what is plugged in, the clean-up in the order
// it happens, tone, level, pan and lip-sync delay.

import 'package:flutter/material.dart';

import 'controller.dart';
import 'model.dart';
import 'theme.dart';

const _presets = [
  ('Speech', 'Pastor, MC, prayer'),
  ('Singing', 'Lead singer or choir'),
  ('Instrument', 'Keyboard, guitar, drums'),
  ('Line', 'Band desk or playback'),
];

class ChannelScreen extends StatelessWidget {
  const ChannelScreen({super.key, required this.hub, required this.channel});
  final HubController hub;
  final int channel;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) {
        final c = hub.snap.channel(channel);
        return Scaffold(
          body: Column(children: [
            Container(
              height: 56,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: const BoxDecoration(
                  color: Z.panel, border: Border(bottom: BorderSide(color: Z.line))),
              child: Row(children: [
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Z.paper),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: const Text('Back to live', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 16),
                Text(c == null ? 'Sound' : 'Sound · ${c.name}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(width: 12),
                if (c != null)
                  Text(c.input != null ? 'From: CAM ${c.input} microphone · 48 kHz' : 'From: sound input · 48 kHz',
                      style: const TextStyle(color: Z.muted, fontSize: 12.5)),
              ]),
            ),
            Expanded(
              child: c == null
                  ? const Center(child: Text('This sound source has left.', style: TextStyle(color: Z.muted)))
                  : _Body(hub: hub, c: c),
            ),
          ]),
        );
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.hub, required this.c});
  final HubController hub;
  final ChannelInfo c;

  void _set(Map<String, Object?> m) => hub.channel(c.id, m);

  String? get _activePreset {
    if (c.highPassHz == 100 && c.leveller && c.midDb == 1.5) return 'Speech';
    if (c.highPassHz == 80 && c.leveller && c.highDb == 1.5) return 'Singing';
    if (c.highPassHz == 40 && !c.leveller && c.midDb == 0) return 'Instrument';
    if (c.highPassHz == 0 && !c.leveller && c.midDb == 0 && c.lowDb == 0 && c.highDb == 0) return 'Line';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final active = _activePreset;
    return ListView(padding: const EdgeInsets.all(24), children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _Label('WHAT IS PLUGGED IN: ONE TAP SETS EVERYTHING BELOW'),
            Row(children: [
              for (final p in _presets)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: _PresetCard(
                      name: p.$1,
                      info: p.$2,
                      selected: active == p.$1,
                      onTap: () => hub.channelPreset(c.id, p.$1),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 26),
            const _Label('CLEAN-UP, IN ORDER'),
            _Stage(
              name: 'Input level',
              info: 'How hot the source comes in, before anything else.',
              value: _db(c.gainDb),
              child: _slider(c.gainDb, -20, 40, (v) => _set({'gain_db': v})),
            ),
            _Stage(
              name: 'Rumble cut',
              info: 'Removes stage thumps, wind and air-conditioning hum.',
              value: c.highPassHz <= 0 ? 'Off' : '${c.highPassHz.round()} Hz',
              child: _slider(c.highPassHz, 0, 200, (v) => _set({'high_pass_hz': v < 15 ? 0 : v})),
            ),
            _Stage(
              name: 'Leveller',
              info: 'Evens out a soft prayer and a shout so both are heard.',
              value: c.leveller ? 'On' : 'Off',
              child: Align(
                alignment: Alignment.centerLeft,
                child: Switch(
                  value: c.leveller,
                  activeThumbColor: Z.ink,
                  activeTrackColor: Z.paper,
                  onChanged: (v) => _set({'leveller': v}),
                ),
              ),
            ),
            const SizedBox(height: 26),
            _Label('TONE (EQ)  ·  Low ${_db(c.lowDb)} · Mid ${_db(c.midDb)} at ${_hz(c.midHz)} · High ${_db(c.highDb)}'),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: _box,
              child: Row(children: [
                Expanded(child: _Knob('Low', _db(c.lowDb), _slider(c.lowDb, -15, 15, (v) => _set({'low_db': v})))),
                Expanded(child: _Knob('Mid', _db(c.midDb), _slider(c.midDb, -15, 15, (v) => _set({'mid_db': v})))),
                Expanded(
                    child: _Knob('Mid at', _hz(c.midHz),
                        _slider(c.midHz, 200, 8000, (v) => _set({'mid_hz': v})))),
                Expanded(child: _Knob('High', _db(c.highDb), _slider(c.highDb, -15, 15, (v) => _set({'high_db': v})))),
              ]),
            ),
            const SizedBox(height: 26),
            const _Label('LEVEL AND PLACE'),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: _box,
              child: Column(children: [
                Row(children: [
                  Expanded(
                      child: _Knob('Level', _db(c.faderDb),
                          _slider(c.faderDb, -60, 10, (v) => _set({'fader_db': v})))),
                  const SizedBox(width: 16),
                  Column(children: [
                    const Text('Mute', style: TextStyle(color: Z.muted, fontSize: 12)),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () => _set({'mute': !c.mute}),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        width: 56,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: c.mute ? Z.live : Z.raised,
                            borderRadius: BorderRadius.circular(6),
                            border: c.mute ? null : Border.all(color: Z.lineStrong)),
                        child: Text(c.mute ? 'Muted' : 'Mute',
                            style: TextStyle(
                                color: c.mute ? Z.ink : Z.paper, fontWeight: FontWeight.w800, fontSize: 12)),
                      ),
                    ),
                  ]),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                      child: _Knob('Pan', _pan(c.pan),
                          _slider(c.pan, -1, 1, (v) => _set({'pan': v.abs() < 0.05 ? 0 : v})))),
                  const SizedBox(width: 16),
                  Expanded(
                      child: _Knob('Lip-sync delay', '${c.delayMs.round()} ms',
                          _slider(c.delayMs, 0, 500, (v) => _set({'delay_ms': v})))),
                ]),
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text(
                      'If lips move before the words are heard, add delay until they line up. Phone sound already arrives a little late, so it usually needs none.',
                      style: TextStyle(color: Z.muted, fontSize: 12)),
                ),
              ]),
            ),
          ]),
        ),
      ),
    ]);
  }

  static const _box = BoxDecoration(
      color: Z.surface,
      borderRadius: BorderRadius.all(Radius.circular(10)),
      border: Border.fromBorderSide(BorderSide(color: Z.line)));

  static String _db(double v) {
    final r = (v * 2).round() / 2;
    if (r == 0) return '0 dB';
    final t = r == r.roundToDouble() ? r.abs().toStringAsFixed(0) : r.abs().toStringAsFixed(1);
    return r > 0 ? '+$t dB' : '−$t dB';
  }

  static String _hz(double v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(1)} kHz' : '${v.round()} Hz';

  static String _pan(double v) {
    if (v.abs() < 0.05) return 'Centre';
    final pct = (v.abs() * 100).round();
    return v < 0 ? 'Left $pct%' : 'Right $pct%';
  }

  static Widget _slider(double value, double min, double max, ValueChanged<double> onEnd) {
    return _LiveSlider(value: value, min: min, max: max, onEnd: onEnd);
  }
}

/// A slider that moves freely and sends only when let go.
class _LiveSlider extends StatefulWidget {
  const _LiveSlider({required this.value, required this.min, required this.max, required this.onEnd});
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onEnd;
  @override
  State<_LiveSlider> createState() => _LiveSliderState();
}

class _LiveSliderState extends State<_LiveSlider> {
  double? _drag;
  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
          activeTrackColor: Z.paper,
          inactiveTrackColor: Z.lineStrong,
          thumbColor: Z.paper,
          trackHeight: 3,
          overlayShape: SliderComponentShape.noOverlay),
      child: Slider(
        value: (_drag ?? widget.value).clamp(widget.min, widget.max),
        min: widget.min,
        max: widget.max,
        onChanged: (v) {
          setState(() => _drag = v);
          widget.onEnd(v);
        },
        onChangeEnd: (v) => setState(() => _drag = null),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text,
            style: const TextStyle(color: Z.muted, fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1)),
      );
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({required this.name, required this.info, required this.selected, required this.onTap});
  final String name;
  final String info;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: selected ? Z.paper : Z.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: selected ? Z.paper : Z.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name,
              style: TextStyle(
                  fontWeight: FontWeight.w800, fontSize: 14, color: selected ? Z.ink : Z.paper)),
          const SizedBox(height: 3),
          Text(info, style: TextStyle(fontSize: 12, color: selected ? Z.ink.withValues(alpha: 0.7) : Z.muted)),
        ]),
      ),
    );
  }
}

class _Stage extends StatelessWidget {
  const _Stage({required this.name, required this.info, required this.value, required this.child});
  final String name;
  final String info;
  final String value;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: _Body._box,
      child: Row(children: [
        SizedBox(
          width: 320,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Text(value, style: const TextStyle(color: Z.next, fontWeight: FontWeight.w700, fontSize: 12.5)),
            ]),
            const SizedBox(height: 2),
            Text(info, style: const TextStyle(color: Z.muted, fontSize: 12)),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(child: child),
      ]),
    );
  }
}

class _Knob extends StatelessWidget {
  const _Knob(this.label, this.value, this.child);
  final String label;
  final String value;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Text(label, style: const TextStyle(color: Z.muted, fontSize: 12)),
        const SizedBox(width: 8),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
      ]),
      child,
    ]);
  }
}
