import 'dart:convert';

import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_ndi_input_catalog.dart';
import 'package:control_hub/hub_support_link_status_projector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'support links distinguish control, video, and audio without identities',
    () {
      final camera = HubCamera(
        cameraId: 'alice-phone',
        name: 'Alice phone',
        host: '10.12.34.56',
        port: 9471,
        source: 'manual',
        model: 'Test phone',
        platform: 'android',
        proto: 2,
        paired: true,
      )..linkHandle = BigInt.one;
      final catalog = HubNdiInputCatalog();
      catalog.inputs['ndi:Alice NDI'] = true;
      catalog.cameraMappings['Alice NDI'] = camera.cameraId;
      catalog.diagnostics['ndi:Alice NDI'] = {
        'videoConnected': true,
        'audioConnected': false,
        'lastError': '/private/alice/ndi-frame',
      };
    catalog.inputs['ndi:Unmapped source'] = false;
    catalog.inputs['invalid input key'] = true;
    catalog.inputs['ndi:'] = true;

      final links = HubSupportLinkStatusProjector.project([camera], catalog);

      expect(links, [
        {
          'kind': 'camera',
          'slot': 1,
          'control': 'connected',
          'video': 'unobserved',
          'audio': 'unobserved',
        },
        {
          'kind': 'ndi',
          'slot': 1,
          'mappedCameraSlot': 1,
          'discovered': true,
          'control': 'connected',
          'video': 'connected',
          'audio': 'disconnected',
        },
        {
          'kind': 'ndi',
          'slot': 2,
          'discovered': false,
          'control': 'unobserved',
          'video': 'unobserved',
          'audio': 'unobserved',
        },
      ]);
      final encoded = jsonEncode(links);
      expect(encoded, isNot(contains('Alice')));
      expect(encoded, isNot(contains('10.12.34.56')));
      expect(encoded, isNot(contains('/private')));
    },
  );
}
