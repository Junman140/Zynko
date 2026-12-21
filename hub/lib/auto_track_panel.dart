import 'dart:async';

import 'package:flutter/material.dart';
import 'package:zynko_core/zynko_core.dart';

import 'auto_track_controller.dart';

/// Opens the auto tracking controls for one input. Returns whether tracking
/// is on when the dialog closes.
Future<bool> showAutoTrackDialog(
  BuildContext context, {
  required BigInt inputHandle,
  required String inputName,
  required bool initiallyEnabled,
  AutoTrackPlatform platform = const NativeAutoTrackPlatform(),
}) async {
  final controller = AutoTrackController(
    platform: platform,
    inputHandle: inputHandle,
    initiallyEnabled: initiallyEnabled,
  );
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Auto track · $inputName'),
      content: SizedBox(
        width: 460,
        child: AutoTrackPanel(controller: controller),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    ),
  );
  final enabled = controller.enabled;
  controller.dispose();
  return enabled;
}

class AutoTrackPanel extends StatefulWidget {
  const AutoTrackPanel({
    super.key,
    required this.controller,
    this.refreshInterval = const Duration(milliseconds: 250),
  });

  final AutoTrackController controller;
  final Duration refreshInterval;

  @override
  State<AutoTrackPanel> createState() => _AutoTrackPanelState();
}

class _AutoTrackPanelState extends State<AutoTrackPanel> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(
      widget.refreshInterval,
      (_) => widget.controller.refresh(),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final status = c.status;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const Key('auto-track-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Auto track'),
              subtitle: const Text(
                'Keeps people framed on program by cropping this input',
              ),
              value: c.enabled,
              onChanged: c.setEnabled,
            ),
            if (c.enabled) ...[
              SwitchListTile(
                key: const Key('auto-track-hub-detector'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Find people on this PC'),
                subtitle: Text(
                  c.detectorStarting
                      ? 'Loading the person model...'
                      : c.hubDetectorAvailable
                      ? 'Looks at this input about 10 times a second'
                      : 'Person model not found on this PC',
                ),
                value: c.hubDetectorRunning,
                onChanged: c.hubDetectorAvailable && !c.detectorStarting
                    ? (on) => unawaited(c.setHubDetector(on))
                    : null,
              ),
              const SizedBox(height: 8),
              _TallyLine(status: status),
              const SizedBox(height: 12),
              const Text('Who to follow'),
              const SizedBox(height: 6),
              SegmentedButton<AutoTrackMode>(
                key: const Key('auto-track-mode'),
                segments: const [
                  ButtonSegment(
                    value: AutoTrackMode.singlePerson,
                    label: Text('Main speaker'),
                  ),
                  ButtonSegment(
                    value: AutoTrackMode.group,
                    label: Text('Everyone'),
                  ),
                  ButtonSegment(
                    value: AutoTrackMode.autoSpeaker,
                    label: Text('Most active'),
                  ),
                ],
                emptySelectionAllowed: true,
                selected: {
                  if (status != null &&
                      status.mode != AutoTrackMode.followPerson)
                    status.mode,
                },
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) c.setMode(s.first);
                },
              ),
              const SizedBox(height: 12),
              const Text('Shot size'),
              const SizedBox(height: 6),
              SegmentedButton<AutoTrackShot>(
                key: const Key('auto-track-shot'),
                segments: const [
                  ButtonSegment(value: AutoTrackShot.auto, label: Text('Auto')),
                  ButtonSegment(
                    value: AutoTrackShot.close,
                    label: Text('Close'),
                  ),
                  ButtonSegment(
                    value: AutoTrackShot.medium,
                    label: Text('Medium'),
                  ),
                  ButtonSegment(value: AutoTrackShot.wide, label: Text('Wide')),
                ],
                emptySelectionAllowed: true,
                selected: const {},
                onSelectionChanged: (s) {
                  if (s.isNotEmpty) c.setShot(s.first);
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text('Max zoom'),
                  Expanded(
                    child: Slider(
                      key: const Key('auto-track-max-zoom'),
                      min: 1,
                      max: 4,
                      divisions: 12,
                      label: '${c.settings.maxZoom.toStringAsFixed(2)}x',
                      value: c.settings.maxZoom,
                      onChanged: c.setMaxZoom,
                    ),
                  ),
                  Text('${c.settings.maxZoom.toStringAsFixed(2)}x'),
                ],
              ),
              const Divider(),
              Text('People (${status?.people.length ?? 0})'),
              if (status == null || status.people.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No one detected yet.',
                    style: TextStyle(color: Colors.white60),
                  ),
                )
              else
                for (final person in status.people)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      person.walking ? Icons.directions_walk : Icons.person,
                      color: person.active
                          ? const Color(0xFF4DDD9D)
                          : Colors.amber,
                    ),
                    title: Text(person.label),
                    subtitle: Text(
                      person.active ? 'In view' : 'Hidden, holding',
                    ),
                    trailing:
                        status.focusedId == person.id &&
                            status.mode == AutoTrackMode.followPerson
                        ? const Chip(label: Text('Following'))
                        : TextButton(
                            onPressed: () => c.follow(person.id),
                            child: const Text('Follow'),
                          ),
                  ),
            ],
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  c.error!,
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _TallyLine extends StatelessWidget {
  const _TallyLine({required this.status});

  final AutoTrackStatus? status;

  @override
  Widget build(BuildContext context) {
    final tally = status?.tally ?? AutoTrackTally.lost;
    final (color, text) = switch (tally) {
      AutoTrackTally.tracking => (
        const Color(0xFF4DDD9D),
        'Tracking ${status!.targetLabel}',
      ),
      AutoTrackTally.holding => (
        Colors.amber,
        'Holding ${status!.targetLabel}',
      ),
      AutoTrackTally.lost => (
        const Color(0xFFFF514A),
        'Searching, showing wide',
      ),
    };
    final zoom = status?.cropZoom ?? 1.0;
    return Row(
      children: [
        Icon(Icons.circle, size: 12, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, key: const Key('auto-track-tally'))),
        Text('${zoom.toStringAsFixed(2)}x'),
      ],
    );
  }
}

/// Draws tracked boxes and the program crop over an input preview.
class AutoTrackOverlayPainter extends CustomPainter {
  AutoTrackOverlayPainter(this.status);

  final AutoTrackStatus? status;

  @override
  void paint(Canvas canvas, Size size) {
    final s = status;
    if (s == null) return;
    for (final p in s.people) {
      final focused = p.id == s.focusedId;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = focused ? 2.5 : 1.2
        ..color = focused
            ? const Color(0xFF4DDD9D)
            : (p.active ? Colors.white70 : Colors.amber);
      canvas.drawRect(
        Rect.fromLTWH(
          p.x * size.width,
          p.y * size.height,
          p.w * size.width,
          p.h * size.height,
        ),
        paint,
      );
    }
    final w = size.width / s.cropZoom;
    final h = size.height / s.cropZoom;
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(s.cropCx * size.width, s.cropCy * size.height),
        width: w,
        height: h,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFFFF514A),
    );
  }

  @override
  bool shouldRepaint(AutoTrackOverlayPainter oldDelegate) =>
      oldDelegate.status != status;
}
