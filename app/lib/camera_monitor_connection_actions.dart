part of 'main.dart';

extension _CameraMonitorConnectionActions on _CameraMonitorScreenState {
  Future<void> _startHubPairing() async {
    if (!_running || _busy) return;
    if (_cameraId == 'camera-pending') await _loadCameraIdentity();
    if (_capabilitiesJson == null || _cameraStateJson == null) {
      await _readCapabilities();
    }
    if (!mounted || _capabilitiesJson == null || _cameraStateJson == null) {
      if (mounted) {
        _applySetState(
          () =>
              _error = 'Read camera capabilities before enabling hub pairing.',
        );
      }
      return;
    }
    _applySetState(() {
      _busy = true;
      _error = null;
    });
    try {
      final server = await _hubConnectionSession.start(
        cameraId: _cameraId,
        name: await _platform.getDeviceName(),
        platform: defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios'
            : 'android',
        model: _capabilityHardwareLabel ?? 'Mobile camera',
        capabilitiesJson: _capabilitiesJson!,
        stateJson: _cameraStateJson!,
        port: 9471,
      );
      if (!mounted) {
        await _hubConnectionSession.stop();
        return;
      }
      if (_cameraServerInfo != server) return;
      await _publishCameraHealth();
      await _remoteOutput.publishStatus();
    } catch (error, stackTrace) {
      try {
        await _hubConnectionSession.stop(force: true);
      } catch (cleanupError, cleanupStackTrace) {
        _logger.log(
          Level.WARNING,
          'hub_endpoint.startup_rollback_failed',
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
        // The endpoint may not have completed startup.
      }
      _logger.log(
        Level.WARNING,
        'hub_endpoint.startup_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        _applySetState(
          () => _error = 'Could not enable Hub pairing. Check the network and camera settings.',
        );
      }
    } finally {
      if (mounted) _applySetState(() => _busy = false);
    }
  }

  Future<void> _stopHubPairing() async {
    if (_cameraServerInfo == null) return;
    try {
      await _hubConnectionSession.stop();
    } catch (error, stackTrace) {
      _logger.log(
        Level.WARNING,
        'hub_endpoint.stop_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        _applySetState(
          () => _error = 'Hub pairing could not be stopped cleanly.',
        );
      }
    }
  }

  void _queueRemoteCameraCommand(String command) {
    _remoteCommandQueue = _remoteCommandQueue.then(
      (_) => _remoteCommandRouter.handle(command),
    );
  }

  void _onRemoteCommandStreamError(Object error) {
    _logger.log(
      Level.WARNING,
      'camera.remote_command_stream_failed',
      error: error,
    );
    if (mounted) {
      _applySetState(
        () => _error = 'Remote control link failed. Reconnect the controller.',
      );
    }
  }

  Future<void> _publishActualCameraState(Map<String, dynamic> state) async {
    final candidate = jsonEncode(state);
    final normalized = widget.normalizeStateOverride != null
        ? widget.normalizeStateOverride!(candidate)
        : normalizeCameraState(stateJson: candidate);
    if (!mounted) return;
    _applySetState(() => _cameraStateJson = normalized);
    ref.read(cameraRuntimeProvider.notifier).setStateJson(normalized);
    await publishCameraState(stateJson: normalized);
    if (_cameraServerInfo != null) {
      await publishCameraServerState(stateJson: normalized);
    }
  }

  Future<void> _publishCameraHealth() async {
    if (_cameraServerInfo == null) return;
    try {
      final health = await _platform.getHealth();
      await publishCameraServerHealth(healthJson: jsonEncode(health));
    } catch (error, stackTrace) {
      _logger.log(
        Level.INFO,
        'camera.health_publish_failed',
        error: error,
        stackTrace: stackTrace,
      );
      // Health telemetry is optional; it must not interrupt camera control.
    }
  }
}
