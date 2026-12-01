import 'hub_camera.dart';
import 'hub_ndi_input_catalog.dart';

/// An anonymous snapshot of control, video, and audio link state for support exports.
class HubSupportLinkStatusProjector {
  const HubSupportLinkStatusProjector._();

  static List<Map<String, Object?>> project(
    List<HubCamera> cameras,
    HubNdiInputCatalog ndiInputs,
  ) {
    final cameraSlots = <String, int>{};
    final links = <Map<String, Object?>>[];
    for (final camera in cameras) {
      final slot = links.length + 1;
      cameraSlots[camera.cameraId] = slot;
      links.add({
        'kind': 'camera',
        'slot': slot,
        'control': camera.linkHandle == null ? 'disconnected' : 'connected',
        'video': 'unobserved',
        'audio': 'unobserved',
      });
    }

    var ndiSlot = 0;
    for (final input in ndiInputs.inputs.entries) {
      final sourceName = HubNdiInputCatalog.sourceNameForInput(input.key);
      if (sourceName == null || sourceName.isEmpty) continue;
      ndiSlot++;
      final diagnostics = ndiInputs.diagnostics[input.key];
      final mappedCameraSlot =
          cameraSlots[ndiInputs.cameraMappings[sourceName]];
      links.add({
        'kind': 'ndi',
        'slot': ndiSlot,
        'mappedCameraSlot': ?mappedCameraSlot,
        'discovered': input.value,
        'control': mappedCameraSlot == null
            ? 'unobserved'
            : cameras[mappedCameraSlot - 1].linkHandle == null
            ? 'disconnected'
            : 'connected',
        'video': _connectionState(diagnostics, 'videoConnected'),
        'audio': _connectionState(diagnostics, 'audioConnected'),
      });
    }
    return links;
  }

  static String _connectionState(
    Map<String, dynamic>? diagnostics,
    String field,
  ) {
    if (diagnostics == null || diagnostics[field] is! bool) return 'unobserved';
    return diagnostics[field] == true ? 'connected' : 'disconnected';
  }
}
