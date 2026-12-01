import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

import 'package:control_hub/hub_ndi_input_catalog.dart';

void main() {
  group('HubNdiInputCatalog', () {
    test('validates and stores NDI camera mappings', () {
      final catalog = HubNdiInputCatalog();

      expect(
        catalog.mapToCamera(
          sourceName: 'Studio A',
          cameraId: 'missing',
          cameraExists: false,
        ),
        isFalse,
      );
      expect(
        catalog.mapToCamera(
          sourceName: 'Studio A',
          cameraId: 'camera-1',
          cameraExists: true,
        ),
        isTrue,
      );
      expect(catalog.mappedCameraId('Studio A'), 'camera-1');
      expect(
        catalog.mapToCamera(
          sourceName: 'Studio A',
          cameraId: null,
          cameraExists: true,
        ),
        isTrue,
      );
      expect(catalog.mappedCameraId('Studio A'), isNull);
    });

    test('reports only online state changes', () {
      final catalog = HubNdiInputCatalog();

      expect(catalog.setOnline('Studio A', true), isTrue);
      expect(catalog.setOnline('Studio A', true), isFalse);
      expect(catalog.isInput('ndi:Studio A'), isTrue);
      expect(catalog.isOnline('ndi:Studio A'), isTrue);
      expect(HubNdiInputCatalog.sourceNameForInput('ndi:Studio A'), 'Studio A');
    });

    test('deduplicates diagnostics and removes all source metadata', () {
      final catalog = HubNdiInputCatalog();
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

      catalog.setOnline('Studio A', true);
      catalog.tallies['ndi:Studio A'] = 'program';
      catalog.cameraMappings['Studio A'] = 'camera-1';
      expect(catalog.updateDiagnostics('Studio A', status), isTrue);
      expect(catalog.updateDiagnostics('Studio A', status), isFalse);
      expect(catalog.remove('Studio A'), isTrue);
      expect(catalog.remove('Studio A'), isFalse);
      expect(catalog.inputs, isEmpty);
      expect(catalog.tallies, isEmpty);
      expect(catalog.cameraMappings, isEmpty);
      expect(catalog.diagnostics, isEmpty);
    });

    test('publishes safe typed receiver errors to controller diagnostics', () {
      final catalog = HubNdiInputCatalog();
      final status = NdiReceiveStatus(
        sourceName: 'Studio A',
        connected: true,
        width: 0,
        height: 0,
        frameRateN: 0,
        frameRateD: 1,
        framesReceived: BigInt.zero,
        audioConnected: false,
        audioPeak: 0,
        audioFramesReceived: BigInt.zero,
        audioSampleRate: 0,
        audioChannels: 0,
        lastError: 'NDI frame too large: 123456789 bytes at /private/path',
      );

      expect(catalog.updateDiagnostics('Studio A', status), isTrue);

      final diagnostics = catalog.diagnostics['ndi:Studio A']!;
      expect(diagnostics['lastErrorCode'], 'ndi_frame_invalid');
      expect(diagnostics['lastError'], 'NDI input reported a frame error.');
      expect(diagnostics.toString(), isNot(contains('/private/path')));
    });
  });
}
