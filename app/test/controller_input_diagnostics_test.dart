import 'package:camera_app/controller_input_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('NDI receiver details are rendered from the stable code', () {
    final label = ControllerInputDiagnostics.describe({
      'sourceType': 'ndi',
      'videoConnected': true,
      'width': 1920,
      'height': 1080,
      'frameRateN': 30,
      'frameRateD': 1,
      'framesReceived': '12',
      'audioConnected': false,
      'lastErrorCode': 'ndi_frame_invalid',
      'lastError': 'NDI frame too large at /private/path',
    });

    expect(label, contains('Video: 1920×1080 @30 fps • 12 frames'));
    expect(label, contains('Issue: NDI input reported a frame error.'));
    expect(label, isNot(contains('/private/path')));
  });

  test('unknown receiver details use safe text', () {
    final label = ControllerInputDiagnostics.describe({
      'sourceType': 'ndi',
      'framesReceived': '/private/path',
      'audioConnected': false,
      'lastError': 'Internal receiver path: /private/path',
    });

    expect(label, contains('Issue: NDI input reported a problem.'));
    expect(label, isNot(contains('/private/path')));
  });

  test('camera status labels accept only known values', () {
    final label = ControllerInputDiagnostics.describe({
      'sourceType': 'camera',
      'controlConnected': true,
      'videoOutputStatus': '/private/path',
      'networkQuality': '/private/path',
    });

    expect(label, 'Control: up • Camera output: unknown • Network: unknown');
  });
}
