import 'dart:async';
import 'dart:convert';

import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_credential_store.dart';
import 'package:control_hub/hub_switcher_state_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('switcher state repository round-trips existing JSON state', () async {
    SharedPreferences.setMockInitialValues({});
    const repository = SharedPreferencesHubSwitcherStateRepository();
    final state = <String, dynamic>{
      'previewCameraId': 'camera-a',
      'transitionDurationMs': 800,
      'ndiAudioControls': {
        'studio-feed': {'gain': 1.2, 'muted': true, 'delayMs': -120},
      },
    };

    await repository.save(state);

    expect(await repository.load(), state);
  });

  test(
    'switcher state repository supports an isolated preference key',
    () async {
      SharedPreferences.setMockInitialValues({});
      const repository = SharedPreferencesHubSwitcherStateRepository(
        key: 'test_switcher_state',
      );

      await repository.save(const {'mode': 'mix'});

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('test_switcher_state'), '{"mode":"mix"}');
      expect(preferences.getString('hub_switcher_state_v1'), isNull);
    },
  );

  test(
    'HubController restores switcher values from an injected repository',
    () async {
      final repository = _FakeSwitcherStateRepository({
        'previewCameraId': 'camera-a',
        'transitionDurationMs': 900,
        'programMasterAudioGain': 1.4,
        'programMasterAudioMuted': true,
      });
      final controller = HubController(
        hubId: 'test-hub',
        switcherStateRepository: repository,
      );

      await controller.loadSwitcherState();

      expect(controller.previewCameraId, 'camera-a');
      expect(controller.transitionDurationMs, 900);
      expect(controller.programMasterAudioGain, 1.4);
      expect(controller.programMasterAudioMuted, isTrue);
      expect(repository.loadCount, 1);
      controller.dispose();
    },
  );

  test(
    'paired manual endpoint restores its secure token without persisting it',
    () async {
      final repository = _FakeSwitcherStateRepository(null);
      final credentials = MemoryHubCredentialStore();
      final issuedToken = 'issued-camera-token';
      final firstController = HubController(
        hubId: 'test-hub',
        protocolVersionOverride: 3,
        switcherStateRepository: repository,
        credentialStore: credentials,
        pairOverride: (_, _, _) async =>
            PairingResult(token: issuedToken, fingerprint: 'a' * 64),
        connectOverride: (_, _) async => BigInt.from(44),
      );
      firstController.addManual('manual-camera', '10.0.0.4', 9471);

      await firstController.pair('manual-camera', '123456');
      await Future<void>.delayed(const Duration(milliseconds: 250));

      final saved = repository.saved!;
      expect((saved['manualEndpoints'] as List).single['paired'], isTrue);
      expect(jsonEncode(saved), isNot(contains(issuedToken)));
      firstController.dispose();

      String? reconnectToken;
      final restoredController = HubController(
        hubId: 'test-hub',
        protocolVersionOverride: 3,
        switcherStateRepository: repository,
        credentialStore: credentials,
        connectOverride: (_, token) async {
          reconnectToken = token;
          return BigInt.from(45);
        },
        cameraRequestOverride: (_, _, _) async => '{"ok":true,"payload":{}}',
        eventStreamOverride: (_) => const Stream<HubEvent>.empty(),
      );

      await restoredController.loadSwitcherState();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(reconnectToken, issuedToken);
      expect(restoredController.cameraList.single.linkHandle, BigInt.from(45));
      restoredController.dispose();
    },
  );
}

class _FakeSwitcherStateRepository implements HubSwitcherStateRepository {
  _FakeSwitcherStateRepository(this.state);

  final Map<String, dynamic>? state;
  Map<String, dynamic>? saved;
  int loadCount = 0;

  @override
  Future<Map<String, dynamic>?> load() async {
    loadCount++;
    return saved ?? state;
  }

  @override
  Future<void> save(Map<String, dynamic> state) async {
    saved = state;
  }
}
