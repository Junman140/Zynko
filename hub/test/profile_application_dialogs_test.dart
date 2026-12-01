import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/profile_application_dialogs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_shared/zynko_shared.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late HubController controller;

  setUp(() {
    controller = HubController(hubId: 'test-hub', protocolVersionOverride: 1)
      ..addManual('camera-1', '192.0.2.1', 9471, name: 'Stage camera');
  });

  tearDown(() => controller.dispose());

  test('shows typed per-camera failure details in the apply summary', () {
    final result = ZynkoResult<HubProfileApplicationReport>.success(
      HubProfileApplicationReport([
        HubProfileCameraOutcome(
          cameraId: 'camera-1',
          applied: true,
          skippedFields: const [],
          failures: const [
            ZynkoFailure(
              code: 'lut.apply_failed',
              message: 'The LUT could not be applied to the camera.',
            ),
          ],
        ),
      ]),
    );

    expect(
      profileResultSummary(controller, const ['camera-1'], result),
      'Stage camera: Applied with errors: The LUT could not be applied to the camera.',
    );
  });

  test('shows safe top-level failure text when the profile is unavailable', () {
    final result = const ZynkoResult<HubProfileApplicationReport>.failure(
      ZynkoFailure(
        code: 'profile.not_found',
        message: 'Saved profile could not be found.',
      ),
    );

    expect(
      profileResultSummary(controller, const ['camera-1'], result),
      'Saved profile could not be found.',
    );
  });
}
