import 'package:zynko_shared/zynko_shared.dart';

/// Keeps native NDI errors in diagnostics while exposing safe status text.
class NdiReceiveErrorReporter {
  const NdiReceiveErrorReporter({
    required this.logger,
    required this.showMessage,
  });

  final ZynkoLogger logger;
  final void Function(String message) showMessage;

  void report({
    required String event,
    required String message,
    required Object error,
    StackTrace? stackTrace,
  }) {
    logger.log(Level.WARNING, event, error: error, stackTrace: stackTrace);
    showMessage(message);
  }
}
