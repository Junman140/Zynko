import 'package:control_hub/add_input_dialog.dart';
import 'package:control_hub/hub_camera_discovery.dart';
import 'package:control_hub/hub_credential_store.dart';
import 'package:control_hub/hub_controller.dart';
import 'package:control_hub/hub_identity_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('pair dialog displays typed pairing failures without internals', (
    tester,
  ) async {
    final controller = HubController(
      protocolVersionOverride: 1,
      identityRepository: _FailingIdentityRepository(),
      cameraDiscovery: HubCameraDiscovery(
        poll: ({required timeoutMs}) async => null,
      ),
    );
    controller.addManual('camera-1', '192.0.2.10', 9471, name: 'Camera one');
    expect(controller.cameraList, hasLength(1));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AddInputDialog(
            controller: controller,
            onAddNdiSource: (_) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Tab).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Camera one'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '6-digit PIN',
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == '6-digit PIN',
      ),
      '123456',
    );
    final pairButton = find.ancestor(
      of: find.text('Pair'),
      matching: find.byType(FilledButton),
    );
    await tester.ensureVisible(pairButton);
    tester.widget<FilledButton>(pairButton).onPressed!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));

    expect(
      find.text('Could not prepare this hub for camera pairing.'),
      findsOneWidget,
    );
    expect(find.textContaining('private identity store detail'), findsNothing);
    controller.dispose();
  });

  testWidgets('connect dialog displays typed transport failures safely', (
    tester,
  ) async {
    final credentials = MemoryHubCredentialStore();
    await credentials.writeCameraToken('camera-2', 'test-token');
    final controller = HubController(
      protocolVersionOverride: 1,
      credentialStore: credentials,
      connectOverride: (_, _) async =>
          throw StateError('private socket transport detail'),
      cameraDiscovery: HubCameraDiscovery(
        poll: ({required timeoutMs}) async => null,
      ),
    );
    controller.addManual('camera-2', '192.0.2.11', 9471, paired: true);
    controller.cameraList.single.token = 'test-token';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AddInputDialog(
            controller: controller,
            onAddNdiSource: (_) async {},
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Tab).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Connect'), findsOneWidget);

    tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, 'Connect'))
        .onPressed!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));

    expect(
      find.text(
        'Could not connect to the camera. Check its network and pairing status.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('private socket transport detail'),
      findsNothing,
    );
    controller.dispose();
  });
}

class _FailingIdentityRepository implements HubIdentityRepository {
  @override
  Future<String> loadOrCreate(String processLocalId) async {
    throw StateError('private identity store detail');
  }
}
