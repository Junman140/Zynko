import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:zynko_core/zynko_core.dart';

/// Native calls for auto tracking, behind an interface so widgets can be
/// tested without the Rust library.
abstract interface class AutoTrackPlatform {
  void enable(BigInt inputHandle, AutoTrackSettings settings);
  void disable(BigInt inputHandle);
  void setMode(BigInt inputHandle, AutoTrackMode mode, BigInt? personId);
  void setShot(BigInt inputHandle, AutoTrackShot shot);
  void setLabel(BigInt inputHandle, BigInt personId, String label);
  AutoTrackStatus? status(BigInt inputHandle);

  /// Whether this PC can find people itself (model present, desktop build).
  bool hubDetectorAvailable();
  Future<void> startHubDetector(BigInt inputHandle, {int perSecond = 10});
  void stopHubDetector(BigInt inputHandle);
  bool hubDetectorRunning(BigInt inputHandle);
}

class NativeAutoTrackPlatform implements AutoTrackPlatform {
  const NativeAutoTrackPlatform();

  @override
  void enable(BigInt inputHandle, AutoTrackSettings settings) =>
      autoTrackEnable(inputHandle: inputHandle, settings: settings);

  @override
  void disable(BigInt inputHandle) =>
      autoTrackDisable(inputHandle: inputHandle);

  @override
  void setMode(BigInt inputHandle, AutoTrackMode mode, BigInt? personId) =>
      autoTrackSetMode(
        inputHandle: inputHandle,
        mode: mode,
        personId: personId,
      );

  @override
  void setShot(BigInt inputHandle, AutoTrackShot shot) =>
      autoTrackSetShot(inputHandle: inputHandle, shot: shot);

  @override
  void setLabel(BigInt inputHandle, BigInt personId, String label) =>
      autoTrackSetLabel(
        inputHandle: inputHandle,
        personId: personId,
        label: label,
      );

  @override
  AutoTrackStatus? status(BigInt inputHandle) =>
      autoTrackStatus(inputHandle: inputHandle);

  @override
  bool hubDetectorAvailable() => autoTrackHubDetectorAvailable();

  @override
  Future<void> startHubDetector(BigInt inputHandle, {int perSecond = 10}) =>
      autoTrackStartHubDetector(
        inputHandle: inputHandle,
        detectionsPerSecond: perSecond,
      );

  @override
  void stopHubDetector(BigInt inputHandle) =>
      autoTrackStopHubDetector(inputHandle: inputHandle);

  @override
  bool hubDetectorRunning(BigInt inputHandle) =>
      autoTrackHubDetectorRunning(inputHandle: inputHandle);
}

/// Defaults tuned for a speaker on a stage: gentle pans, 2 s hold when
/// someone steps behind a pulpit, and 2x max zoom (sharp for 4K into 1080p).
const defaultAutoTrackSettings = AutoTrackSettings(
  smoothingSpeed: 0.13,
  deadZone: 0.08,
  holdMs: 2000,
  maxZoom: 2.0,
  headroom: true,
  groupPadding: 0.18,
  minConfidence: 0.4,
);

/// Operator-facing state for one input's auto tracking.
class AutoTrackController extends ChangeNotifier {
  AutoTrackController({
    required this.platform,
    required this.inputHandle,
    bool initiallyEnabled = false,
  }) : _enabled = initiallyEnabled {
    if (_enabled) refresh();
  }

  final AutoTrackPlatform platform;
  final BigInt inputHandle;

  bool _enabled;
  AutoTrackStatus? _status;
  String? _error;
  AutoTrackSettings _settings = defaultAutoTrackSettings;

  bool get enabled => _enabled;
  bool _detectorStarting = false;
  bool get detectorStarting => _detectorStarting;
  bool get hubDetectorAvailable {
    try {
      return platform.hubDetectorAvailable();
    } on Object {
      return false;
    }
  }

  bool get hubDetectorRunning =>
      _enabled && platform.hubDetectorRunning(inputHandle);
  AutoTrackStatus? get status => _status;
  String? get error => _error;
  AutoTrackSettings get settings => _settings;

  void setEnabled(bool on) {
    _run(() {
      if (on) {
        platform.enable(inputHandle, _settings);
        if (hubDetectorAvailable) unawaited(setHubDetector(true));
      } else {
        platform.disable(inputHandle);
        _status = null;
      }
      _enabled = on;
    });
  }

  void setMaxZoom(double zoom) {
    _settings = AutoTrackSettings(
      smoothingSpeed: _settings.smoothingSpeed,
      deadZone: _settings.deadZone,
      holdMs: _settings.holdMs,
      maxZoom: zoom.clamp(1.0, 4.0),
      headroom: _settings.headroom,
      groupPadding: _settings.groupPadding,
      minConfidence: _settings.minConfidence,
    );
    if (_enabled) _run(() => platform.enable(inputHandle, _settings));
  }

  void setMode(AutoTrackMode mode) {
    if (mode == AutoTrackMode.followPerson) {
      final id = _status?.focusedId ?? _status?.people.firstOrNull?.id;
      if (id == null) {
        _error = 'Nobody to follow yet';
        notifyListeners();
        return;
      }
      follow(id);
      return;
    }
    _run(() => platform.setMode(inputHandle, mode, null));
  }

  void follow(BigInt personId) => _run(
    () => platform.setMode(inputHandle, AutoTrackMode.followPerson, personId),
  );

  void setShot(AutoTrackShot shot) =>
      _run(() => platform.setShot(inputHandle, shot));

  void rename(BigInt personId, String label) =>
      _run(() => platform.setLabel(inputHandle, personId, label));

  /// Starts or stops finding people on this PC for the input.
  Future<void> setHubDetector(bool on) async {
    if (!on) {
      _run(() => platform.stopHubDetector(inputHandle));
      return;
    }
    _detectorStarting = true;
    notifyListeners();
    try {
      await platform.startHubDetector(inputHandle);
      _error = null;
    } on Object catch (error) {
      _error = error.toString();
    } finally {
      _detectorStarting = false;
      notifyListeners();
    }
  }

  /// Re-reads the native status (call on a timer while the panel is open).
  void refresh() {
    if (!_enabled) return;
    _run(() => _status = platform.status(inputHandle));
  }

  void _run(void Function() action) {
    try {
      action();
      _error = null;
    } on Object catch (error) {
      _error = error.toString();
    }
    notifyListeners();
  }
}
