import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

import 'camera_shell_platform.dart';

/// Applies remote output commands and publishes the camera's output status.
class CameraRemoteOutputSession {
  CameraRemoteOutputSession({
    required this.platform,
    required this.maxLongEdge,
    required this.hasHubConnection,
    required this.publishHubOutput,
    required this.refreshNdiStatus,
    DiagnosticsService? diagnostics,
  }) : _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.remote_output',
             );

  final CameraShellPlatform platform;
  final Future<int> Function() maxLongEdge;
  final bool Function() hasHubConnection;
  final Future<void> Function(String outputJson) publishHubOutput;
  final Future<void> Function() refreshNdiStatus;
  final ZynkoLogger? _logger;
  Future<void> _pendingChange = Future<void>.value();

  Future<void> publishStatus() async {
    if (!hasHubConnection()) return;
    try {
      final ndi = await platform.getNdiStatus();
      final usb = await platform.getUsbDisplay();
      await publishHubOutput(
        jsonEncode({
          'ndi': ndi['running'] == true ? 'on' : 'off',
          'ndi_hx': 'off',
          'usb_video': usb['running'] == true ? 'on' : 'off',
        }),
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.INFO,
        'camera.output_status_publish_failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Output telemetry is optional and must not interrupt camera control.
    }
  }

  Future<void> apply(Map<String, dynamic> output) {
    final operation = _pendingChange.then((_) => _apply(output));
    _pendingChange = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        _logger?.log(
          Level.WARNING,
          'camera.output_change_failed',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
    return operation;
  }

  Future<void> _apply(Map<String, dynamic> output) async {
    if (output['ndi_hx'] == 'starting' || output['ndi_hx'] == 'on') {
      throw UnsupportedError(
        'NDI HX is excluded from the selected Standard SDK path; use Full NDI or revisit the Advanced SDK choice.',
      );
    }

    final startNdi = output['ndi'] == 'on' || output['ndi'] == 'starting';
    final startUsb =
        output['usb_video'] == 'on' || output['usb_video'] == 'starting';
    if (startNdi && startUsb) {
      throw UnsupportedError('Choose either network video or USB-C output.');
    }

    if (output['ndi'] == 'off' ||
        (output['ndi'] == null && output['ndi_hx'] == 'off')) {
      await platform.stopNdi();
      await refreshNdiStatus();
    }
    if (output['usb_video'] == 'off') {
      await platform.stopUsbCleanOutput();
    }

    if (startNdi) {
      if ((await platform.getUsbDisplay())['running'] == true) {
        throw UnsupportedError(
          'Stop USB-C output before starting network video.',
        );
      }
      await platform.setNdiResolution(await maxLongEdge());
      await platform.startNdi(
        name: await platform.getDeviceName(),
        mode: 'full',
      );
      await refreshNdiStatus();
    }

    if (startUsb) {
      if ((await platform.getNdiStatus())['running'] == true) {
        throw UnsupportedError(
          'Stop network video before starting USB-C output.',
        );
      }
      await platform.startUsbCleanOutput();
    }
    await publishStatus();
  }
}
