import 'dart:async';
import 'dart:typed_data';

import 'package:control_hub/ndi_receive_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test(
    'session lists, starts once, enforces capacity, and releases handles',
    () async {
      final platform = _FakeNdiReceivePlatform();
      final session = NdiReceiveSession(platform: platform, maxReceivers: 1);

      expect(await session.listSources(), [const NdiSource(name: 'studio')]);
      final first = await _start(session, 'studio');
      expect(await _start(session, 'studio'), first);
      expect(platform.startedSources, ['studio']);
      final capacityFailure = await session.startReceive('stage');
      expect(capacityFailure, isA<ZynkoFailureResult<BigInt>>());
      expect(
        (capacityFailure as ZynkoFailureResult<BigInt>).failure.code,
        'ndi.receiver_capacity_reached',
      );

      expect(_stop(session, 'studio'), isTrue);
      expect(_stop(session, 'studio'), isFalse);
      expect(platform.stoppedHandles, [first]);
      await _start(session, 'stage');
      session.dispose();
      expect(platform.stoppedHandles.length, 2);
      expect(session.receivers, isEmpty);
    },
  );

  test('session calculates frame rate from sampled status deltas', () async {
    var now = DateTime.utc(2026, 1, 1);
    final platform = _FakeNdiReceivePlatform();
    final session = NdiReceiveSession(platform: platform, clock: () => now);
    await _start(session, 'studio');

    platform.statuses['studio'] = _status('studio', frames: 10);
    final first = session.refreshStatuses();
    expect(first.statuses['studio']?.connected, isTrue);
    expect(session.receiveFps['studio'], isNull);

    now = now.add(const Duration(seconds: 1));
    platform.statuses['studio'] = _status('studio', frames: 35);
    session.refreshStatuses();
    expect(session.receiveFps['studio'], 25);

    platform.statuses['studio'] = _status(
      'studio',
      connected: false,
      frames: 35,
    );
    final disconnected = session.refreshStatuses();
    expect(disconnected.disconnectedSources, ['studio']);
    expect(session.receiveFps, isEmpty);
    session.dispose();
  });

  test('session routes audio controls to the active native handle', () async {
    final platform = _FakeNdiReceivePlatform();
    final session = NdiReceiveSession(platform: platform);

    expect(
      session.setAudioControl('studio', gain: 1.25, muted: true, delayMs: -40),
      isFalse,
    );
    final handle = await _start(session, 'studio');
    expect(
      session.setAudioControl('studio', gain: 1.25, muted: true, delayMs: -40),
      isTrue,
    );
    expect(platform.audioControls, [
      {'handle': handle, 'gain': 1.25, 'muted': true, 'delayMs': -40},
    ]);
    session.dispose();
  });

  test(
    'session reports per-source sampling failures without abandoning others',
    () async {
      final platform = _FakeNdiReceivePlatform()..failSource = 'broken';
      final diagnostics = DiagnosticsService();
      final session = NdiReceiveSession(
        platform: platform,
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      );
      await _start(session, 'broken');
      await _start(session, 'studio');

      final snapshot = session.refreshStatuses();

      expect(snapshot.error, 'NDI receiver status is temporarily unavailable.');
      expect(snapshot.statuses.keys.toList(), ['studio']);
      expect(
        diagnostics.events.map((event) => event.event),
        contains('ndi.receiver_status_failed'),
      );
      session.dispose();
    },
  );

  test('session rejects new starts after disposal', () async {
    final platform = _FakeNdiReceivePlatform();
    final session = NdiReceiveSession(platform: platform);
    session.dispose();

    final result = await session.startReceive('studio');
    expect(result, isA<ZynkoFailureResult<BigInt>>());
    expect(
      (result as ZynkoFailureResult<BigInt>).failure.code,
      'ndi.receive_session_disposed',
    );
    expect(platform.startedSources, isEmpty);
  });

  test(
    'native receiver startup returns a safe typed failure and logs detail',
    () async {
      final platform = _FakeNdiReceivePlatform()
        ..startError = 'private native startup detail';
      final diagnostics = DiagnosticsService();
      final session = NdiReceiveSession(
        platform: platform,
        logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      );

      final result = await session.startReceive('studio');
      final failure = (result as ZynkoFailureResult<BigInt>).failure;

      expect(failure.code, 'ndi.receiver_start_failed');
      expect(
        failure.message,
        'Could not start the NDI receiver. Check the source and retry.',
      );
      expect(failure.message, isNot(contains('private native startup detail')));
      expect(
        diagnostics.events.map((event) => event.event),
        contains('ndi.receiver_start_failed'),
      );
    },
  );

  test('native receiver stop failure preserves ownership for retry', () async {
    final platform = _FakeNdiReceivePlatform();
    final diagnostics = DiagnosticsService();
    final session = NdiReceiveSession(
      platform: platform,
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
    );
    final handle = await _start(session, 'studio');
    platform.failStop = true;

    final result = session.stopReceive('studio');

    expect(result, isA<ZynkoFailureResult<bool>>());
    expect(session.receivers['studio'], handle);
    expect(
      diagnostics.events.map((event) => event.event),
      contains('ndi.receiver_stop_failed'),
    );
    platform.failStop = false;
    expect(_stop(session, 'studio'), isTrue);
    session.dispose();
  });

  test('session cancels a pending start when its source is removed', () async {
    final platform = _FakeNdiReceivePlatform()
      ..startCompleter = Completer<BigInt>();
    final session = NdiReceiveSession(platform: platform);
    final starting = session.startReceive('studio');

    expect(_stop(session, 'studio'), isTrue);
    platform.startCompleter!.complete(BigInt.from(99));

    final result = await starting;
    expect(result, isA<ZynkoFailureResult<BigInt>>());
    expect(
      (result as ZynkoFailureResult<BigInt>).failure.code,
      'ndi.receiver_start_cancelled',
    );
    expect(platform.stoppedHandles, [BigInt.from(99)]);
    expect(session.receivers, isEmpty);
    session.dispose();
  });

  test('session closes a handle returned after disposal', () async {
    final platform = _FakeNdiReceivePlatform()
      ..startCompleter = Completer<BigInt>();
    final session = NdiReceiveSession(platform: platform);
    final starting = session.startReceive('studio');
    session.dispose();
    platform.startCompleter!.complete(BigInt.from(100));

    final result = await starting;
    expect(result, isA<ZynkoFailureResult<BigInt>>());
    expect(
      (result as ZynkoFailureResult<BigInt>).failure.code,
      'ndi.receive_session_disposed',
    );
    expect(platform.stoppedHandles, [BigInt.from(100)]);
    expect(session.receivers, isEmpty);
  });

  test(
    'concurrent starts cannot exceed configured receiver capacity',
    () async {
      final platform = _FakeNdiReceivePlatform()
        ..startCompleter = Completer<BigInt>();
      final session = NdiReceiveSession(platform: platform, maxReceivers: 1);
      final starting = session.startReceive('studio');

      final result = await session.startReceive('stage');
      expect(result, isA<ZynkoFailureResult<BigInt>>());
      expect(
        (result as ZynkoFailureResult<BigInt>).failure.code,
        'ndi.receiver_capacity_reached',
      );
      expect(platform.startedSources, ['studio']);
      platform.startCompleter!.complete(BigInt.one);
      expect(await starting, isA<ZynkoSuccess<BigInt>>());
      session.dispose();
    },
  );
}

Future<BigInt> _start(NdiReceiveSession session, String sourceName) async {
  final result = await session.startReceive(sourceName);
  return result.fold(
    success: (handle) => handle,
    failure: (failure) => fail('Could not start receiver: ${failure.code}'),
  );
}

bool _stop(NdiReceiveSession session, String sourceName) => session
    .stopReceive(sourceName)
    .fold(
      success: (stopped) => stopped,
      failure: (failure) => fail('Could not stop receiver: ${failure.code}'),
    );

NdiReceiveStatus _status(
  String sourceName, {
  bool connected = true,
  int frames = 0,
}) => NdiReceiveStatus(
  sourceName: sourceName,
  connected: connected,
  width: connected ? 1920 : 0,
  height: connected ? 1080 : 0,
  frameRateN: 30,
  frameRateD: 1,
  framesReceived: BigInt.from(frames),
  audioConnected: false,
  audioPeak: 0,
  audioFramesReceived: BigInt.zero,
  audioSampleRate: 48000,
  audioChannels: 2,
);

class _FakeNdiReceivePlatform implements NdiReceivePlatform {
  @override
  bool isAvailable = true;
  @override
  String? error;
  String? failSource;
  String? startError;
  bool failStop = false;
  int _nextHandle = 1;
  Completer<BigInt>? startCompleter;
  final List<String> startedSources = [];
  final List<BigInt> stoppedHandles = [];
  final List<Map<String, Object>> audioControls = [];
  final Map<String, NdiReceiveStatus> statuses = {};
  final Map<BigInt, String> _namesByHandle = {};

  @override
  Future<List<NdiSource>> listSources({required int timeoutMs}) async => const [
    NdiSource(name: 'studio'),
  ];

  @override
  Future<BigInt> startReceive({required String sourceName}) async {
    startedSources.add(sourceName);
    if (startError != null) throw StateError(startError!);
    final handle =
        await (startCompleter?.future ??
            Future<BigInt>.value(BigInt.from(_nextHandle++)));
    _namesByHandle[handle] = sourceName;
    statuses.putIfAbsent(sourceName, () => _status(sourceName));
    return handle;
  }

  @override
  void stopReceive({required BigInt handle}) {
    if (failStop) throw StateError('private native stop detail');
    stoppedHandles.add(handle);
  }

  @override
  void setAudioControl({
    required BigInt handle,
    required double gain,
    required bool muted,
    required int delayMs,
  }) => audioControls.add({
    'handle': handle,
    'gain': gain,
    'muted': muted,
    'delayMs': delayMs,
  });

  @override
  NdiReceiveStatus receiveStatus({required BigInt handle}) {
    final name = _namesByHandle[handle]!;
    if (name == failSource) throw StateError('$name receiver failed');
    return statuses[name]!;
  }

  @override
  Future<NdiVideoFrame?> latestThumbnail({
    required BigInt handle,
    required int maxWidth,
    required int maxHeight,
  }) async => NdiVideoFrame(
    width: 1,
    height: 1,
    frameRateN: 30,
    frameRateD: 1,
    frameNumber: BigInt.one,
    data: Uint8List.fromList([0, 0, 0, 255]),
  );
}
