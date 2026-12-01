import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_camera.dart';
import 'hub_camera_bridge.dart';
import 'hub_camera_clock_sync_service.dart';
import 'hub_camera_link_lifecycle.dart';
import 'hub_camera_pairing.dart';
import 'hub_camera_status_service.dart';
import 'hub_credential_store.dart';

/// Coordinates authenticated camera links and their transient resources.
class HubCameraSessionCoordinator {
  HubCameraSessionCoordinator({
    required this.cameraFor,
    required this.cameraIds,
    required this.saveCamera,
    required this.bridge,
    required this.pairing,
    required this.lifecycle,
    required this.status,
    required this.clockSync,
    required this.onEvent,
    required this.ensureHubId,
    required this.hubId,
    required this.protocolVersion,
    HubCredentialStore? credentialStore,
    required this.syncTallies,
    required this.notify,
    this.logger,
  }) : credentialStore = credentialStore ?? MemoryHubCredentialStore();

  final HubCamera? Function(String cameraId) cameraFor;
  final Iterable<String> Function() cameraIds;
  final void Function(HubCamera camera) saveCamera;
  final HubCameraBridge bridge;
  final HubCameraPairingService pairing;
  final HubCameraLinkLifecycle lifecycle;
  final HubCameraStatusService status;
  final HubCameraClockSyncService clockSync;
  final void Function(String cameraId, HubEvent event) onEvent;
  final Future<void> Function() ensureHubId;
  final String Function() hubId;
  final int Function() protocolVersion;
  final HubCredentialStore credentialStore;
  final void Function({required String source, bool force}) syncTallies;
  final void Function() notify;
  final ZynkoLogger? logger;

  final Map<String, Timer> _clockSyncTimers = {};

  Future<ZynkoResult<void>> connect(String cameraId, {String? token}) async {
    final camera = cameraFor(cameraId);
    if (camera == null) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.not_found',
          message: 'Camera is no longer available.',
        ),
      );
    }
    if (camera.linkHandle != null) {
      return const ZynkoResult<void>.success(null);
    }
    if (!lifecycle.beginConnect(cameraId)) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.connect_in_progress',
          message: 'Camera connection is already in progress.',
        ),
      );
    }
    lifecycle.markAvailable(cameraId);
    final url =
        '${camera.secure ? 'wss' : 'ws'}://${camera.host}:${camera.port}/v1';
    var actualToken = camera.token ?? token;
    if (actualToken == null) {
      try {
        actualToken = await credentialStore.readCameraToken(cameraId);
      } catch (error, stackTrace) {
        logger?.log(
          Level.WARNING,
          'camera.credential_read_failed',
          fields: {'cameraId': cameraId},
          error: error,
          stackTrace: stackTrace,
        );
        saveCamera(
          camera.copyWith(error: 'Could not read the saved credential.'),
        );
        notify();
        lifecycle.endConnect(cameraId);
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'camera.credential_read_failed',
            message: 'Could not read the saved credential.',
          ),
        );
      }
    }
    if (actualToken == null || actualToken.isEmpty) {
      saveCamera(camera.copyWith(error: 'Pair this camera before connecting.'));
      notify();
      lifecycle.endConnect(cameraId);
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.not_paired',
          message: 'Pair this camera before connecting.',
        ),
      );
    }
    if (camera.token == null) {
      saveCamera(camera.copyWith(token: actualToken, paired: true));
    }
    BigInt? pendingHandle;
    try {
      final handle = await bridge.connect(
        url: url,
        token: actualToken,
        pinnedFingerprint: camera.pinnedFingerprint,
      );
      pendingHandle = handle;
      if (lifecycle.isDisposed ||
          lifecycle.isManualDisconnect(cameraId) ||
          cameraFor(cameraId) == null) {
        try {
          await bridge.disconnect(handle);
        } catch (error, stackTrace) {
          // A cancelled in-flight attempt may already have closed remotely.
          logger?.log(
            Level.FINE,
            'camera.cancelled_connect_cleanup_failed',
            fields: {'cameraId': cameraId},
            error: error,
            stackTrace: stackTrace,
          );
        }
        pendingHandle = null;
        return const ZynkoResult<void>.failure(
          ZynkoFailure(
            code: 'camera.connect_cancelled',
            message: 'Camera connection was cancelled.',
          ),
        );
      }
      await _activate(cameraId, handle);
      pendingHandle = null;
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.connect_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      final current = cameraFor(cameraId);
      if (current != null) {
        if (pendingHandle != null && current.linkHandle == pendingHandle) {
          saveCamera(current.copyWith(clearHandle: true));
        }
        saveCamera(
          (cameraFor(cameraId) ?? current).copyWith(
            error: 'Could not connect to the camera. Check its network and pairing status.',
          ),
        );
        notify();
      }
      if (pendingHandle != null) {
        try {
          await bridge.disconnect(pendingHandle);
        } catch (cleanupError, cleanupStackTrace) {
          logger?.log(
            Level.WARNING,
            'camera.failed_activation_cleanup_failed',
            fields: {'cameraId': cameraId},
            error: cleanupError,
            stackTrace: cleanupStackTrace,
          );
        }
      }
      lifecycle.scheduleReconnect(cameraId);
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.connect_failed',
          message: 'Could not connect to the camera. Check its network and pairing status.',
        ),
      );
    } finally {
      lifecycle.endConnect(cameraId);
    }
  }

  Future<ZynkoResult<void>> pair(String cameraId, String pin) async {
    try {
      await ensureHubId();
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.hub_identity_unavailable',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.hub_identity_unavailable',
          message: 'Could not prepare this hub for camera pairing.',
        ),
      );
    }
    final camera = cameraFor(cameraId);
    if (camera == null) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.not_found',
          message: 'Camera is no longer available.',
        ),
      );
    }
    final result = await pairing.pair(
      camera: camera,
      pin: pin,
      hubId: hubId(),
      protocolVersion: protocolVersion(),
    );
    if (result.error != null) {
      saveCamera(camera.copyWith(error: result.error));
      notify();
      return ZynkoResult<void>.failure(
        result.failure ??
            const ZynkoFailure(
              code: 'camera.pair_failed',
              message:
                  'Could not pair with this camera. Check its PIN and network.',
            ),
      );
    }
    final handle = result.handle;
    if (handle == null || result.token == null || result.fingerprint == null) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.pair_incomplete',
          message: 'Pairing did not return a usable camera credential.',
        ),
      );
    }
    try {
      await credentialStore.writeCameraToken(cameraId, result.token!);
    } catch (error, stackTrace) {
      logger?.log(
        Level.SEVERE,
        'camera.credential_save_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await bridge.disconnect(handle);
      } catch (disconnectError, disconnectStackTrace) {
        logger?.log(
          Level.WARNING,
          'camera.pair_cleanup_failed',
          fields: {'cameraId': cameraId},
          error: disconnectError,
          stackTrace: disconnectStackTrace,
        );
      }
      saveCamera(
        camera.copyWith(error: 'Could not securely save the credential.'),
      );
      notify();
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.credential_save_failed',
          message: 'Could not securely save the credential.',
        ),
      );
    }
    saveCamera(
      camera.copyWith(
        paired: true,
        token: result.token,
        pinnedFingerprint: result.fingerprint,
        clearError: true,
      ),
    );
    try {
      await _activate(cameraId, handle);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.pair_activation_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      final current = cameraFor(cameraId);
      if (current != null) {
        saveCamera(
          current.copyWith(
            clearHandle: true,
            error: 'Pairing succeeded, but the camera connection could not be initialized.',
          ),
        );
      }
      try {
        await bridge.disconnect(handle);
      } catch (cleanupError, cleanupStackTrace) {
        logger?.log(
          Level.WARNING,
          'camera.pair_activation_cleanup_failed',
          fields: {'cameraId': cameraId},
          error: cleanupError,
          stackTrace: cleanupStackTrace,
        );
      }
      lifecycle.scheduleReconnect(cameraId);
      notify();
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.pair_activation_failed',
          message: 'Pairing succeeded, but the camera connection could not be initialized.',
        ),
      );
    }
    notify();
    return const ZynkoResult<void>.success(null);
  }

  Future<void> forgetCredential(String cameraId) =>
      credentialStore.deleteCameraToken(cameraId);

  void reconnectPairedCameras() {
    final ids = <String>[];
    // Snapshot the keys because connecting updates records asynchronously.
    for (final cameraId in cameraIds()) {
      if (cameraFor(cameraId)?.paired ?? false) ids.add(cameraId);
    }
    for (final cameraId in ids) {
      unawaited(connect(cameraId).then<void>((_) {}));
    }
  }

  Future<void> _activate(String cameraId, BigInt handle) async {
    final camera = cameraFor(cameraId);
    if (camera == null) return;
    lifecycle.markConnected(cameraId);
    lifecycle.clearEventSubscription(cameraId);
    saveCamera(camera.copyWith(handle: handle, clearError: true));
    notify();
    final eventStream = bridge.subscribeEvents(handle);
    if (eventStream != null) {
      lifecycle.replaceEventSubscription(
        cameraId,
        eventStream.listen(
          (event) => onEvent(cameraId, event),
          onError: (Object error) => _onStreamError(cameraId, error),
        ),
      );
    }
    if (eventStream == null && !bridge.shouldRequestStateWithoutEvents) return;
    await Future.wait([
      status.requestState(cameraId),
      status.requestCapabilities(cameraId),
      status.requestHealth(cameraId),
      status.requestOutput(cameraId),
      status.requestFormat(cameraId),
    ]);
    syncTallies(source: 'reconnect', force: true);
    if (bridge.shouldSynchronizeClock) _startClockSync(cameraId);
  }

  void _onStreamError(String cameraId, Object error) {
    final current = cameraFor(cameraId);
    if (current == null) return;
    logger?.log(
      Level.WARNING,
      'camera.stream_failed',
      fields: {'cameraId': cameraId},
      error: error,
    );
    saveCamera(
      current.copyWith(
        clearHandle: true,
        error: 'Camera connection was interrupted. Reconnecting.',
      ),
    );
    notify();
    lifecycle.scheduleReconnect(cameraId);
  }

  void handleDisconnected(String cameraId, String reason) {
    final camera = cameraFor(cameraId);
    if (camera == null) return;
    lifecycle.clearEventSubscription(cameraId);
    cancelClockSync(cameraId);
    saveCamera(
      camera.copyWith(
        clearHandle: true,
        error: 'Camera disconnected. Reconnecting.',
      ),
    );
    notify();
    lifecycle.scheduleReconnect(cameraId);
  }

  Future<ZynkoResult<void>> disconnect(String cameraId) async {
    lifecycle.markManualDisconnect(cameraId);
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return const ZynkoResult<void>.success(null);
    }
    try {
      await lifecycle.cancelEventSubscription(cameraId);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.disconnect_subscription_cleanup_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
    }
    cancelClockSync(cameraId);
    Object? disconnectError;
    try {
      await bridge.disconnect(handle);
    } catch (error, stackTrace) {
      // The remote token is already revoked; the local link may have closed.
      logger?.log(
        Level.WARNING,
        'camera.disconnect_cleanup_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      disconnectError = error;
    }
    if (disconnectError == null) {
      saveCamera(camera.copyWith(clearHandle: true));
      notify();
      return const ZynkoResult<void>.success(null);
    }
    saveCamera(
      camera.copyWith(
        clearHandle: true,
        error:
            'Could not confirm camera disconnect. The local link was cleared.',
      ),
    );
    notify();
    return const ZynkoResult<void>.failure(
      ZynkoFailure(
        code: 'camera.disconnect_failed',
        message:
            'Could not confirm camera disconnect. The local link was cleared.',
      ),
    );
  }

  Future<ZynkoResult<void>> unpair(String cameraId) async {
    final camera = cameraFor(cameraId);
    final handle = camera?.linkHandle;
    if (camera == null || handle == null) {
      return const ZynkoResult<void>.success(null);
    }
    cancelClockSync(cameraId);
    try {
      await bridge.request(handle, 'camera.unpair', '{}');
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.unpair_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      saveCamera(
        camera.copyWith(error: 'Could not unpair the camera. Try again.'),
      );
      notify();
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.unpair_failed',
          message: 'Could not unpair the camera. Try again.',
        ),
      );
    }

    final unpaired = camera.copyWith(
      paired: false,
      clearHandle: true,
      clearToken: true,
      clearPinnedFingerprint: true,
      clearError: true,
    );
    saveCamera(unpaired);

    try {
      await lifecycle.cancelEventSubscription(cameraId);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.unpair_subscription_cleanup_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
    }

    Object? cleanupError;
    try {
      await bridge.disconnect(handle);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.unpair_disconnect_cleanup_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      cleanupError = error;
    }

    try {
      await credentialStore.deleteCameraToken(cameraId);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.credential_delete_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      saveCamera(
        unpaired.copyWith(
          error:
              'Camera unpaired, but its saved credential could not be deleted.',
        ),
      );
      notify();
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.credential_delete_failed',
          message:
              'Camera unpaired, but its saved credential could not be deleted.',
        ),
      );
    }

    if (cleanupError != null) {
      const message =
          'Camera unpaired, but its local connection could not be fully closed.';
      saveCamera(unpaired.copyWith(error: message));
      notify();
      return const ZynkoResult<void>.failure(
        ZynkoFailure(code: 'camera.unpair_cleanup_failed', message: message),
      );
    }
    notify();
    return const ZynkoResult<void>.success(null);
  }

  void prepareForRemoval(String cameraId) {
    lifecycle.clearEventSubscription(cameraId);
    lifecycle.cancelReconnect(cameraId, resetAttempts: true);
    cancelClockSync(cameraId);
  }

  void startClockSync(String cameraId) => _startClockSync(cameraId);

  void cancelClockSync(String cameraId) {
    _clockSyncTimers.remove(cameraId)?.cancel();
  }

  void _startClockSync(String cameraId) {
    cancelClockSync(cameraId);
    unawaited(clockSync.synchronize(cameraId));
    _clockSyncTimers[cameraId] = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(clockSync.synchronize(cameraId)),
    );
  }

  Future<void> dispose() async {
    for (final timer in _clockSyncTimers.values) {
      timer.cancel();
    }
    _clockSyncTimers.clear();
  }
}
