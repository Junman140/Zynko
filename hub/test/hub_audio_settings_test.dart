import 'package:control_hub/hub_audio_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('input audio settings clamp gain and delay ranges', () {
    final settings = HubAudioSettings();
    settings.setInputControl(
      'ndi:studio',
      gain: 3.0,
      muted: true,
      delayMs: -900,
    );

    expect(settings.gainFor('ndi:studio'), 2.0);
    expect(settings.mutedFor('ndi:studio'), isTrue);
    expect(settings.delayFor('ndi:studio'), -500);
  });

  test('audio state restores and serializes the persisted switcher fields', () {
    final settings = HubAudioSettings()
      ..restore({
        'programMasterAudioGain': 0.7,
        'programMasterAudioMuted': true,
        'audioFollowsVideo': false,
        'programAudioInputId': 'ndi:music',
        'ndiAudioControls': {
          'studio': {'gain': 1.3, 'muted': false, 'delayMs': 120},
        },
      });

    expect(settings.programMasterGain, 0.7);
    expect(settings.programMasterMuted, isTrue);
    expect(settings.followsVideo, isFalse);
    expect(settings.programInputId, 'ndi:music');
    expect(settings.gainFor('studio'), 1.3);
    expect(settings.toJson(), {
      'programMasterAudioGain': 0.7,
      'programMasterAudioMuted': true,
      'audioFollowsVideo': false,
      'programAudioInputId': 'ndi:music',
      'ndiAudioControls': {
        'studio': {'gain': 1.3, 'muted': false, 'delayMs': 120},
      },
    });
  });

  test('restoring malformed controls ignores invalid entries safely', () {
    final settings = HubAudioSettings()
      ..restore({
        'ndiAudioControls': {
          7: {'gain': 2},
          'bad': 'not a map',
        },
      });

    expect(settings.gainFor('bad'), 1.0);
    expect(settings.toJson()['ndiAudioControls'], isEmpty);
  });

  test('removing an input clears its audio settings', () {
    final settings = HubAudioSettings()
      ..setInputControl('ndi:feed', gain: 1.5, muted: true, delayMs: 25);

    settings.removeInput('ndi:feed');

    expect(settings.gainFor('ndi:feed'), 1.0);
    expect(settings.mutedFor('ndi:feed'), isFalse);
    expect(settings.delayFor('ndi:feed'), 0);
  });
}
