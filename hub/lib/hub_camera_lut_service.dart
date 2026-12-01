import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'hub_camera_bridge.dart';
import 'hub_camera_link_lifecycle.dart';
import 'hub_camera_response_mapper.dart';

typedef HubLutAssetLoader = Future<Uint8List?> Function(String sha256);

/// Uploads content-addressed LUT assets and applies them after camera ack.
class HubCameraLutService {
  HubCameraLutService({
    required this.cameraFor,
    required this.bridge,
    required this.lifecycle,
    required this.request,
    required this.loadAsset,
    required this.recordError,
  });

  final HubCamera? Function(String cameraId) cameraFor;
  final HubCameraBridge bridge;
  final HubCameraLinkLifecycle lifecycle;
  final Future<String> Function(BigInt handle, String name, String json)
  request;
  final HubLutAssetLoader loadAsset;
  final void Function(String cameraId, Object error, [StackTrace? stackTrace])
  recordError;

  final binaryUploadWaiters = <String, Completer<Map<String, dynamic>>>{};
  final lutApplyWaiters = <String, Completer<Map<String, dynamic>>>{};

  Future<ZynkoResult<void>> uploadAsset(
    String cameraId, {
    required String sha256,
    required Uint8List bytes,
  }) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.offline',
          message: 'Camera is not connected.',
        ),
      );
    }
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'lut.hash_invalid',
          message: 'The LUT asset identifier is invalid.',
        ),
      );
    }
    if (!lifecycle.hasEventSubscription(cameraId)) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'lut.event_stream_unavailable',
          message:
              'Camera status updates are unavailable. Reconnect and retry.',
        ),
      );
    }
    if (binaryUploadWaiters.containsKey(cameraId)) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'lut.upload_in_progress',
          message: 'A LUT upload is already in progress.',
        ),
      );
    }
    final waiter = Completer<Map<String, dynamic>>();
    binaryUploadWaiters[cameraId] = waiter;
    try {
      final response = HubCameraResponseMapper.decodePayload(
        await request(
          handle,
          'lut.upload.begin',
          jsonEncode({'sha256': sha256, 'size_bytes': bytes.length}),
        ),
      );
      if (response['accepted'] != true) {
        throw StateError('Camera did not accept the LUT upload request');
      }
      await bridge.sendBinary(handle, bytes);
      final result = await waiter.future.timeout(const Duration(seconds: 20));
      if (result['sha256'] != sha256) {
        throw StateError('Camera acknowledged a different LUT SHA-256');
      }
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      recordError(cameraId, error, stackTrace);
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'lut.upload_failed',
          message: 'The LUT could not be uploaded to the camera.',
        ),
      );
    } finally {
      binaryUploadWaiters.remove(cameraId);
    }
  }

  Future<ZynkoResult<void>> applyProfileLut(
    String cameraId, {
    required String sha256,
    required bool enabled,
    required double intensity,
  }) async {
    try {
      final asset = await loadAsset(sha256);
      if (asset == null) {
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'lut.asset_missing',
            message: 'The LUT asset is missing from the Hub library.',
          ),
        );
      }
      final upload = await uploadAsset(cameraId, sha256: sha256, bytes: asset);
      final uploadFailure = upload.fold<ZynkoFailure?>(
        success: (_) => null,
        failure: (failure) => failure,
      );
      if (uploadFailure != null) return ZynkoResult.failure(uploadFailure);
      final camera = cameraFor(cameraId);
      final handle = camera?.linkHandle;
      if (handle == null) {
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'camera.offline',
            message: 'Camera is not connected.',
          ),
        );
      }
      final waiter = Completer<Map<String, dynamic>>();
      lutApplyWaiters[cameraId] = waiter;
      try {
        final response = HubCameraResponseMapper.decodePayload(
          await request(
            handle,
            'lut.apply',
            jsonEncode({
              'sha256': sha256,
              'enabled': enabled,
              'intensity': intensity,
            }),
          ),
        );
        if (response['accepted'] != true) {
          throw StateError('Camera rejected LUT apply');
        }
        final applied = await waiter.future.timeout(
          const Duration(seconds: 15),
        );
        if (applied['status'] == 'applied' && applied['sha256'] == sha256) {
          return const ZynkoResult<void>.success(null);
        }
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'lut.apply_rejected',
            message: 'The camera did not confirm the LUT change.',
          ),
        );
      } catch (error, stackTrace) {
        recordError(cameraId, error, stackTrace);
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'lut.apply_failed',
            message: 'The LUT could not be applied to the camera.',
          ),
        );
      } finally {
        lutApplyWaiters.remove(cameraId);
      }
    } catch (error, stackTrace) {
      recordError(cameraId, error, stackTrace);
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'lut.asset_load_failed',
          message: 'The LUT asset could not be loaded.',
        ),
      );
    }
  }

  void dispose() {
    for (final waiter in [
      ...binaryUploadWaiters.values,
      ...lutApplyWaiters.values,
    ]) {
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('Hub controller was disposed'));
      }
    }
    binaryUploadWaiters.clear();
    lutApplyWaiters.clear();
  }
}
