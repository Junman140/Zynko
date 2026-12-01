import 'package:camera_app/camera_preview_rotation.dart';
import 'package:camera_app/camera_runtime_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('prefers native preview rotation and normalizes it', () {
    const runtime = CameraRuntimeState(
      actualValues: {'preview_rotation_degrees': 450},
      diagnostics: {
        'capabilities': {
          'lenses': [
            {'id': 'main', 'sensor_orientation': 270, 'facing': 'back'},
          ],
        },
        'display_rotation_degrees': 90,
      },
    );

    expect(cameraPreviewRotation(runtime), 90);
  });

  test('combines sensor and display rotation for a back camera', () {
    const runtime = CameraRuntimeState(
      actualValues: {'lens_id': 'main'},
      diagnostics: {
        'capabilities': {
          'lenses': [
            {'id': 'main', 'sensor_orientation': 90, 'facing': 'back'},
          ],
        },
        'display_rotation_degrees': 90,
      },
    );

    expect(cameraPreviewRotation(runtime), 0);
  });

  test('combines sensor and display rotation for a front camera', () {
    const runtime = CameraRuntimeState(
      actualValues: {'lens': 'selfie'},
      diagnostics: {
        'capabilities': {
          'lenses': [
            {'id': 'selfie', 'sensor_orientation': 90, 'facing': 'front'},
          ],
        },
        'display_rotation_degrees': 90,
      },
    );

    expect(cameraPreviewRotation(runtime), 180);
  });

  test('defaults to zero when lens capabilities are not present', () {
    expect(cameraPreviewRotation(const CameraRuntimeState()), 0);
  });
}
