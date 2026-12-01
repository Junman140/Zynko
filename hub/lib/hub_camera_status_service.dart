import 'dart:convert';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'hub_camera_response_mapper.dart';

typedef HubCameraStatusRequest = Future<String> Function(
  BigInt handle,
  String name,
  String payloadJson,
);

/// Reads and applies camera state, health, output, and format responses.
class HubCameraStatusService {
  const HubCameraStatusService({
    required this.cameraFor,
    required this.saveCamera,
    required this.request,
    required this.applyHealth,
    required this.applyOutputStatus,
    required this.isProgramCamera,
    required this.recordFailure,
    required this.notify,
    this.logger,
  });

  final HubCamera? Function(String cameraId) cameraFor;
  final void Function(HubCamera camera) saveCamera;
  final HubCameraStatusRequest request;
  final void Function(String cameraId, Map<String, dynamic> health) applyHealth;
  final void Function(String cameraId, String? status) applyOutputStatus;
  final bool Function(String cameraId) isProgramCamera;
  final void Function(String cameraId, String message) recordFailure;
  final void Function() notify;
  final ZynkoLogger? logger;

  Future<ZynkoResult<String>> requestState(String cameraId) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure<String>(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      final reply = HubCameraResponseMapper.decodePayload(
        await request(handle, 'state.get', '{}'),
      );
      final stateJson = jsonEncode(reply);
      saveCamera(
        camera.copyWith(
          state: stateJson,
          lastStateChangeAt: DateTime.now(),
          lastStateSource: 'camera',
          clearError: true,
        ),
      );
      notify();
      return ZynkoResult.success(stateJson);
    } catch (error, stackTrace) {
      return _failure<String>(
        cameraId,
        code: 'camera.state_refresh_failed',
        message: 'Camera state could not be refreshed.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<Map<String, dynamic>>> requestCapabilities(
    String cameraId,
  ) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure<Map<String, dynamic>>(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      final capabilities = HubCameraResponseMapper.decodePayload(
        await request(handle, 'caps.get', '{}'),
      );
      final camera = cameraFor(cameraId);
      if (camera == null) {
        return _failure<Map<String, dynamic>>(
          cameraId,
          code: 'camera.not_found',
          message: 'Camera was removed before capabilities were loaded.',
        );
      }
      saveCamera(
        camera.copyWith(
          capabilities: jsonEncode(capabilities),
          clearError: true,
        ),
      );
      notify();
      return ZynkoResult.success(capabilities);
    } catch (error, stackTrace) {
      return _failure<Map<String, dynamic>>(
        cameraId,
        code: 'camera.capabilities_refresh_failed',
        message: 'Camera capabilities could not be refreshed.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<void>> requestHealth(String cameraId) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure<void>(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      final health = HubCameraResponseMapper.decodePayload(
        await request(handle, 'health.get', '{}'),
      );
      applyHealth(cameraId, health);
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      return _failure<void>(
        cameraId,
        code: 'camera.health_refresh_failed',
        message: 'Camera health could not be refreshed.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<void>> requestOutput(String cameraId) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure<void>(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      final output = HubCameraResponseMapper.decodePayload(
        await request(handle, 'output.get', '{}'),
      );
      applyOutputStatus(cameraId, HubCameraResponseMapper.outputStatus(output));
      final current = cameraFor(cameraId);
      if (current == null) {
        return _failure<void>(
          cameraId,
          code: 'camera.not_found',
          message: 'Camera was removed before output status was refreshed.',
        );
      }
      saveCamera(current.copyWith(output: jsonEncode(output)));
      notify();
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      return _failure<void>(
        cameraId,
        code: 'camera.output_refresh_failed',
        message: 'Camera output status could not be refreshed.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<Map<String, dynamic>>> requestFormat(
    String cameraId,
  ) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _failure<Map<String, dynamic>>(
        cameraId,
        code: camera == null ? 'camera.not_found' : 'camera.not_connected',
        message: camera == null
            ? 'Camera was not found.'
            : 'Camera is not connected.',
      );
    }
    try {
      final format = HubCameraResponseMapper.decodePayload(
        await request(handle, 'format.get', '{}'),
      );
      final current = cameraFor(cameraId);
      if (current == null) {
        return _failure<Map<String, dynamic>>(
          cameraId,
          code: 'camera.not_found',
          message: 'Camera was removed before its format was refreshed.',
        );
      }
      saveCamera(current.copyWith(format: jsonEncode(format)));
      notify();
      return ZynkoResult.success(format);
    } catch (error, stackTrace) {
      return _failure<Map<String, dynamic>>(
        cameraId,
        code: 'camera.format_refresh_failed',
        message: 'Camera format could not be refreshed.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<ZynkoResult<void>> applyFormat(
    String cameraId, {
    required int width,
    required int height,
    required int fps,
    bool force = false,
  }) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return _formatFailure(
        cameraId,
        'camera.not_connected',
        camera == null ? 'Camera was not found.' : 'Camera is not connected.',
      );
    }
    if (isProgramCamera(cameraId) && !force) {
      return _formatFailure(
        cameraId,
        'camera.format_change_requires_confirmation',
        'Confirm the Program camera format change before applying it.',
      );
    }
    try {
      final response = HubCameraResponseMapper.decodePayload(
        await request(
          handle,
          'format.set',
          jsonEncode({'w': width, 'h': height, 'fps': fps, 'force': force}),
        ),
      );
      if (response['accepted'] == true) {
        return const ZynkoResult.success(null);
      }
      if (response.isEmpty) {
        return _formatFailure(
          cameraId,
          'camera.format_change_rejected',
          'The camera did not accept the format change.',
        );
      }
      saveCamera(camera.copyWith(format: jsonEncode(response)));
      notify();
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.format_change_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      return _formatFailure(
        cameraId,
        'camera.format_change_failed',
        'Camera format could not be changed.',
      );
    }
  }

  ZynkoFailureResult<void> _formatFailure(
    String cameraId,
    String code,
    String message,
  ) => _failure<void>(cameraId, code: code, message: message);

  ZynkoFailureResult<T> _failure<T>(
    String cameraId, {
    required String code,
    required String message,
    Object? error,
    StackTrace? stackTrace,
  }) {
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
    return ZynkoFailureResult<T>(ZynkoFailure(code: code, message: message));
  }
}
