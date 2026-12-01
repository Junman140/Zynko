import 'package:control_hub/hub_camera.dart';
import 'package:control_hub/hub_profile_planner.dart';
import 'package:flutter_test/flutter_test.dart';

HubCamera camera({String? capabilitiesJson}) => HubCamera(
  cameraId: 'camera-a',
  name: 'Camera A',
  host: '127.0.0.1',
  port: 9471,
  source: 'manual',
  model: 'Test',
  platform: 'Linux',
  proto: 1,
  paired: true,
  capabilitiesJson: capabilitiesJson,
);

void main() {
  test('camera trims clamp against advertised field ranges', () {
    expect(HubProfilePlanner.trimValue(8, 5, '{"ev":[-10,10]}', 'ev'), 10);
  });

  test('supported fields are derived from camera capabilities', () {
    final supported = HubProfilePlanner.supportedStateFields(
      camera(
        capabilitiesJson: '{"lenses":["wide"],"iso":[100,800],"wb_kelvin":[3200,5600],"manual_focus":true}',
      ),
      const {},
    );

    expect(
      supported,
      containsAll({
        'lens',
        'zoom',
        'iso',
        'exposure_mode',
        'exposure_locked',
        'wb_mode',
        'wb_kelvin',
        'tint',
        'wb_locked',
        'focus_mode',
        'focus_pos',
        'focus_locked',
      }),
    );
    expect(supported, isNot(contains('shutter_us')));
  });

  test('planner falls back to current state when capabilities are absent', () {
    expect(
      HubProfilePlanner.supportedStateFields(camera(), const {
        'iso': 400,
        'ev': 0,
      }),
      {'iso', 'ev'},
    );
  });

  test('malformed capabilities safely reject profile fields', () {
    expect(
      HubProfilePlanner.supportedStateFields(camera(capabilitiesJson: '{'), {
        'iso': 400,
      }),
      isEmpty,
    );
  });
}
