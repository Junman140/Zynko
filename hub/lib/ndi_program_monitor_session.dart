import 'dart:io' as io;

import 'package:zynko_shared/zynko_shared.dart';

typedef NdiProcessStart = Future<void> Function(
  String executable,
  List<String> arguments, {
  required io.ProcessStartMode mode,
});

/// Starts the optional local ffplay monitor without exposing native failures.
class NdiProgramMonitorSession {
  NdiProgramMonitorSession({
    required this.logger,
    NdiProcessStart? startProcess,
    bool? isLinux,
  }) : _startProcess = startProcess ?? _startDetachedProcess,
       _isLinux = isLinux ?? io.Platform.isLinux;

  final ZynkoLogger logger;
  final NdiProcessStart _startProcess;
  final bool _isLinux;

  Future<ZynkoResult<void>> open() async {
    if (!_isLinux) return const ZynkoResult.success(null);
    try {
      await _startProcess(
        'ffplay',
        _arguments,
        mode: io.ProcessStartMode.detached,
      );
      return const ZynkoResult.success(null);
    } catch (error, stackTrace) {
      logger.log(
        Level.WARNING,
        'ndi.program_monitor_open_failed',
        error: error,
        stackTrace: stackTrace,
      );
      return const ZynkoResult.failure(
        ZynkoFailure(
          code: 'ndi.program_monitor_open_failed',
          message: 'Could not open the local Program monitor.',
        ),
      );
    }
  }

  static const _arguments = [
    '-hide_banner',
    '-loglevel',
    'error',
    '-window_title',
    'Zynko Program',
    '-fflags',
    'nobuffer',
    '-flags',
    'low_delay',
    '-framedrop',
    '-sync',
    'video',
    '-probesize',
    '32',
    '-analyzeduration',
    '0',
    'udp://127.0.0.1:5004?fifo_size=0&overrun_nonfatal=1',
  ];

  static Future<void> _startDetachedProcess(
    String executable,
    List<String> arguments, {
    required io.ProcessStartMode mode,
  }) async {
    await io.Process.start(executable, arguments, mode: mode);
  }
}
