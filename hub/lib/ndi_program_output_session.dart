import 'dart:async';

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

class NdiProgramOutputFramePlan {
  const NdiProgramOutputFramePlan({
    required this.programHandle,
    required this.audioFollowsVideo,
    required this.targetDelayMs,
    required this.fadeBlackAmount,
    this.audioHandle,
    this.outgoingHandle,
    this.incomingHandle,
    this.mixProgress = 0,
  });

  final BigInt programHandle;
  final BigInt? audioHandle;
  final bool audioFollowsVideo;
  final int targetDelayMs;
  final double fadeBlackAmount;
  final BigInt? outgoingHandle;
  final BigInt? incomingHandle;
  final double mixProgress;

  bool get isMixing => outgoingHandle != null && incomingHandle != null;
}

abstract interface class NdiProgramOutputPlatform {
  void start({
    required String sourceName,
    required int width,
    required int height,
    required int frameRateN,
    required int frameRateD,
  });

  void stop();
  void setMasterAudio({required double gain, required bool muted});
  NdiProgramTick? nextTick({required int frameRateN, required int frameRateD});

  Future<NdiProgramOutputStatus?> sendFrame({
    required BigInt handle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double fadeBlackAmount,
  });

  Future<NdiProgramOutputStatus?> sendTransitionFrame({
    required BigInt outgoingHandle,
    required BigInt incomingHandle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double mixProgress,
  });
}

class NativeNdiProgramOutputPlatform implements NdiProgramOutputPlatform {
  const NativeNdiProgramOutputPlatform();

  @override
  void start({
    required String sourceName,
    required int width,
    required int height,
    required int frameRateN,
    required int frameRateD,
  }) => ndiStartProgramOutput(
    sourceName: sourceName,
    width: width,
    height: height,
    frameRateN: frameRateN,
    frameRateD: frameRateD,
  );

  @override
  void stop() => ndiStopProgramOutput();

  @override
  void setMasterAudio({required double gain, required bool muted}) =>
      ndiSetProgramOutputAudio(gain: gain, muted: muted);

  @override
  NdiProgramTick? nextTick({
    required int frameRateN,
    required int frameRateD,
  }) => ndiNextProgramTick(frameRateN: frameRateN, frameRateD: frameRateD);

  @override
  Future<NdiProgramOutputStatus?> sendFrame({
    required BigInt handle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double fadeBlackAmount,
  }) => ndiSendProgramOutputFrame(
    handle: handle,
    audioHandle: audioHandle,
    audioFollowsVideo: audioFollowsVideo,
    clockId: clockId,
    frameIndex: frameIndex,
    targetDelayMs: targetDelayMs,
    fadeBlackAmount: fadeBlackAmount,
  );

  @override
  Future<NdiProgramOutputStatus?> sendTransitionFrame({
    required BigInt outgoingHandle,
    required BigInt incomingHandle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double mixProgress,
  }) => ndiSendProgramTransitionFrame(
    outgoingHandle: outgoingHandle,
    incomingHandle: incomingHandle,
    audioHandle: audioHandle,
    audioFollowsVideo: audioFollowsVideo,
    clockId: clockId,
    frameIndex: frameIndex,
    targetDelayMs: targetDelayMs,
    mixProgress: mixProgress,
  );
}

/// Owns the fixed-rate program output sender, its tick timer, and in-flight
/// frame guard. The caller supplies the current switcher frame plan per tick.
class NdiProgramOutputSession {
  NdiProgramOutputSession({
    required this.platform,
    this.tickInterval = const Duration(milliseconds: 33),
    this.logger,
  });

  final NdiProgramOutputPlatform platform;
  final Duration tickInterval;
  final ZynkoLogger? logger;
  Timer? _timer;
  NdiProgramOutputFramePlan? Function()? _framePlan;
  void Function(Object error)? _onFailure;
  bool _isActive = false;
  bool _sendingFrame = false;
  bool _disposed = false;
  bool _nativeStarted = false;

  bool get isActive => _isActive;
  bool get isSendingFrame => _sendingFrame;

  ZynkoResult<void> start({
    required String sourceName,
    required NdiProgramOutputFramePlan? Function() framePlan,
    required void Function(Object error) onFailure,
    double masterGain = 1,
    bool masterMuted = false,
  }) {
    if (_disposed) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'ndi.program_output_disposed',
          message: 'NDI program output is no longer available.',
        ),
      );
    }
    if (_isActive) return const ZynkoResult<void>.success(null);
    try {
      platform.start(
        sourceName: sourceName,
        width: 1280,
        height: 720,
        frameRateN: 30,
        frameRateD: 1,
      );
      _nativeStarted = true;
      platform.setMasterAudio(gain: masterGain, muted: masterMuted);
    } catch (error, stackTrace) {
      final failureEvent = _nativeStarted
          ? 'ndi.program_output_audio_setup_failed'
          : 'ndi.program_output_start_failed';
      logger?.log(
        Level.WARNING,
        failureEvent,
        error: error,
        stackTrace: stackTrace,
      );
      if (_nativeStarted) {
        try {
          platform.stop();
          _nativeStarted = false;
        } catch (cleanupError, cleanupStackTrace) {
          logger?.log(
            Level.FINE,
            'ndi.program_output_start_cleanup_failed',
            error: cleanupError,
            stackTrace: cleanupStackTrace,
          );
        }
      }
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'ndi.program_output_start_failed',
          message:
              'Could not start NDI program output. Check the active source.',
        ),
      );
    }
    _framePlan = framePlan;
    _onFailure = onFailure;
    _isActive = true;
    _timer = Timer.periodic(tickInterval, (_) => unawaited(sendTick()));
    unawaited(sendTick());
    return const ZynkoResult<void>.success(null);
  }

  ZynkoResult<void> setMasterAudio({
    required double gain,
    required bool muted,
  }) {
    if (_disposed) {
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'ndi.program_output_unavailable',
          message: 'NDI program output is not active.',
        ),
      );
    }
    if (!_nativeStarted) return const ZynkoResult<void>.success(null);
    try {
      platform.setMasterAudio(gain: gain, muted: muted);
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.program_output_audio_update_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'ndi.program_output_audio_update_failed',
          message: 'Could not update NDI program audio.',
        ),
      );
    }
  }

  Future<void> sendTick() async {
    if (!_isActive || _disposed || _sendingFrame) return;
    _sendingFrame = true;
    try {
      final tick = platform.nextTick(frameRateN: 30, frameRateD: 1);
      if (tick == null) return;
      final plan = _framePlan?.call();
      if (plan == null) return;
      if (plan.isMixing) {
        await platform.sendTransitionFrame(
          outgoingHandle: plan.outgoingHandle!,
          incomingHandle: plan.incomingHandle!,
          audioHandle: plan.audioHandle,
          audioFollowsVideo: plan.audioFollowsVideo,
          clockId: tick.clockId,
          frameIndex: tick.frameIndex,
          targetDelayMs: plan.targetDelayMs,
          mixProgress: plan.mixProgress,
        );
      } else {
        await platform.sendFrame(
          handle: plan.programHandle,
          audioHandle: plan.audioHandle,
          audioFollowsVideo: plan.audioFollowsVideo,
          clockId: tick.clockId,
          frameIndex: tick.frameIndex,
          targetDelayMs: plan.targetDelayMs,
          fadeBlackAmount: plan.fadeBlackAmount,
        );
      }
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.program_output_frame_failed',
        error: error,
        stackTrace: stackTrace,
      );
      final onFailure = _onFailure;
      stop();
      onFailure?.call(error);
    } finally {
      _sendingFrame = false;
    }
  }

  ZynkoResult<void> stop() {
    _timer?.cancel();
    _timer = null;
    _isActive = false;
    if (!_nativeStarted) return const ZynkoResult<void>.success(null);
    try {
      platform.stop();
      _nativeStarted = false;
      return const ZynkoResult<void>.success(null);
    } catch (error, stackTrace) {
      logger?.log(
        Level.WARNING,
        'ndi.program_output_stop_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult<void>.failure(
        ZynkoFailure(
          code: 'ndi.program_output_stop_failed',
          message: 'Could not stop NDI program output cleanly.',
        ),
      );
    }
  }

  void dispose() {
    if (_disposed && !_nativeStarted) return;
    final result = stop();
    if (result is ZynkoFailureResult<void>) return;
    _disposed = true;
    _framePlan = null;
    _onFailure = null;
  }
}
