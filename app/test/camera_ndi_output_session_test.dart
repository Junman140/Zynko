import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:camera_app/camera_ndi_output_session.dart';
import 'package:camera_app/camera_remote_output_session.dart';
import 'package:camera_app/camera_shell_platform.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  group('CameraRemoteOutputSession', () {
    test('switches USB-C off before starting network video', () async {
      final platform = _NdiPlatform()..usbRunning = true;
      final published = <Map<String, dynamic>>[];
      var ndiStatusRefreshes = 0;
      final session = CameraRemoteOutputSession(
        platform: platform,
        maxLongEdge: () async => 1280,
        hasHubConnection: () => true,
        publishHubOutput: (outputJson) async => published.add(
          Map<String, dynamic>.from(jsonDecode(outputJson) as Map),
        ),
        refreshNdiStatus: () async {
          ndiStatusRefreshes++;
        },
      );

      await session.apply({'ndi': 'on', 'usb_video': 'off'});

      expect(platform.resolutions, [1280]);
      expect(platform.startNames, ['Pixel camera']);
      expect(platform.startModes, ['full']);
      expect(platform.usbStopRequests, 1);
      expect(platform.usbStartRequests, 0);
      expect(ndiStatusRefreshes, 1);
      expect(published, [
        {'ndi': 'on', 'ndi_hx': 'off', 'usb_video': 'off'},
      ]);
    });

    test(
      'rejects simultaneous network and USB-C output before mutation',
      () async {
        final platform = _NdiPlatform();
        final session = CameraRemoteOutputSession(
          platform: platform,
          maxLongEdge: () async => 1920,
          hasHubConnection: () => false,
          publishHubOutput: (_) async {},
          refreshNdiStatus: () async {},
        );

        await expectLater(
          session.apply({'ndi': 'on', 'usb_video': 'on'}),
          throwsUnsupportedError,
        );
        expect(platform.startNames, isEmpty);
        expect(platform.usbStartRequests, 0);
        expect(platform.ndiStopRequests, 0);
        expect(platform.usbStopRequests, 0);
      },
    );

    test('a standalone NDI off command stops the sender', () async {
      final platform = _NdiPlatform()..ndiRunning = true;
      final session = CameraRemoteOutputSession(
        platform: platform,
        maxLongEdge: () async => 1920,
        hasHubConnection: () => false,
        publishHubOutput: (_) async {},
        refreshNdiStatus: () async {},
      );

      await session.apply({'ndi': 'off'});

      expect(platform.ndiStopRequests, 1);
      expect(platform.ndiRunning, isFalse);
      expect(platform.startNames, isEmpty);
    });

    test('concurrent output commands cannot enable both paths', () async {
      final platform = _NdiPlatform()
        ..usbStatusEntered = Completer<void>()
        ..usbStatusGate = Completer<void>();
      final session = CameraRemoteOutputSession(
        platform: platform,
        maxLongEdge: () async => 1920,
        hasHubConnection: () => false,
        publishHubOutput: (_) async {},
        refreshNdiStatus: () async {},
      );

      final first = session.apply({'ndi': 'on'});
      await platform.usbStatusEntered!.future;
      final second = session.apply({'usb_video': 'on'});
      platform.usbStatusGate!.complete();

      await first;
      await expectLater(second, throwsUnsupportedError);
      expect(platform.ndiRunning, isTrue);
      expect(platform.usbStartRequests, 0);
    });

    test('rejects NDI HX before mutating output state', () async {
      final platform = _NdiPlatform();
      final session = CameraRemoteOutputSession(
        platform: platform,
        maxLongEdge: () async => 1920,
        hasHubConnection: () => true,
        publishHubOutput: (_) async {},
        refreshNdiStatus: () async {},
      );

      await expectLater(
        session.apply({'ndi_hx': 'on'}),
        throwsUnsupportedError,
      );
      expect(platform.startNames, isEmpty);
      expect(platform.usbStartRequests, 0);
    });
  });

  group('CameraNdiOutputSession', () {
    test(
      'samples NDI frame rate and clears counters when sender stops',
      () async {
        final platform = _NdiPlatform()
          ..statuses.addAll([
            _status(running: true, frames: 10),
            _status(running: true, frames: 40, error: 'late frame'),
            _status(running: false, frames: 40),
          ]);
        var time = DateTime.utc(2026, 1, 1);
        final session = CameraNdiOutputSession(
          platform: platform,
          clock: () => time,
        );

        await session.refreshStatus();
        time = time.add(const Duration(seconds: 1));
        await session.refreshStatus();
        expect(session.activeOutput, 'NDI');
        expect(session.ndiFps, 30);
        expect(session.ndiWidth, 1920);
        expect(session.ndiHeight, 1080);
        expect(
          session.ndiSendError,
          'Network video could not send camera frames. Restart the preview.',
        );
        expect(session.ndiSendErrorCode, 'ndi_video_error_unclassified');

        await session.refreshStatus();
        expect(session.activeOutput, isNull);
        expect(session.ndiFps, 0);
        expect(session.ndiSendError, isNull);
        expect(session.ndiSendErrorCode, isNull);
        session.dispose();
      },
    );

    test(
      'maps native frame errors to safe text and retains the stable code',
      () async {
        final diagnostics = DiagnosticsService();
        final platform = _NdiPlatform()
          ..statuses.add(
            _status(
              running: true,
              frames: 0,
              error: 'Native YUV frame rejected: Y=1920/1/2073600',
              errorCode: 'ndi_yuv_buffer_unavailable',
            ),
          );
        final session = CameraNdiOutputSession(
          platform: platform,
          diagnostics: diagnostics,
        );

        await session.refreshStatus();

        expect(
          session.ndiSendError,
          'Camera video frames are unavailable. Restart the preview.',
        );
        expect(session.ndiSendErrorCode, 'ndi_yuv_buffer_unavailable');
        expect(diagnostics.events.single.event, 'ndi.video_frame_error');
        expect(
          diagnostics.events.single.fields['errorCode'],
          'ndi_yuv_buffer_unavailable',
        );
        expect(
          diagnostics.events.single.fields.toString(),
          isNot(contains('Y=1920')),
        );
        session.dispose();
      },
    );

    test('starts sender with selected name, format and resolution', () async {
      final platform = _NdiPlatform()
        ..statuses.add(_status(running: true, frames: 0));
      var changes = 0;
      final session = CameraNdiOutputSession(
        platform: platform,
        onChanged: () => changes++,
      );

      expect(await session.start(maxLongEdge: 1280, mode: 'full'), isTrue);
      expect(platform.resolutions, [1280]);
      expect(platform.startNames, ['Pixel camera']);
      expect(platform.startModes, ['full']);
      expect(platform.statusRequests, 1);
      expect(session.activeOutput, 'NDI');
      expect(changes, 1);
      session.dispose();
    });

    test('status failures make the sender unavailable', () async {
      final platform = _NdiPlatform()..failStatus = true;
      final session = CameraNdiOutputSession(platform: platform);
      await session.refreshStatus();
      expect(session.activeOutput, isNull);
      session.dispose();
    });

    test(
      'logs status failure once per outage and resumes after recovery',
      () async {
        final diagnostics = DiagnosticsService();
        final platform = _NdiPlatform()..failStatus = true;
        final session = CameraNdiOutputSession(
          platform: platform,
          diagnostics: diagnostics,
        );

        await session.refreshStatus();
        await session.refreshStatus();
        expect(diagnostics.events, hasLength(1));
        expect(diagnostics.events.single.event, 'ndi.status_refresh_failed');

        platform.failStatus = false;
        await session.refreshStatus();
        platform.failStatus = true;
        await session.refreshStatus();

        expect(diagnostics.events, hasLength(2));
        session.dispose();
      },
    );
  });
}

Map<String, dynamic> _status({
  required bool running,
  required int frames,
  String? error,
  String? errorCode,
}) => {
  'running': running,
  'video_frames_sent': frames,
  'video_width': 1920,
  'video_height': 1080,
  'video_error': error,
  'video_error_code': errorCode,
};

class _NdiPlatform implements CameraShellPlatform {
  final statuses = <Map<String, dynamic>>[];
  final resolutions = <int>[];
  final startNames = <String?>[];
  final startModes = <String?>[];
  var statusRequests = 0;
  var failStatus = false;
  var ndiRunning = false;
  var usbRunning = false;
  var ndiStopRequests = 0;
  var usbStartRequests = 0;
  var usbStopRequests = 0;
  Completer<void>? usbStatusEntered;
  Completer<void>? usbStatusGate;

  @override
  bool get supportsCapabilities => true;
  @override
  bool get supportsLut => true;
  @override
  bool get supportsAudio => true;
  @override
  bool get supportsNdi => true;

  @override
  Future<String> getDeviceName() async => 'Pixel camera';

  @override
  Future<void> setNdiResolution(int maxLongEdge) async {
    resolutions.add(maxLongEdge);
  }

  @override
  Future<void> startNdi({String? name, String? mode}) async {
    startNames.add(name);
    startModes.add(mode);
    ndiRunning = true;
  }

  @override
  Future<void> stopNdi() async {
    ndiStopRequests++;
    ndiRunning = false;
  }

  @override
  Future<Map<String, dynamic>> getNdiStatus() async {
    statusRequests++;
    if (failStatus) throw StateError('status unavailable');
    if (statuses.isEmpty) return _status(running: ndiRunning, frames: 0);
    return statuses.removeAt(0);
  }

  @override
  Future<Map<String, dynamic>> getUsbDisplay() async {
    final entered = usbStatusEntered;
    if (entered != null && !entered.isCompleted) entered.complete();
    await usbStatusGate?.future;
    return {'running': usbRunning};
  }

  @override
  Future<Map<String, dynamic>> startUsbCleanOutput() async {
    usbStartRequests++;
    usbRunning = true;
    return {'running': true};
  }

  @override
  Future<Map<String, dynamic>> stopUsbCleanOutput() async {
    usbStopRequests++;
    usbRunning = false;
    return {'running': false};
  }

  @override
  void noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
