/// Formats Hub input diagnostics without exposing untrusted receiver error text.
class ControllerInputDiagnostics {
  const ControllerInputDiagnostics._();

  static String describe(Map<String, dynamic> input) {
    if (input['sourceType'] == 'camera') {
      final output = input['videoOutputStatus']?.toString();
      final network = input['networkQuality']?.toString();
      return 'Control: ${input['controlConnected'] == true ? 'up' : 'down'} • '
          'Camera output: ${{'live', 'idle', 'error'}.contains(output) ? output : 'unknown'} • '
          'Network: ${{'good', 'fair', 'poor'}.contains(network) ? network : 'unknown'}';
    }
    final videoConnected = input['videoConnected'] == true;
    final width = (input['width'] as num?)?.toInt() ?? 0;
    final height = (input['height'] as num?)?.toInt() ?? 0;
    final rateN = (input['frameRateN'] as num?)?.toInt() ?? 0;
    final rateD = (input['frameRateD'] as num?)?.toInt() ?? 1;
    final framesReceived = _safeCounter(input['framesReceived']);
    final rateLabel = rateN > 0 && rateD > 0
        ? ' @${(rateN / rateD).toStringAsFixed(0)} fps'
        : '';
    final parts = <String>[
      videoConnected && width > 0 && height > 0
          ? 'Video: $width×$height$rateLabel${framesReceived == null ? '' : ' • $framesReceived frames'}'
          : 'Video: no signal',
    ];
    if (input['audioConnected'] == true) {
      final sampleRate = (input['audioSampleRate'] as num?)?.toInt() ?? 0;
      final channels = (input['audioChannels'] as num?)?.toInt() ?? 0;
      final audioFrames = _safeCounter(input['audioFramesReceived']);
      parts.add(
        'Audio: ${sampleRate ~/ 1000} kHz / $channels ch${audioFrames == null ? '' : ' • $audioFrames frames'}',
      );
    } else {
      parts.add('Audio: offline');
    }
    final errorCode = input['lastErrorCode']?.toString();
    final hasError =
        (errorCode?.isNotEmpty ?? false) ||
        (input['lastError']?.toString().isNotEmpty ?? false);
    if (hasError) {
      final message = switch (errorCode) {
        'ndi_frame_invalid' => 'NDI input reported a frame error.',
        'ndi_connection_interrupted' =>
          'NDI source connection was interrupted.',
        _ => 'NDI input reported a problem.',
      };
      parts.add('Issue: $message');
    }
    return parts.join(' • ');
  }

  static String? _safeCounter(Object? value) {
    final parsed = BigInt.tryParse(value?.toString() ?? '');
    return parsed != null && parsed >= BigInt.zero ? parsed.toString() : null;
  }
}
