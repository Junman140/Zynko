import 'package:control_hub/hub_switcher_bus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('input and bus selection', () {
    test('input action follows direct, preview, and mix mode', () {
      final bus = HubSwitcherBus();
      expect(bus.actionForInput(), HubSwitcherInputAction.program);
      bus.mode = bus.normalizeMode('Preview');
      expect(bus.actionForInput(), HubSwitcherInputAction.preview);
      bus.mode = bus.normalizeMode('mix');
      expect(bus.actionForInput(), HubSwitcherInputAction.mixPreview);
      expect(bus.normalizeMode('unknown'), 'direct');
    });

    test('changing preview during a mix cancels that mix', () {
      final bus = HubSwitcherBus();
      bus.programCameraId = 'program';
      bus.beginMix(
        cameraId: 'next',
        durationMs: null,
        startedAt: DateTime.utc(2026),
      );

      expect(bus.selectPreview('another'), isTrue);
      expect(bus.previewCameraId, 'another');
      expect(bus.transition, 'none');
      expect(bus.transitionFromCameraId, isNull);
      expect(bus.transitionToCameraId, isNull);
      expect(bus.transitionStartedAt, isNull);
    });

    test('program selection restores the previous program to preview', () {
      final bus = HubSwitcherBus()
        ..programCameraId = 'old-program'
        ..beginMix(
          cameraId: 'mix-target',
          durationMs: null,
          startedAt: DateTime.utc(2026),
        );

      bus.selectProgram('new-program', isOnline: (_) => true);

      expect(bus.programCameraId, 'new-program');
      expect(bus.previewCameraId, 'old-program');
      expect(bus.transition, 'none');
    });

    test('cut swaps buses and selecting the active program clears preview', () {
      final bus = HubSwitcherBus()
        ..programCameraId = 'a'
        ..previewCameraId = 'b';
      bus.cutToProgram('b');
      expect(bus.programCameraId, 'b');
      expect(bus.previewCameraId, 'a');
      bus.cutToProgram('b');
      expect(bus.programCameraId, 'b');
      expect(bus.previewCameraId, isNull);
    });
  });

  group('mix lifecycle', () {
    test(
      'mix completion promotes target and retains an online prior program',
      () {
        final bus = HubSwitcherBus()
          ..programCameraId = 'program'
          ..previewCameraId = 'target';
        bus.beginMix(
          cameraId: 'target',
          durationMs: 900,
          startedAt: DateTime.utc(2026),
        );

        final outcome = bus.completeMix(isOnline: (_) => true);

        expect(outcome, HubSwitcherMixCompletion.completed);
        expect(bus.programCameraId, 'target');
        expect(bus.previewCameraId, 'program');
        expect(bus.transition, 'none');
        expect(bus.transitionDurationMs, 900);
      },
    );

    test(
      'offline mix target cancels and restores the online previous program',
      () {
        final bus = HubSwitcherBus()
          ..programCameraId = 'program'
          ..previewCameraId = 'target';
        bus.beginMix(
          cameraId: 'target',
          durationMs: null,
          startedAt: DateTime.utc(2026),
        );

        final outcome = bus.completeMix(isOnline: (id) => id == 'program');

        expect(outcome, HubSwitcherMixCompletion.cancelledOffline);
        expect(bus.programCameraId, 'program');
        expect(bus.previewCameraId, 'program');
        expect(bus.transition, 'none');
      },
    );

    test('mode changes cancel mix and retain fade-to-black transition', () {
      final bus = HubSwitcherBus()
        ..programCameraId = 'program'
        ..beginMix(
          cameraId: 'target',
          durationMs: null,
          startedAt: DateTime.utc(2026),
        );
      expect(bus.setMode('preview', isOnline: (_) => true), isTrue);
      expect(bus.previewCameraId, 'program');
      expect(bus.transition, 'none');

      bus.transition = 'ftb';
      expect(bus.setMode('direct', isOnline: (_) => true), isFalse);
      expect(bus.transition, 'ftb');
    });
  });

  group('fade and cleanup', () {
    test('fade completion and cancellation leave stable amounts', () {
      final bus = HubSwitcherBus();
      bus.beginFade(
        active: true,
        currentAmount: 0.25,
        startedAt: DateTime.utc(2026),
      );
      expect(bus.completeFade(), isTrue);
      expect(bus.fadeStartAmount, 1);
      expect(bus.fadeTargetAmount, 1);
      expect(bus.transition, 'none');

      bus.beginFade(
        active: false,
        currentAmount: 1,
        startedAt: DateTime.utc(2026),
      );
      bus.cancelFade(fadeInImmediately: true);
      expect(bus.fadeToBlackActive, isFalse);
      expect(bus.fadeStartAmount, 0);
      expect(bus.transition, 'none');
    });

    test('removing transition inputs clears them and resets empty buses', () {
      final bus = HubSwitcherBus()
        ..programCameraId = 'program'
        ..beginMix(
          cameraId: 'target',
          durationMs: null,
          startedAt: DateTime.utc(2026),
        );

      bus.removeInput('program');
      expect(bus.programCameraId, isNull);
      expect(bus.previewCameraId, 'target');
      expect(bus.transition, 'none');
      bus.removeInput('target');
      expect(bus.hasNoBusSelection, isTrue);
      expect(bus.mode, 'direct');
    });

    test('restored values normalize mode and clamp transition duration', () {
      final bus = HubSwitcherBus();
      bus.restorePersistedState(
        preview: 'preview',
        program: 'program',
        restoredMode: 'mix',
        durationMs: 9000,
        fadeActive: true,
      );

      expect(bus.previewCameraId, 'preview');
      expect(bus.programCameraId, 'program');
      expect(bus.mode, 'mix');
      expect(bus.transitionDurationMs, 2000);
      expect(bus.fadeToBlackActive, isTrue);
      expect(bus.fadeStartAmount, 1);
      expect(bus.transition, 'none');
    });

    test('transition duration is bounded to supported limits', () {
      final bus = HubSwitcherBus();
      expect(bus.clampTransitionDuration(50), 200);
      expect(bus.clampTransitionDuration(750), 750);
      expect(bus.clampTransitionDuration(5000), 2000);
    });
  });
}
