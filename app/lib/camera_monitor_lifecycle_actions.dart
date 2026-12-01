part of 'main.dart';

extension _CameraMonitorLifecycleActions on _CameraMonitorScreenState {
  Future<void> _setPreferredOrientations(
    List<DeviceOrientation> orientations,
  ) async {
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      try {
        await SystemChrome.setPreferredOrientations(orientations);
      } catch (error, stackTrace) {
        _logger.log(
          Level.INFO,
          'preview.orientation_hint_failed',
          error: error,
          stackTrace: stackTrace,
        );
        // Orientation is a best-effort platform hint, never a camera blocker.
      }
    }
  }

  Future<void> _startCamera() async {
    _applySetState(() {
      _busy = true;
      _error = null;
    });
    var previewStarted = false;
    try {
      await _setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await WidgetsBinding.instance.endOfFrame;
      final runtime = ref.read(cameraRuntimeProvider);
      final textureId = await _previewSession.start(
        cubeLut: runtime.cubeLut,
        lutEnabled: runtime.lutEnabled,
        lutIntensity: runtime.lutIntensity,
        flatMonitor: runtime.flatMonitor,
      );
      if (!mounted) {
        await _previewSession.stop(textureId: textureId, stopNdi: false);
        return;
      }
      _applySetState(() {
        _textureId = textureId;
        _running = true;
      });
      ref.read(cameraRuntimeProvider.notifier).setRunning(true);
      previewStarted = true;
    } catch (error, stackTrace) {
      unawaited(
        _setPreferredOrientations(_CameraMonitorScreenState._allOrientations),
      );
      if (mounted) {
        final permissionDenied = error is CameraPermissionDenied;
        final failure = _operationFailureReporter.report(
          code: permissionDenied
              ? 'camera.preview_permission_denied'
              : 'camera.preview_start_failed',
          message: permissionDenied
              ? 'Camera and microphone permissions are required to start preview.'
              : 'Camera preview could not start. Check permissions and try again.',
          error: error,
          stackTrace: stackTrace,
        );
        _applySetState(() => _error = failure.message);
        ref.read(cameraRuntimeProvider.notifier).setError(failure.message);
      }
    } finally {
      if (mounted) _applySetState(() => _busy = false);
      if (previewStarted && mounted) unawaited(_initializeBroadcastServices());
    }
  }

  Future<void> _initializeBroadcastServices() async {
    await Future.wait([_readCapabilities(), _refreshOutputStatuses()]);
    if (!mounted || !_running) return;
    if (_activeOutput == null && _platform.supportsNdi) {
      await _startNdiOutput();
    }
    if (!mounted || !_running || _capabilitiesJson == null) return;
    if (_cameraServerInfo == null) await _startHubPairing();
  }

  Future<void> _refreshOutputStatuses() async {
    if (!mounted) return;
    await _ndiOutput.refreshStatus();
  }

  Future<void> _startNdiOutput() async {
    if (_activeOutput != null) return;
    await _ndiResolutionLoad;
    _applySetState(() {
      _busy = true;
      _error = null;
    });
    try {
      final running = await _ndiOutput.start(
        maxLongEdge: _ndiMaxLongEdge,
        mode: _ndiMode,
      );
      if (!mounted) return;
      if (!running) {
        _applySetState(
          () => _error = 'Network video did not start. Check the connection.',
        );
      }
    } catch (error, stackTrace) {
      if (mounted) {
        _reportActionFailure(
          code: 'camera.ndi_output_start_failed',
          message:
              'Network video did not start. Check the connection and retry.',
          action: 'start_ndi_output',
          error: error,
          stackTrace: stackTrace,
        );
      }
    } finally {
      if (mounted) _applySetState(() => _busy = false);
    }
  }
}
