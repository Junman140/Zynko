import 'package:control_hub/auto_track_controller.dart';
import 'package:control_hub/auto_track_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zynko_core/zynko_core.dart';

class FakeAutoTrackPlatform implements AutoTrackPlatform {
  final calls = <String>[];
  AutoTrackStatus? next;
  bool failNextShot = false;

  @override
  void enable(BigInt inputHandle, AutoTrackSettings settings) =>
      calls.add('enable:$inputHandle:${settings.maxZoom}');

  @override
  void disable(BigInt inputHandle) => calls.add('disable:$inputHandle');

  @override
  void setMode(BigInt inputHandle, AutoTrackMode mode, BigInt? personId) =>
      calls.add('mode:${mode.name}:$personId');

  @override
  void setShot(BigInt inputHandle, AutoTrackShot shot) {
    if (failNextShot) {
      failNextShot = false;
      throw StateError('shot refused');
    }
    calls.add('shot:${shot.name}');
  }

  @override
  void setLabel(BigInt inputHandle, BigInt personId, String label) =>
      calls.add('label:$personId:$label');

  @override
  AutoTrackStatus? status(BigInt inputHandle) => next;

  bool detectorAvailable = true;
  bool detectorOn = false;

  @override
  bool hubDetectorAvailable() => detectorAvailable;

  @override
  Future<void> startHubDetector(
    BigInt inputHandle, {
    int perSecond = 10,
  }) async {
    calls.add('detector:start:$inputHandle');
    detectorOn = true;
  }

  @override
  void stopHubDetector(BigInt inputHandle) {
    calls.add('detector:stop:$inputHandle');
    detectorOn = false;
  }

  @override
  bool hubDetectorRunning(BigInt inputHandle) => detectorOn;
}

AutoTrackStatus trackingTwoPeople() => AutoTrackStatus(
  enabled: true,
  mode: AutoTrackMode.singlePerson,
  tally: AutoTrackTally.tracking,
  shot: AutoTrackShot.medium,
  focusedId: BigInt.one,
  targetLabel: 'P1 (Person 1)',
  cropCx: 0.6,
  cropCy: 0.4,
  cropZoom: 1.55,
  ptzPan: 20,
  ptzTilt: 0,
  ptzZoom: -8,
  people: [
    AutoTrackPerson(
      id: BigInt.one,
      label: 'Person 1',
      x: 0.5,
      y: 0.2,
      w: 0.15,
      h: 0.5,
      active: true,
      walking: false,
    ),
    AutoTrackPerson(
      id: BigInt.two,
      label: 'Person 2',
      x: 0.1,
      y: 0.2,
      w: 0.15,
      h: 0.5,
      active: false,
      walking: true,
    ),
  ],
  detectionFrames: BigInt.from(12),
  avgDetectionDelayMs: 18,
);

void main() {
  testWidgets('turning auto track on shows live status and people', (
    tester,
  ) async {
    final platform = FakeAutoTrackPlatform()..next = trackingTwoPeople();
    final controller = AutoTrackController(
      platform: platform,
      inputHandle: BigInt.from(7),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AutoTrackPanel(
              controller: controller,
              refreshInterval: const Duration(milliseconds: 50),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Who to follow'), findsNothing);

    await tester.tap(find.byKey(const Key('auto-track-switch')));
    await tester.pump(const Duration(milliseconds: 60));
    expect(platform.calls.first, 'enable:7:2.0');
    expect(platform.calls[1], 'detector:start:7');
    expect(
      find.text('Looks at this input about 10 times a second'),
      findsOneWidget,
    );
    expect(find.text('Tracking P1 (Person 1)'), findsOneWidget);
    expect(find.text('People (2)'), findsOneWidget);
    expect(find.text('Hidden, holding'), findsOneWidget);

    await tester.tap(find.text('Follow').last);
    await tester.pump();
    expect(platform.calls.last, 'mode:followPerson:2');

    await tester.tap(find.text('Everyone'));
    await tester.pump();
    expect(platform.calls.last, 'mode:group:null');

    await tester.tap(find.byKey(const Key('auto-track-hub-detector')));
    await tester.pump();
    expect(platform.calls.last, 'detector:stop:7');

    platform.failNextShot = true;
    await tester.tap(find.text('Close'));
    await tester.pump();
    expect(find.textContaining('shot refused'), findsOneWidget);

    await tester.tap(find.byKey(const Key('auto-track-switch')));
    await tester.pump();
    expect(platform.calls.last, 'disable:7');
    expect(controller.enabled, isFalse);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });

  test('follow mode needs someone in view', () {
    final platform = FakeAutoTrackPlatform();
    final controller = AutoTrackController(
      platform: platform,
      inputHandle: BigInt.one,
      initiallyEnabled: true,
    );
    controller.setMode(AutoTrackMode.followPerson);
    expect(controller.error, 'Nobody to follow yet');
    expect(platform.calls, isEmpty);
    controller.dispose();
  });

  testWidgets('overlay paints without status and with people', (tester) async {
    for (final status in [null, trackingTwoPeople()]) {
      await tester.pumpWidget(
        CustomPaint(
          size: const Size(320, 180),
          painter: AutoTrackOverlayPainter(status),
        ),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('detector switch is off when the model is missing', (
    tester,
  ) async {
    final platform = FakeAutoTrackPlatform()..detectorAvailable = false;
    final controller = AutoTrackController(
      platform: platform,
      inputHandle: BigInt.one,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AutoTrackPanel(controller: controller),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('auto-track-switch')));
    await tester.pump();
    expect(platform.calls, ['enable:1:2.0']);
    expect(find.text('Person model not found on this PC'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
