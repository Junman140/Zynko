import 'package:control_hub/ndi_audio_control_session.dart';
import 'package:control_hub/ndi_audio_mixer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  testWidgets('mixer displays sources and updates the injected audio session', (
    tester,
  ) async {
    final session = NdiAudioControlSession(
      readGain: (_) => 1,
      readMuted: (_) => false,
      readDelayMs: (_) => 0,
      readMasterGain: () => 1,
      readMasterMuted: () => false,
      persistInput: (_, {required gain, required muted, required delayMs}) {},
      persistMaster: ({required gain, required muted}) {},
      applyInput: (_, {required gain, required muted, required delayMs}) {},
      applyMaster: ({required gain, required muted}) =>
          const ZynkoResult<void>.success(null),
      onError: fail,
    );
    session.initializeInput('Camera A');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NdiAudioMixerDialog(
            session: session,
            sourceNames: const ['Camera A'],
          ),
        ),
      ),
    );

    expect(find.text('Audio mixer'), findsOneWidget);
    expect(find.text('Camera A'), findsOneWidget);
    expect(session.mutedFor('Camera A'), isFalse);
    await tester.tap(find.text('Mute input'));
    await tester.pump();
    expect(session.mutedFor('Camera A'), isTrue);
  });
}
