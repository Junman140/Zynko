import 'package:camera_app/camera_preview_session.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('denied permissions prevent preview startup', () async {
    final platform = _PreviewPlatform()..permissionsGranted = false;
    final session = CameraPreviewSession(platform: platform);

    await expectLater(session.start(), throwsA(isA<CameraPermissionDenied>()));
    expect(platform.calls, ['permissions']);
  });

  test(
    'partial startup failure releases preview and screen-on state',
    () async {
      final platform = _PreviewPlatform()..failFlatMonitor = true;
      final session = CameraPreviewSession(platform: platform);

      await expectLater(session.start(), throwsA(isA<StateError>()));
      expect(platform.calls, [
        'permissions',
        'start',
        'screen:true',
        'flat:false',
        'stop:41',
        'screen:false',
      ]);
    },
  );

  test(
    'rollback failures are recorded while preserving the startup error',
    () async {
      final diagnostics = DiagnosticsService();
      final platform = _PreviewPlatform()
        ..failFlatMonitor = true
        ..failPreviewStop = true
        ..failScreenOff = true;
      final session = CameraPreviewSession(
        platform: platform,
        diagnostics: diagnostics,
      );

      await expectLater(session.start(), throwsA(isA<StateError>()));

      expect(
        diagnostics.events.map((event) => event.event),
        containsAll([
          'preview.startup_failed',
          'preview.rollback_stop_failed',
          'preview.rollback_screen_state_failed',
        ]),
      );
    },
  );

  test(
    'shutdown attempts each cleanup action after an earlier failure',
    () async {
      final platform = _PreviewPlatform()..failNdiStop = true;
      final session = CameraPreviewSession(platform: platform);

      await expectLater(
        session.stop(textureId: 41, stopNdi: true),
        throwsA(isA<StateError>()),
      );
      expect(platform.calls, ['ndi-stop', 'stop:41', 'screen:false']);
    },
  );
}

class _PreviewPlatform implements CameraShellPlatform {
  final calls = <String>[];
  bool permissionsGranted = true;
  bool failFlatMonitor = false;
  bool failNdiStop = false;
  bool failPreviewStop = false;
  bool failScreenOff = false;

  @override
  Future<CameraPermissions> requestPermissions() async {
    calls.add('permissions');
    return CameraPermissions(camera: permissionsGranted, microphone: true);
  }

  @override
  Future<int> startPreview() async {
    calls.add('start');
    return 41;
  }

  @override
  Future<void> setKeepScreenOn(bool enabled) async {
    calls.add('screen:$enabled');
    if (!enabled && failScreenOff) throw StateError('screen reset failed');
  }

  @override
  Future<void> setFlatMonitor(bool enabled) async {
    calls.add('flat:$enabled');
    if (failFlatMonitor) throw StateError('flat monitor failed');
  }

  @override
  Future<void> stopPreview(int textureId) async {
    calls.add('stop:$textureId');
    if (failPreviewStop) throw StateError('preview stop failed');
  }

  @override
  Future<void> stopNdi() async {
    calls.add('ndi-stop');
    if (failNdiStop) throw StateError('NDI stop failed');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
