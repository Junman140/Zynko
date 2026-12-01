import 'package:control_hub/ndi_audio_control_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test(
    'loads input controls, persists edits, and applies them to receiver',
    () {
      final fake = _FakeAudioPort();
      final session = fake.createSession();

      session.initializeInput('Camera A');
      expect(fake.appliedInputs.single, {
        'source': 'Camera A',
        'gain': 1.25,
        'muted': true,
        'delay': 40,
      });

      session.setInputGain('Camera A', 0.75);
      session.setInputMuted('Camera A', false);
      session.setInputDelay('Camera A', -25);
      expect(session.gainFor('Camera A'), 0.75);
      expect(session.mutedFor('Camera A'), isFalse);
      expect(session.delayFor('Camera A'), -25);
      expect(fake.persistedInputs, hasLength(3));
      expect(fake.appliedInputs.last, {
        'source': 'Camera A',
        'gain': 0.75,
        'muted': false,
        'delay': -25,
      });
    },
  );

  test('persists master state and reports native apply failures', () {
    final fake = _FakeAudioPort()..failMaster = true;
    final session = fake.createSession();

    session.setMaster(gain: 1.8, muted: true);

    expect(session.masterGain, 1.8);
    expect(session.masterMuted, isTrue);
    expect(fake.persistedMaster, [(1.8, true)]);
    expect(fake.errors, ['Could not update NDI program audio.']);
  });

  test(
    'reports input apply errors without losing persisted control changes',
    () {
      final fake = _FakeAudioPort()..failInput = true;
      final session = fake.createSession();

      session.setInputGain('Camera B', 1.4);

      expect(fake.persistedInputs.single['gain'], 1.4);
      expect(fake.errors, ['NDI input audio control could not be applied.']);
    },
  );
}

class _FakeAudioPort {
  final appliedInputs = <Map<String, Object>>[];
  final persistedInputs = <Map<String, Object>>[];
  final persistedMaster = <(double, bool)>[];
  final errors = <String>[];
  bool failInput = false;
  bool failMaster = false;

  NdiAudioControlSession createSession() => NdiAudioControlSession(
    readGain: (_) => 1.25,
    readMuted: (_) => true,
    readDelayMs: (_) => 40,
    readMasterGain: () => 1,
    readMasterMuted: () => false,
    persistInput: (source, {required gain, required muted, required delayMs}) {
      persistedInputs.add({
        'source': source,
        'gain': gain,
        'muted': muted,
        'delay': delayMs,
      });
    },
    persistMaster: ({required gain, required muted}) {
      persistedMaster.add((gain, muted));
    },
    applyInput: (source, {required gain, required muted, required delayMs}) {
      if (failInput) throw StateError('input failed');
      appliedInputs.add({
        'source': source,
        'gain': gain,
        'muted': muted,
        'delay': delayMs,
      });
    },
    applyMaster: ({required gain, required muted}) {
      if (failMaster) {
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'ndi.program_output_audio_update_failed',
            message: 'Could not update NDI program audio.',
          ),
        );
      }
      return const ZynkoResult<void>.success(null);
    },
    onError: errors.add,
  );
}
