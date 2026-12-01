import 'dart:async';
import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'hub_camera_response_mapper.dart';

typedef HubCameraControlRequest = Future<String> Function(
  BigInt handle,
  String name,
  String payloadJson,
);
typedef HubCameraControlHealthUpdate = void Function(
  String cameraId, {
  String? outputStatus,
  bool? identify,
  required String source,
});

/// Camera control operations independent of switcher authorization and UI.
class HubCameraControlService {
  HubCameraControlService({
    required this.cameraFor,
    required this.saveCamera,
    required this.request,
    required this.requestState,
    required this.updateHealth,
    required this.recordFailure,
    this.identifyDuration = const Duration(seconds: 3),
    this.logger,
  });

  final HubCamera? Function(String cameraId) cameraFor;
  final void Function(HubCamera camera) saveCamera;
  final HubCameraControlRequest request;
  final Future<ZynkoResult<String>> Function(String cameraId) requestState;
  final HubCameraControlHealthUpdate updateHealth;
  final void Function(String cameraId, String message) recordFailure;
  final Duration identifyDuration;
  final ZynkoLogger? logger;
  final Map<String, Timer> _identifyTimers = {};

  Future<ZynkoResult<void>> applySettings(
    String cameraId,
    Map<String, dynamic> patch,
  ) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null || patch.isEmpty) {
      return _failure(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected or no controls were selected.',
      );
    }
    try {
      final reply = HubCameraResponseMapper.decodePayload(
        await request(handle, 'camera.set', jsonEncode(patch)),
      );
      if (reply['accepted'] == true) return const ZynkoResult.success(null);
      final current = cameraFor(cameraId);
      if (current == null) {
        return _failure(
          cameraId,
          code: 'camera.not_found',
          message: 'Camera was removed before the controls were applied.',
        );
      }
      final currentState = current.stateJson == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(
              jsonDecode(current.stateJson!) as Map<String, dynamic>,
            );
      final changed = reply['changed'] is Map
          ? Map<String, dynamic>.from(reply['changed'] as Map)
          : reply;
      if (changed.isNotEmpty) {
        saveCamera(
          current.copyWith(
            state: jsonEncode({...currentState, ...changed}),
            lastStateChangeAt: DateTime.now(),
            lastStateSource: 'hub',
            clearError: true,
          ),
        );
      } else {
        return await _refreshStateAfterControl(cameraId);
      }
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      return _failure(
        cameraId,
        code: 'camera.control_apply_failed',
        message: 'Camera controls could not be applied.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<void>> setLock(
    String cameraId,
    String lock,
    bool on,
  ) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      final response = HubCameraResponseMapper.decodePayload(
        await request(
          handle,
          'camera.lock',
          jsonEncode({'lock': lock, 'on': on}),
        ),
      );
      if (response['accepted'] == true) {
        return const ZynkoResult.success(null);
      }
      final current = cameraFor(cameraId);
      if (current == null) {
        return _failure(
          cameraId,
          code: 'camera.not_found',
          message: 'Camera was removed before the lock was updated.',
        );
      }
      final currentState = current.stateJson == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(current.stateJson!) as Map);
      final changed = response['changed'] is Map
          ? Map<String, dynamic>.from(response['changed'] as Map)
          : response;
      if (changed.isNotEmpty) {
        saveCamera(
          current.copyWith(
            state: jsonEncode({...currentState, ...changed}),
            lastStateChangeAt: DateTime.now(),
            lastStateSource: 'hub',
            clearError: true,
          ),
        );
      } else {
        return await _refreshStateAfterControl(cameraId);
      }
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      return _failure(
        cameraId,
        code: 'camera.lock_update_failed',
        message: 'Camera lock could not be updated.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<void>> setOutput(
    String cameraId,
    String output,
    String status,
  ) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    if (!{'ndi', 'ndi_hx', 'usb_video'}.contains(output) ||
        !{'off', 'starting', 'on', 'error'}.contains(status)) {
      return _failure(
        cameraId,
        code: 'camera.output_setting_invalid',
        message: 'This camera output setting is not supported.',
      );
    }
    try {
      final response = HubCameraResponseMapper.decodePayload(
        await request(handle, 'output.set', jsonEncode({output: status})),
      );
      if (response['accepted'] == true) {
        return const ZynkoResult.success(null);
      }
      final current = cameraFor(cameraId);
      if (current != null) {
        saveCamera(current.copyWith(output: jsonEncode(response)));
      }
      updateHealth(
        cameraId,
        outputStatus: HubCameraResponseMapper.outputStatus(response),
        source: 'hub',
      );
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      return _failure(
        cameraId,
        code: 'camera.output_update_failed',
        message: 'Camera output could not be updated.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<void>> identify(String cameraId) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      await request(handle, 'camera.identify', '{"on":true}');
      updateHealth(cameraId, identify: true, source: 'hub');
      _identifyTimers.remove(cameraId)?.cancel();
      _identifyTimers[cameraId] = Timer(identifyDuration, () {
        unawaited(_stopIdentify(cameraId, handle));
      });
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      return _failure(
        cameraId,
        code: 'camera.identify_failed',
        message: 'Camera identify could not be started.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  ZynkoFailureResult<void> _failure(
    String cameraId, {
    required String code,
    required String message,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final failure = ZynkoFailure(code: code, message: message);
    if (error != null) {
      logger?.log(
        Level.WARNING,
        code,
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
    }
    recordFailure(cameraId, message);
    return ZynkoFailureResult<void>(failure);
  }

  Future<ZynkoResult<void>> _refreshStateAfterControl(String cameraId) async {
    final result = await requestState(cameraId);
    if (result case ZynkoFailureResult<String>(:final failure)) {
      return _failure(
        cameraId,
        code: 'camera.control_state_refresh_failed',
        message: 'Camera controls may have changed, but current state could not be refreshed.',
        error: failure,
      );
    }
    return const ZynkoResult.success(null);
  }

  Future<void> _stopIdentify(String cameraId, BigInt handle) async {
    try {
      await request(handle, 'camera.identify', '{"on":false}');
    } catch (error, stackTrace) {
      // A disconnected phone also expires its native identify pulse.
      logger?.log(
        Level.FINE,
        'camera.identify_stop_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
    }
    _identifyTimers.remove(cameraId)?.cancel();
    updateHealth(cameraId, identify: false, source: 'hub');
  }

  void cancelIdentify(String cameraId) {
    _identifyTimers.remove(cameraId)?.cancel();
  }

  void dispose() {
    for (final timer in _identifyTimers.values) {
      timer.cancel();
    }
    _identifyTimers.clear();
  }
}
