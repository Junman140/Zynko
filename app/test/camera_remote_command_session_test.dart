import 'dart:convert';

import 'package:camera_app/camera_remote_command_session.dart';
import 'package:camera_app/camera_look_library_repository.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('maps remote controls before applying and updating app state', () async {
    final platform = _RemotePlatform();
    platform.onApplyControls = (controls) async => controls;
    Map<String, dynamic>? updatedApplied;
    Map<String, dynamic>? updatedRequested;
    final session = _session(
      platform,
      updateCameraState: (applied, requested) async {
        updatedApplied = applied;
        updatedRequested = requested;
      },
    );

    await session.applyControls({'focus_pos': 0.4, 'wb_mode': 'manual'});

    expect(platform.appliedControls!['focus_distance'], closeTo(1.4, 1e-10));
    expect(platform.appliedControls!['white_balance_mode'], 'manual');
    expect(updatedApplied, platform.appliedControls);
    expect(updatedRequested, platform.appliedControls);
    session.dispose();
  });

  test('publishes tally into the latest camera state', () async {
    final platform = _RemotePlatform();
    Map<String, dynamic>? published;
    final session = _session(
      platform,
      stateJson: () => jsonEncode({'iso': 400, 'tally': 'off'}),
      publishActualState: (state) async => published = state,
    );

    await session.applyTally({'tally': 'program'});

    expect(published, {'iso': 400, 'tally': 'program'});
    session.dispose();
  });

  test('remote LUT failures publish and display safe text', () async {
    final diagnostics = DiagnosticsService();
    final platform = _RemotePlatform();
    final lutStatuses = <String>[];
    final healthStatuses = <String>[];
    final shownErrors = <String>[];
    final session = _session(
      platform,
      diagnostics: diagnostics,
      hasHubConnection: true,
      lookLibrary: CameraLookLibraryRepository(
        assetStoreProvider: () async =>
            throw StateError('private asset detail'),
      ),
      publishLutStatus: ({required lutJson}) async => lutStatuses.add(lutJson),
      publishHealth: ({required healthJson}) async =>
          healthStatuses.add(healthJson),
      showError: shownErrors.add,
    );

    await expectLater(
      session.applyLut({'sha256': List.filled(64, 'a').join()}),
      throwsA(isA<StateError>()),
    );
    await session.onCommandError(
      'lut.apply',
      StateError('private asset detail'),
    );

    expect(jsonDecode(lutStatuses.single), {
      'status': 'error',
      'sha256': List.filled(64, 'a').join(),
      'detail': 'The requested LUT could not be applied.',
    });
    expect((jsonDecode(healthStatuses.single) as Map)['warnings'], [
      'A remote LUT operation failed. Please retry.',
    ]);
    expect(shownErrors, ['Remote camera command failed. Please retry.']);
    expect(lutStatuses.single, isNot(contains('private asset detail')));
    expect(healthStatuses.single, isNot(contains('private asset detail')));
    expect(
      diagnostics.events.map((event) => event.event),
      containsAll([
        'camera.remote_lut_apply_failed',
        'camera.remote_command_failed',
      ]),
    );
    expect(
      diagnostics.events.every(
        (event) => event.fields.values.every(
          (value) => value != 'private asset detail',
        ),
      ),
      isTrue,
    );
    session.dispose();
  });

  test(
    'identify expiry failure is logged and disposal cancels the timer',
    () async {
      final diagnostics = DiagnosticsService();
      final platform = _RemotePlatform();
      platform.onSetIdentify = (enabled) async {
        if (!enabled) throw StateError('identify reset failed');
      };
      final session = _session(
        platform,
        diagnostics: diagnostics,
        identifyDuration: const Duration(milliseconds: 10),
      );

      await session.setIdentify(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(platform.identifyCalls, [true, false]);
      expect(
        diagnostics.events.map((event) => event.event),
        contains('camera.remote_identify_expiry_failed'),
      );

      await session.setIdentify(true);
      session.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(platform.identifyCalls, [true, false, true]);
    },
  );
}

CameraRemoteCommandSession _session(
  _RemotePlatform platform, {
  CameraRemoteStateUpdate? updateCameraState,
  Future<void> Function(Map<String, dynamic>)? publishActualState,
  String? Function()? stateJson,
  DiagnosticsService? diagnostics,
  bool hasHubConnection = false,
  CameraLookLibraryRepository? lookLibrary,
  CameraRemoteHealthPublisher? publishHealth,
  CameraRemoteLutStatusPublisher? publishLutStatus,
  void Function(String message)? showError,
  Duration identifyDuration = const Duration(seconds: 3),
}) => CameraRemoteCommandSession(
  platform: platform,
  lookLibrary: lookLibrary ?? CameraLookLibraryRepository(),
  currentStateJson: stateJson ?? () => null,
  updateCameraState: updateCameraState ?? (_, _) async {},
  publishActualState: publishActualState ?? (_) async {},
  focusDistanceMax: () => 3.5,
  isMounted: () => true,
  isRunning: () => false,
  hasHubConnection: () => hasHubConnection,
  updateLutState: (_, {required enabled, required intensity}) {},
  setActiveLutSha256: (_) {},
  showNotice: (_) {},
  showError: showError ?? (_) {},
  publishHealth: publishHealth,
  publishLutStatus: publishLutStatus,
  identifyDuration: identifyDuration,
  diagnostics: diagnostics,
);

class _RemotePlatform implements CameraShellPlatform {
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? onApplyControls;
  Future<void> Function(bool)? onSetIdentify;
  Map<String, dynamic>? appliedControls;
  final identifyCalls = <bool>[];

  @override
  Future<Map<String, dynamic>> applyControls(
    Map<String, dynamic> controls,
  ) async {
    appliedControls = controls;
    return await onApplyControls?.call(controls) ?? controls;
  }

  @override
  Future<void> setIdentify(bool enabled) async {
    identifyCalls.add(enabled);
    await onSetIdentify?.call(enabled);
  }

  @override
  Future<Map<String, dynamic>> getHealth() async => <String, dynamic>{};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
