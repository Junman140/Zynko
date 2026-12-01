part of 'main.dart';

extension _CameraMonitorLifecycleStopAction on _CameraMonitorScreenState {
  Future<void> _stopCamera() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop camera?'),
        content: const Text(
          'Stopping releases the camera and ends the active preview.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep running'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Stop camera'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await _stopHubPairing();
    final textureId = _textureId;
    _applySetState(() => _busy = true);
    try {
      try {
        await _previewSession.stop(
          textureId: textureId,
          stopNdi: _activeOutput == 'NDI',
        );
      } finally {
        unawaited(
          _setPreferredOrientations(_CameraMonitorScreenState._allOrientations),
        );
      }
      if (mounted) {
        _applySetState(() {
          _textureId = null;
          _running = false;
          _error = null;
        });
        _ndiOutput.clear();
        ref.read(cameraRuntimeProvider.notifier).setRunning(false);
        ref.read(cameraRuntimeProvider.notifier).setError(null);
      }
    } catch (error, stackTrace) {
      if (mounted) {
        final failure = _operationFailureReporter.report(
          code: 'camera.preview_stop_failed',
          message: 'Camera preview could not stop cleanly. Please retry.',
          error: error,
          stackTrace: stackTrace,
        );
        _applySetState(() => _error = failure.message);
        ref.read(cameraRuntimeProvider.notifier).setError(failure.message);
      }
    } finally {
      if (mounted) _applySetState(() => _busy = false);
    }
  }
}
