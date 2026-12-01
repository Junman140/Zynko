import 'package:camera_app/camera_shell_platform.dart';
import 'package:camera_app/src/pigeon/camera_shell.g.dart' as pigeon;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native host API checks its version before returning device info',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      final apiVersion = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.camera_app.CameraInfoHostApi.getApiVersion',
        pigeon.CameraInfoHostApi.pigeonChannelCodec,
      );
      final deviceName = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.camera_app.CameraInfoHostApi.getDeviceName',
        pigeon.CameraInfoHostApi.pigeonChannelCodec,
      );
      messenger.setMockDecodedMessageHandler<Object?>(apiVersion, (_) async {
        calls.add('version');
        return <Object?>[2];
      });
      messenger.setMockDecodedMessageHandler<Object?>(deviceName, (_) async {
        calls.add('device-name');
        return <Object?>['Test Camera'];
      });

      final result = await const PigeonCameraShellPlatform().getDeviceName();

      expect(result, 'Test Camera');
      expect(calls, ['version', 'device-name']);
    },
  );

  test(
    'typed native event payload reaches the platform event handler',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      CameraShellEvent? received;
      const platform = PigeonCameraShellPlatform();
      platform.setEventHandler((event) => received = event);

      final channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.camera_app.CameraShellFlutterApi.onEvent',
        pigeon.CameraShellFlutterApi.pigeonChannelCodec,
      );
      final event = pigeon.CameraShellEventPayload(
        kind: pigeon.CameraShellEventKind.displayRotation,
        displayRotationDegrees: 90,
        previewRotationDegrees: 270,
      );
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMessage(<Object?>[event]),
        (_) {},
      );

      expect(received?.kind, CameraShellEventKind.displayRotation);
      expect(received?.displayRotationDegrees, 90);
      expect(received?.previewRotationDegrees, 270);
      platform.setEventHandler(null);
    },
  );

  test(
    'camera error event preserves its stable code and safe message',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      CameraShellEvent? received;
      const platform = PigeonCameraShellPlatform();
      platform.setEventHandler((event) => received = event);
      final channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.camera_app.CameraShellFlutterApi.onEvent',
        pigeon.CameraShellFlutterApi.pigeonChannelCodec,
      );
      final event = pigeon.CameraShellEventPayload(
        kind: pigeon.CameraShellEventKind.error,
        errorCode: 'camera.capture_runtime_failed',
        message: 'Camera capture stopped unexpectedly.',
      );

      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMessage(<Object?>[event]),
        (_) {},
      );

      expect(received?.kind, CameraShellEventKind.error);
      expect(received?.errorCode, 'camera.capture_runtime_failed');
      expect(received?.message, 'Camera capture stopped unexpectedly.');
      platform.setEventHandler(null);
    },
  );
}
