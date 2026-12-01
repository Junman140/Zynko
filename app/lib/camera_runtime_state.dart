import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lut/cube_lut.dart';

class CameraRuntimeState {
  const CameraRuntimeState({
    this.capabilities,
    this.diagnostics = const {},
    this.actualValues = const {},
    this.stateJson,
    this.isRunning = false,
    this.tally = false,
    this.flatMonitor = false,
    this.zebraEnabled = false,
    this.peakingEnabled = false,
    this.gridEnabled = false,
    this.histogramEnabled = false,
    this.cubeLut,
    this.lutEnabled = false,
    this.lutIntensity = 1,
    this.error,
  });

  final Map<String, dynamic>? capabilities;
  final Map<String, dynamic> diagnostics;
  final Map<String, dynamic> actualValues;
  final String? stateJson;
  final bool isRunning;
  final bool tally;
  final bool flatMonitor;
  final bool zebraEnabled;
  final bool peakingEnabled;
  final bool gridEnabled;
  final bool histogramEnabled;
  final CubeLut? cubeLut;
  final bool lutEnabled;
  final double lutIntensity;
  final String? error;

  CameraRuntimeState copyWith({
    Map<String, dynamic>? capabilities,
    Map<String, dynamic>? diagnostics,
    Map<String, dynamic>? actualValues,
    String? stateJson,
    bool? isRunning,
    bool? tally,
    bool? flatMonitor,
    bool? zebraEnabled,
    bool? peakingEnabled,
    bool? gridEnabled,
    bool? histogramEnabled,
    CubeLut? cubeLut,
    bool? lutEnabled,
    double? lutIntensity,
    String? error,
    bool clearError = false,
  }) => CameraRuntimeState(
    capabilities: capabilities ?? this.capabilities,
    diagnostics: diagnostics ?? this.diagnostics,
    actualValues: actualValues ?? this.actualValues,
    stateJson: stateJson ?? this.stateJson,
    isRunning: isRunning ?? this.isRunning,
    tally: tally ?? this.tally,
    flatMonitor: flatMonitor ?? this.flatMonitor,
    zebraEnabled: zebraEnabled ?? this.zebraEnabled,
    peakingEnabled: peakingEnabled ?? this.peakingEnabled,
    gridEnabled: gridEnabled ?? this.gridEnabled,
    histogramEnabled: histogramEnabled ?? this.histogramEnabled,
    cubeLut: cubeLut ?? this.cubeLut,
    lutEnabled: lutEnabled ?? this.lutEnabled,
    lutIntensity: lutIntensity ?? this.lutIntensity,
    error: clearError ? null : error ?? this.error,
  );
}

class CameraRuntimeController extends Notifier<CameraRuntimeState> {
  @override
  CameraRuntimeState build() => const CameraRuntimeState();

  void setCapabilities(
    Map<String, dynamic> capabilities,
    Map<String, dynamic> diagnostics,
  ) {
    state = state.copyWith(
      capabilities: capabilities,
      diagnostics: diagnostics,
    );
  }

  void setDisplayRotation(int degrees) {
    state = state.copyWith(
      diagnostics: {...state.diagnostics, 'display_rotation_degrees': degrees},
    );
  }

  void setActualValues(Map<String, dynamic> values) {
    state = state.copyWith(actualValues: {...state.actualValues, ...values});
  }

  void setStateJson(String json) {
    final values = jsonDecode(json) as Map<String, dynamic>;
    state = state.copyWith(
      stateJson: json,
      actualValues: {...state.actualValues, ...values},
      tally: values['tally'] == 'program',
    );
  }

  void setRunning(bool running) => state = state.copyWith(isRunning: running);

  void setTally(bool tally) => state = state.copyWith(tally: tally);

  void setFlatMonitor(bool enabled) =>
      state = state.copyWith(flatMonitor: enabled);

  void setMonitorAid(String aid, bool enabled) {
    switch (aid) {
      case 'zebra':
        state = state.copyWith(zebraEnabled: enabled);
        break;
      case 'peaking':
        state = state.copyWith(peakingEnabled: enabled);
        break;
      case 'grid':
        state = state.copyWith(gridEnabled: enabled);
        break;
      case 'histogram':
        state = state.copyWith(histogramEnabled: enabled);
        break;
    }
  }

  void setCubeLut(CubeLut lut, {bool enabled = true}) =>
      state = state.copyWith(cubeLut: lut, lutEnabled: enabled);

  void setLutEnabled(bool enabled) =>
      state = state.copyWith(lutEnabled: enabled);
  void setLutIntensity(double intensity) => state = state.copyWith(
    lutIntensity: intensity.clamp(0.0, 1.0).toDouble(),
  );

  void setHistogramBins(List<int> bins) {
    // no-op for existing overlay model
  }

  void clearHistogramBins() {}

  void setOverlay(String name, bool enabled) {
    setMonitorAid(name, enabled);
  }

  void setError(String? error) => state = error == null
      ? state.copyWith(clearError: true)
      : state.copyWith(error: error);
}

final cameraRuntimeProvider =
    NotifierProvider<CameraRuntimeController, CameraRuntimeState>(
      CameraRuntimeController.new,
    );
