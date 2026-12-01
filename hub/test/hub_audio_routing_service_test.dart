import 'package:control_hub/hub_audio_routing_service.dart';
import 'package:control_hub/hub_audio_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('publishes input and master updates and exposes clamped values', () {
    final settings = HubAudioSettings();
    final broadcasts = <String>[];
    final service = HubAudioRoutingService(
      settings: settings,
      actionsBlocked: () => false,
      sourceIsOnline: (_) => true,
      broadcast: broadcasts.add,
    );

    service.setInput(sourceName: 'feed', gain: 3, muted: true, delayMs: -900);
    service.setProgramMaster(gain: -1, muted: true);

    expect(service.gain('feed'), 2);
    expect(service.muted('feed'), isTrue);
    expect(service.delayMs('feed'), -500);
    expect(settings.programMasterGain, 0);
    expect(settings.programMasterMuted, isTrue);
    expect(broadcasts, ['audio', 'audio']);
  });

  test('rejects program sources that are blocked, missing, or offline', () {
    final settings = HubAudioSettings();
    final broadcasts = <String>[];
    var blocked = false;
    final service = HubAudioRoutingService(
      settings: settings,
      actionsBlocked: () => blocked,
      sourceIsOnline: (id) => id == 'online-feed',
      broadcast: broadcasts.add,
    );

    expect(
      service.setProgramSource(followsVideo: false, inputId: 'offline-feed'),
      isFalse,
    );
    expect(service.setProgramSource(followsVideo: false), isFalse);
    expect(broadcasts, isEmpty);

    blocked = true;
    expect(service.setProgramSource(followsVideo: true), isFalse);
    expect(broadcasts, isEmpty);

    blocked = false;
    expect(
      service.setProgramSource(followsVideo: false, inputId: 'online-feed'),
      isTrue,
    );
    expect(settings.followsVideo, isFalse);
    expect(settings.programInputId, 'online-feed');
    expect(broadcasts, ['audio']);

    expect(service.setProgramSource(followsVideo: true), isTrue);
    expect(settings.followsVideo, isTrue);
    expect(settings.programInputId, isNull);
    expect(broadcasts, ['audio', 'audio']);
  });
}
