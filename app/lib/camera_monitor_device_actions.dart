part of 'main.dart';

extension _CameraMonitorDeviceActions on _CameraMonitorScreenState {
  Future<void> _readCapabilities() async {
    _applySetState(() => _error = null);
    final result = await _deviceSession.loadCapabilities();
    if (!mounted) return;
    result.fold(
      success: (snapshot) {
        _applySetState(() {
          _capabilityHardwareLabel = snapshot.hardwareLabel;
          _capabilitiesJson = snapshot.capabilitiesJson;
          _cameraStateJson = snapshot.initialStateJson;
        });
        final runtimeController = ref.read(cameraRuntimeProvider.notifier);
        runtimeController.setCapabilities(
          snapshot.capabilities,
          snapshot.inventory,
        );
        runtimeController.setStateJson(snapshot.initialStateJson);
        final activePreviewFormat = snapshot.activePreviewFormat;
        if (activePreviewFormat != null) {
          final width = (activePreviewFormat['w'] as num?)?.toInt();
          final height = (activePreviewFormat['h'] as num?)?.toInt();
          final fps = (activePreviewFormat['fps'] as num?)?.toInt();
          final rotation = (activePreviewFormat['rotation_degrees'] as num?)
              ?.toInt();
          if (width != null && height != null && fps != null) {
            runtimeController.setActualValues({
              'format_w': width,
              'format_h': height,
              'fps': fps,
              'preview_rotation_degrees': ?rotation,
            });
          }
        }
        _deviceSession.subscribeState(
          onState: _onCameraStateUpdate,
          onError: (Object error) {
            _logger.log(
              Level.WARNING,
              'camera.state_stream_failed',
              error: error,
            );
            if (mounted) {
              const message =
                  'Camera state updates stopped. Restart the preview to reconnect.';
              _applySetState(() => _error = message);
              ref.read(cameraRuntimeProvider.notifier).setError(message);
            }
          },
        );
      },
      failure: (failure) => _applySetState(() => _error = failure.message),
    );
  }

  void _onCameraStateUpdate(String stateJson) {
    if (!mounted) return;
    _applySetState(() => _cameraStateJson = stateJson);
    ref.read(cameraRuntimeProvider.notifier).setStateJson(stateJson);
    if (_cameraServerInfo != null) {
      unawaited(publishCameraServerState(stateJson: stateJson));
    }
  }

  Future<void> _updateCameraState(
    Map<String, dynamic> applied,
    Map<String, dynamic> requested,
  ) async {
    final previous = _cameraStateJson;
    if (previous == null) return;
    final maximum =
        (ref.read(cameraRuntimeProvider).diagnostics['focus_distance_max']
                as num?)
            ?.toDouble() ??
        1.0;
    final state = CameraControlStateMapper.mergeAppliedControls(
      currentState: Map<String, dynamic>.from(jsonDecode(previous) as Map),
      applied: applied,
      requested: requested,
      focusDistanceMax: maximum,
    );

    final candidate = jsonEncode(state);
    final normalized = widget.normalizeStateOverride != null
        ? widget.normalizeStateOverride!(candidate)
        : normalizeCameraState(stateJson: candidate);
    if (!mounted) return;
    _applySetState(() => _cameraStateJson = normalized);
    final runtimeController = ref.read(cameraRuntimeProvider.notifier);
    runtimeController.setStateJson(normalized);
    runtimeController.setActualValues(applied);
    if (widget.stateStreamOverride == null) {
      await publishCameraState(stateJson: normalized);
    }
    if (_cameraServerInfo != null) {
      await publishCameraServerState(stateJson: normalized);
    }
  }
}
