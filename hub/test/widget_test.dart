import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_credential_store.dart';
import 'package:control_hub/hub_profile_repository.dart';
import 'package:control_hub/hub_switcher_state_repository.dart';
import 'package:control_hub/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

class _HubRustApi extends Fake implements RustLibApi {
  bool ndiAvailable = false;
  bool ndiConnected = true;
  bool programOutputActive = false;
  String? programOutputName;
  int programFramesSent = 0;
  int programTransitionFramesSent = 0;
  double highestFadeBlackAmount = 0;
  int latestCalls = 0;
  int receiveStarts = 0;
  int _nextHandle = 0;
  final Map<BigInt, String> activeReceivers = {};

  @override
  bool crateApiNdiNdiSdkAvailable() => ndiAvailable;

  @override
  String? crateApiNdiNdiSdkError() =>
      ndiAvailable ? null : 'Linux NDI SDK not staged';

  @override
  Future<List<NdiSource>> crateApiNdiNdiListSources({
    required int timeoutMs,
  }) async => ndiAvailable
      ? [
          for (var index = 1; index <= 6; index++)
            NdiSource(name: 'Test NDI Source $index', url: 'ndi://test/$index'),
        ]
      : [];

  @override
  Future<BigInt> crateApiNdiNdiStartReceive({
    required String sourceName,
  }) async {
    receiveStarts++;
    final handle = BigInt.from(++_nextHandle);
    activeReceivers[handle] = sourceName;
    return handle;
  }

  @override
  void crateApiNdiNdiStopReceive({required BigInt handle}) {
    activeReceivers.remove(handle);
  }

  @override
  NdiReceiveStatus crateApiNdiNdiReceiveStatus({required BigInt handle}) =>
      NdiReceiveStatus(
        sourceName: activeReceivers[handle] ?? 'Test NDI Source',
        connected: ndiConnected,
        width: 2,
        height: 2,
        frameRateN: 30,
        frameRateD: 1,
        framesReceived: BigInt.one,
        audioConnected: true,
        audioPeak: 0.35,
        audioFramesReceived: BigInt.one,
        audioSampleRate: 48000,
        audioChannels: 2,
      );

  @override
  void crateApiNdiNdiSetAudioControl({
    required BigInt handle,
    required double gain,
    required bool muted,
    required int delayMs,
  }) {}

  @override
  Future<NdiVideoFrame?> crateApiNdiNdiLatestThumbnail({
    required BigInt handle,
    required int maxWidth,
    required int maxHeight,
  }) async => NdiVideoFrame(
    width: 2,
    height: 2,
    frameRateN: 30,
    frameRateD: 1,
    frameNumber: BigInt.one,
    data: Uint8List.fromList(List.filled(16, 255)),
  );

  @override
  NdiProgramTick? crateApiNdiNdiNextProgramTick({
    required int frameRateN,
    required int frameRateD,
  }) => programOutputActive
      ? NdiProgramTick(
          clockId: BigInt.one,
          frameIndex: BigInt.from(programFramesSent),
          scheduledTimeNs: BigInt.from(programFramesSent * 33333333),
          skippedTicks: BigInt.zero,
        )
      : null;

  @override
  void crateApiNdiNdiStartProgramOutput({
    required String sourceName,
    required int width,
    required int height,
    required int frameRateN,
    required int frameRateD,
  }) {
    programOutputActive = true;
    programOutputName = sourceName;
    programFramesSent = 0;
  }

  @override
  void crateApiNdiNdiStopProgramOutput() {
    programOutputActive = false;
  }

  @override
  void crateApiNdiNdiSetProgramOutputAudio({
    required double gain,
    required bool muted,
  }) {}

  @override
  Future<NdiProgramOutputStatus?> crateApiNdiNdiSendProgramOutputFrame({
    required BigInt handle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double fadeBlackAmount,
  }) async {
    if (!programOutputActive) return null;
    programFramesSent++;
    highestFadeBlackAmount = highestFadeBlackAmount < fadeBlackAmount
        ? fadeBlackAmount
        : highestFadeBlackAmount;
    return NdiProgramOutputStatus(
      sourceName: programOutputName ?? 'Zynko Hub Program',
      width: 1920,
      height: 1080,
      frameRateN: 30,
      frameRateD: 1,
      framesSent: BigInt.from(programFramesSent),
      inputFrameNumber: BigInt.one,
      inputFrameAgeMs: BigInt.from(targetDelayMs),
      repeated: false,
      early: false,
      heldLastFrame: false,
      signalLost: false,
      droppedFrames: BigInt.zero,
      audioSent: true,
      audioPeak: 0.2,
    );
  }

  @override
  Future<NdiProgramOutputStatus?> crateApiNdiNdiSendProgramTransitionFrame({
    required BigInt outgoingHandle,
    required BigInt incomingHandle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double mixProgress,
  }) async {
    if (!programOutputActive) return null;
    programTransitionFramesSent++;
    programFramesSent++;
    return NdiProgramOutputStatus(
      sourceName: programOutputName ?? 'Zynko Hub Program',
      width: 1920,
      height: 1080,
      frameRateN: 30,
      frameRateD: 1,
      framesSent: BigInt.from(programFramesSent),
      inputFrameNumber: BigInt.one,
      inputFrameAgeMs: BigInt.from(targetDelayMs),
      repeated: false,
      early: false,
      heldLastFrame: false,
      signalLost: false,
      droppedFrames: BigInt.zero,
      audioSent: true,
      audioPeak: 0.2,
    );
  }

  @override
  Future<NdiVideoFrame?> crateApiNdiNdiLatestFrame({
    required BigInt handle,
  }) async {
    latestCalls++;
    return NdiVideoFrame(
      width: 2,
      height: 2,
      frameRateN: 30,
      frameRateD: 1,
      frameNumber: BigInt.one,
      data: Uint8List.fromList(List.filled(16, 255)),
    );
  }
}

class _FailingHubProfileRepository implements HubProfileRepository {
  @override
  Future<List<HubProfile>> load() async => throw StateError('storage offline');

  @override
  Future<void> save(List<HubProfile> profiles) async {}
}

class _FailingHubSwitcherStateRepository implements HubSwitcherStateRepository {
  @override
  Future<Map<String, dynamic>?> load() async =>
      throw StateError('preferences unavailable');

  @override
  Future<void> save(Map<String, dynamic> state) async {}
}

final _hubRustApi = _HubRustApi();

Widget _wrap(Widget child) => MaterialApp(home: child);

Finder _navDestination(String label) => find.descendant(
  of: find.byType(NavigationRail),
  matching: find.text(label),
);

Finder _fieldWithLabel(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _addNdiSource(WidgetTester tester, String name) async {
  await tester.tap(find.text('Add input'));
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  await tester.pumpAndSettle();
  final tile = find.ancestor(
    of: find.text(name),
    matching: find.byType(ListTile),
  );
  await tester.tap(
    find.descendant(
      of: tile,
      matching: find.widgetWithText(FilledButton, 'Add'),
    ),
  );
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  await tester.pumpAndSettle();
}

Future<void> _openCameraSettings(WidgetTester tester) async {
  await tester.tap(find.text('Add input'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Camera connection'));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Camera settings'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => RustLib.initMock(api: _hubRustApi));

  group('HubCamera', () {
    HubCamera camera({int proto = 1}) => HubCamera(
      cameraId: 'cam-1',
      name: 'Camera 1',
      host: '192.168.1.20',
      port: 9000,
      source: 'mdns',
      model: 'iPhone 15',
      platform: 'ios',
      proto: proto,
      paired: true,
    );

    test('endpoint and qr uri are derived from host and port', () {
      final cam = camera();
      expect(cam.endpoint, '192.168.1.20:9000');
      final controller = HubController(protocolVersionOverride: 1);
      controller.addManual('cam-1', '192.168.1.20', 9000);
      expect(controller.qrUriFor('cam-1'), 'zynko:cam?h=192.168.1.20&p=9000');
      controller.dispose();
    });

    test('protocol compatibility names a mismatch', () {
      expect(camera(proto: 2).isProtocolCompatible(2), isTrue);
      expect(camera(proto: 1).isProtocolCompatible(2), isTrue);
      expect(camera(proto: 3).isProtocolCompatible(2), isFalse);
      expect(camera(proto: 1).isProtocolCompatible(1), isTrue);
    });
  });

  group('HubController', () {
    test('manual add records a manual-source camera', () async {
      final controller = HubController(protocolVersionOverride: 1);
      final events = <List<HubCamera>>[];
      final sub = controller.cameras.listen(events.add);

      controller.addManual('m-1', '10.0.0.5', 9100, name: 'Studio B');
      await Future<void>.delayed(Duration.zero);

      final cam = controller.cameraList.single;
      expect(cam.cameraId, 'm-1');
      expect(cam.name, 'Studio B');
      expect(cam.host, '10.0.0.5');
      expect(cam.port, 9100);
      expect(cam.source, 'manual');
      expect(cam.linkHandle, isNull);
      expect(events, isNotEmpty);

      await sub.cancel();
      controller.dispose();
    });

    test('connect stores the returned handle', () async {
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(42),
      );
      controller.addManual('m-2', '10.0.0.6', 9200);

      await controller.connect('m-2', token: 'test-token');

      final cam = controller.cameraList.single;
      expect(cam.linkHandle, BigInt.from(42));
      expect(cam.linkError, isNull);
      controller.dispose();
    });

    test(
      'manual disconnect wins against a pending connection result',
      () async {
        final handleCompleter = Completer<BigInt>();
        var closedHandle = BigInt.zero;
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (_, _) => handleCompleter.future,
          disconnectOverride: (handle) async => closedHandle = handle,
        );
        controller.addManual('pending-cam', '10.0.0.22', 9222);

        final connecting = controller.connect(
          'pending-cam',
          token: 'test-token',
        );
        await controller.disconnect('pending-cam');
        handleCompleter.complete(BigInt.from(77));
        await connecting;

        expect(controller.cameraList.single.linkHandle, isNull);
        expect(closedHandle, BigInt.from(77));
        controller.dispose();
      },
    );

    test('removing a camera closes a pending connection result', () async {
      final handleCompleter = Completer<BigInt>();
      var closedHandle = BigInt.zero;
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (_, _) => handleCompleter.future,
        disconnectOverride: (handle) async => closedHandle = handle,
      );
      controller.addManual('removed-cam', '10.0.0.23', 9223);

      final connecting = controller.connect('removed-cam', token: 'test-token');
      await controller.removeCamera('removed-cam');
      handleCompleter.complete(BigInt.from(78));
      await connecting;

      expect(controller.cameraList, isEmpty);
      expect(closedHandle, BigInt.from(78));
      controller.dispose();
    });

    test(
      'secure manual endpoints connect with WSS and pin their QR identity',
      () async {
        String? connectedUrl;
        final fingerprint = 'c' * 64;
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async {
            connectedUrl = url;
            return BigInt.from(45);
          },
        );
        controller.addManual(
          'secure-cam',
          '10.0.0.13',
          9471,
          secure: true,
          fingerprint: fingerprint,
        );

        await controller.connect('secure-cam', token: 'test-token');

        expect(connectedUrl, 'wss://10.0.0.13:9471/v1');
        expect(controller.qrUriFor('secure-cam'), contains('&fp=$fingerprint'));
        expect(controller.cameraList.single.pinnedFingerprint, fingerprint);
        controller.dispose();
      },
    );

    test(
      'connected links resync state, capabilities, health and live events',
      () async {
        final events = StreamController<HubEvent>.broadcast();
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(44),
          eventStreamOverride: (_) => events.stream,
          cameraRequestOverride: (handle, name, payload) async {
            final value = switch (name) {
              'state.get' => {
                'lens': 'wide',
                'zoom': 1.0,
                'focus_mode': 'auto',
                'focus_pos': 0.0,
                'exposure_mode': 'auto',
                'iso': 100.0,
                'shutter_us': 10000.0,
                'ev': 0.0,
                'wb_mode': 'auto',
                'wb_kelvin': 5600.0,
                'tint': 0.0,
                'exposure_locked': false,
                'focus_locked': false,
                'wb_locked': false,
                'tally': 'off',
              },
              'caps.get' => {
                'lenses': [
                  {
                    'id': 'wide',
                    'facing': 'back',
                    'zoom': [1.0, 5.0],
                  },
                ],
                'iso': [50.0, 3200.0],
                'shutter_us': [100.0, 1000000.0],
                'ev': [-3.0, 3.0, 0.33],
                'wb_kelvin': [2500.0, 10000.0],
                'manual_focus': true,
                'formats': [],
                'outputs': {'ndi': false, 'ndi_hx': false, 'usb_video': false},
              },
              'health.get' => {
                'battery': {'percent': 19.0, 'charging': false},
                'thermal': 'fair',
              },
              'output.get' => {
                'ndi': 'off',
                'ndi_hx': 'off',
                'usb_video': 'off',
              },
              'format.get' => {'w': 1920, 'h': 1080, 'fps_current': 30},
              'camera.set' => {
                'changed': {'iso': 640.0},
              },
              'format.set' => {'accepted': true},
              _ => <String, dynamic>{},
            };
            return jsonEncode({
              'v': 1,
              'id': 'test',
              'kind': 'res',
              'name': name,
              'ts': 1,
              'ok': true,
              'payload': value,
            });
          },
        );
        controller.addManual('live-cam', '10.0.0.9', 9400);

        await controller.connect('live-cam', token: 'test-token');

        var camera = controller.cameraList.single;
        expect(camera.stateJson, contains('"iso":100.0'));
        expect(camera.capabilitiesJson, contains('"manual_focus":true'));
        expect(camera.batteryPercent, 19);
        expect(camera.thermal, 'warm');
        expect(camera.outputStatus, 'idle');

        events.add(
          HubEvent.message(
            json: jsonEncode({
              'v': 1,
              'id': 'evt-1',
              'kind': 'evt',
              'name': 'state.changed',
              'ts': 2,
              'payload': {
                'writer': 'phone',
                'changed': {'iso': 800.0},
              },
            }),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        camera = controller.cameraList.single;
        expect((jsonDecode(camera.stateJson!) as Map)['iso'], 800.0);
        expect(camera.lastStateSource, 'phone');

        expect(
          await controller.applyCameraSettings('live-cam', {'iso': 640.0}),
          isA<ZynkoSuccess<void>>(),
        );
        camera = controller.cameraList.single;
        expect((jsonDecode(camera.stateJson!) as Map)['iso'], 640.0);

        expect(
          await controller.applyCameraFormat(
            'live-cam',
            width: 1280,
            height: 720,
            fps: 60,
            force: true,
          ),
          isA<ZynkoSuccess<void>>(),
        );
        events.add(
          HubEvent.message(
            json: jsonEncode({
              'v': 1,
              'id': 'evt-format',
              'kind': 'evt',
              'name': 'format.changed',
              'ts': 3,
              'payload': {'w': 1280, 'h': 720, 'fps_current': 60},
            }),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          (jsonDecode(controller.cameraList.single.formatJson!)
              as Map)['fps_current'],
          60,
        );

        await events.close();
        controller.dispose();
      },
    );

    test(
      'binary LUT upload waits for the camera hash acknowledgement',
      () async {
        final events = StreamController<HubEvent>.broadcast();
        final hash = List.filled(32, 'ab').join();
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(47),
          eventStreamOverride: (_) => events.stream,
          cameraRequestOverride: (handle, name, payload) async => jsonEncode({
            'v': 1,
            'id': 'begin',
            'kind': 'res',
            'name': name,
            'ts': 1,
            'ok': true,
            'payload': {'accepted': true, 'sha256': hash},
          }),
          cameraBinaryOverride: (handle, data) async {
            expect(data, bytes);
            events.add(
              HubEvent.message(
                json: jsonEncode({
                  'v': 1,
                  'id': 'binary-ack',
                  'kind': 'res',
                  'name': 'bin',
                  'ts': 2,
                  'ok': true,
                  'payload': {'accepted': true, 'sha256': hash},
                }),
              ),
            );
          },
        );
        controller.addManual('lut-cam', '10.0.0.47', 9471);
        await controller.connect('lut-cam', token: 'test-token');

        expect(
          await controller.uploadLutAsset(
            'lut-cam',
            sha256: hash,
            bytes: bytes,
          ),
          isA<ZynkoSuccess<void>>(),
        );
        expect(controller.cameraList.single.linkError, isNull);

        await events.close();
        controller.dispose();
      },
    );

    test('LUT transport failures return safe typed errors', () async {
      final events = StreamController<HubEvent>.broadcast();
      final diagnostics = DiagnosticsService();
      final hash = List.filled(32, 'cd').join();
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(48),
        eventStreamOverride: (_) => events.stream,
        cameraRequestOverride: (handle, name, payload) async => jsonEncode({
          'v': 1,
          'id': 'begin',
          'kind': 'res',
          'name': name,
          'ts': 1,
          'ok': true,
          'payload': {'accepted': true, 'sha256': hash},
        }),
        cameraBinaryOverride: (_, _) async =>
            throw StateError('private transport detail'),
        diagnostics: diagnostics,
      );
      controller.addManual('lut-fail-cam', '10.0.0.48', 9471);
      await controller.connect('lut-fail-cam', token: 'test-token');

      final result = await controller.uploadLutAsset(
        'lut-fail-cam',
        sha256: hash,
        bytes: Uint8List.fromList([1, 2, 3]),
      );

      expect(result, isA<ZynkoFailureResult<void>>());
      expect(
        (result as ZynkoFailureResult<void>).failure.code,
        'lut.upload_failed',
      );
      final camera = controller.cameraList.single;
      expect(camera.linkError, 'The camera operation failed.');
      expect(camera.linkError, isNot(contains('private transport detail')));
      expect(diagnostics.events.last.event, 'camera.operation_failed');
      expect(diagnostics.events.last.fields['errorType'], 'StateError');

      await events.close();
      controller.dispose();
    });

    test(
      'connect failure surfaces safe error text instead of a handle',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => throw StateError('refused'),
        );
        controller.addManual('m-3', '10.0.0.7', 9300);

        await controller.connect('m-3', token: 'test-token');

        final cam = controller.cameraList.single;
        expect(cam.linkHandle, isNull);
        expect(
          cam.linkError,
          'Could not connect to the camera. Check its network and pairing status.',
        );
        expect(cam.linkError, isNot(contains('refused')));
        controller.dispose();
      },
    );

    test('pair stores issued token and connects with it', () async {
      String? connectedWithToken;
      final controller = HubController(
        protocolVersionOverride: 1,
        credentialStore: MemoryHubCredentialStore(),
        pairOverride: (url, hubId, pin) async {
          expect(url, 'ws://10.0.0.8:9400/v1');
          expect(hubId, startsWith('hub-'));
          expect(pin, '123456');
          return PairingResult(token: 'issued-token', fingerprint: 'a' * 64);
        },
        connectOverride: (url, token) async {
          connectedWithToken = token;
          return BigInt.from(43);
        },
      );
      controller.addManual('pair-me', '10.0.0.8', 9400);

      final pairResult = await controller.pair('pair-me', '123456');
      expect(pairResult, isA<ZynkoSuccess<void>>());

      final cam = controller.cameraList.single;
      expect(connectedWithToken, 'issued-token');
      expect(cam.paired, isTrue);
      expect(cam.linkHandle, BigInt.from(43));
      expect(cam.token, 'issued-token');
      expect(cam.pinnedFingerprint, 'a' * 64);
      controller.dispose();
    });

    test('setTally normalizes tally state values', () {
      final controller = HubController(protocolVersionOverride: 1);
      controller.addManual('tally-cam', '10.0.0.20', 9600);

      controller.setTally('tally-cam', 'PROGRAM');
      expect(controller.cameraList.single.tally, 'program');

      controller.setTally('tally-cam', 'preview');
      expect(controller.cameraList.single.tally, 'preview');

      controller.setTally('tally-cam', 'unknown');
      expect(controller.cameraList.single.tally, 'off');

      controller.dispose();
    });

    test(
      'identify sends a short remote flash request and marks the tile',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(46),
          cameraRequestOverride: (handle, name, payload) async => jsonEncode({
            'v': 1,
            'id': 'identify',
            'kind': 'res',
            'name': name,
            'ts': 1,
            'ok': true,
            'payload': {'accepted': true},
          }),
        );
        controller.addManual('identify-cam', '10.0.0.14', 9471);
        await controller.connect('identify-cam', token: 'test-token');

        expect(
          await controller.identifyCamera('identify-cam'),
          isA<ZynkoSuccess<void>>(),
        );
        expect(controller.cameraList.single.identify, isTrue);
        controller.dispose();
      },
    );

    test('updateHealth stores explicit operational status values', () {
      final controller = HubController(protocolVersionOverride: 1);
      controller.addManual('health-cam', '10.0.0.21', 9601);

      controller.updateHealth(
        'health-cam',
        batteryPercent: 14,
        thermal: 'high',
        networkQuality: 'poor',
        warning: 'Battery low',
        outputStatus: 'offline',
        tally: 'program',
        identify: true,
      );

      final cam = controller.cameraList.single;
      expect(cam.batteryPercent, 14);
      expect(cam.thermal, 'high');
      expect(cam.networkQuality, 'poor');
      expect(cam.warning, 'Battery low');
      expect(cam.outputStatus, 'offline');
      expect(cam.tally, 'program');
      expect(cam.identify, isTrue);

      controller.dispose();
    });

    test('updateHealth stamps telemetry source and timestamps', () {
      final controller = HubController(protocolVersionOverride: 1);
      controller.addManual('telemetry-cam', '10.0.0.26', 9606);

      controller.updateHealth(
        'telemetry-cam',
        batteryPercent: 82,
        networkQuality: 'good',
        outputStatus: 'live',
        source: 'switcher',
      );

      final cam = controller.cameraList.single;
      expect(cam.lastStateSource, 'switcher');
      expect(cam.lastStateChangeAt, isNotNull);
      expect(cam.telemetrySummary, contains('Output live'));
      expect(cam.lastStateChangeLabel, contains('Updated '));

      controller.dispose();
    });

    test('switcher state tracks preview and program cameras', () async {
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(200),
      );
      controller.addManual('preview-cam', '10.0.0.22', 9602);
      controller.addManual('program-cam', '10.0.0.23', 9603);
      await controller.connect('preview-cam', token: 'test-token');
      await controller.connect('program-cam', token: 'test-token');

      expect(controller.setPreviewCamera('preview-cam'), isTrue);
      expect(controller.setProgramCamera('program-cam'), isTrue);

      expect(controller.previewCameraId, 'preview-cam');
      expect(controller.programCameraId, 'program-cam');
      expect(controller.isPreviewCamera('preview-cam'), isTrue);
      expect(controller.isProgramCamera('program-cam'), isTrue);
      expect(controller.switcherMode, 'direct');
      expect(
        controller.cameraList
            .firstWhere((cam) => cam.cameraId == 'preview-cam')
            .tally,
        'preview',
      );
      expect(
        controller.cameraList
            .firstWhere((cam) => cam.cameraId == 'program-cam')
            .tally,
        'program',
      );

      controller.setSwitcherMode('preview');
      expect(controller.switcherMode, 'preview');

      controller.dispose();
    });

    test('switcher snapshot exposes a stable program output identity and action source', () async {
      final controller = HubController(protocolVersionOverride: 1);
      final payloads = <Map<String, dynamic>>[];
      final sub = controller.switcherState.listen(payloads.add);
      controller.setProgramOutput(
        name: 'Studio Master',
        format: '1080p30',
        path: 'NDI',
      );

      await Future<void>.delayed(Duration.zero);

      final state = controller.snapshotSwitcherState();
      expect(state.programOutputName, 'Studio Master');
      expect(state.programOutputFormat, '1080p30');
      expect(state.programOutputPath, 'NDI');
      expect(state.summary, contains('Output: Studio Master (1080p30, NDI)'));

      final payload = controller.switcherStatePayload(source: 'keyboard');
      expect(payload['mode'], 'direct');
      expect(payload['programOutputName'], 'Studio Master');
      expect(payload['source'], 'keyboard');
      expect(payload['lastActionSource'], 'hub');
      expect(payload['inputs'], isA<List>());
      expect(payloads, isNotEmpty);
      expect(payloads.first['source'], 'hub');
      expect(controller.lastActionSource, 'hub');

      await sub.cancel();
      controller.dispose();
    });

    test(
      'controller rights gate switching and expose the active controller state',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(200),
        );
        controller.addManual('controller-cam', '10.0.0.50', 9625);
        await controller.connect('controller-cam', token: 'test-token');

        controller.setControllerRights(
          controllerId: 'phone-01',
          switchLockout: false,
          readOnlyMode: false,
        );
        expect(controller.switcherControllerId, 'phone-01');
        expect(controller.setProgramCamera('controller-cam'), isTrue);

        controller.setControllerRights(readOnlyMode: true);
        expect(controller.controllerReadOnlyMode, isTrue);
        expect(controller.setProgramCamera('controller-cam'), isFalse);
        expect(
          controller.switcherStatePayload()['controllerReadOnlyMode'],
          isTrue,
        );

        controller.dispose();
      },
    );

    test(
      'switcher tally is the canonical source of truth for every camera',
      () async {
        final remoteTallies = <String>[];
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(201),
          cameraRequestOverride: (handle, name, payload) async {
            if (name == 'camera.tally') {
              remoteTallies.add(
                (jsonDecode(payload) as Map<String, dynamic>)['tally']
                    as String,
              );
            }
            return jsonEncode({'ok': true, 'payload': <String, dynamic>{}});
          },
        );
        controller.addManual('tally-a', '10.0.0.40', 9618);
        controller.addManual('tally-b', '10.0.0.41', 9619);
        controller.addManual('tally-c', '10.0.0.42', 9620);
        await controller.connect('tally-a', token: 'test-token');
        await controller.connect('tally-b', token: 'test-token');
        await controller.connect('tally-c', token: 'test-token');

        controller.setPreviewCamera('tally-a');
        controller.setProgramCamera('tally-b');
        controller.syncSwitcherTallyState();

        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'tally-a')
              .tally,
          'preview',
        );
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'tally-b')
              .tally,
          'program',
        );
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'tally-c')
              .tally,
          'off',
        );
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'tally-a')
              .lastStateSource,
          'switcher',
        );

        controller.cutToProgram(previewCamera: 'tally-c');
        await Future<void>.delayed(Duration.zero);
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'tally-c')
              .tally,
          'program',
        );
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'tally-a')
              .tally,
          'off',
        );
        expect(remoteTallies, containsAll(['program', 'preview', 'off']));

        controller.dispose();
      },
    );

    test('cutToProgram takes preview to program and returns old program to preview', () async {
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(100),
      );
      controller.addManual('cam-a', '10.0.0.24', 9604);
      controller.addManual('cam-b', '10.0.0.25', 9605);
      await controller.connect('cam-a', token: 'test-token');
      await controller.connect('cam-b', token: 'test-token');

      controller.setPreviewCamera('cam-a');
      controller.setProgramCamera('cam-b');
      controller.cutToProgram(previewCamera: 'cam-a');

      expect(controller.previewCameraId, 'cam-b');
      expect(controller.programCameraId, 'cam-a');
      expect(controller.canCutToProgram('cam-a'), isTrue);
      expect(
        controller.cameraList
            .firstWhere((cam) => cam.cameraId == 'cam-a')
            .tally,
        'program',
      );
      expect(
        controller.cameraList
            .firstWhere((cam) => cam.cameraId == 'cam-b')
            .tally,
        'preview',
      );

      controller.dispose();
    });

    test(
      'input selection follows direct, preview, and mix switcher modes',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(105),
        );
        final switcherEvents = <Map<String, dynamic>>[];
        final subscription = controller.switcherState.listen(
          switcherEvents.add,
        );
        for (final cameraId in ['direct-input', 'preview-input', 'mix-input']) {
          controller.addManual(cameraId, '10.0.0.40', 9620);
          await controller.connect(cameraId, token: 'test-token');
        }
        controller.addManual('offline-input', '10.0.0.43', 9623);

        expect(controller.selectSwitcherInput('direct-input'), isTrue);
        expect(controller.programCameraId, 'direct-input');
        expect(controller.previewCameraId, isNull);

        controller.setSwitcherMode('preview');
        expect(controller.selectSwitcherInput('preview-input'), isTrue);
        expect(controller.previewCameraId, 'preview-input');
        expect(controller.programCameraId, 'direct-input');

        controller.setSwitcherMode('mix');
        expect(controller.selectSwitcherInput('mix-input'), isTrue);
        expect(controller.previewCameraId, 'mix-input');
        expect(controller.programCameraId, 'direct-input');
        expect(controller.switcherMode, 'mix');
        expect(controller.switcherTransition, 'none');
        expect(controller.selectSwitcherInput('offline-input'), isFalse);

        controller.setControllerRights(readOnlyMode: true);
        expect(controller.selectSwitcherInput('direct-input'), isFalse);
        await Future<void>.delayed(Duration.zero);
        expect(switcherEvents, isNotEmpty);
        expect(switcherEvents.last['programCameraId'], 'direct-input');
        expect(switcherEvents.last['previewCameraId'], 'mix-input');

        await subscription.cancel();
        controller.dispose();
      },
    );

    test('NDI inputs share the switcher buses and tally snapshot', () {
      final controller = HubController(protocolVersionOverride: 1);
      final programId = HubController.ndiInputId('NDI Camera A');
      final previewId = HubController.ndiInputId('NDI Camera B');
      controller.setNdiInputOnline('NDI Camera A', true);
      controller.setNdiInputOnline('NDI Camera B', true);

      expect(controller.selectSwitcherInput(programId), isTrue);
      expect(controller.programCameraId, programId);
      controller.setSwitcherMode('preview');
      expect(controller.selectSwitcherInput(previewId), isTrue);
      expect(controller.previewCameraId, previewId);
      expect(controller.canCutToProgram(previewId), isTrue);

      final inputs = controller.switcherStatePayload()['inputs'] as List;
      expect(inputs.where((input) => input['sourceType'] == 'ndi').toList(), [
        {
          'cameraId': programId,
          'name': 'NDI Camera A',
          'sourceType': 'ndi',
          'tally': 'program',
          'online': true,
          'audioGain': 1.0,
          'audioMuted': false,
          'audioDelayMs': 0,
          'mappedCameraId': null,
        },
        {
          'cameraId': previewId,
          'name': 'NDI Camera B',
          'sourceType': 'ndi',
          'tally': 'preview',
          'online': true,
          'audioGain': 1.0,
          'audioMuted': false,
          'audioDelayMs': 0,
          'mappedCameraId': null,
        },
      ]);

      expect(controller.cutToProgram(), isTrue);
      expect(controller.programCameraId, previewId);
      expect(controller.previewCameraId, programId);
      controller.setNdiInputOnline('NDI Camera B', false);
      expect(controller.canCutToProgram(previewId), isFalse);
      expect(controller.cutToProgram(previewCamera: previewId), isFalse);

      controller.removeNdiInput('NDI Camera A');
      expect((controller.switcherStatePayload()['inputs'] as List).length, 1);
      controller.dispose();
    });

    test('switcher snapshot exposes a readable live state summary', () async {
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(104),
      );
      controller.addManual('state-cam', '10.0.0.30', 9610);
      await controller.connect('state-cam', token: 'test-token');

      controller.setPreviewCamera('state-cam');
      controller.setProgramCamera('state-cam');
      controller.setSwitcherMode('mix');
      controller.setTransitionDuration(1500);

      final state = controller.snapshotSwitcherState();
      expect(state.previewCameraId, 'state-cam');
      expect(state.programCameraId, 'state-cam');
      expect(state.modeLabel, 'mix');
      expect(state.transitionLabel, 'cut');
      expect(state.summary, contains('Preview: state-cam'));
      expect(state.summary, contains('Program: state-cam'));

      controller.dispose();
    });

    test(
      'mixToProgram runs a timed transition and commits buses at completion',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(101),
        );
        controller.addManual('mix-cam', '10.0.0.27', 9607);
        controller.addManual('old-program', '10.0.0.28', 9608);
        controller.addManual('offline-target', '10.0.0.29', 9609);
        await controller.connect('mix-cam', token: 'test-token');
        await controller.connect('old-program', token: 'test-token');
        await controller.connect('offline-target', token: 'test-token');

        controller.setProgramCamera('old-program');
        controller.setPreviewCamera('mix-cam');
        expect(
          controller.mixToProgram(previewCamera: 'mix-cam', durationMs: 200),
          isTrue,
        );

        expect(controller.switcherMode, 'mix');
        expect(controller.switcherTransition, 'mix');
        expect(controller.transitionDurationMs, 200);
        expect(controller.programCameraId, 'old-program');
        expect(controller.previewCameraId, 'mix-cam');
        expect(controller.transitionFromCameraId, 'old-program');
        expect(controller.transitionToCameraId, 'mix-cam');
        expect(controller.transitionProgress, inInclusiveRange(0.0, 1.0));
        expect(
          controller.cameraList
              .where((camera) => camera.tally == 'program')
              .map((camera) => camera.cameraId)
              .toSet(),
          {'mix-cam', 'old-program'},
        );

        await Future<void>.delayed(const Duration(milliseconds: 230));
        expect(controller.switcherTransition, 'none');
        expect(controller.programCameraId, 'mix-cam');
        expect(controller.previewCameraId, 'old-program');
        expect(controller.transitionFromCameraId, isNull);
        expect(controller.transitionToCameraId, isNull);

        controller.setTransitionDuration(1250);
        expect(controller.transitionDurationMs, 1250);
        controller.setTransitionDuration(0);
        expect(controller.transitionDurationMs, 200);
        controller.setTransitionDuration(2500);
        expect(controller.transitionDurationMs, 2000);

        expect(
          controller.mixToProgram(
            previewCamera: 'old-program',
            durationMs: 1000,
          ),
          isTrue,
        );
        controller.setSwitcherMode('direct');
        expect(controller.switcherTransition, 'none');
        expect(controller.programCameraId, 'mix-cam');
        expect(controller.previewCameraId, 'mix-cam');

        expect(
          controller.mixToProgram(
            previewCamera: 'offline-target',
            durationMs: 200,
          ),
          isTrue,
        );
        await controller.disconnect('offline-target');
        await Future<void>.delayed(const Duration(milliseconds: 230));
        expect(controller.programCameraId, 'mix-cam');
        expect(controller.previewCameraId, 'mix-cam');
        expect(controller.switcherTransition, 'none');

        controller.dispose();
      },
    );

    test(
      'setPreviewOnly keeps program unchanged while selecting preview',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(102),
        );
        controller.addManual('preview-only', '10.0.0.28', 9608);
        controller.addManual('program-keep', '10.0.0.29', 9609);
        await controller.connect('preview-only', token: 'test-token');
        await controller.connect('program-keep', token: 'test-token');

        controller.setProgramCamera('program-keep');
        controller.setPreviewOnly('preview-only');

        expect(controller.previewCameraId, 'preview-only');
        expect(controller.programCameraId, 'program-keep');
        expect(controller.switcherMode, 'preview');
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'preview-only')
              .tally,
          'preview',
        );
        expect(
          controller.cameraList
              .firstWhere((cam) => cam.cameraId == 'program-keep')
              .tally,
          'program',
        );

        controller.dispose();
      },
    );

    test(
      'selectCameraByHotkey and fade-to-black toggle the operator bus state',
      () async {
        final controller = HubController(
          protocolVersionOverride: 1,
          connectOverride: (url, token) async => BigInt.from(103),
        );
        controller.addManual('hotkey-a', '10.0.0.31', 9611);
        controller.addManual('hotkey-b', '10.0.0.32', 9612);
        await controller.connect('hotkey-a', token: 'test-token');
        await controller.connect('hotkey-b', token: 'test-token');

        expect(controller.selectCameraByHotkey(1), isTrue);
        expect(controller.programCameraId, 'hotkey-a');
        expect(controller.selectCameraByHotkey(2, preview: true), isTrue);
        expect(controller.previewCameraId, 'hotkey-b');

        controller.setTransitionDuration(200);
        expect(controller.setFadeToBlack(), isTrue);
        expect(controller.switcherTransition, 'ftb');
        expect(controller.fadeToBlackActive, isTrue);
        expect(controller.fadeBlackAmount, inInclusiveRange(0.0, 1.0));
        expect(
          controller.snapshotSwitcherState().transitionLabel,
          'fade to black',
        );
        await Future<void>.delayed(const Duration(milliseconds: 230));
        expect(controller.switcherTransition, 'none');
        expect(controller.fadeBlackAmount, 1);

        expect(controller.setFadeToBlack(active: false), isTrue);
        expect(controller.fadeToBlackActive, isFalse);
        expect(controller.switcherTransition, 'ftb');
        await Future<void>.delayed(const Duration(milliseconds: 230));
        expect(controller.switcherTransition, 'none');
        expect(controller.fadeBlackAmount, 0);

        controller.dispose();
      },
    );

    test('clearBusSelection resets preview and program without leaving stale state', () async {
      final controller = HubController(
        protocolVersionOverride: 1,
        connectOverride: (url, token) async => BigInt.from(103),
      );
      controller.addManual('clear-preview', '10.0.0.31', 9611);
      controller.addManual('clear-program', '10.0.0.32', 9612);
      await controller.connect('clear-preview', token: 'test-token');
      await controller.connect('clear-program', token: 'test-token');

      controller.setPreviewCamera('clear-preview');
      controller.setProgramCamera('clear-program');

      expect(controller.clearBusSelection(), isTrue);
      expect(controller.previewCameraId, isNull);
      expect(controller.programCameraId, isNull);
      expect(controller.switcherMode, 'direct');
      expect(
        controller.cameraList
            .firstWhere((cam) => cam.cameraId == 'clear-preview')
            .tally,
        'off',
      );
      expect(
        controller.cameraList
            .firstWhere((cam) => cam.cameraId == 'clear-program')
            .tally,
        'off',
      );

      controller.dispose();
    });

    test('cutToProgram ignores offline sources', () {
      final controller = HubController(protocolVersionOverride: 1);
      controller.addManual('offline-cam', '10.0.0.26', 9606);

      controller.cutToProgram(previewCamera: 'offline-cam');

      expect(controller.canCutToProgram('offline-cam'), isFalse);
      expect(controller.programCameraId, isNull);
      expect(controller.previewCameraId, isNull);

      controller.dispose();
    });
  });

  testWidgets('hub shell renders protocol version and empty camera list', (
    tester,
  ) async {
    final controller = HubController(protocolVersionOverride: 3);
    await tester.pumpWidget(
      _wrap(
        HubDashboard(
          coreStatus: 'Rust core v3 ready for Hub',
          controller: controller,
        ),
      ),
    );

    expect(find.text('Zynko'), findsOneWidget);
    expect(_navDestination('Switcher'), findsOneWidget);
    expect(_navDestination('Profiles'), findsOneWidget);
    expect(_navDestination('Settings'), findsOneWidget);
    expect(
      find.text('Network video is unavailable on this system.'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('hub shell reports a typed saved-profile load failure', (
    tester,
  ) async {
    final controller = HubController(
      profileRepository: _FailingHubProfileRepository(),
      protocolVersionOverride: 1,
    );
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.pump();

    expect(find.text('Saved profiles could not be loaded.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('hub shell reports a typed switcher-state restore failure', (
    tester,
  ) async {
    final controller = HubController(
      switcherStateRepository: _FailingHubSwitcherStateRepository(),
      protocolVersionOverride: 1,
    );
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.pump();

    expect(
      find.text('Saved switcher state could not be fully restored.'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('switcher tab shows the NDI receiver setup state', (
    tester,
  ) async {
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );

    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();

    expect(find.text('Switcher'), findsWidgets);
    expect(
      find.text('Network video is unavailable on this system.'),
      findsOneWidget,
    );
    expect(find.text('Select an input and take it to Program'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('switcher receives and paints an NDI video frame', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    _hubRustApi.ndiAvailable = true;
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();
    await _addNdiSource(tester, 'Test NDI Source 1');
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(RawImage), findsWidgets);
    expect(_hubRustApi.activeReceivers.length, 1);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    _hubRustApi.ndiAvailable = false;
  });

  testWidgets('switcher drives the fixed-rate NDI program output', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    _hubRustApi.ndiAvailable = true;
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();
    await _addNdiSource(tester, 'Test NDI Source 1');
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byTooltip('Start Program output'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(_hubRustApi.programOutputActive, isTrue);
    expect(_hubRustApi.programOutputName, io.Platform.localHostname);
    expect(_hubRustApi.programFramesSent, greaterThan(0));
    expect(find.byTooltip('Stop Program output'), findsOneWidget);

    await tester.tap(_navDestination('Profiles'));
    await tester.pump();
    expect(_hubRustApi.programOutputActive, isTrue);
    await tester.tap(_navDestination('Switcher'));
    await tester.pump();

    controller.setSwitcherMode('preview');
    await _addNdiSource(tester, 'Test NDI Source 2');
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      controller.mixToProgram(
        previewCamera: HubController.ndiInputId('Test NDI Source 2'),
        durationMs: 200,
      ),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(_hubRustApi.programTransitionFramesSent, greaterThan(0));

    controller.setTransitionDuration(200);
    expect(controller.setFadeToBlack(), isTrue);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 40));
    expect(_hubRustApi.highestFadeBlackAmount, greaterThan(0));

    await tester.tap(find.byTooltip('Stop Program output'));
    await tester.pump();
    expect(_hubRustApi.programOutputActive, isFalse);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    _hubRustApi.activeReceivers.clear();
    _hubRustApi.ndiAvailable = false;
  });

  testWidgets('switcher marks an active NDI input with no signal', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    _hubRustApi.ndiAvailable = true;
    _hubRustApi.ndiConnected = false;
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();
    await _addNdiSource(tester, 'Test NDI Source 1');
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('NO SIGNAL'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    _hubRustApi.activeReceivers.clear();
    _hubRustApi.ndiConnected = true;
    _hubRustApi.ndiAvailable = false;
  });

  testWidgets('switcher tiles select the active bus mode', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    _hubRustApi.ndiAvailable = true;
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.pumpAndSettle();
    await _addNdiSource(tester, 'Test NDI Source 1');
    final firstId = HubController.ndiInputId('Test NDI Source 1');
    expect(controller.programCameraId, firstId);
    controller.setSwitcherMode('preview');
    await tester.pump();
    await _addNdiSource(tester, 'Test NDI Source 2');
    final secondId = HubController.ndiInputId('Test NDI Source 2');
    expect(controller.programCameraId, firstId);
    expect(controller.previewCameraId, secondId);

    expect(
      controller.mixToProgram(previewCamera: secondId, durationMs: 200),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.programCameraId, secondId);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    _hubRustApi.activeReceivers.clear();
    _hubRustApi.ndiAvailable = false;
  });

  testWidgets('switcher registers five simultaneous NDI inputs', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    _hubRustApi.ndiAvailable = true;
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();

    for (var index = 1; index <= 5; index++) {
      await _addNdiSource(tester, 'Test NDI Source $index');
    }
    expect(_hubRustApi.activeReceivers.length, 5);
    expect(find.text('5 inputs'), findsOneWidget);

    await tester.tap(find.text('Add input'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pumpAndSettle();
    final sixthTile = find.ancestor(
      of: find.text('Test NDI Source 6'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(
        of: sixthTile,
        matching: find.widgetWithText(FilledButton, 'Add'),
      ),
    );
    await tester.pumpAndSettle();
    expect(_hubRustApi.activeReceivers.length, 5);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    _hubRustApi.activeReceivers.clear();
    _hubRustApi.ndiAvailable = false;
  });

  testWidgets(
    'switcher hotkeys can be changed and persist across dashboard restart',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final controller = HubController(protocolVersionOverride: 1);
      await tester.pumpWidget(
        _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
      );
      await tester.tap(_navDestination('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Export support bundle'), findsOneWidget);
      await tester.ensureVisible(find.text('Switcher shortcuts'));
      await tester.tap(find.text('Switcher shortcuts'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('hotkey-cut')),
        'Ctrl+K',
      );
      await tester.tap(find.text('Save hotkeys'));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      final persisted =
          jsonDecode(prefs.getString('hub_switcher_hotkeys')!) as Map;
      expect(persisted['cut'], 'ctrl+k');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      final nextController = HubController(protocolVersionOverride: 1);
      await tester.pumpWidget(
        _wrap(HubDashboard(coreStatus: 'ready', controller: nextController)),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      nextController.dispose();
    },
  );

  testWidgets('profile library saves and applies a saved profile', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = HubController(
      protocolVersionOverride: 1,
      connectOverride: (url, token) async => BigInt.from(55),
    );
    controller.addManual('profile-cam', '10.0.0.11', 9500);
    controller.setCameraState('profile-cam', {
      'iso': 800,
      'shutter_us': 25000,
      'exposure_mode': 'manual',
    });
    await controller.saveProfile(
      'Studio warm',
      fields: {'iso': 800, 'exposure_mode': 'manual'},
    );

    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.tap(_navDestination('Profiles'));
    await tester.pumpAndSettle();

    expect(find.text('Studio warm'), findsOneWidget);
    expect(find.textContaining('iso'), findsOneWidget);

    await tester.tap(find.text('Apply').first);
    await tester.pumpAndSettle();

    final latestState = Map<String, dynamic>.from(
      jsonDecode(controller.cameraList.single.stateJson ?? '{}') as Map,
    );
    expect(latestState['iso'], 800);
    expect(latestState['exposure_mode'], 'manual');

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('selected camera panel renders only supported camera controls', (
    tester,
  ) async {
    final controller = HubController(
      protocolVersionOverride: 1,
      connectOverride: (url, token) async => BigInt.from(56),
    );
    controller.addManual('identify-cam', '10.0.0.13', 9501);
    await controller.connect('identify-cam', token: 'test-token');
    controller.setCameraState('identify-cam', {
      'exposure_mode': 123,
      'wb_mode': '/private/mode',
      'focus_mode': false,
      'iso': 'bad-iso',
      'shutter_us': null,
      'wb_kelvin': '/private/wb',
      'zoom': false,
      'ev': 'bad-ev',
      'lens': 'stale-lens',
      'exposure_locked': false,
      'focus_locked': false,
      'wb_locked': false,
      'tally': 'off',
    });
    final camera = controller.cameraList.single;
    camera.capabilitiesJson = jsonEncode({
      'lenses': [
        {
          'id': 'wide',
          'facing': 'back',
          'zoom': [1.0, 5.0],
        },
        {'id': 'wide', 'facing': 'front'},
        {
          'id': 'ultra',
          'facing': 'back',
          'zoom': [1.0, 2.0],
        },
      ],
      'iso': ['bad-minimum', 3200.0],
      'shutter_us': [100.0, 1000000.0],
      'ev': [-3.0, 3.0, 0.33],
      'wb_kelvin': [2500.0, 10000.0],
      'manual_focus': true,
      'formats': [
        {
          'w': 1920,
          'h': 1080,
          'fps': [24.0, 'bad-rate', 30.0, 30.0],
        },
        {
          'w': 1920,
          'h': 1080,
          'fps': [30.0],
        },
      ],
      'outputs': {'ndi': true, 'ndi_hx': false, 'usb_video': true},
    });
    camera.outputJson = jsonEncode({
      'ndi': 'off',
      'ndi_hx': 'off',
      'usb_video': 'off',
    });

    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await _openCameraSettings(tester);

    expect(find.text('Selected camera: Manual camera'), findsOneWidget);
    expect(find.text('Manual exposure'), findsOneWidget);
    expect(find.text('Manual WB'), findsOneWidget);
    expect(find.text('Manual focus'), findsOneWidget);
    expect(find.text('NDI'), findsOneWidget);
    expect(find.text('USB video'), findsOneWidget);
    expect(find.text('Refresh telemetry'), findsOneWidget);
    expect(find.text('Capabilities:'), findsOneWidget);
    expect(find.text('Resolution / frame rate'), findsOneWidget);
    expect(find.text('Lens'), findsOneWidget);
    expect(find.text('Exposure'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'Identify'), findsWidgets);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('selected camera panel exposes switcher bus controls', (
    tester,
  ) async {
    final controller = HubController(
      protocolVersionOverride: 1,
      connectOverride: (url, token) async => BigInt.from(55),
    );
    controller.addManual('bus-camera', '10.0.0.18', 9505);
    await controller.connect('bus-camera', token: 'test-token');

    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await _openCameraSettings(tester);

    expect(find.text('Set preview'), findsWidgets);
    expect(find.text('Set program'), findsWidgets);
    expect(find.text('Cut to program'), findsWidgets);
    expect(find.text('Preview only'), findsWidgets);
    expect(find.text('Mix to program'), findsWidgets);

    expect(controller.setPreviewCamera('bus-camera'), isTrue);
    expect(controller.previewCameraId, 'bus-camera');

    expect(controller.setProgramCamera('bus-camera'), isTrue);
    expect(controller.programCameraId, 'bus-camera');

    final state = controller.snapshotSwitcherState();
    expect(state.previewCameraId, 'bus-camera');
    expect(state.programCameraId, 'bus-camera');
    expect(state.summary, contains('Preview: bus-camera'));

    expect(
      controller.mixToProgram(previewCamera: 'bus-camera', durationMs: 750),
      isFalse,
    );
    expect(controller.switcherMode, 'direct');
    expect(controller.transitionDurationMs, 500);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('live health warning refreshes and clears on camera recovery', (
    tester,
  ) async {
    var batteryPercent = 9;
    var thermal = 'critical';
    var failCapabilitiesRefresh = false;
    final healthRequests = <String>[];
    final controller = HubController(
      protocolVersionOverride: 1,
      connectOverride: (url, token) async => BigInt.from(91),
      eventStreamOverride: (_) => const Stream<HubEvent>.empty(),
      cameraRequestOverride: (handle, name, payload) async {
        healthRequests.add(name);
        if (name == 'caps.get' && failCapabilitiesRefresh) {
          throw StateError('private transport detail');
        }
        final value = switch (name) {
          'state.get' => {
            'lens': 'wide',
            'zoom': 1.0,
            'focus_mode': 'auto',
            'focus_pos': 0.0,
            'exposure_mode': 'auto',
            'iso': 100.0,
            'shutter_us': 10000.0,
            'ev': 0.0,
            'wb_mode': 'auto',
            'wb_kelvin': 5600.0,
            'tint': 0.0,
            'exposure_locked': false,
            'focus_locked': false,
            'wb_locked': false,
            'tally': 'off',
          },
          'caps.get' => {
            'lenses': [
              {
                'id': 'wide',
                'facing': 'back',
                'zoom': [1.0, 5.0],
              },
            ],
            'iso': [50.0, 3200.0],
            'shutter_us': [100.0, 1000000.0],
            'wb_kelvin': [2500.0, 10000.0],
            'manual_focus': true,
            'formats': [],
            'outputs': {'ndi': false, 'ndi_hx': false, 'usb_video': false},
          },
          'health.get' => {
            'battery': {
              'percent': batteryPercent.toDouble(),
              'charging': false,
            },
            'thermal': thermal,
          },
          'output.get' => {'ndi': 'off', 'ndi_hx': 'off', 'usb_video': 'off'},
          _ => <String, dynamic>{},
        };
        return jsonEncode({
          'v': 1,
          'id': 'test',
          'kind': 'res',
          'name': name,
          'ts': 1,
          'ok': true,
          'payload': value,
        });
      },
    );
    controller.addManual('alert-cam', '10.0.0.17', 9504);
    await controller.connect('alert-cam', token: 'test-token');

    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await _openCameraSettings(tester);

    expect(find.textContaining('Health: Thermal critical'), findsOneWidget);
    await tester.ensureVisible(find.text('Refresh telemetry'));
    await tester.tap(find.text('Refresh telemetry'));
    await tester.pumpAndSettle();
    expect(healthRequests, contains('health.get'));

    batteryPercent = 85;
    thermal = 'nominal';
    await tester.tap(find.text('Refresh telemetry'));
    await tester.pumpAndSettle();
    final recovered = controller.cameraList.firstWhere(
      (camera) => camera.cameraId == 'alert-cam',
    );
    expect(recovered.warning, isNull);
    expect(recovered.thermal, 'normal');

    failCapabilitiesRefresh = true;
    await tester.tap(find.text('Refresh telemetry'));
    await tester.pumpAndSettle();
    expect(
      find.text('Camera capabilities could not be refreshed.'),
      findsOneWidget,
    );
    expect(find.textContaining('private transport detail'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('apply to all asks before changing an on-program camera', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final statesByHandle = <BigInt, double>{};
    var nextHandle = 0;
    final controller = HubController(
      protocolVersionOverride: 1,
      connectOverride: (url, token) async {
        nextHandle++;
        final handle = BigInt.from(nextHandle);
        statesByHandle[handle] = url.contains('10.0.0.15') ? 100 : 200;
        return handle;
      },
      cameraRequestOverride: (handle, name, payloadJson) async {
        final payload = jsonDecode(payloadJson) as Map<String, dynamic>;
        final value = switch (name) {
          'camera.set' => {
            'changed': {'iso': payload['iso']},
          },
          'state.get' => {
            'iso': statesByHandle[handle],
            'exposure_mode': 'auto',
          },
          'caps.get' => {
            'lenses': [],
            'iso': [50.0, 3200.0],
            'shutter_us': [100.0, 1000000.0],
            'ev': [-3.0, 3.0, 0.33],
            'wb_kelvin': [2500.0, 10000.0],
            'manual_focus': false,
            'formats': [],
            'outputs': {'ndi': false, 'ndi_hx': false, 'usb_video': false},
          },
          'health.get' => {
            'battery': {'percent': 80.0},
            'thermal': 'nominal',
          },
          'output.get' => {'ndi': 'off', 'ndi_hx': 'off', 'usb_video': 'off'},
          _ => <String, dynamic>{},
        };
        if (name == 'camera.set') {
          statesByHandle[handle] = (payload['iso'] as num).toDouble();
        }
        return jsonEncode({
          'v': 1,
          'id': 'test',
          'kind': 'res',
          'name': name,
          'ts': 1,
          'ok': true,
          'payload': value,
        });
      },
    );
    controller.addManual('program-cam', '10.0.0.15', 9502);
    controller.addManual('safe-cam', '10.0.0.16', 9503);
    await controller.connect('program-cam', token: 'test-token');
    await controller.connect('safe-cam', token: 'test-token');
    controller.setCameraState('program-cam', {
      'iso': 100,
      'exposure_mode': 'auto',
    });
    controller.setCameraState('safe-cam', {
      'iso': 200,
      'exposure_mode': 'auto',
    });
    for (final camera in controller.cameraList) {
      camera.capabilitiesJson = jsonEncode({
        'lenses': [],
        'iso': [50.0, 3200.0],
        'shutter_us': [100.0, 1000000.0],
        'ev': [-3.0, 3.0, 0.33],
        'wb_kelvin': [2500.0, 10000.0],
        'manual_focus': false,
        'formats': [],
        'outputs': {'ndi': false, 'ndi_hx': false, 'usb_video': false},
      });
    }
    controller.setTally('program-cam', 'program');
    await controller.saveProfile('Look A', fields: {'iso': 800});

    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );
    await tester.tap(_navDestination('Profiles'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Apply to all').last);
    await tester.pumpAndSettle();

    expect(find.text('Apply profile to selected cameras?'), findsOneWidget);
    await tester.tap(find.text('Apply non-program only'));
    await tester.pumpAndSettle();

    final programState = Map<String, dynamic>.from(
      jsonDecode(
        controller.cameraList
                .firstWhere((cam) => cam.cameraId == 'program-cam')
                .stateJson ??
            '{}',
      ) as Map,
    );
    final safeState = Map<String, dynamic>.from(
      jsonDecode(
        controller.cameraList
                .firstWhere((cam) => cam.cameraId == 'safe-cam')
                .stateJson ??
            '{}',
      ) as Map,
    );

    expect(programState['iso'], 100);
    expect(safeState['iso'], 800);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('manual add surfaces a camera through the discovery tab', (
    tester,
  ) async {
    final controller = HubController(protocolVersionOverride: 1);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );

    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add input'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera connection'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter connection address'));
    await tester.pumpAndSettle();

    await tester.enterText(_fieldWithLabel('Camera ID (optional)'), 'manual-9');
    await tester.enterText(
      _fieldWithLabel('IP address or camera QR text'),
      '10.1.2.3',
    );
    await tester.enterText(_fieldWithLabel('Port'), '9400');
    await tester.tap(find.text('Add').last);
    await tester.pumpAndSettle();

    expect(find.text('10.1.2.3:9400'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  testWidgets('pair dialog sends PIN and shows the connected camera', (
    tester,
  ) async {
    final controller = HubController(
      protocolVersionOverride: 1,
      hubId: 'hub-test',
      credentialStore: MemoryHubCredentialStore(),
      pairOverride: (url, hubId, pin) async {
        expect(pin, '123456');
        return PairingResult(token: 'paired-token', fingerprint: 'b' * 64);
      },
      connectOverride: (url, token) async => BigInt.from(99),
    );
    controller.addManual('pair-1', '10.2.3.4', 9401);
    await tester.pumpWidget(
      _wrap(HubDashboard(coreStatus: 'ready', controller: controller)),
    );

    await tester.tap(_navDestination('Switcher'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add input'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera connection'));
    await tester.pumpAndSettle();
    expect(find.text('10.2.3.4:9401'), findsOneWidget);
    final cameraRow = find.ancestor(
      of: find.text('10.2.3.4:9401'),
      matching: find.byType(Row),
    );
    final pinField = find.descendant(
      of: cameraRow.first,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '6-digit PIN',
      ),
    );
    expect(pinField, findsOneWidget);
    await tester.enterText(pinField, '123456');
    await tester.ensureVisible(pinField);
    final pairButton = find.descendant(
      of: cameraRow.first,
      matching: find.widgetWithText(FilledButton, 'Pair'),
    );
    await tester.ensureVisible(pairButton);
    await tester.tap(pairButton);
    await tester.pumpAndSettle();

    final pairedCamera = controller.cameraList.singleWhere(
      (camera) => camera.cameraId == 'pair-1',
    );
    expect(pairedCamera.paired, isTrue);
    expect(find.text('CONNECTED'), findsOneWidget);
    expect(pairedCamera.linkHandle, BigInt.from(99));

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
