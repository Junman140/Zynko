import 'package:camera_app/camera_operation_failure_reporter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('returns safe typed failures and records structured diagnostics', () {
    final diagnostics = DiagnosticsService();
    final reporter = CameraOperationFailureReporter(diagnostics: diagnostics);

    final failure = reporter.report(
      code: 'camera.monitor.lut_load_failed',
      message: 'Could not load the color look.',
      error: StateError('/private/path/token.cube'),
      stackTrace: StackTrace.current,
      fields: {'action': 'lut_load'},
    );

    expect(failure.code, 'camera.monitor.lut_load_failed');
    expect(failure.message, 'Could not load the color look.');
    expect(failure.message, isNot(contains('/private/path')));
    expect(diagnostics.events.single.event, 'camera.monitor.lut_load_failed');
    expect(diagnostics.events.single.fields['action'], 'lut_load');
  });
}
