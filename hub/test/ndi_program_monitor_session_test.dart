import 'dart:io' as io;

import 'package:control_hub/ndi_program_monitor_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  test('skips local monitor startup outside Linux', () async {
    var started = false;
    final session = NdiProgramMonitorSession(
      logger: ZynkoLogger(diagnostics: DiagnosticsService(), name: 'test'),
      isLinux: false,
      startProcess: (_, _, {required mode}) async => started = true,
    );

    final result = await session.open();

    expect(result, isA<ZynkoSuccess<void>>());
    expect(started, isFalse);
  });

  test('returns safe failure and logs process launch errors', () async {
    final diagnostics = DiagnosticsService();
    final session = NdiProgramMonitorSession(
      logger: ZynkoLogger(diagnostics: diagnostics, name: 'test'),
      isLinux: true,
      startProcess: (_, _, {required io.ProcessStartMode mode}) async {
        throw StateError('private ffplay launch detail');
      },
    );

    final result = await session.open();
    final failure = (result as ZynkoFailureResult<void>).failure;

    expect(failure.code, 'ndi.program_monitor_open_failed');
    expect(failure.message, 'Could not open the local Program monitor.');
    expect(failure.message, isNot(contains('private ffplay launch detail')));
    expect(
      diagnostics.events.map((event) => event.event),
      contains('ndi.program_monitor_open_failed'),
    );
  });
}
