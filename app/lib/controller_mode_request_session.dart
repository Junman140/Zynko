// ignore_for_file: prefer_initializing_formals

import 'package:zynko_shared/zynko_shared.dart';

import 'controller_mode_platform.dart';

/// Sends controller requests and translates transport exceptions to safe errors.
class ControllerModeRequestSession {
  ControllerModeRequestSession({
    required ControllerModePlatform platform,
    DiagnosticsService? diagnostics,
  }) : _platform = platform,
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.controller_requests',
             );

  final ControllerModePlatform _platform;
  final ZynkoLogger? _logger;

  Future<ZynkoResult<String>> request({
    required BigInt handle,
    required String name,
    required String payloadJson,
  }) async {
    try {
      return ZynkoResult.success(
        await _platform.request(
          handle: handle,
          name: name,
          payloadJson: payloadJson,
        ),
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'controller.request_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'request': name},
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.request_failed',
          message: 'The Hub request could not be completed.',
        ),
      );
    }
  }
}
