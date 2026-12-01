import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_audio_settings.dart';
import 'hub_camera_catalog.dart';
import 'hub_ndi_input_catalog.dart';
import 'hub_switcher_bus.dart';

/// Coordinates camera inventory changes with links and switcher state.
class HubCameraInventoryCoordinator {
  HubCameraInventoryCoordinator({
    required this.catalog,
    required this.audioSettings,
    required this.switcherBus,
    required this.ndiCatalog,
    required this.protocolVersion,
    required this.disconnectHandle,
    required this.clearRemoteTally,
    required this.prepareForRemoval,
    required this.deleteCredential,
    required this.markAvailable,
    required this.reconnect,
    required this.cancelMix,
    required this.cancelFadeToBlack,
    required this.syncTallies,
    required this.emit,
    required this.broadcast,
    required this.schedulePersistence,
    this.logger,
  });

  final HubCameraCatalog catalog;
  final HubAudioSettings audioSettings;
  final HubSwitcherBus switcherBus;
  final HubNdiInputCatalog ndiCatalog;
  final int Function() protocolVersion;
  final Future<void> Function(BigInt handle) disconnectHandle;
  final Future<void> Function(BigInt handle) clearRemoteTally;
  final void Function(String cameraId) prepareForRemoval;
  final Future<void> Function(String cameraId) deleteCredential;
  final void Function(String cameraId) markAvailable;
  final Future<void> Function(String cameraId) reconnect;
  final void Function() cancelMix;
  final void Function() cancelFadeToBlack;
  final void Function() syncTallies;
  final void Function() emit;
  final void Function(String source) broadcast;
  final void Function() schedulePersistence;
  final ZynkoLogger? logger;

  bool upsertDiscovered(DiscoveredCamera found) {
    if (!catalog.upsertDiscovered(found)) return false;
    emit();
    return true;
  }

  void addManual(
    String cameraId,
    String host,
    int port, {
    String name = 'Manual camera',
    bool paired = false,
    bool secure = false,
    String? fingerprint,
  }) {
    catalog.addManual(
      cameraId: cameraId,
      host: host,
      port: port,
      protocolVersion: protocolVersion(),
      name: name,
      paired: paired,
      secure: secure,
      fingerprint: fingerprint,
    );
    emit();
    schedulePersistence();
  }

  Future<ZynkoResult<void>> remove(String cameraId) async {
    final camera = catalog.remove(cameraId);
    if (camera == null) return const ZynkoResult<void>.success(null);
    final handle = camera.linkHandle;
    if (handle != null) unawaited(_disconnectRemovedHandle(handle));
    prepareForRemoval(cameraId);
    if (switcherBus.transitionFromCameraId == cameraId ||
        switcherBus.transitionToCameraId == cameraId) {
      cancelMix();
    }
    switcherBus.removeInput(cameraId);
    if (switcherBus.hasNoBusSelection) cancelFadeToBlack();
    ndiCatalog.cameraMappings.removeWhere(
      (_, mappedCameraId) => mappedCameraId == cameraId,
    );
    audioSettings.removeInput(cameraId);
    if (audioSettings.programInputId == cameraId) {
      audioSettings.programInputId = null;
    }
    syncTallies();
    emit();
    broadcast('hub');
    final credentialDeleted = await _deleteCredential(cameraId);
    if (!credentialDeleted) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'camera.removal_credential_delete_failed',
          message: 'Camera was removed, but its saved credential could not be deleted.',
        ),
      );
    }
    return const ZynkoResult<void>.success(null);
  }

  Future<bool> _deleteCredential(String cameraId) async {
    try {
      await deleteCredential(cameraId);
      return true;
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'camera.credential_delete_failed',
        fields: {'cameraId': cameraId},
        error: error,
        stackTrace: stackTrace,
      );
      return false;
    }
  }

  void restore(String cameraId) {
    final camera = catalog.restore(cameraId);
    if (camera == null) return;
    markAvailable(cameraId);
    emit();
    broadcast('hub');
    if (camera.paired) {
      unawaited(reconnect(cameraId));
    }
  }

  Future<void> _disconnectRemovedHandle(BigInt handle) async {
    try {
      await clearRemoteTally(handle);
    } catch (error, stackTrace) {
      // The camera may already be offline; still finish the local removal.
      logger?.log(
        Level.FINE,
        'camera.removal_tally_clear_failed',
        fields: {'handle': handle.toString()},
        error: error,
        stackTrace: stackTrace,
      );
    }
    try {
      await disconnectHandle(handle);
    } catch (error, stackTrace) {
      // Removal remains local even when the remote peer is already gone.
      logger?.log(
        Level.FINE,
        'camera.removal_disconnect_failed',
        fields: {'handle': handle.toString()},
        error: error,
        stackTrace: stackTrace,
      );
    }
  }
}
