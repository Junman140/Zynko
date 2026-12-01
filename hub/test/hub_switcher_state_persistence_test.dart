import 'package:control_hub/hub_audio_settings.dart';
import 'package:control_hub/hub_camera_catalog.dart';
import 'package:control_hub/hub_switcher_authority.dart';
import 'package:control_hub/hub_switcher_bus.dart';
import 'package:control_hub/hub_switcher_state_persistence.dart';
import 'package:control_hub/hub_switcher_state_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _MemoryRepository implements HubSwitcherStateRepository {
  Map<String, dynamic>? saved;
  bool failSave = false;

  @override
  Future<Map<String, dynamic>?> load() async => saved;

  @override
  Future<void> save(Map<String, dynamic> state) async {
    if (failSave) throw StateError('storage unavailable');
    saved = state;
  }
}

void main() {
  test('persists the switcher snapshot using the existing schema', () async {
    final repository = _MemoryRepository();
    final bus = HubSwitcherBus()
      ..previewCameraId = 'camera-1'
      ..programCameraId = 'ndi:stage'
      ..mode = 'mix'
      ..transitionDurationMs = 900
      ..fadeToBlackActive = true;
    final audio = HubAudioSettings()
      ..programMasterGain = 0.7
      ..programMasterMuted = true;
    audio.setInputControl('stage', gain: 0.5, delayMs: 25);
    final authority = HubSwitcherAuthority()
      ..switchLockout = true
      ..readOnlyMode = true;
    final catalog = HubCameraCatalog();
    catalog.addManual(
      cameraId: 'manual-1',
      host: '10.0.0.10',
      port: 9471,
      protocolVersion: 3,
      paired: true,
      secure: true,
      fingerprint: 'aa:bb',
    );
    catalog.addManual(
      cameraId: 'removed-1',
      host: '10.0.0.20',
      port: 9471,
      protocolVersion: 3,
      name: 'Removed camera',
    );
    catalog.remove('removed-1');
    final inputs = <String, bool>{'ndi:stage': true};
    final mappings = <String, String>{'stage': 'manual-1'};
    final persistence = HubSwitcherStatePersistence(
      repository: repository,
      bus: bus,
      audioSettings: audio,
      authority: authority,
      cameraCatalog: catalog,
      ndiInputs: inputs,
      ndiCameraMappings: mappings,
      programOutputName: () => 'studio',
      programOutputFormat: () => '1080p30',
      programOutputPath: () => 'NDI',
      programOutputRequested: () => true,
    );

    await persistence.persist();

    expect(repository.saved, {
      'previewCameraId': 'camera-1',
      'programCameraId': 'ndi:stage',
      'mode': 'mix',
      'transitionDurationMs': 900.0,
      'programOutputName': 'studio',
      'programOutputFormat': '1080p30',
      'programOutputPath': 'NDI',
      'programMasterAudioGain': 0.7,
      'programMasterAudioMuted': true,
      'audioFollowsVideo': true,
      'programAudioInputId': null,
      'ndiAudioControls': {
        'stage': {'gain': 0.5, 'muted': false, 'delayMs': 25},
      },
      'fadeToBlackActive': true,
      'programOutputRequested': true,
      'controllerSwitchLockout': true,
      'controllerReadOnlyMode': true,
      'ndiSourceNames': ['stage'],
      'ndiCameraMappings': {'stage': 'manual-1'},
      'removedCameras': [
        {
          'cameraId': 'removed-1',
          'name': 'Removed camera',
          'host': '10.0.0.20',
          'port': 9471,
          'source': 'manual',
          'model': 'unknown',
          'platform': 'unknown',
          'proto': 3,
          'paired': false,
          'secure': false,
        },
      ],
      'manualEndpoints': [
        {
          'cameraId': 'manual-1',
          'name': 'Manual camera',
          'host': '10.0.0.10',
          'port': 9471,
          'paired': true,
          'secure': true,
          'fingerprint': 'aa:bb',
        },
      ],
    });
  });

  test('storage failures remain best-effort', () async {
    final repository = _MemoryRepository()..failSave = true;
    final diagnostics = DiagnosticsService();
    final persistence = HubSwitcherStatePersistence(
      repository: repository,
      bus: HubSwitcherBus(),
      audioSettings: HubAudioSettings(),
      authority: HubSwitcherAuthority(),
      cameraCatalog: HubCameraCatalog(),
      ndiInputs: {},
      ndiCameraMappings: {},
      programOutputName: () => 'studio',
      programOutputFormat: () => '720p30',
      programOutputPath: () => 'NDI',
      programOutputRequested: () => false,
      diagnostics: diagnostics,
    );

    await expectLater(persistence.persist(), completes);
    expect(diagnostics.events.single.event, 'switcher.state_persist_failed');
  });
}
