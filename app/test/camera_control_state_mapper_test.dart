import 'package:camera_app/camera_control_state_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'maps public control names and normalized focus into native controls',
    () {
      final input = {
        'wb_mode': 'locked',
        'lens': 'rear-wide',
        'focus_pos': 0.4,
        'iso': 800,
      };

      final result = CameraControlStateMapper.toNativeControls(
        input,
        focusDistanceMax: 2.5,
      );

      expect(result, {
        'white_balance_mode': 'locked',
        'lens_id': 'rear-wide',
        'focus_distance': 1.0,
        'iso': 800,
      });
      expect(input['focus_pos'], 0.4);
    },
  );

  test('merges native results and public lock modes into camera state', () {
    final result = CameraControlStateMapper.mergeAppliedControls(
      currentState: {'iso': 100, 'focus_mode': 'auto'},
      applied: {'lens_id': 'front', 'focus_distance': 0.75, 'iso': 640},
      requested: {
        'iso': 800,
        'focus_mode': 'locked',
        'white_balance_mode': 'manual',
        'exposure_mode': 'manual',
        'ae_lock': true,
      },
      focusDistanceMax: 1.5,
    );

    expect(result, {
      'iso': 640,
      'focus_mode': 'auto',
      'lens': 'front',
      'focus_pos': 0.5,
      'exposure_mode': 'manual',
      'focus_locked': true,
      'wb_mode': 'manual',
      'wb_locked': false,
      'exposure_locked': true,
    });
  });

  test('uses requested numeric values when native response omits them', () {
    final result = CameraControlStateMapper.mergeAppliedControls(
      currentState: {'iso': 100},
      applied: const {},
      requested: {'iso': 400, 'focus_distance': 2.0},
      focusDistanceMax: 0,
    );

    expect(result['iso'], 400);
    expect(result['focus_pos'], 0.0);
  });
}
