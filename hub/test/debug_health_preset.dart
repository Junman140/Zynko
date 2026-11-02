import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:control_hub/main.dart';
import 'package:control_hub/hub_controller.dart';

void main() {
  testWidgets('debug health preset tap', (tester) async {
    final controller = HubController(protocolVersionOverride: 1);
    controller.addManual('preset-cam', '10.0.0.19', 9506);
    await tester.pumpWidget(
      MaterialApp(
        home: HubDashboard(coreStatus: 'ready', controller: controller),
      ),
    );
    final cameraText = find.text('Manual camera').first;
    await tester.ensureVisible(cameraText);
    await tester.tap(cameraText, warnIfMissed: false);
    await tester.pumpAndSettle();
    controller.updateHealth(
      'preset-cam',
      batteryPercent: 7,
      thermal: 'high',
      networkQuality: 'poor',
      outputStatus: 'offline',
      warning: 'Thermal shutdown risk',
      source: 'camera',
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Health: Thermal shutdown risk'),
      findsOneWidget,
    );
    controller.updateHealth(
      'preset-cam',
      batteryPercent: 88,
      thermal: 'normal',
      clearThermal: true,
      networkQuality: 'good',
      clearNetworkQuality: true,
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
