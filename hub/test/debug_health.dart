import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:control_hub/main.dart';
import 'package:control_hub/hub_controller.dart';

void main() {
  testWidgets('debug health clear', (tester) async {
    final controller = HubController(protocolVersionOverride: 1);
    controller.addManual('alert-cam', '10.0.0.17', 9504);
    controller.updateHealth(
      'alert-cam',
      batteryPercent: 9,
      thermal: 'high',
      networkQuality: 'poor',
      outputStatus: 'offline',
      warning: 'Battery critical',
      tally: 'program',
      identify: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: HubDashboard(coreStatus: 'ready', controller: controller),
      ),
    );
    final cameraText = find.text('Manual camera').first;
    await tester.ensureVisible(cameraText);
    await tester.tap(cameraText, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.textContaining('Health: Battery critical'), findsOneWidget);
    controller.updateHealth(
      'alert-cam',
      batteryPercent: 82,
      thermal: 'normal',
      clearThermal: true,
      outputStatus: 'live',
      clearOutputStatus: true,
      warning: null,
      clearWarning: true,
      source: 'camera',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Health: Healthy'), findsOneWidget);
    expect(controller.cameraList.single.warning, isNull);
  });
}
