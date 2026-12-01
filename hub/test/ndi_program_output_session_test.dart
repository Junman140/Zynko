import 'package:control_hub/ndi_program_output_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('session starts output, sends due frames, and stops once', () async {
    final platform = _FakeProgramOutputPlatform();
    final session = NdiProgramOutputSession(
      platform: platform,
      tickInterval: const Duration(hours: 1),
    );
    final errors = <Object>[];

    expect(
      session.start(
        sourceName: 'zynko-program',
        masterGain: 1.5,
        masterMuted: false,
        framePlan: () => _singlePlan(),
        onFailure: errors.add,
      ),
      isA<ZynkoSuccess<void>>(),
    );
    await Future<void>.delayed(Duration.zero);

    expect(session.isActive, isTrue);
    expect(platform.startCalls, 1);
    expect(platform.lastSourceName, 'zynko-program');
    expect(platform.masterAudio, (1.5, false));
    expect(platform.singleFrameHandles, [BigInt.from(10)]);
    expect(errors, isEmpty);

    await session.sendTick();
    expect(platform.singleFrameHandles, [BigInt.from(10), BigInt.from(10)]);
    expect(session.stop(), isA<ZynkoSuccess<void>>());
    expect(session.isActive, isFalse);
    expect(platform.stopCalls, 1);
    session.dispose();
    expect(platform.stopCalls, 1);
  });

  test('session routes a frame plan through the mix sender', () async {
    final platform = _FakeProgramOutputPlatform();
    final session = NdiProgramOutputSession(
      platform: platform,
      tickInterval: const Duration(hours: 1),
    );
    expect(
      session.start(
        sourceName: 'program',
        framePlan: () => NdiProgramOutputFramePlan(
          programHandle: BigInt.from(10),
          outgoingHandle: BigInt.from(11),
          incomingHandle: BigInt.from(12),
          audioHandle: BigInt.from(13),
          audioFollowsVideo: true,
          targetDelayMs: 33,
          fadeBlackAmount: 0.2,
          mixProgress: 0.6,
        ),
        onFailure: (_) => fail('the mix frame should be accepted'),
      ),
      isA<ZynkoSuccess<void>>(),
    );
    await Future<void>.delayed(Duration.zero);

    expect(platform.transitionFrames, hasLength(1));
    expect(platform.transitionFrames.single, {
      'outgoing': BigInt.from(11),
      'incoming': BigInt.from(12),
      'audio': BigInt.from(13),
      'follows': true,
      'clock': BigInt.one,
      'frame': BigInt.one,
      'delay': 33,
      'progress': 0.6,
    });
    session.dispose();
  });

  test('frame failures stop output and notify the owner once', () async {
    final platform = _FakeProgramOutputPlatform()..failFrame = true;
    final session = NdiProgramOutputSession(
      platform: platform,
      tickInterval: const Duration(hours: 1),
    );
    final errors = <Object>[];
    expect(
      session.start(
        sourceName: 'program',
        framePlan: _singlePlan,
        onFailure: errors.add,
      ),
      isA<ZynkoSuccess<void>>(),
    );
    await Future<void>.delayed(Duration.zero);

    expect(errors, hasLength(1));
    expect(errors.single.toString(), contains('output frame failed'));
    expect(session.isActive, isFalse);
    expect(platform.stopCalls, 1);
    session.dispose();
  });

  test(
    'partial startup failure stops the native sender and returns safe failure',
    () {
      final platform = _FakeProgramOutputPlatform()..failMasterAudio = true;
      final session = NdiProgramOutputSession(platform: platform);

      final result = session.start(
        sourceName: 'program',
        framePlan: _singlePlan,
        onFailure: (_) {},
      );
      expect(result, isA<ZynkoFailureResult<void>>());
      expect(
        (result as ZynkoFailureResult<void>).failure.code,
        'ndi.program_output_start_failed',
      );
      expect(result.failure.message, isNot(contains('master audio failed')));
      expect(session.isActive, isFalse);
      expect(platform.startCalls, 1);
      expect(platform.stopCalls, 1);
      session.dispose();
    },
  );

  test('failed native stop returns typed failure and can be retried', () {
    final platform = _FakeProgramOutputPlatform()..failStopCount = 1;
    final session = NdiProgramOutputSession(platform: platform);
    expect(
      session.start(
        sourceName: 'program',
        framePlan: _singlePlan,
        onFailure: (_) {},
      ),
      isA<ZynkoSuccess<void>>(),
    );

    final failed = session.stop();
    expect(failed, isA<ZynkoFailureResult<void>>());
    expect(
      (failed as ZynkoFailureResult<void>).failure.code,
      'ndi.program_output_stop_failed',
    );
    expect(failed.failure.message, isNot(contains('stop failed')));
    expect(session.isActive, isFalse);
    expect(session.stop(), isA<ZynkoSuccess<void>>());
    expect(platform.stopCalls, 2);
    session.dispose();
  });

  test('disposed session returns typed start failure', () {
    final session = NdiProgramOutputSession(
      platform: _FakeProgramOutputPlatform(),
    )..dispose();

    final result = session.start(
      sourceName: 'program',
      framePlan: _singlePlan,
      onFailure: (_) {},
    );
    expect(result, isA<ZynkoFailureResult<void>>());
    expect(
      (result as ZynkoFailureResult<void>).failure.code,
      'ndi.program_output_disposed',
    );
  });

  test('master audio settings can be saved before output starts', () {
    final platform = _FakeProgramOutputPlatform();
    final session = NdiProgramOutputSession(platform: platform);

    expect(
      session.setMasterAudio(gain: 1.25, muted: true),
      isA<ZynkoSuccess<void>>(),
    );
    expect(platform.masterAudio, isNull);
    session.dispose();
  });

  test('dispose can retry native cleanup after a failed stop', () {
    final platform = _FakeProgramOutputPlatform()..failStopCount = 1;
    final session = NdiProgramOutputSession(platform: platform);
    session.start(
      sourceName: 'program',
      framePlan: _singlePlan,
      onFailure: (_) {},
    );

    session.dispose();
    expect(platform.stopCalls, 1);
    session.dispose();
    expect(platform.stopCalls, 2);
    expect(
      session.start(
        sourceName: 'program',
        framePlan: _singlePlan,
        onFailure: (_) {},
      ),
      isA<ZynkoFailureResult<void>>(),
    );
  });
}

NdiProgramOutputFramePlan? _singlePlan() => NdiProgramOutputFramePlan(
  programHandle: BigInt.from(10),
  audioHandle: BigInt.from(20),
  audioFollowsVideo: false,
  targetDelayMs: 33,
  fadeBlackAmount: 0.25,
);

class _FakeProgramOutputPlatform implements NdiProgramOutputPlatform {
  int startCalls = 0;
  int stopCalls = 0;
  String? lastSourceName;
  (double, bool)? masterAudio;
  bool failMasterAudio = false;
  bool failFrame = false;
  int failStopCount = 0;
  int nextFrame = 0;
  final List<BigInt> singleFrameHandles = [];
  final List<Map<String, Object?>> transitionFrames = [];

  @override
  void start({
    required String sourceName,
    required int width,
    required int height,
    required int frameRateN,
    required int frameRateD,
  }) {
    startCalls++;
    lastSourceName = sourceName;
  }

  @override
  void stop() {
    stopCalls++;
    if (failStopCount > 0) {
      failStopCount--;
      throw StateError('stop failed');
    }
  }

  @override
  void setMasterAudio({required double gain, required bool muted}) {
    if (failMasterAudio) throw StateError('master audio failed');
    masterAudio = (gain, muted);
  }

  @override
  NdiProgramTick nextTick({required int frameRateN, required int frameRateD}) {
    nextFrame++;
    return NdiProgramTick(
      clockId: BigInt.one,
      frameIndex: BigInt.from(nextFrame),
      scheduledTimeNs: BigInt.from(nextFrame * 33333333),
      skippedTicks: BigInt.zero,
    );
  }

  @override
  Future<NdiProgramOutputStatus?> sendFrame({
    required BigInt handle,
    BigInt? audioHandle,
    required bool audioFollowsVideo,
    required BigInt clockId,
    required BigInt frameIndex,
    required int targetDelayMs,
    required double fadeBlackAmount,
  }) async {
    if (failFrame) throw StateError('output frame failed');
    singleFrameHandles.add(handle);
    return null;
  }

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
  }) async {
    if (failFrame) throw StateError('output frame failed');
    transitionFrames.add({
      'outgoing': outgoingHandle,
      'incoming': incomingHandle,
      'audio': audioHandle,
      'follows': audioFollowsVideo,
      'clock': clockId,
      'frame': frameIndex,
      'delay': targetDelayMs,
      'progress': mixProgress,
    });
    return null;
  }
}
