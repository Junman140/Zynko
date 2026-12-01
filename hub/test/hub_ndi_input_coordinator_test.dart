import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

import 'package:control_hub/hub_audio_settings.dart';
import 'package:control_hub/hub_ndi_input_catalog.dart';
import 'package:control_hub/hub_ndi_input_coordinator.dart';
import 'package:control_hub/hub_switcher_bus.dart';
import 'package:control_hub/hub_switcher_transition_service.dart';

void main() {
  group('HubNdiInputCoordinator', () {
    late HubNdiInputCatalog catalog;
    late HubAudioSettings audio;
    late HubSwitcherBus bus;
    late HubSwitcherTransitionService transitions;
    late List<String> broadcasts;
    var cameraIds = <String>{'camera-1'};
    var syncCount = 0;
    var emitCount = 0;
    var fadeCancelCount = 0;
    var diagnosticsPublishCount = 0;
    late HubNdiInputCoordinator coordinator;

    setUp(() {
      catalog = HubNdiInputCatalog();
      audio = HubAudioSettings();
      bus = HubSwitcherBus();
      transitions = HubSwitcherTransitionService();
      broadcasts = [];
      syncCount = 0;
      emitCount = 0;
      fadeCancelCount = 0;
      diagnosticsPublishCount = 0;
      coordinator = HubNdiInputCoordinator(
        catalog: catalog,
        audioSettings: audio,
        switcherBus: bus,
        transitions: transitions,
        cameraExists: (cameraId) => cameraIds.contains(cameraId),
        syncTallies: () => syncCount++,
        emit: () => emitCount++,
        broadcast: broadcasts.add,
        cancelFadeToBlack: () => fadeCancelCount++,
        publishDiagnostics: () => diagnosticsPublishCount++,
      );
    });

    test('mapping and availability changes synchronize switcher outputs', () {
      expect(coordinator.mapToCamera('Studio A', 'missing-camera'), isFalse);
      expect(syncCount, 0);

      expect(coordinator.mapToCamera('Studio A', 'camera-1'), isTrue);
      expect(catalog.mappedCameraId('Studio A'), 'camera-1');
      expect(syncCount, 1);
      expect(broadcasts, ['ndi-map']);

      coordinator.setOnline('Studio A', true);
      coordinator.setOnline('Studio A', true);
      expect(catalog.isOnline('ndi:Studio A'), isTrue);
      expect(syncCount, 2);
      expect(broadcasts, ['ndi-map', 'ndi']);

      cameraIds = {};
      expect(coordinator.mapToCamera('Studio A', 'camera-1'), isFalse);
    });

    test('deduplicates diagnostics before requesting a remote update', () {
      final status = NdiReceiveStatus(
        sourceName: 'Studio A',
        connected: true,
        width: 1920,
        height: 1080,
        frameRateN: 30,
        frameRateD: 1,
        framesReceived: BigInt.from(5),
        audioConnected: true,
        audioPeak: 0.2,
        audioFramesReceived: BigInt.from(10),
        audioSampleRate: 48000,
        audioChannels: 2,
      );

      coordinator.updateDiagnostics('Studio A', status);
      coordinator.updateDiagnostics('Studio A', status);
      expect(diagnosticsPublishCount, 1);
      expect(syncCount, 0);
      expect(broadcasts, isEmpty);
    });

    test(
      'removal clears audio and switcher references, then publishes once',
      () {
        catalog.setOnline('Studio A', true);
        catalog.tallies['ndi:Studio A'] = 'program';
        catalog.cameraMappings['Studio A'] = 'camera-1';
        audio.setInputControl('ndi:Studio A', gain: 0.5, muted: true);
        audio.setProgramSource(followsVideo: false, inputId: 'ndi:Studio A');
        bus.selectPreview('ndi:Studio A');

        coordinator.remove('Studio A');
        coordinator.remove('Studio A');

        expect(catalog.inputs, isEmpty);
        expect(catalog.tallies, isEmpty);
        expect(catalog.cameraMappings, isEmpty);
        expect(audio.programInputId, isNull);
        expect(audio.followsVideo, isTrue);
        expect(audio.gainFor('ndi:Studio A'), 1.0);
        expect(audio.mutedFor('ndi:Studio A'), isFalse);
        expect(bus.previewCameraId, isNull);
        expect(syncCount, 1);
        expect(emitCount, 1);
        expect(broadcasts, ['ndi']);
        expect(fadeCancelCount, 1);
      },
    );
  });
}
