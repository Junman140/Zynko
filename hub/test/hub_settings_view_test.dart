import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_identity_repository.dart';
import 'package:control_hub/hub_settings_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('phone pairing setup failure is shown with safe text', (
    tester,
  ) async {
    final controller = HubController(
      identityRepository: _FailingIdentityRepository(),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StreamBuilder<List<HubCamera>>(
            stream: controller.cameras,
            initialData: controller.cameraList,
            builder: (context, _) => HubSettingsView(
              controller: controller,
              coreStatus: 'ready',
              protocolVersion: 1,
              hotkeySummary: 'Default hotkeys',
              onConfigureHotkeys: () {},
              onExportSupportBundle: () async {},
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Enable phone pairing'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));

    expect(
      find.text('Could not prepare the controller endpoint identity.'),
      findsOneWidget,
    );
    expect(
      controller.controllerServerError,
      'Could not prepare the controller endpoint identity.',
    );
    expect(find.textContaining('private identity store detail'), findsNothing);
    controller.dispose();
  });
}

class _FailingIdentityRepository implements HubIdentityRepository {
  @override
  Future<String> loadOrCreate(String processLocalId) async {
    throw StateError('private identity store detail');
  }
}
