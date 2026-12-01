import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_ndi_camera_mapping.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps a uniquely named camera embedded in an NDI source', () {
    final cameras = [
      _camera('cam-a', 'Studio A'),
      _camera('cam-b', 'Studio B'),
    ];

    expect(resolveNdiSourceCameraId('NDI - studio_a - main', cameras), 'cam-a');
  });

  test('does not guess when a source matches multiple cameras', () {
    final cameras = [
      _camera('cam-a', 'Studio A'),
      _camera('cam-b', 'Studio A'),
    ];

    expect(resolveNdiSourceCameraId('NDI - Studio A', cameras), isNull);
  });

  test('uses token boundaries and rejects unrelated camera names', () {
    final cameras = [
      _camera('cam-a', 'Studio A'),
      _camera('cam-b', 'Studio AB'),
    ];

    expect(resolveNdiSourceCameraId('ndi studio-ab-feed', cameras), 'cam-b');
    expect(resolveNdiSourceCameraId('ndi Studio Alpha feed', cameras), isNull);
  });
}

HubCamera _camera(String cameraId, String name) => HubCamera(
  cameraId: cameraId,
  name: name,
  host: '127.0.0.1',
  port: 8080,
  source: 'manual',
  model: 'test',
  platform: 'test',
  proto: 1,
  paired: false,
);
