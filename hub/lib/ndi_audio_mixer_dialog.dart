import 'package:flutter/material.dart';

import 'ndi_audio_control_session.dart';

Future<void> showNdiAudioMixerDialog({
  required BuildContext context,
  required NdiAudioControlSession session,
  required List<String> sourceNames,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      NdiAudioMixerDialog(session: session, sourceNames: sourceNames),
);

class NdiAudioMixerDialog extends StatelessWidget {
  const NdiAudioMixerDialog({
    super.key,
    required this.session,
    required this.sourceNames,
  });

  final NdiAudioControlSession session;
  final List<String> sourceNames;

  @override
  Widget build(BuildContext context) => StatefulBuilder(
    builder: (context, setDialogState) => AlertDialog(
      title: const Text('Audio mixer'),
      content: SizedBox(
        width: 460,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text('Master', style: Theme.of(context).textTheme.titleSmall),
            Slider(
              value: session.masterGain.clamp(0, 2),
              min: 0,
              max: 2,
              label: '${(session.masterGain * 100).round()}%',
              onChanged: (gain) {
                session.setMaster(gain: gain);
                setDialogState(() {});
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mute master'),
              value: session.masterMuted,
              onChanged: (muted) {
                session.setMaster(muted: muted);
                setDialogState(() {});
              },
            ),
            const Divider(),
            for (final sourceName in sourceNames) ...[
              Text(sourceName, style: Theme.of(context).textTheme.titleSmall),
              Slider(
                value: session.gainFor(sourceName).clamp(0, 2),
                min: 0,
                max: 2,
                label: '${(session.gainFor(sourceName) * 100).round()}%',
                onChanged: (gain) {
                  session.setInputGain(sourceName, gain);
                  setDialogState(() {});
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Mute input'),
                value: session.mutedFor(sourceName),
                onChanged: (muted) {
                  session.setInputMuted(sourceName, muted);
                  setDialogState(() {});
                },
              ),
              Text('Audio delay: ${session.delayFor(sourceName)} ms'),
              Slider(
                value: session.delayFor(sourceName).clamp(-250, 250).toDouble(),
                min: -250,
                max: 250,
                onChanged: (value) {
                  session.setInputDelay(sourceName, value.round());
                  setDialogState(() {});
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}
