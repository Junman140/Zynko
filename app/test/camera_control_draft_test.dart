import 'package:camera_app/camera_control_draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds a control draft from capabilities and actual camera state', () {
    final draft = CameraControlDraft.fromCapabilities(
      capabilities: {
        'iso': [100, 1600],
        'shutter_us': [100, 100000],
        'ev': [-2, 2],
        'wb_kelvin': [2500, 8000],
        'lenses': [
          {
            'id': 'wide',
            'zoom': [1, 4],
          },
          {
            'id': 'tele',
            'zoom': [2, 8],
          },
        ],
        'formats': [
          {
            'w': 1280,
            'h': 720,
            'fps': [30, 60],
          },
          {
            'w': 640,
            'h': 480,
            'fps': [30],
          },
        ],
      },
      actualValues: {
        'iso': 800,
        'shutter_us': 20000,
        'ev': 5,
        'focus_pos': 0.5,
        'wb_kelvin': 5600,
        'zoom': 3,
        'stabilization': true,
        'exposure_mode': 'manual',
        'focus_mode': 'manual',
        'wb_mode': 'manual',
        'exposure_locked': true,
        'lens_id': 'wide',
        'format_w': 1280,
        'format_h': 720,
        'fps': 30,
      },
      formatsByLens: {
        'wide': [
          {
            'w': 1920,
            'h': 1080,
            'fps': [30, 60],
          },
        ],
      },
      focusDistanceMax: 10,
    );

    expect(draft.iso, 800);
    expect(draft.shutterUs, 20000);
    expect(draft.ev, 2);
    expect(draft.focusDistance, 5);
    expect(draft.zoom, 3);
    expect(draft.stabilization, isTrue);
    expect(draft.exposureMode, 'manual');
    expect(draft.focusMode, 'manual');
    expect(draft.whiteBalanceMode, 'manual');
    expect(draft.aeLock, isTrue);
    expect(draft.selectedLensId, 'wide');
    expect(draft.selectedFormatKey, '1920x1080@30');
    expect(draft.zoomRange, [1, 4]);
    expect(draft.formatsForLens('wide'), [
      {'w': 1920, 'h': 1080, 'fps': 30},
      {'w': 1920, 'h': 1080, 'fps': 60},
    ]);
  });

  test('applies normalized values returned by the native camera', () {
    final draft = CameraControlDraft.fromCapabilities(
      capabilities: {
        'lenses': [
          {'id': 'wide'},
        ],
        'formats': [
          {
            'w': 1920,
            'h': 1080,
            'fps': [30],
          },
        ],
      },
      actualValues: {},
      formatsByLens: const {},
      focusDistanceMax: 1,
    );

    draft.applyReturnedValues({
      'iso': 400,
      'focus_distance': 0.25,
      'stabilization': true,
      'lens_id': 'wide',
      'format_w': 1920,
      'format_h': 1080,
      'fps': 30,
    });

    expect(draft.iso, 400);
    expect(draft.focusDistance, 0.25);
    expect(draft.stabilization, isTrue);
    expect(draft.selectedLensId, 'wide');
    expect(draft.selectedFormatKey, '1920x1080@30');
  });
}
