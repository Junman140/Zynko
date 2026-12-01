import 'package:control_hub/ndi_source_discovery_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('returns the discovered sources', () async {
    final source = NdiSource(name: 'Studio');
    final session = NdiSourceDiscoverySession(
      listSources: ({required timeoutMs}) async {
        expect(timeoutMs, 100);
        return [source];
      },
    );

    final result = await session.refresh();

    expect(result, isA<ZynkoSuccess<List<NdiSource>>>());
    expect(result.fold(success: (sources) => sources, failure: (_) => null), [
      source,
    ]);
  });

  test(
    'returns a safe failure and deduplicates repeated diagnostics',
    () async {
      final diagnostics = DiagnosticsService();
      final logger = ZynkoLogger(diagnostics: diagnostics, name: 'test');
      final session = NdiSourceDiscoverySession(
        logger: logger,
        listSources: ({required timeoutMs}) async =>
            throw StateError('private native detail'),
      );

      final first = await session.refresh();
      final repeated = await session.refresh();

      for (final result in [first, repeated]) {
        expect(result, isA<ZynkoFailureResult<List<NdiSource>>>());
        final failure = result.fold<ZynkoFailure?>(
          success: (_) => null,
          failure: (failure) => failure,
        );
        expect(failure?.code, 'ndi.sources_refresh_failed');
        expect(
          failure?.message,
          'Could not refresh video sources. Check network video availability.',
        );
        expect(failure?.message, isNot(contains('private native')));
      }
      expect(diagnostics.events, hasLength(1));
      expect(diagnostics.events.single.event, 'ndi.sources_refresh_failed');

      await session.refresh();
      expect(diagnostics.events, hasLength(1));
    },
  );

  test('logs again after discovery recovers and fails again', () async {
    final diagnostics = DiagnosticsService();
    var shouldFail = true;
    final session = NdiSourceDiscoverySession(
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      listSources: ({required timeoutMs}) async {
        if (shouldFail) throw StateError('unavailable');
        return const [];
      },
    );

    await session.refresh();
    shouldFail = false;
    await session.refresh();
    shouldFail = true;
    await session.refresh();

    expect(diagnostics.events, hasLength(2));
  });
}
