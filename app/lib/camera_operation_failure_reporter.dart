import 'package:zynko_shared/zynko_shared.dart';

/// Records a camera operation exception and returns its safe typed failure.
class CameraOperationFailureReporter {
  CameraOperationFailureReporter({required DiagnosticsService diagnostics})
    : _logger = ZynkoLogger(
        diagnostics: diagnostics,
        name: 'camera.operations',
      );

  final ZynkoLogger _logger;

  ZynkoFailure report({
    required String code,
    required String message,
    required Object error,
    required StackTrace stackTrace,
    Map<String, Object?> fields = const {},
  }) {
    _logger.log(
      Level.WARNING,
      code,
      error: error,
      stackTrace: stackTrace,
      fields: fields,
    );
    return ZynkoFailure(code: code, message: message);
  }
}
