import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'hub_controller.dart';
import 'ndi_receive_session.dart';

Uint8List? _encodeControllerJpeg(Map<String, Object> input) {
  final data = input['data'] as Uint8List;
  final image = img.Image.fromBytes(
    width: input['width'] as int,
    height: input['height'] as int,
    bytes: data.buffer,
    bytesOffset: data.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.bgra,
  );
  for (final quality in [55, 45, 35, 25]) {
    final jpeg = Uint8List.fromList(img.encodeJpg(image, quality: quality));
    if (jpeg.length <= 15 * 1024) return jpeg;
  }
  return null;
}

/// Polls NDI receiver frames for local monitors and remote-controller previews.
class NdiThumbnailCoordinator {
  NdiThumbnailCoordinator({
    required this.receiveSession,
    required this.controller,
    required this.isMounted,
    required this.onChanged,
    required this.onError,
  });

  final NdiReceiveSession receiveSession;
  final HubController controller;
  final bool Function() isMounted;
  final void Function() onChanged;
  final void Function(String message) onError;

  final Map<String, ui.Image> thumbnails = {};
  Timer? _thumbnailTimer;
  Timer? _controllerTimer;
  bool _polling = false;
  bool _sending = false;

  void start() {
    _thumbnailTimer ??= Timer.periodic(
      const Duration(milliseconds: 33),
      (_) => unawaited(_pollThumbnails()),
    );
    _controllerTimer ??= Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_sendControllerThumbnails()),
    );
  }

  Future<void> poll() => _pollThumbnails();

  void removeSource(String sourceName) {
    thumbnails.remove(sourceName)?.dispose();
  }

  void removeDisconnected(Iterable<String> sourceNames) {
    var changed = false;
    for (final sourceName in sourceNames) {
      final image = thumbnails.remove(sourceName);
      if (image == null) continue;
      image.dispose();
      changed = true;
    }
    if (changed && isMounted()) onChanged();
  }

  Future<ui.Image> _decodeFrame(NdiVideoFrame frame) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(frame.data);
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: frame.width,
      height: frame.height,
      pixelFormat: ui.PixelFormat.bgra8888,
      rowBytes: frame.width * 4,
    );
    final codec = await descriptor.instantiateCodec();
    final decoded = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return decoded.image;
  }

  Future<void> _pollThumbnails() async {
    if (_polling || !isMounted() || receiveSession.receivers.isEmpty) return;
    _polling = true;
    try {
      final entries = Map<String, BigInt>.from(receiveSession.receivers);
      for (final entry in entries.entries) {
        if (!isMounted() ||
            receiveSession.receivers[entry.key] != entry.value) {
          continue;
        }
        final frame = await receiveSession.latestThumbnail(entry.key);
        if (!isMounted() ||
            receiveSession.receivers[entry.key] != entry.value) {
          continue;
        }
        if (frame == null) {
          if (receiveSession.statuses[entry.key]?.connected == false) {
            receiveSession.clearThumbnailFrame(entry.key);
            removeSource(entry.key);
            if (isMounted()) onChanged();
          }
          continue;
        }
        if (!receiveSession.hasNewThumbnailFrame(
          entry.key,
          frame.frameNumber,
        )) {
          continue;
        }
        final image = await _decodeFrame(frame);
        if (!isMounted() ||
            receiveSession.receivers[entry.key] != entry.value) {
          image.dispose();
          continue;
        }
        final previous = thumbnails[entry.key];
        thumbnails[entry.key] = image;
        onChanged();
        previous?.dispose();
      }
    } catch (error, stackTrace) {
      final logger = ZynkoLogger(
        diagnostics: controller.diagnostics,
        name: 'control_hub',
      );
      logger.log(
        Level.WARNING,
        'ndi.thumbnail_poll_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (isMounted()) onError('Could not refresh NDI thumbnails.');
    } finally {
      _polling = false;
    }
  }

  Future<void> _sendControllerThumbnails() async {
    if (!isMounted() ||
        _controllerTimer == null ||
        _sending ||
        receiveSession.receivers.isEmpty ||
        controller.controllerServerInfo == null) {
      return;
    }
    _sending = true;
    try {
      final entries = Map<String, BigInt>.from(receiveSession.receivers);
      for (final entry in entries.entries) {
        if (!isMounted() ||
            receiveSession.receivers[entry.key] != entry.value) {
          continue;
        }
        final frame = await receiveSession.latestThumbnail(
          entry.key,
          maxWidth: 320,
          maxHeight: 180,
        );
        if (!isMounted() ||
            frame == null ||
            receiveSession.receivers[entry.key] != entry.value) {
          continue;
        }
        final jpeg = await compute(_encodeControllerJpeg, {
          'data': frame.data,
          'width': frame.width,
          'height': frame.height,
        });
        if (jpeg == null ||
            !isMounted() ||
            receiveSession.receivers[entry.key] != entry.value) {
          continue;
        }
        await broadcastControllerThumbnail(
          inputId: HubController.ndiInputId(entry.key),
          width: frame.width,
          height: frame.height,
          jpegBytes: jpeg,
        );
      }
    } catch (error, stackTrace) {
      final logger = ZynkoLogger(
        diagnostics: controller.diagnostics,
        name: 'control_hub',
      );
      logger.log(
        Level.WARNING,
        'ndi.controller_thumbnail_publish_failed',
        error: error,
        stackTrace: stackTrace,
      );
      if (isMounted()) {
        onError('Could not publish NDI thumbnails to the controller.');
      }
    } finally {
      _sending = false;
    }
  }

  void dispose() {
    _thumbnailTimer?.cancel();
    _controllerTimer?.cancel();
    for (final image in thumbnails.values) {
      image.dispose();
    }
    thumbnails.clear();
  }
}
