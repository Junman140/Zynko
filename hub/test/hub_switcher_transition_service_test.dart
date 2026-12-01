import 'package:control_hub/hub_switcher_transition_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('progress is clamped and uses the supplied monotonic test clock', () {
    var now = DateTime.utc(2026, 1, 1);
    final transitions = HubSwitcherTransitionService(clock: () => now);
    final startedAt = now;

    expect(transitions.progress(null, 1000), 0);
    now = now.add(const Duration(milliseconds: 250));
    expect(transitions.progress(startedAt, 1000), 0.25);
    now = now.add(const Duration(seconds: 2));
    expect(transitions.progress(startedAt, 1000), 1);
    transitions.dispose();
  });

  test(
    'fade amount interpolates between endpoints and honors stable state',
    () {
      var now = DateTime.utc(2026, 1, 1);
      final transitions = HubSwitcherTransitionService(clock: () => now);
      final startedAt = now;
      now = now.add(const Duration(milliseconds: 500));

      expect(
        transitions.fadeAmount(
          transitioning: true,
          active: true,
          startedAt: startedAt,
          durationMs: 1000,
          startAmount: 0.2,
          targetAmount: 1,
        ),
        closeTo(0.6, 0.0001),
      );
      expect(
        transitions.fadeAmount(
          transitioning: false,
          active: true,
          startedAt: startedAt,
          durationMs: 1000,
          startAmount: 0,
          targetAmount: 0,
        ),
        1,
      );
      transitions.dispose();
    },
  );

  test('mix completion timer can be rescheduled and cancelled', () async {
    final transitions = HubSwitcherTransitionService();
    var completions = 0;
    transitions.scheduleMix(
      const Duration(milliseconds: 20),
      () => completions++,
    );
    transitions.scheduleMix(
      const Duration(milliseconds: 10),
      () => completions++,
    );
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(completions, 1);

    transitions.scheduleMix(
      const Duration(milliseconds: 10),
      () => completions++,
    );
    transitions.cancelMix();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(completions, 1);
    transitions.dispose();
  });

  test('dispose cancels both transition timers', () async {
    final transitions = HubSwitcherTransitionService();
    var completions = 0;
    transitions.scheduleMix(
      const Duration(milliseconds: 10),
      () => completions++,
    );
    transitions.scheduleFade(
      const Duration(milliseconds: 10),
      () => completions++,
    );
    transitions.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    expect(completions, 0);
  });
}
