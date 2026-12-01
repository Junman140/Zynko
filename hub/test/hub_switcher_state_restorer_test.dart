import 'package:control_hub/hub_audio_settings.dart';
import 'package:control_hub/hub_camera_catalog.dart';
import 'package:control_hub/hub_switcher_authority.dart';
import 'package:control_hub/hub_switcher_bus.dart';
import 'package:control_hub/hub_switcher_state_repository.dart';
import 'package:control_hub/hub_switcher_state_restorer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _MemoryRepository implements HubSwitcherStateRepository {
  _MemoryRepository(this.state);

  final Map<String, dynamic>? state;

  @override
  Future<Map<String, dynamic>?> load() async => state;

  @override
  Future<void> save(Map<String, dynamic> state) async {}
}

void main() {
  test('invalid restored state falls back and records a diagnostic', () async {
    final diagnostics = DiagnosticsService();
    final bus = HubSwitcherBus();
    final restoring = <bool>[];
    final restorer = HubSwitcherStateRestorer(
      repository: _MemoryRepository({'transitionDurationMs': 'invalid'}),
      bus: bus,
      audioSettings: HubAudioSettings(),
      authority: HubSwitcherAuthority(),
      cameraCatalog: HubCameraCatalog(),
      ndiInputs: {},
      ndiCameraMappings: {},
      protocolVersion: () => 1,
      setProgramOutputRequested: (_) {},
      resetProgramOutputDefaults: () {},
      addManualEndpoint: (
        _,
        _,
        _, {
        required name,
        required paired,
        required secure,
        fingerprint,
      }) {},
      syncTallies: () {},
      emit: () {},
      broadcast: ({required source}) {},
      setRestoring: restoring.add,
      diagnostics: diagnostics,
    );

    final result = await restorer.restore();

    expect(result, isA<ZynkoFailureResult<void>>());
    expect(
      (result as ZynkoFailureResult<void>).failure.code,
      'switcher.state_restore_failed',
    );
    expect(restoring, isEmpty);
    expect(bus.previewCameraId, isNull);
    expect(bus.programCameraId, isNull);
    expect(diagnostics.events.single.event, 'switcher.state_restore_failed');
  });

  test(
    'restores bus, rights, audio, endpoints, and remembered NDI state',
    () async {
      final bus = HubSwitcherBus();
      final audio = HubAudioSettings();
      final authority = HubSwitcherAuthority();
      final catalog = HubCameraCatalog();
      final ndiInputs = <String, bool>{};
      final ndiMappings = <String, String>{};
      final manual = <String>[];
      final broadcasts = <String>[];
      final restoring = <bool>[];
      var requested = false;
      var resetOutputDefaults = false;
      var tallySyncs = 0;
      var emits = 0;
      final restorer = HubSwitcherStateRestorer(
        repository: _MemoryRepository({
          'previewCameraId': 'ndi:stage',
          'programCameraId': 'camera-1',
          'mode': 'mix',
          'transitionDurationMs': 800,
          'fadeToBlackActive': true,
          'programOutputRequested': true,
          'controllerSwitchLockout': true,
          'controllerReadOnlyMode': false,
          'programMasterAudioGain': 0.65,
          'programMasterAudioMuted': true,
          'audioFollowsVideo': false,
          'programAudioInputId': 'ndi:stage',
          'ndiAudioControls': {
            'stage': {'gain': 0.4, 'muted': false, 'delayMs': 25},
          },
          'manualEndpoints': [
            {
              'cameraId': 'manual-1',
              'host': '10.0.0.10',
              'port': 9471,
              'name': 'Manual camera',
              'paired': true,
              'secure': true,
              'fingerprint': 'aa:bb',
            },
          ],
          'removedCameras': [
            {
              'cameraId': 'removed-1',
              'host': '10.0.0.20',
              'port': 9471,
              'name': 'Removed camera',
              'source': 'manual',
              'model': 'Camera X',
              'platform': 'android',
              'proto': 3,
              'paired': false,
              'secure': true,
              'fingerprint': 'cc:dd',
            },
          ],
          'ndiSourceNames': ['stage'],
          'ndiCameraMappings': {'stage': 'camera-1'},
        }),
        bus: bus,
        audioSettings: audio,
        authority: authority,
        cameraCatalog: catalog,
        ndiInputs: ndiInputs,
        ndiCameraMappings: ndiMappings,
        protocolVersion: () => 3,
        setProgramOutputRequested: (value) => requested = value,
        resetProgramOutputDefaults: () => resetOutputDefaults = true,
        addManualEndpoint: (
          id,
          host,
          port, {
          required name,
          required paired,
          required secure,
          fingerprint,
        }) => manual.add('$id:$host:$port:$name:$paired:$secure:$fingerprint'),
        syncTallies: ({source = 'switcher', force = false}) => tallySyncs++,
        emit: () => emits++,
        broadcast: ({required source}) => broadcasts.add(source),
        setRestoring: restoring.add,
      );

      await restorer.restore();

      expect(bus.previewCameraId, 'ndi:stage');
      expect(bus.programCameraId, 'camera-1');
      expect(bus.mode, 'mix');
      expect(bus.transitionDurationMs, 800);
      expect(bus.fadeToBlackActive, isTrue);
      expect(bus.transition, 'none');
      expect(requested, isTrue);
      expect(resetOutputDefaults, isTrue);
      expect(authority.switchLockout, isTrue);
      expect(authority.controllerId, isNull);
      expect(audio.programMasterGain, 0.65);
      expect(audio.programMasterMuted, isTrue);
      expect(audio.programInputId, 'ndi:stage');
      expect(audio.gainFor('stage'), 0.4);
      expect(manual, ['manual-1:10.0.0.10:9471:Manual camera:true:true:aa:bb']);
      expect(catalog.removedCameras['removed-1']!.name, 'Removed camera');
      expect(ndiInputs, {'ndi:stage': false});
      expect(ndiMappings, {'stage': 'camera-1'});
      expect(tallySyncs, 1);
      expect(emits, 1);
      expect(broadcasts, ['restore']);
      expect(restoring, [true, false]);
    },
  );
}
