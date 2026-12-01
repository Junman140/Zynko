// ignore_for_file: prefer_initializing_formals

import 'package:zynko_core/zynko_core.dart';
import 'package:zynko_shared/zynko_shared.dart';

import 'controller_mode_platform.dart';

/// Pairs the controller with a Hub and hides platform exception details.
class ControllerModePairingSession {
  ControllerModePairingSession({
    required ControllerModePlatform platform,
    DiagnosticsService? diagnostics,
  }) : _platform = platform,
       _logger = diagnostics == null
           ? null
           : ZynkoLogger(
               diagnostics: diagnostics,
               name: 'camera.controller_pairing',
             );

  final ControllerModePlatform _platform;
  final ZynkoLogger? _logger;

  Future<ZynkoResult<PairingResult>> pair({
    required String url,
    required String hubId,
    required String pin,
    required String pinnedFingerprint,
  }) async {
    try {
      return ZynkoResult.success(
        await _platform.pair(
          url: url,
          hubId: hubId,
          pin: pin,
          pinnedFingerprint: pinnedFingerprint,
        ),
      );
    } catch (error, stackTrace) {
      _logger?.log(
        Level.WARNING,
        'controller.pair_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'controller.pair_failed',
          message: 'Could not pair with the Hub. Check the address and PIN.',
        ),
      );
    }
  }
}
