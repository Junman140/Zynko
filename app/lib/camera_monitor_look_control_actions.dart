part of 'main.dart';

extension _CameraMonitorLookControlActions on _CameraMonitorScreenState {
  Future<void> _loadLut() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['cube'],
      );
      if (file == null || !mounted) return;
      final bytes = await file.readAsBytes();
      final lut = CubeLut.parse(utf8.decode(bytes));
      final runtime = ref.read(cameraRuntimeProvider);
      if (!_running) {
        throw StateError('Start camera preview before loading a LUT');
      }
      final lutHash = await _lookLibrary.saveLutAsset(bytes);
      await _platform.setCubeLut(
        lut,
        enabled: true,
        intensity: runtime.lutIntensity,
      );
      if (!mounted) return;
      ref.read(cameraRuntimeProvider.notifier).setCubeLut(lut);
      _activeLutSha256 = lutHash;
      await _lookLibrary.saveActiveLut(
        sha256: lutHash,
        enabled: true,
        intensity: runtime.lutIntensity,
      );
      _showNotice('Color look loaded.');
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.monitor.lut_load_failed',
        message: 'Could not load the color look.',
        action: 'lut_load',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _setLutEnabled(bool enabled) async {
    try {
      if (_running) await _platform.setLutEnabled(enabled);
      if (mounted) {
        ref.read(cameraRuntimeProvider.notifier).setLutEnabled(enabled);
        await _lookLibrary.saveLutSettings(enabled: enabled);
      }
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.monitor.lut_enabled_update_failed',
        message: 'Could not update the color look setting.',
        action: 'lut_enabled',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _setLutIntensity(double intensity) async {
    ref.read(cameraRuntimeProvider.notifier).setLutIntensity(intensity);
    try {
      if (_running) await _platform.setLutIntensity(intensity);
      await _lookLibrary.saveLutSettings(intensity: intensity);
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.monitor.lut_intensity_update_failed',
        message: 'Could not update the color look intensity.',
        action: 'lut_intensity',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _setMonitorAid(String name, bool enabled) async {
    try {
      await _platform.setOverlay(name, enabled);
      if (mounted) {
        ref.read(cameraRuntimeProvider.notifier).setMonitorAid(name, enabled);
      }
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.monitor.aid_update_failed',
        message: 'Could not update the monitor aid.',
        action: name,
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _setFlatMonitor(bool enabled) async {
    try {
      await _platform.setFlatMonitor(enabled);
      if (mounted) {
        ref.read(cameraRuntimeProvider.notifier).setFlatMonitor(enabled);
      }
    } catch (error, stackTrace) {
      _reportActionFailure(
        code: 'camera.monitor.flat_monitor_update_failed',
        message: 'Could not update the flat monitor setting.',
        action: 'flat_monitor',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
