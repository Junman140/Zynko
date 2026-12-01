import 'dart:async';

import 'package:control_hub/hub_camera_discovery.dart';
import 'package:control_hub/hub_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('discovery polls and publishes cameras until stopped', () async {
    final camera = _discoveredCamera('camera-a');
    final delivered = Completer<DiscoveredCamera>();
    BigInt? timeout;
    final discovery = HubCameraDiscovery(
      interval: const Duration(milliseconds: 1),
      poll: ({required timeoutMs}) async {
        timeout = timeoutMs;
        return camera;
      },
    );

    await discovery.start(
      pollTimeoutMs: 250,
      onCamera: delivered.complete,
      onError: (error) async => fail('Unexpected discovery error: $error'),
    );
    expect(discovery.isScanning, isTrue);
    expect(await delivered.future.timeout(const Duration(seconds: 1)), camera);
    await discovery.stop();

    expect(timeout, BigInt.from(250));
    expect(discovery.isScanning, isFalse);
  });

  test('discovery stops polling and reports errors to its owner', () async {
    final reported = Completer<Object>();
    var attempts = 0;
    final discovery = HubCameraDiscovery(
      interval: const Duration(milliseconds: 1),
      poll: ({required timeoutMs}) async {
        attempts++;
        throw StateError('LAN access denied');
      },
    );

    await discovery.start(
      pollTimeoutMs: 20,
      onCamera: (_) => fail('No camera expected'),
      onError: (error) async => reported.complete(error),
    );
    final error = await reported.future.timeout(const Duration(seconds: 1));

    expect(error, isA<StateError>());
    expect(discovery.isScanning, isFalse);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(attempts, 1);
  });

  test(
    'starting an active discovery loop does not create a second poller',
    () async {
      final firstPoll = Completer<void>();
      final timeouts = <BigInt>[];
      final discovery = HubCameraDiscovery(
        interval: const Duration(milliseconds: 1),
        poll: ({required timeoutMs}) async {
          timeouts.add(timeoutMs);
          if (!firstPoll.isCompleted) firstPoll.complete();
          return null;
        },
      );
      void ignoreCamera(DiscoveredCamera camera) {}
      Future<void> ignoreError(Object error) async {}

      await discovery.start(
        pollTimeoutMs: 10,
        onCamera: ignoreCamera,
        onError: ignoreError,
      );
      await firstPoll.future.timeout(const Duration(seconds: 1));
      await discovery.start(
        pollTimeoutMs: 777,
        onCamera: ignoreCamera,
        onError: ignoreError,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await discovery.stop();

      expect(timeouts, isNotEmpty);
      expect(timeouts.every((timeout) => timeout == BigInt.from(10)), isTrue);
      expect(discovery.isScanning, isFalse);
    },
  );

  test('discovery never overlaps native polls', () async {
    final firstPoll = Completer<void>();
    final releaseFirstPoll = Completer<void>();
    var activePolls = 0;
    var maxActivePolls = 0;
    var pollCount = 0;
    final discovery = HubCameraDiscovery(
      interval: const Duration(milliseconds: 1),
      poll: ({required timeoutMs}) async {
        pollCount++;
        activePolls++;
        if (activePolls > maxActivePolls) maxActivePolls = activePolls;
        if (pollCount == 1) {
          firstPoll.complete();
          await releaseFirstPoll.future;
        }
        activePolls--;
        return null;
      },
    );
    Future<void> ignoreError(Object error) async {}

    await discovery.start(
      pollTimeoutMs: 10,
      onCamera: (_) => fail('No camera expected'),
      onError: ignoreError,
    );
    await firstPoll.future.timeout(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(pollCount, 1);
    expect(maxActivePolls, 1);
    releaseFirstPoll.complete();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await discovery.stop();

    expect(maxActivePolls, 1);
    expect(pollCount, greaterThan(1));
  });

  test(
    'stopping discovery suppresses a camera returned by an in-flight poll',
    () async {
      final camera = _discoveredCamera('late-camera');
      final pollStarted = Completer<void>();
      final releasePoll = Completer<void>();
      var delivered = 0;
      final discovery = HubCameraDiscovery(
        interval: const Duration(milliseconds: 1),
        poll: ({required timeoutMs}) async {
          pollStarted.complete();
          await releasePoll.future;
          return camera;
        },
      );

      await discovery.start(
        pollTimeoutMs: 10,
        onCamera: (_) => delivered++,
        onError: (error) async => fail('Unexpected discovery error: $error'),
      );
      await pollStarted.future.timeout(const Duration(seconds: 1));
      await discovery.stop();
      releasePoll.complete();
      await Future<void>.delayed(const Duration(milliseconds: 5));

      expect(delivered, 0);
      expect(discovery.isScanning, isFalse);
    },
  );

  test('restarting discovery ignores a result from the previous run', () async {
    final staleCamera = _discoveredCamera('stale-camera');
    final currentCamera = _discoveredCamera('current-camera');
    final firstPollStarted = Completer<void>();
    final releaseFirstPoll = Completer<void>();
    final currentCameraDelivered = Completer<void>();
    final delivered = <String>[];
    var pollCount = 0;
    final discovery = HubCameraDiscovery(
      interval: const Duration(milliseconds: 1),
      poll: ({required timeoutMs}) async {
        pollCount++;
        if (pollCount == 1) {
          firstPollStarted.complete();
          await releaseFirstPoll.future;
          return staleCamera;
        }
        return currentCamera;
      },
    );

    await discovery.start(
      pollTimeoutMs: 10,
      onCamera: (camera) {
        delivered.add(camera.cameraId);
        if (camera.cameraId == currentCamera.cameraId &&
            !currentCameraDelivered.isCompleted) {
          currentCameraDelivered.complete();
        }
      },
      onError: (error) async => fail('Unexpected discovery error: $error'),
    );
    await firstPollStarted.future.timeout(const Duration(seconds: 1));
    await discovery.stop();
    await discovery.start(
      pollTimeoutMs: 20,
      onCamera: (camera) {
        delivered.add(camera.cameraId);
        if (camera.cameraId == currentCamera.cameraId &&
            !currentCameraDelivered.isCompleted) {
          currentCameraDelivered.complete();
        }
      },
      onError: (error) async => fail('Unexpected discovery error: $error'),
    );
    releaseFirstPoll.complete();
    await currentCameraDelivered.future.timeout(const Duration(seconds: 1));
    await discovery.stop();

    expect(delivered, isNot(contains(staleCamera.cameraId)));
    expect(delivered, contains(currentCamera.cameraId));
  });

  test('HubController adds cameras from its discovery service', () async {
    final camera = _discoveredCamera('discovered-camera');
    final delivered = Completer<HubCamera>();
    final discovery = HubCameraDiscovery(
      interval: const Duration(milliseconds: 1),
      poll: ({required timeoutMs}) async => camera,
    );
    final controller = HubController(
      hubId: 'test-hub',
      cameraDiscovery: discovery,
    );
    final subscription = controller.cameras.listen((cameras) {
      final matches = cameras.where(
        (candidate) => candidate.cameraId == camera.cameraId,
      );
      if (matches.isNotEmpty && !delivered.isCompleted) {
        delivered.complete(matches.first);
      }
    });

    await controller.startDiscovery(pollTimeoutMs: 25);
    final added = await delivered.future.timeout(const Duration(seconds: 1));
    await controller.stopDiscovery();

    expect(added.name, camera.name);
    expect(added.source, 'mdns');
    expect(controller.isScanning, isFalse);
    await subscription.cancel();
    controller.dispose();
  });
}

DiscoveredCamera _discoveredCamera(String id) => DiscoveredCamera(
  fullName: '$id._zynko._tcp.local',
  host: '192.0.2.10',
  port: 9000,
  cameraId: id,
  name: id,
  platform: 'android',
  model: 'test-camera',
  proto: 1,
  ndiName: id,
  paired: false,
  secure: false,
);
