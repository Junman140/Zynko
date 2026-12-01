import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_switcher_state_repository.dart';
import 'package:control_hub/ndi_program_output_frame_planner.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryRepository implements HubSwitcherStateRepository {
  @override
  Future<Map<String, dynamic>?> load() async => null;

  @override
  Future<void> save(Map<String, dynamic> state) async {}
}

void main() {
  test('resolves program and manual audio inputs into a frame plan', () {
    final controller =
        HubController(switcherStateRepository: _MemoryRepository())
          ..programCameraId = 'ndi:stage'
          ..programAudioInputId = 'ndi:microphone'
          ..audioFollowsVideo = false;
    final receivers = {'stage': BigInt.from(10), 'microphone': BigInt.from(11)};

    final plan = NdiProgramOutputFramePlanner.build(
      controller: controller,
      receivers: receivers,
      isActive: true,
    );

    expect(plan?.programHandle, BigInt.from(10));
    expect(plan?.audioHandle, BigInt.from(11));
    expect(plan?.audioFollowsVideo, isFalse);
    expect(plan?.targetDelayMs, 33);
    controller.dispose();
  });

  test(
    'does not plan output when inactive or the program receiver is missing',
    () {
      final controller = HubController(
        switcherStateRepository: _MemoryRepository(),
      )..programCameraId = 'ndi:stage';

      expect(
        NdiProgramOutputFramePlanner.build(
          controller: controller,
          receivers: {'stage': BigInt.from(10)},
          isActive: false,
        ),
        isNull,
      );
      expect(
        NdiProgramOutputFramePlanner.build(
          controller: controller,
          receivers: {},
          isActive: true,
        ),
        isNull,
      );
      controller.dispose();
    },
  );
}
