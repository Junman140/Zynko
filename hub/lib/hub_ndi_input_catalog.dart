import 'dart:convert';

import 'package:zynko_core/zynko_core.dart';

/// Owns remembered NDI inputs and their per-source switcher metadata.
class HubNdiInputCatalog {
  final Map<String, bool> inputs = {};
  final Map<String, String> tallies = {};
  final Map<String, String> cameraMappings = {};
  final Map<String, Map<String, dynamic>> diagnostics = {};

  static String inputId(String sourceName) => 'ndi:$sourceName';

  static String? sourceNameForInput(String inputId) =>
      inputId.startsWith('ndi:') ? inputId.substring('ndi:'.length) : null;

  bool isInput(String inputId) => inputs.containsKey(inputId);

  bool isOnline(String inputId) => inputs[inputId] == true;

  String? mappedCameraId(String sourceName) => cameraMappings[sourceName];

  bool mapToCamera({
    required String sourceName,
    required String? cameraId,
    required bool cameraExists,
  }) {
    if (sourceName.trim().isEmpty) return false;
    if (cameraId != null && !cameraExists) return false;
    if (cameraId == null) {
      cameraMappings.remove(sourceName);
    } else {
      cameraMappings[sourceName] = cameraId;
    }
    return true;
  }

  bool setOnline(String sourceName, bool online) {
    final id = inputId(sourceName);
    if (inputs[id] == online) return false;
    inputs[id] = online;
    return true;
  }

  bool updateDiagnostics(String sourceName, NdiReceiveStatus status) {
    final id = inputId(sourceName);
    final hasError = status.lastError?.isNotEmpty == true;
    final next = <String, dynamic>{
      'videoConnected': status.connected,
      'width': status.width,
      'height': status.height,
      'frameRateN': status.frameRateN,
      'frameRateD': status.frameRateD,
      'framesReceived': status.framesReceived.toString(),
      'audioConnected': status.audioConnected,
      'audioSampleRate': status.audioSampleRate,
      'audioChannels': status.audioChannels,
      'audioFramesReceived': status.audioFramesReceived.toString(),
      if (hasError) ...{
        'lastErrorCode': status.connected
            ? 'ndi_frame_invalid'
            : 'ndi_connection_interrupted',
        'lastError': status.connected
            ? 'NDI input reported a frame error.'
            : 'NDI source connection was interrupted.',
      },
    };
    final previous = diagnostics[id];
    if (previous != null && jsonEncode(previous) == jsonEncode(next)) {
      return false;
    }
    diagnostics[id] = next;
    return true;
  }

  bool remove(String sourceName) {
    final id = inputId(sourceName);
    if (inputs.remove(id) == null) return false;
    tallies.remove(id);
    diagnostics.remove(id);
    cameraMappings.remove(sourceName);
    return true;
  }
}
