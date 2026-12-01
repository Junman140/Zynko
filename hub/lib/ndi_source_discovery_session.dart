import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

typedef NdiSourceLister = Future<List<NdiSource>> Function({
  required int timeoutMs,
});

class NdiSourceDiscoverySession {
  NdiSourceDiscoverySession({NdiSourceLister? listSources, this.logger})
    : _listSources = listSources ?? ndiListSources;

  final NdiSourceLister _listSources;
  final ZynkoLogger? logger;
  Object? _lastLoggedFailure;

  Future<ZynkoResult<List<NdiSource>>> refresh() async {
    try {
      final sources = await _listSources(timeoutMs: 100);
      _lastLoggedFailure = null;
      return ZynkoSuccess(sources);
    } catch (error, stackTrace) {
      if (_lastLoggedFailure?.toString() != error.toString()) {
        logger?.log(
          Level.WARNING,
          'ndi.sources_refresh_failed',
          error: error,
          stackTrace: stackTrace,
        );
        _lastLoggedFailure = error;
      }
      return const ZynkoResult<List<NdiSource>>.failure(
        ZynkoFailure(
          code: 'ndi.sources_refresh_failed',
          message: 'Could not refresh video sources. Check network video availability.',
        ),
      );
    }
  }
}
