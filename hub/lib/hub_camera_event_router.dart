import 'dart:async';
import 'dart:convert';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'hub_camera_response_mapper.dart';

/// Routes camera stream events into camera state and pending operation results.
class HubCameraEventRouter {
  const HubCameraEventRouter({
    required this.cameras,
    required this.binaryUploadWaiters,
    required this.lutApplyWaiters,
    required this.onDisconnected,
    required this.setCameraState,
    required this.applyCameraHealth,
    required this.updateHealth,
    required this.emit,
    this.logger,
  });

  final Map<String, HubCamera> cameras;
  final Map<String, Completer<Map<String, dynamic>>> binaryUploadWaiters;
  final Map<String, Completer<Map<String, dynamic>>> lutApplyWaiters;
  final void Function(String cameraId, String reason) onDisconnected;
  final void Function(
    String cameraId,
    Map<String, dynamic> state, {
    String source,
  })
  setCameraState;
  final void Function(String cameraId, Map<String, dynamic> health)
  applyCameraHealth;
  final void Function(String cameraId, {String? outputStatus, String source})
  updateHealth;
  final void Function() emit;
  final ZynkoLogger? logger;

  void handle(String cameraId, HubEvent event) {
    if (event is HubEvent_Disconnected) {
      onDisconnected(cameraId, event.reason);
      return;
    }
    if (event is HubEvent_StateSync) {
      try {
        setCameraState(
          cameraId,
          HubCameraResponseMapper.decodePayload(event.stateJson),
        );
      } catch (error, stackTrace) {
        logger?.log(
          Level.WARNING,
          'camera.state_sync_decode_failed',
          fields: {'cameraId': cameraId},
          error: error,
          stackTrace: stackTrace,
        );
        final camera = cameras[cameraId];
        if (camera != null) {
          cameras[cameraId] = camera.copyWith(
            error: 'Camera sent an invalid state update.',
          );
          emit();
        }
      }
      return;
    }
    if (event is! HubEvent_Message) return;
    String? eventName;
    try {
      final envelope = jsonDecode(event.json);
      if (envelope is! Map) return;
      final name = envelope['name']?.toString();
      eventName = name;
      final payload = envelope['payload'];
      if (name == 'bin') {
        _completeBinaryUpload(cameraId, envelope, payload);
        return;
      }
      if (payload is! Map) return;
      final data = Map<String, dynamic>.from(payload);
      switch (name) {
        case 'state.changed':
          _applyStateChange(cameraId, data);
        case 'health.changed':
          applyCameraHealth(cameraId, data);
        case 'output.changed':
          _applyOutputChange(cameraId, data);
        case 'format.changed':
          final camera = cameras[cameraId];
          if (camera != null) {
            cameras[cameraId] = camera.copyWith(format: jsonEncode(data));
            emit();
          }
        case 'lut.changed':
        case 'lut.error':
          _applyLutResult(cameraId, name!, data);
      }
    } catch (error, stackTrace) {
      // Ignore malformed or unrelated server messages; link state remains live.
      logger?.log(
        Level.WARNING,
        'camera.event_decode_failed',
        fields: {'cameraId': cameraId, 'eventName': eventName ?? 'unknown'},
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _completeBinaryUpload(String cameraId, Map envelope, Object? payload) {
    final waiter = binaryUploadWaiters.remove(cameraId);
    if (waiter == null || waiter.isCompleted) return;
    if (envelope['ok'] == true && payload is Map) {
      waiter.complete(Map<String, dynamic>.from(payload));
      return;
    }
    final error = envelope['error'];
    waiter.completeError(
      StateError(
        error is Map
            ? (error['code'] ?? 'binary transfer rejected').toString()
            : 'binary transfer rejected',
      ),
    );
  }

  void _applyStateChange(String cameraId, Map<String, dynamic> data) {
    final changed = data['changed'];
    if (changed is! Map) return;
    final current = cameras[cameraId];
    if (current == null) return;
    final state = current.stateJson == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(current.stateJson!) as Map);
    setCameraState(cameraId, {
      ...state,
      ...Map<String, dynamic>.from(changed),
    }, source: data['writer']?.toString() ?? 'camera');
  }

  void _applyOutputChange(String cameraId, Map<String, dynamic> data) {
    final statuses = data.values.map((value) => value.toString()).toSet();
    final status = statuses.contains('error')
        ? 'error'
        : statuses.any((value) => value == 'on' || value == 'starting')
        ? 'live'
        : 'idle';
    updateHealth(cameraId, outputStatus: status, source: 'camera');
    final camera = cameras[cameraId];
    if (camera != null) {
      cameras[cameraId] = camera.copyWith(output: jsonEncode(data));
      emit();
    }
  }

  void _applyLutResult(
    String cameraId,
    String name,
    Map<String, dynamic> data,
  ) {
    final status = name == 'lut.error'
        ? 'error'
        : data['status']?.toString() ?? 'applied';
    final camera = cameras[cameraId];
    if (camera != null) {
      cameras[cameraId] = camera.copyWith(
        lutHash: data['sha256']?.toString(),
        newLutStatus: status,
        warning: status == 'error'
            ? 'The camera reported a LUT application failure.'
            : camera.warning,
      );
      emit();
    }
    final waiter = lutApplyWaiters.remove(cameraId);
    if (waiter != null && !waiter.isCompleted) waiter.complete(data);
  }
}
