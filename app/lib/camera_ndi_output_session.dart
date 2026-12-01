import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'camera_shell_platform.dart';

/// Owns the camera app's NDI sender startup and output telemetry sampling.
class CameraNdiOutputSession extends ChangeNotifier {
  static const _unknownVideoErrorMessage =
      'Network video could not send camera frames. Restart the preview.';
  static const _videoErrorMessages = {
    'ndi_yuv_buffer_unavailable':
        'Camera video frames are unavailable. Restart the preview.',
    'ndi_yuv_frame_rejected': _unknownVideoErrorMessage,
    'ndi_rgba_frame_rejected': _unknownVideoErrorMessage,
  };

  CameraNdiOutputSession({
    required this.platform,
    DateTime Function()? clock,
    void Function()? onChanged,
    DiagnosticsService? diagnostics,
  }) : _clock = clock ?? DateTime.now,
       _onChanged = onChanged ?? _noop,
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(diagnostics: diagnostics, name: 'camera.ndi_output');

  final CameraShellPlatform platform;
  final DateTime Function() _clock;
  final void Function() _onChanged;
  final ZynkoLogger? _logger;

  Timer? _statusTimer;
  int? _lastVideoFrameCount;
  DateTime? _lastVideoFrameSampleAt;
  bool _statusFailureLogged = false;
  bool _disposed = false;

  String? activeOutput;
  int ndiFps = 0;
  int ndiWidth = 0;
  int ndiHeight = 0;
  String? ndiSendError;
  String? ndiSendErrorCode;

  Future<void> refreshStatus() async {
    try {
      _applyStatus(await platform.getNdiStatus());
      _statusFailureLogged = false;
    } catch (error, stackTrace) {
      if (!_statusFailureLogged) {
        _logger?.log(
          Level.WARNING,
          'ndi.status_refresh_failed',
          error: error,
          stackTrace: stackTrace,
        );
        _statusFailureLogged = true;
      }
      activeOutput = null;
      ndiSendError = null;
      ndiSendErrorCode = null;
      _notifyChanged();
    }
  }

  Future<bool> start({required int maxLongEdge, required String mode}) async {
    if (activeOutput != null) return true;
    final sourceName = await platform.getDeviceName();
    await platform.setNdiResolution(maxLongEdge);
    await platform.startNdi(name: sourceName, mode: mode);
    final status = await platform.getNdiStatus();
    final running = status['running'] == true;
    _applyStatus(status);
    if (running) {
      _statusTimer?.cancel();
      _statusTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(refreshStatus()),
      );
    }
    return running;
  }

  void _applyStatus(Map<String, dynamic> status) {
    final running = status['running'] == true;
    final sent = (status['video_frames_sent'] as num?)?.toInt();
    final videoError = status['video_error']?.toString();
    final videoErrorCode = status['video_error_code']?.toString();
    final hasVideoError =
        (videoError?.isNotEmpty ?? false) ||
        (videoErrorCode?.isNotEmpty ?? false);
    final previousErrorCode = ndiSendErrorCode;
    activeOutput = running ? 'NDI' : null;
    ndiWidth = (status['video_width'] as num?)?.toInt() ?? 0;
    ndiHeight = (status['video_height'] as num?)?.toInt() ?? 0;
    ndiSendErrorCode = hasVideoError
        ? (videoErrorCode?.isNotEmpty == true
              ? videoErrorCode
              : 'ndi_video_error_unclassified')
        : null;
    ndiSendError = hasVideoError
        ? (_videoErrorMessages[ndiSendErrorCode] ?? _unknownVideoErrorMessage)
        : null;
    if (ndiSendErrorCode != null && ndiSendErrorCode != previousErrorCode) {
      _logger?.log(
        Level.WARNING,
        'ndi.video_frame_error',
        fields: {'errorCode': ndiSendErrorCode},
      );
    }

    if (!running) {
      _statusTimer?.cancel();
      _statusTimer = null;
      ndiFps = 0;
      _lastVideoFrameCount = null;
      _lastVideoFrameSampleAt = null;
    } else if (sent != null) {
      final previous = _lastVideoFrameCount;
      final sampledAt = _lastVideoFrameSampleAt;
      final now = _clock();
      if (previous != null && sampledAt != null && sent >= previous) {
        final elapsedMs = now.difference(sampledAt).inMilliseconds;
        if (elapsedMs > 0) {
          ndiFps = ((sent - previous) * 1000 / elapsedMs).round();
        }
      }
      _lastVideoFrameCount = sent;
      _lastVideoFrameSampleAt = now;
    }
    _notifyChanged();
  }

  void clear() {
    _statusTimer?.cancel();
    _statusTimer = null;
    activeOutput = null;
    ndiFps = 0;
    ndiWidth = 0;
    ndiHeight = 0;
    ndiSendError = null;
    ndiSendErrorCode = null;
    _lastVideoFrameCount = null;
    _lastVideoFrameSampleAt = null;
    _notifyChanged();
  }

  @override
  void dispose() {
    _disposed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    super.dispose();
  }

  void _notifyChanged() {
    if (_disposed) return;
    _onChanged();
    notifyListeners();
  }

  static void _noop() {}
}
